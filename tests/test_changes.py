#!/usr/bin/env python3
"""Tests for the backend, bin/omarchy-changes. Standard library only:

    python3 -B tests/test_changes.py

Every test runs the real command against a throwaway $HOME, with stand-ins
for systemctl, pacman, pkexec and the notification command on PATH, so
nothing on the machine running the tests is read or changed.
"""

import importlib.machinery
import importlib.util
import json
import os
import re
import shutil
import subprocess
import sys
import stat
import tempfile
import time
import unittest
from unittest import mock

sys.dont_write_bytecode = True
ROOT = os.path.dirname(os.path.dirname(os.path.realpath(__file__)))
BACKEND = os.path.join(ROOT, "bin", "omarchy-changes")


def load_backend(home):
    """Import the backend as a module with $HOME pointing at `home`."""
    old = {k: os.environ.get(k) for k in ("HOME", "XDG_CONFIG_HOME")}
    os.environ["HOME"] = home
    os.environ.pop("XDG_CONFIG_HOME", None)
    try:
        loader = importlib.machinery.SourceFileLoader("omarchy_changes_test", BACKEND)
        spec = importlib.util.spec_from_loader(loader.name, loader)
        mod = importlib.util.module_from_spec(spec)
        loader.exec_module(mod)
        return mod
    finally:
        for k, v in old.items():
            if v is None:
                os.environ.pop(k, None)
            else:
                os.environ[k] = v


class Sandbox(unittest.TestCase):
    def setUp(self):
        self.home = tempfile.mkdtemp(prefix="omarchy-changes-test-")
        self.addCleanup(shutil.rmtree, self.home, ignore_errors=True)
        self.stubs = os.path.join(self.home, "stubs")
        os.makedirs(self.stubs)
        self.stub("systemctl", 'echo "$@" >> "$HOME/systemctl.log"\n[ "$2" = is-enabled ] && [ -f "$HOME/.config/systemd/user/omarchy-changes.timer" ] && echo enabled\nexit 0')
        self.stub("pacman", "echo 'base 1-1'")
        self.stub("pkexec", "exit 126")
        self.stub("omarchy-notification-send", "exit 0")
        self.stub("omarchy-shell", "exit 0")
        self.write(".config/omarchy/language", "en\n")
        self.write(".config/hypr/hyprland.conf", "gaps = 5\nborder = 2\n")

    def stub(self, name, body):
        p = os.path.join(self.stubs, name)
        with open(p, "w") as f:
            f.write("#!/bin/sh\n" + body + "\n")
        os.chmod(p, 0o755)

    def path(self, rel):
        return os.path.join(self.home, rel)

    def write(self, rel, text):
        os.makedirs(os.path.dirname(self.path(rel)), exist_ok=True)
        with open(self.path(rel), "w") as f:
            f.write(text)

    def read(self, rel):
        with open(self.path(rel)) as f:
            return f.read()

    def run_cli(self, *args, stdin=None, env=None):
        e = {"HOME": self.home, "PATH": self.stubs + os.pathsep + os.environ["PATH"],
             "OMARCHY_PATH": self.path("omarchy-defaults"), "LANG": "C.UTF-8"}
        e.update(env or {})
        return subprocess.run([sys.executable, "-B", BACKEND, *args], capture_output=True, text=True,
                              input=stdin, env=e, timeout=120)

    def cli_json(self, *args, **kw):
        r = self.run_cli(*args, **kw)
        try:
            return json.loads(r.stdout)
        except ValueError:
            self.fail(f"no JSON from {args}: {r.stdout!r} {r.stderr!r}")

    def entry(self, title):
        for e in self.cli_json("json")["entries"]:
            if e["title"] == title:
                return e
        self.fail(f"no entry titled {title!r}")

    def wait_background(self, timeout=60):
        """Wait for the recording the hook started in the background."""
        deadline = time.time() + timeout
        while time.time() < deadline:
            busy = False
            for pid in os.listdir("/proc"):
                if not pid.isdigit():
                    continue
                try:
                    with open(f"/proc/{pid}/cmdline", "rb") as f:
                        cmdline = f.read()
                except OSError:
                    continue
                if BACKEND.encode() in cmdline and self.home.encode() in cmdline:
                    busy = True
                    break
            if not busy:
                return
            time.sleep(0.05)
        self.fail("the background recording did not finish")

    def mode(self, rel):
        return stat.S_IMODE(os.stat(self.path(rel)).st_mode)


class Units(Sandbox):
    def test_secrets_are_masked(self):
        m = load_backend(self.home)
        self.assertNotIn("hunter2", m.mask_text("password = hunter2"))
        self.assertNotIn("abc123def", m.mask_text('"api_key": "abc123def"'))
        self.assertNotIn("ghp_", m.mask_text("x ghp_abcdefghijklmnopqrstuvwxyz012345"))
        self.assertEqual(m.mask_text("gaps = 5"), "gaps = 5")
        # In a file that is known to hold secrets, every value is masked.
        self.assertNotIn("drive", m.mask_text("type = drive", "rclone.conf"))
        d = m.line("+", "token = s3cr3tvalue")
        self.assertNotIn("s3cr3tvalue", d["s"])
        self.assertEqual(d["r"], "token = s3cr3tvalue")

    def test_config_paths_are_validated(self):
        m = load_backend(self.home)
        self.assertEqual(m.home_paths(["~/.config/foo/", ".config/bar", "/etc/passwd", "../x", "a/../b", 7, ""]),
                         [".config/foo", ".config/bar"])
        self.assertEqual(m.home_paths("nope"), [])
        self.assertEqual(m.etc_paths(["/etc/foo.d/", "/home/x", "/etc/../root"]), ["/etc/foo.d"])

    def test_user_config_extends_the_defaults(self):
        self.write(".config/omarchy-changes/config.json", json.dumps(
            {"track": [".config/myapp"], "untrack": [".bashrc"], "etc": ["/etc/myapp.d"],
             "exclude": ["*.tmp"], "settings": [".config/myapp/main.conf"]}))
        m = load_backend(self.home)
        self.assertIn(".config/myapp", m.TRACKED)
        self.assertIn(".config/hypr", m.TRACKED)
        self.assertNotIn(".bashrc", m.TRACKED)
        self.assertIn("/etc/myapp.d", m.ETC_ROOTS)
        self.assertIn("*.tmp", m.EXCLUDE_GLOBS)
        self.assertIn(".config/myapp/main.conf", m.SETTINGS)

    def test_broken_user_config_falls_back_to_defaults(self):
        self.write(".config/omarchy-changes/config.json", "{ not json")
        m = load_backend(self.home)
        self.assertEqual(m.TRACKED, m.DEFAULT_TRACKED)
        self.assertFalse(m.summaries_on())

    def test_translation_fallbacks(self):
        m = load_backend(self.home)
        m.LANG = "de"
        self.assertEqual(m.tr("status.new"), "neu")
        self.assertEqual(m.tr("lines", 1, n=1), "1 Zeile")
        self.assertEqual(m.tr("lines", 3, n=3), "3 Zeilen")
        m.LANG = "de-CH"          # regional variant falls back to its base language
        self.assertEqual(m.tr("status.new"), "neu")
        m.LANG = "xx"             # unknown language falls back to English
        self.assertEqual(m.tr("status.new"), "new")
        self.assertEqual(m.tr("no.such.key"), "no.such.key")

    def test_language_follows_omarchy(self):
        self.write(".config/omarchy/language", "de\n")
        self.assertEqual(load_backend(self.home).language(), "de")
        self.write(".config/omarchy/language", "$(rm -rf)\n")
        self.assertEqual(load_backend(self.home).language(), "en")

    def test_undo_title_flips(self):
        m = load_backend(self.home)
        m.LANG = "en"
        self.assertEqual(m.undo_title("Gaps"), "Undone: Gaps")
        self.assertEqual(m.undo_title("Undone: Gaps"), "Restored: Gaps")
        self.assertEqual(m.undo_title("Restored: Gaps"), "Undone: Gaps")

    def test_times_can_be_text_or_numbers(self):
        m = load_backend(self.home)
        want = m.parse_time("2026-12-12T10:00:00Z").timestamp()
        for value in (1797069600, 1797069600.0, 1797069600000, 1797069600000000,
                      "2026-12-12T11:00:00+01:00", "2026-12-12T11:00:00+0100"):
            self.assertEqual(m.parse_time(value).timestamp(), want, value)
        for bad in (None, True, "", "soon", [], {}, float("nan"), 10 ** 30):
            with self.assertRaises(ValueError, msg=repr(bad)):
                m.parse_time(bad)
            self.assertEqual(m.time_key(bad), float("-inf"))

    def test_times_compare_as_instants_when_the_clocks_go_back(self):
        m = load_backend(self.home)
        # 02:30 summer time comes before 02:10 winter time on the same night,
        # but sorts after it as text.
        early, late = "2026-10-25T02:30:00+02:00", "2026-10-25T02:10:00+01:00"
        self.assertGreater(early, late)
        self.assertEqual(m.turn_of("s", [{"time": early}, {"time": late}], {}), late)
        self.assertEqual(m.turn_of("s", [{"time": early}], {"s": late}), late)
        self.assertEqual(m.turn_of("s", [], {}), None)
        os.makedirs(m.DATA)
        m.save_entries([{"id": "b", "start": late}, {"id": "a", "start": early}, {"id": "x", "start": ""}])
        self.assertEqual([e["id"] for e in m.load_entries()], ["x", "a", "b"])

    def test_broken_transcript_lines_are_skipped(self):
        m = load_backend(self.home)
        good = [
            {"type": "user", "timestamp": "2026-01-02T10:00:00Z", "message": {"content": "Bigger gaps"}},
            {"type": "assistant", "timestamp": 1767348005, "message": {"content": [
                "not a block", None,
                {"type": "tool_use", "name": "Edit", "input": "not an object"},
                {"type": "tool_use", "name": "Edit", "input": {"file_path": 7}},
                {"type": "tool_use", "name": "MultiEdit", "input": {"file_path": self.path(".bashrc"), "edits": ["x", {"old_string": "a", "new_string": "b"}]}},
                {"type": "tool_use", "name": "Edit", "input": {"file_path": self.path(".config/hypr/hyprland.conf"), "old_string": "gaps = 5", "new_string": "gaps = 9"}},
                {"type": "tool_use", "name": "Bash", "input": {"command": ["rm", "x"]}},
            ]}},
        ]
        broken = [b"not json\n", b"[1, 2]\n", b'"text"\n', b"42\n", b"null\n", b"\xff\xfe\n",
                  b'{"type": "user", "timestamp": "soon", "message": {"content": "lost"}}\n',
                  b'{"type": "user", "timestamp": true, "message": {"content": "lost"}}\n',
                  b'{"type": "user", "timestamp": "2026-01-02T09:00:00Z", "message": "not an object"}\n',
                  b'{"type": "assistant", "timestamp": "2026-01-02T09:00:00Z", "message": {"content": "text"}}\n',
                  b"[" * 100000 + b"\n"]
        tp = self.path("t.jsonl")
        with open(tp, "wb") as f:
            f.write(b"".join(broken) + b"".join(json.dumps(r).encode() + b"\n" for r in good))
            f.write(b'{"type": "user", "timestamp": "2026-01-02T10:00:09Z", "message": {"content": "still being wr')
        prompts, cmds, ops, last, first, _ = m.read_transcript(tp)
        self.assertEqual([p["text"] for p in prompts], ["Bigger gaps"])
        self.assertEqual([(os.path.basename(o["path"]), o["new"]) for o in ops], [(".bashrc", "b"), ("hyprland.conf", "gaps = 9")])
        self.assertEqual(cmds, [])
        self.assertEqual(last, len(broken) + len(good), "a half-written last line is read next time")
        self.assertEqual(m.read_transcript(tp, last)[:3], ([], [], []))

    def test_hook_tells_grok_from_claude_by_its_data(self):
        m = load_backend(self.home)
        grok = {"hookEventName": "stop", "hook_event_name": "Stop", "session_id": "s"}
        claude = {"hook_event_name": "Stop", "session_id": "s"}
        with mock.patch.dict(os.environ, {"GROK_SESSION_ID": "s", "GROK_HOOK_EVENT": "stop"}):
            self.assertEqual(m.hook_agent(grok), "grok")
            # Grok's variables can leak into a Claude Code started from a Grok shell.
            self.assertEqual(m.hook_agent(claude), "claude")
            self.assertEqual(m.hook_agent({}), "grok")
        with mock.patch.dict(os.environ):
            os.environ.pop("GROK_SESSION_ID", None)
            os.environ.pop("GROK_HOOK_EVENT", None)
            self.assertEqual(m.hook_agent(grok), "grok")
            self.assertEqual(m.hook_agent({}), "claude")


class Catalogs(unittest.TestCase):
    def catalogs(self):
        out = {}
        for n in sorted(os.listdir(os.path.join(ROOT, "i18n"))):
            with open(os.path.join(ROOT, "i18n", n)) as f:
                out[n] = json.load(f)
        return out

    def test_every_backend_key_exists_in_english(self):
        with open(BACKEND) as f:
            used = set(re.findall(r'\btr\(\s*[\'"]([\w.]+)[\'"]', f.read()))
        en = self.catalogs()["en.json"]
        self.assertTrue(used)
        self.assertEqual(sorted(k for k in used if "backend." + k not in en), [])

    def test_every_qml_key_exists_in_english(self):
        en = self.catalogs()["en.json"]
        used = set()
        for n in os.listdir(ROOT):
            if n.endswith(".qml"):
                with open(os.path.join(ROOT, n)) as f:
                    used |= set(re.findall(r'\.tn?\(\s*"([\w.]+)"', f.read()))
        self.assertTrue(used)
        # A key that ends in a dot is completed at run time ("kind." + kind).
        self.assertEqual(sorted(k for k in used if not k.endswith(".") and k not in en), [])
        for kind in ("agent", "manual", "system"):
            self.assertIn("kind." + kind, en)

    def test_translations_have_no_unknown_keys_and_keep_placeholders(self):
        cats = self.catalogs()
        en = cats["en.json"]

        def holes(v):
            return sorted(set(re.findall(r"%\d", " ".join(v.values()) if isinstance(v, dict) else v)))

        for name, cat in cats.items():
            self.assertEqual(sorted(set(cat) - set(en)), [], name)
            for k, v in cat.items():
                self.assertEqual(type(v), type(en[k]), f"{name}: {k}")
                self.assertEqual(holes(v), holes(en[k]), f"{name}: {k}")


class EndToEnd(Sandbox):
    def test_nothing_happens_before_setup(self):
        out = self.cli_json("json")
        self.assertFalse(out["setup"]["ready"])
        self.assertEqual(out["entries"], [])
        self.run_cli("auto")
        self.run_cli("hook", stdin=json.dumps({"session_id": "s", "transcript_path": "/nonexistent"}))
        self.assertFalse(os.path.exists(self.path(".local/share/omarchy-changes/repo")))

    def test_setup_is_additive_and_uninstall_reverses_it(self):
        other = {"type": "command", "command": "echo other"}
        self.write(".claude/settings.json", json.dumps({"model": "x", "hooks": {"Stop": [{"hooks": [other]}]}}))
        st = self.cli_json("setup")
        self.assertTrue(st["ready"] and st["timer"] and st["hook"])
        self.assertFalse(st["summaries"], "summaries must be opt-in")
        self.assertEqual(os.path.realpath(self.path(".local/bin/omarchy-changes")), BACKEND)
        self.assertIn(BACKEND, self.read(".config/systemd/user/omarchy-changes.service"))
        settings = json.loads(self.read(".claude/settings.json"))
        self.assertEqual(settings["model"], "x")
        cmds = [h["command"] for g in settings["hooks"]["Stop"] for h in g["hooks"]]
        self.assertEqual(len(cmds), 2)
        self.assertIn("echo other", cmds)
        # A second run adds nothing.
        self.cli_json("setup")
        settings = json.loads(self.read(".claude/settings.json"))
        self.assertEqual(sum(len(g["hooks"]) for g in settings["hooks"]["Stop"]), 2)
        # The setup's own files are not an entry.
        self.assertEqual(self.cli_json("json")["entries"], [])

        st = self.cli_json("uninstall")
        self.assertFalse(st["hook"] or st["timer"])
        self.assertTrue(st["ready"], "the log itself is kept without --purge")
        settings = json.loads(self.read(".claude/settings.json"))
        self.assertEqual([h["command"] for g in settings["hooks"]["Stop"] for h in g["hooks"]], ["echo other"])
        self.assertFalse(os.path.lexists(self.path(".local/bin/omarchy-changes")))
        self.assertFalse(os.path.exists(self.path(".config/systemd/user/omarchy-changes.timer")))
        self.assertFalse(self.cli_json("uninstall", "--purge")["ready"])

    def test_setup_without_claude_code_adds_no_hook(self):
        st = self.cli_json("setup", "--no-timer")
        self.assertTrue(st["ready"])
        self.assertFalse(st["hook"] or st["timer"])
        self.assertFalse(os.path.exists(self.path(".claude")))

    def test_setup_leaves_a_foreign_command_alone(self):
        self.write(".local/bin/omarchy-changes", "#!/bin/sh\n")
        r = self.run_cli("setup", "--no-timer")
        self.assertEqual(self.read(".local/bin/omarchy-changes"), "#!/bin/sh\n")
        self.assertIn("left alone", r.stderr)

    def test_checkpoint_diff_and_undo(self):
        self.cli_json("setup", "--no-timer")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\nborder = 2\n")
        self.write(".config/hypr/new.conf", "password = hunter2\n")
        self.assertTrue(self.run_cli("checkpoint", "Bigger", "gaps").stdout.startswith("manual-"))
        e = self.entry("Bigger gaps")
        self.assertTrue(e["undoable"])
        items = {i["label"]: i for i in e["items"]}
        conf = items["~/.config/hypr/hyprland.conf"]
        self.assertEqual((conf["status"], conf["add"], conf["del"]), ("changed", 1, 1))
        new = items["~/.config/hypr/new.conf"]
        self.assertEqual(new["status"], "new")
        secret = [l for l in new["lines"] if "r" in l][0]
        self.assertNotIn("hunter2", secret["s"])
        self.assertEqual(secret["r"], "password = hunter2")

        plan = self.cli_json("undo", e["id"], "--dry-run")
        self.assertEqual({(a["path"], a["action"]) for a in plan["restore"]},
                         {("~/.config/hypr/hyprland.conf", "restore"), ("~/.config/hypr/new.conf", "delete")})
        self.assertEqual(self.read(".config/hypr/hyprland.conf"), "gaps = 9\nborder = 2\n", "a dry run changes nothing")

        res = self.cli_json("undo", e["id"])
        self.assertTrue(res["ok"])
        self.assertEqual(self.read(".config/hypr/hyprland.conf"), "gaps = 5\nborder = 2\n")
        self.assertFalse(os.path.exists(self.path(".config/hypr/new.conf")))
        self.assertTrue(self.entry("Bigger gaps")["undone"])
        undo = self.entry("Undone: Bigger gaps")
        self.assertEqual(undo["undoes"], e["id"])
        self.assertFalse(self.cli_json("undo", e["id"])["ok"], "an entry is undone only once")
        # Undoing the undo brings the change back.
        self.assertTrue(self.cli_json("undo", undo["id"])["ok"])
        self.assertEqual(self.read(".config/hypr/hyprland.conf"), "gaps = 9\nborder = 2\n")
        self.entry("Restored: Bigger gaps")

    def test_undo_skips_files_changed_since(self):
        self.cli_json("setup", "--no-timer")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\n")
        self.run_cli("checkpoint", "First")
        self.write(".config/hypr/hyprland.conf", "gaps = 12\n")
        plan = self.cli_json("undo", self.entry("First")["id"], "--dry-run")
        self.assertEqual(plan["restore"], [])
        self.assertEqual(plan["skipped"][0]["reason"], "changed again since")

    def test_output_language(self):
        self.cli_json("setup", "--no-timer")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\n")
        self.run_cli("checkpoint", "T")
        de = self.cli_json("--lang", "de", "json")
        self.assertEqual(de["entries"][0]["items"][0]["status"], "geändert")
        self.assertEqual(de["setup"]["language"], "de")
        self.assertEqual(self.cli_json("json")["entries"][0]["items"][0]["status"], "changed")

    def test_manual_changes_are_recorded_by_the_timer(self):
        self.cli_json("setup", "--no-timer")
        self.write(".bashrc", "alias ll='ls -l'\n")
        self.run_cli("auto")
        e = self.cli_json("json")["entries"][0]
        self.assertEqual((e["kind"], e["title"], e["pending"]), ("manual", "Changed: .bashrc", False))

    def test_untracked_places_are_ignored(self):
        self.cli_json("setup", "--no-timer")
        self.write(".config/chromium/Default/History", "x")
        self.write("Documents/letter.txt", "x")
        self.write(".config/hypr/old.conf.bak", "x")
        self.assertEqual(self.run_cli("checkpoint", "Nothing").stdout.strip(), "unchanged")

    def test_comparison_with_the_original(self):
        self.write("omarchy-defaults/config/hypr/hyprland.conf", "gaps = 5\nborder = 1\n")
        self.cli_json("setup", "--no-timer")
        groups = {g["id"]: g for g in self.cli_json("json")["baseline"]}
        item = groups["config"]["items"][0]
        self.assertEqual(item["label"], "~/.config/hypr/hyprland.conf")
        self.assertEqual([l["s"] for l in item["lines"] if l["t"] in "+-"], ["border = 1", "border = 2"])
        self.assertIn("scripts", groups)   # the linked command itself

    def test_plugin_with_its_own_git_history(self):
        plugin = ".config/omarchy/plugins/acme.demo"
        self.write(plugin + "/manifest.json", "{}\n")

        def pgit(*args):
            subprocess.run(["git", "-C", self.path(plugin), "-c", "user.name=t", "-c", "user.email=t@t",
                            "-c", "commit.gpgsign=false", *args], check=True, capture_output=True)
        pgit("init", "-q")
        pgit("add", "-A")
        pgit("commit", "-qm", "one")
        self.cli_json("setup", "--no-timer")
        self.write(plugin + "/Widget.qml", "x\n")
        pgit("add", "-A")
        pgit("commit", "-qm", "second version")
        self.run_cli("checkpoint", "Plugin updated")
        e = self.entry("Plugin updated")
        item = e["items"][0]
        self.assertEqual(item["label"], "~/" + plugin)
        self.assertTrue(any("second version" in l["s"] for l in item["lines"]))
        plan = self.cli_json("undo", e["id"], "--dry-run")
        self.assertEqual(plan["restore"], [])
        self.assertIn("own git history", plan["skipped"][0]["reason"])

    def transcript(self, sid, prompt, path, old, new):
        rows = [
            {"type": "user", "timestamp": "2026-01-02T10:00:00Z", "message": {"content": prompt}},
            {"type": "assistant", "timestamp": "2026-01-02T10:00:05Z", "message": {"content": [
                {"type": "tool_use", "name": "Edit", "input": {"file_path": path, "old_string": old, "new_string": new}}]}},
        ]
        rel = f".claude/projects/p/{sid}.jsonl"
        self.write(rel, "".join(json.dumps(r) + "\n" for r in rows))
        return self.path(rel)

    def test_agent_request_becomes_one_entry_with_a_plain_title(self):
        self.cli_json("setup", "--no-timer", "--no-claude-hook")
        tp = self.transcript("sess1", "Please make the gaps bigger", self.path(".config/hypr/hyprland.conf"), "gaps = 5", "gaps = 9")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\nborder = 2\n")
        self.run_cli("record", "sess1", tp)
        e = self.cli_json("json")["entries"][0]
        self.assertEqual((e["kind"], e["title"], e["pending"]), ("agent", "Please make the gaps bigger", False))
        self.assertEqual(e["prompts"], ["Please make the gaps bigger"])
        self.assertEqual(e["items"][0]["label"], "~/.config/hypr/hyprland.conf")

    def test_summarizer_is_used_only_when_switched_on(self):
        self.stub("fake-ai", 'printf "%s" "$*" > "$HOME/prompt.txt"\n'
                  'echo \'{"title": "Wider gaps", "summary": "The gaps grew.", "notes": {}}\'')
        self.write(".config/omarchy-changes/config.json", json.dumps({"summarizer": ["fake-ai", "--flag"]}))
        self.cli_json("setup", "--no-timer", "--no-claude-hook")
        tp = self.transcript("sess2", "Bigger gaps, my token = s3cr3tvalue", self.path(".config/hypr/hyprland.conf"), "gaps = 5", "gaps = 9")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\nborder = 2\n")
        self.run_cli("record", "sess2", tp)
        self.assertFalse(os.path.exists(self.path("prompt.txt")), "off by default: nothing leaves the machine")

        self.cli_json("setup", "--no-timer", "--no-claude-hook", "--summaries", "on")
        self.write(".config/hypr/hyprland.conf", "gaps = 11\nborder = 2\n")
        tp = self.transcript("sess3", "Even bigger, token = s3cr3tvalue", self.path(".config/hypr/hyprland.conf"), "gaps = 9", "gaps = 11")
        self.run_cli("record", "sess3", tp)
        e = self.entry("Wider gaps")
        self.assertEqual(e["summary"], "The gaps grew.")
        prompt = self.read("prompt.txt")
        self.assertIn("--flag", prompt)
        self.assertIn("gaps = 11", prompt)
        self.assertNotIn("s3cr3tvalue", prompt, "secrets are masked before the summarizer sees them")
        self.assertEqual(json.loads(self.read(".config/omarchy-changes/config.json"))["summarizer"], ["fake-ai", "--flag"])

    def test_request_is_found_when_the_clocks_go_back(self):
        self.cli_json("setup", "--no-timer", "--no-claude-hook")
        conf = self.path(".config/hypr/hyprland.conf")
        rows = [
            # 02:20 summer time, then 02:05 winter time: the second one is later.
            {"type": "user", "timestamp": "2026-10-25T00:20:00Z", "message": {"content": "Just a question"}},
            {"type": "user", "timestamp": "2026-10-25T01:05:00Z", "message": {"content": "Make the gaps bigger"}},
            {"type": "assistant", "timestamp": "2026-10-25T01:06:00Z", "message": {"content": [
                {"type": "tool_use", "name": "Edit", "input": {"file_path": conf, "old_string": "gaps = 5", "new_string": "gaps = 9"}}]}},
        ]
        self.write(".claude/projects/p/dst.jsonl", "".join(json.dumps(r) + "\n" for r in rows))
        self.write(".config/hypr/hyprland.conf", "gaps = 9\nborder = 2\n")
        r = self.run_cli("record", "dst", self.path(".claude/projects/p/dst.jsonl"),
                         env={"TZ": "CET-1CEST,M3.5.0,M10.5.0/3"})
        self.assertEqual(r.returncode, 0, r.stderr)
        e = self.cli_json("json")["entries"][0]
        self.assertEqual((e["kind"], e["title"], e["prompts"]), ("agent", "Make the gaps bigger", ["Make the gaps bigger"]))

    def test_broken_transcript_does_not_stop_the_recording(self):
        self.cli_json("setup", "--no-timer", "--no-claude-hook")
        tp = self.transcript("broken", "Bigger gaps", self.path(".config/hypr/hyprland.conf"), "gaps = 5", "gaps = 9")
        with open(tp, "a") as f:
            f.write('[1]\n{"type": "assistant", "timestamp": 5, "message": {"content": [7]}}\n{"timestamp": {}}\n')
        self.write(".config/hypr/hyprland.conf", "gaps = 9\nborder = 2\n")
        r = self.run_cli("record", "broken", tp)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual(self.cli_json("json")["entries"][0]["title"], "Bigger gaps")

    def test_git_ignores_global_and_inherited_config(self):
        # A global config with rerere and signing that cannot work: it must
        # not reach the log's repository, and neither must git variables a
        # git process passed on to the agent.
        self.write(".gitconfig", "[rerere]\n\tenabled = true\n[commit]\n\tgpgsign = true\n[gpg]\n\tprogram = false\n")
        self.cli_json("setup", "--no-timer")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\n")
        r = self.run_cli("checkpoint", "Signed", env={
            "GIT_CONFIG_PARAMETERS": "'commit.gpgsign'='true'",
            "GIT_INDEX_FILE": self.path("foreign-index"),
            "GIT_CONFIG_COUNT": "1", "GIT_CONFIG_KEY_0": "commit.gpgsign", "GIT_CONFIG_VALUE_0": "true"})
        self.assertTrue(r.stdout.startswith("manual-"), r.stdout + r.stderr)
        repo = ".local/share/omarchy-changes/repo"
        self.assertFalse(os.path.exists(self.path(repo + "/rr-cache")))
        self.assertFalse(os.path.exists(self.path(repo + "/MERGE_RR")))
        self.assertFalse(os.path.exists(self.path("foreign-index")))
        self.assertTrue(self.cli_json("undo", self.entry("Signed")["id"])["ok"])
        self.assertEqual(self.read(".config/hypr/hyprland.conf"), "gaps = 5\nborder = 2\n")

    def test_git_rerere_stays_off_with_an_old_rr_cache(self):
        # Git turns rerere on by itself when the repository has an rr-cache
        # folder, which a repository made before v1.0.1 may have.
        self.cli_json("setup", "--no-timer")
        repo = ".local/share/omarchy-changes/repo"
        os.makedirs(self.path(repo + "/rr-cache"))
        self.write(".config/hypr/hyprland.conf", "gaps = 9\n")
        r = self.run_cli("checkpoint", "With cache")
        self.assertTrue(r.stdout.startswith("manual-"), r.stdout + r.stderr)
        self.assertFalse(os.path.exists(self.path(repo + "/MERGE_RR")))

    def test_files_of_the_log_are_private(self):
        self.cli_json("setup", "--no-timer", "--no-claude-hook", "--summaries", "off")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\n")
        self.run_cli("checkpoint", "T")
        data = ".local/share/omarchy-changes"
        for n in ("entries.json", "config.json"):
            self.assertEqual(self.mode(data + "/" + n), 0o600, n)
        self.assertEqual(self.mode(".config/omarchy-changes/config.json"), 0o600)
        leftovers = [n for d in (data, ".config/omarchy-changes") for n in os.listdir(self.path(d)) if n.endswith(".tmp")]
        self.assertEqual(leftovers, [])

        # The hook's log: mode 600, cut to its newer half past 256 KB.
        log = data + "/hook.log"
        self.write(log, "".join(f"old line {i:06d}\n" for i in range(20000)))
        os.chmod(self.path(log), 0o644)
        self.run_cli("hook", stdin=json.dumps({"hook_event_name": "Stop", "session_id": "s",
                                                "transcript_path": self.path("missing.jsonl")}))
        self.wait_background()
        self.assertEqual(self.mode(log), 0o600)
        text = self.read(log)
        self.assertLessEqual(len(text), 256 * 1024)
        self.assertTrue(text.startswith("old line "), text[:40])
        self.assertIn("old line 019999\n", text)
        self.assertNotIn("Traceback", text)

    def test_undo_brings_back_a_deleted_file_with_normal_permissions(self):
        self.cli_json("setup", "--no-timer")
        self.write(".config/hypr/extra.conf", "x = 1\n")
        self.run_cli("checkpoint", "Added")
        os.remove(self.path(".config/hypr/extra.conf"))
        self.run_cli("checkpoint", "Removed")
        self.assertTrue(self.cli_json("undo", self.entry("Removed")["id"])["ok"])
        self.assertEqual(self.read(".config/hypr/extra.conf"), "x = 1\n")
        mask = os.umask(0o022)
        os.umask(mask)
        self.assertEqual(self.mode(".config/hypr/extra.conf"), 0o666 & ~mask)
        self.assertEqual([n for n in os.listdir(self.path(".config/hypr")) if n.endswith(".tmp")], [])


class Grok(Sandbox):
    """Grok runs the Stop hook in ~/.claude/settings.json too. Until it has a
    reader of its own, its changes are recorded at once as "by hand"."""

    SID = "0a1b2c3d-0000-7000-8000-000000000001"

    def grok_session(self, path, sid=SID, home=".grok"):
        """A small, made-up Grok session log (updates.jsonl): times are numbers."""
        t = int(time.time())

        def row(n, update, **meta):
            return {"timestamp": t + n, "timestamp_us": (t + n) * 1000000, "method": "_x.ai/session/update",
                    "params": {"sessionId": sid, "update": update,
                               "_meta": {"eventId": f"{sid}-{n}", "agentTimestampMs": (t + n) * 1000, **meta}}}
        rows = [
            row(1, {"sessionUpdate": "user_message_chunk", "content": {"type": "text", "text": "Add an alias"},
                    "_meta": {"modelId": "grok-test", "promptIndex": 0}}),
            row(2, {"sessionUpdate": "tool_call", "toolCallId": "call-1", "title": "edit", "rawInput": {"path": path}},
                promptId="prompt-1"),
            row(3, {"sessionUpdate": "tool_call_update", "toolCallId": "call-1", "kind": "edit", "title": "edit",
                    "locations": [{"path": path}], "status": "completed"}, promptId="prompt-1"),
            row(4, {"sessionUpdate": "turn_completed", "prompt_id": "prompt-1", "stop_reason": "end_turn"}),
        ]
        rel = f"{home}/sessions/%2Ftmp%2Fproject/{sid}/updates.jsonl"
        self.write(rel, "".join(json.dumps(r) + "\n" for r in rows))
        return self.path(rel)

    def payload(self, tp, reason="end_turn"):
        """What Grok sends a Stop hook: camelCase keys plus Claude's snake_case ones."""
        return json.dumps({
            "hookEventName": "stop", "hook_event_name": "Stop", "sessionId": self.SID, "session_id": self.SID,
            "transcript_path": tp, "cwd": "/tmp/project", "workspaceRoot": "/tmp/project",
            "timestamp": "2026-12-12T10:00:00Z", "permissionMode": "default", "promptId": "prompt-1",
            "reason": reason, "stopHookActive": False, "stop_hook_active": False,
            "lastAssistantMessage": "Done.", "backgroundTasks": [], "sessionCrons": []})

    def claude_session(self, sid, prompt, path, old, new):
        rows = [
            {"type": "user", "timestamp": "2026-01-02T10:00:00Z", "message": {"content": prompt}},
            {"type": "assistant", "timestamp": "2026-01-02T10:00:05Z", "message": {"content": [
                {"type": "tool_use", "name": "Edit", "input": {"file_path": path, "old_string": old, "new_string": new}}]}},
        ]
        rel = f".claude/projects/p/{sid}.jsonl"
        self.write(rel, "".join(json.dumps(r) + "\n" for r in rows))
        return self.path(rel)

    def entries_with(self, label):
        return [e for e in self.cli_json("json")["entries"] if any(i["label"] == label for i in e["items"])]

    def test_grok_turn_is_recorded_at_once_and_never_given_to_claude(self):
        self.cli_json("setup", "--no-timer")
        # Claude Code is busy with one file, Grok changes another.
        claude_tp = self.claude_session("claude-1", "Bigger gaps", self.path(".config/hypr/hyprland.conf"), "gaps = 5", "gaps = 9")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\nborder = 2\n")
        tp = self.grok_session(self.path(".bashrc"))
        self.write(".bashrc", "alias ll='ls -l'\n")
        r = self.run_cli("hook", stdin=self.payload(tp))
        self.assertEqual(r.returncode, 0, r.stderr)
        self.wait_background()
        self.assertNotIn("Traceback", self.read(".local/share/omarchy-changes/hook.log"))
        grok = self.entries_with("~/.bashrc")
        self.assertEqual([e["kind"] for e in grok], ["manual"])
        self.assertEqual(grok[0]["title"], "Changed: .bashrc")
        self.assertEqual([e["kind"] for e in self.entries_with("~/.config/hypr/hyprland.conf")], ["agent"])

        # Claude Code's own Stop hook comes later and takes nothing of Grok's.
        self.run_cli("record", "claude-1", claude_tp)
        self.assertEqual([e["kind"] for e in self.entries_with("~/.bashrc")], ["manual"])
        self.assertEqual(len(self.cli_json("json")["entries"]), 2)

        # The Stop that Grok sends when the session ends records what is left.
        self.write(".bashrc", "alias ll='ls -la'\n")
        self.run_cli("hook", stdin=self.payload(tp, reason="shutdown"))
        self.wait_background()
        self.assertEqual([e["kind"] for e in self.entries_with("~/.bashrc")], ["manual", "manual"])
        # Nothing changed since: a second Stop adds nothing.
        self.run_cli("hook", stdin=self.payload(tp, reason="shutdown"))
        self.wait_background()
        self.assertEqual(len(self.cli_json("json")["entries"]), 3)
        self.assertNotIn("Traceback", self.read(".local/share/omarchy-changes/hook.log"))

    def test_claude_hook_with_grok_variables_is_still_claude(self):
        self.cli_json("setup", "--no-timer")
        tp = self.claude_session("claude-2", "Bigger gaps", self.path(".config/hypr/hyprland.conf"), "gaps = 5", "gaps = 9")
        self.write(".config/hypr/hyprland.conf", "gaps = 9\nborder = 2\n")
        self.run_cli("hook", stdin=json.dumps({"hook_event_name": "Stop", "session_id": "claude-2", "transcript_path": tp}),
                     env={"GROK_SESSION_ID": self.SID, "GROK_HOOK_EVENT": "stop"})
        self.wait_background()
        e = self.cli_json("json")["entries"][0]
        self.assertEqual((e["kind"], e["title"]), ("agent", "Bigger gaps"))

    def test_grok_log_read_as_a_claude_transcript_does_not_crash(self):
        self.cli_json("setup", "--no-timer", "--no-claude-hook")
        tp = self.grok_session(self.path(".bashrc"))
        self.write(".bashrc", "alias ll='ls -l'\n")
        r = self.run_cli("record", self.SID, tp)
        self.assertEqual(r.returncode, 0, r.stderr)
        self.assertEqual([e["kind"] for e in self.entries_with("~/.bashrc")], ["manual"])

    def test_timer_waits_while_grok_is_busy(self):
        self.cli_json("setup", "--no-timer", "--no-claude-hook")
        tp = self.grok_session(self.path(".bashrc"))
        self.write(".bashrc", "alias ll='ls -l'\n")
        self.run_cli("auto")
        self.assertEqual(self.cli_json("json")["entries"], [])
        old = time.time() - 3600
        os.utime(tp, (old, old))
        # GROK_HOME moves Grok's sessions elsewhere.
        self.grok_session(self.path(".bashrc"), home="grok-home")
        self.run_cli("auto", env={"GROK_HOME": self.path("grok-home")})
        self.assertEqual(self.cli_json("json")["entries"], [])
        self.run_cli("auto")
        self.assertEqual([e["kind"] for e in self.entries_with("~/.bashrc")], ["manual"])


if __name__ == "__main__":
    unittest.main(verbosity=1)
