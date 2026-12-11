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
import tempfile
import unittest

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


if __name__ == "__main__":
    unittest.main(verbosity=1)
