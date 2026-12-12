# Change log for Omarchy

A bar button and panel that show everything you changed on your Omarchy
install: what, when, why, down to the real lines. Changes made by a coding
agent and changes made by hand both land in one timeline, each entry can be
undone, and a second view compares today's setup with a fresh install.

It is for people who change a lot (often through an agent) and later want to
know what happened to their system.

![The panel's history view: today's entries, newest first, with filters for agent, by hand and system changes](screenshot-history.jpg)

*The history: one entry per request or manual change, newest first. The
buttons filter by who made the change and switch between three levels of
detail. (Screenshots show the German interface.)*

## What you get

- **History**: one entry per change, grouped by day, in three levels of detail
  (brief, medium, full). An entry lists the files with their diffs, the
  commands that ran, and package changes.
- **One entry per request**: with Claude Code and Grok, each request you make
  becomes one entry, with your request quoted and the agent and model that
  made it ("Claude · Opus 5.5", "Grok · Grok 4.7", plus any subagents).
  Everything else (your own edits, other tools) is picked up by a timer every
  15 minutes as a "by hand" entry.
- **Filter by who**: all, agents (and each agent on its own), by hand, system.
- **Undo**: sets an entry's files back to the state before it. A preview shows
  what would happen first; files changed again since are skipped; the undo is
  an entry of its own, so it can be undone too. Files under `/etc` are restored
  through a single password prompt.
- **Compared to original**: your config against Omarchy's defaults, your own
  plugins, scripts and hooks, changed system files, and programs you installed.
- **Secrets are masked** in the panel (click a line to reveal it) and before
  any text is handed to a summarizer.
- **Private entries**: an entry with an IBAN, a card number, a private key, an
  access token, one of your own keywords, or a file under a path you named is
  hidden in the panel until you open it, never summarized by an AI, and left
  out of what other agents are shown. Press `p` to decide for yourself.
- **Note only**: for files like `rclone.conf`, the log notes that they changed
  but keeps no content.
- **Forget and purge**: drop an entry from the log for good, and if you like,
  take the lines it added out of every stored state of every file. A preview
  shows what goes and what stays first.
- Follows the Omarchy theme and language. English and German are included.

![The comparison view: changed Omarchy settings, own plugins, own scripts and hooks](screenshot-original.jpg)

*Compared to original: what differs from a fresh Omarchy install, grouped
into changed settings, your own plugins, and your own scripts and hooks. Each
line opens to show the difference.*

## Install

```bash
omarchy plugin add https://github.com/Schnitti86/omarchy-changes.git --enable
```

Then click the new bar button and choose **Set up**. Nothing is recorded, and
nothing outside the plugin folder is touched, until you do. The same from a
terminal:

```bash
~/.config/omarchy/plugins/schnitti.changes/bin/omarchy-changes setup
```

Setting up does exactly this:

| What | Where |
|---|---|
| A private git repository with the history of your config files, mode 700 | `~/.local/share/omarchy-changes/` |
| A systemd user timer that records manual changes every 15 minutes | `~/.config/systemd/user/omarchy-changes.{service,timer}` |
| A Stop hook for Claude Code, only if `~/.claude` exists (`--no-claude-hook` to skip). Your other hooks stay as they are | `~/.claude/settings.json` |
| A Stop hook for Grok, only if Grok is installed and does not already run the one above (see [Agents](#agents); `--no-grok-hook` to skip) | `~/.grok/hooks/omarchy-changes.json` |
| The `omarchy-changes` command on your PATH (a link; skipped if another file has that name) | `~/.local/bin/omarchy-changes` |

Requirements: Omarchy 4 with the shell, plus `git` and `python3`, which Omarchy
already has. No packages are installed.

To open the panel with a key, add a binding to `~/.config/hypr/bindings.lua`:

```lua
o.bind("SUPER + CTRL + ALT + L", "Change log", { panel = "schnitti.changes" })
```

## Privacy

Everything stays on your machine, with one exception you have to switch on.

- The history repository holds your config files as they are, including any
  secrets in them. It is readable only by you and is never pushed anywhere.
- **AI summaries are off by default.** Without them, an agent entry is titled
  with your request and a manual entry with its file names. If you switch them
  on, the diff of each normal entry (secrets masked by pattern, which is good
  but not a guarantee) is sent to the summarizer, by default Claude Code's
  `claude -p` with the Haiku model, to get a short title and summary:

  ```bash
  omarchy-changes setup --summaries on    # or off
  ```

### Private entries

Every entry is **normal** or **private**:

| | Stored | In the panel | AI summary | Other agents (`context`) |
|---|---|---|---|---|
| normal | on this machine | shown | yes, if switched on | agent, time, files, title |
| private | on this machine | hidden until you click **Show** | never; the title is "Private change · 3 files" | left out |

How an entry becomes private, in this order:

1. **Your choice** always wins, in both directions, and no later check
   changes it: `p` in the panel, or `omarchy-changes mark ID private|normal`.
2. **Detection** can only make an entry private, never normal again. It looks
   at your requests, the commands that ran, the lines added or removed, and
   the content of agent edits:
   - IBANs (with their check digits) and card numbers (with the Luhn check),
     so false alarms are rare
   - private keys (`-----BEGIN … PRIVATE KEY-----`) and access tokens
     (`sk-ant-…`, `sk-…`, `ghp_…`, `github_pat_…`, `AKIA…` and similar)
   - a name like `password`, `secret`, `token` or `api_key`, assigned a value
     that looks random (letters and digits, high entropy)
   - your own keywords (see [Configuration](#configuration)), only in file
     lines and only as whole words, case ignored: `Invoice` matches "invoice"
     but not "Invoices"; `Invoice*` matches both
   - amounts of money (`1.234,56 €`) are only a hint in the panel; they do
     not make an entry private
3. **Path rules**: files under a path you named, such as `~/Finance/**`.
4. Otherwise the entry is normal.

Right before anything is sent to the summarizer, the final text is checked
once more, file names and diff lines included. If a detector finds something
there, or a line that a private entry added shows up (as a context line of a
later change to the same file, say), nothing is sent and the entry becomes
private.

The panel's data (`omarchy-changes json`) never holds a private entry's
title, request or lines, nor the original of masked lines; the panel fetches
them only when you click (`omarchy-changes reveal ID`).

After an update from version 1.1 or older, the first run checks every
existing entry once (a few seconds) and takes note-only files out of the
repository. `omarchy-changes scan --dry-run` shows beforehand what detection
would find.

### Note only

Files listed under `private.note_only` are never stored. The log keeps a
checksum of each (under `~/.local/share/omarchy-changes/state/note-only/`), so
a change still becomes an entry ("changed", no lines), but it cannot be
undone. Agent edits of these files are recorded without content, and the
comparison view does not show them. When a file is switched to note only, it
leaves the repository in a commit of its own; your file is not touched.

Older entries may still hold content of such files from agent edits, and
older states stay in the repository's history until you purge them:

```bash
omarchy-changes clear-ops --dry-run   # how much older entries still hold
omarchy-changes clear-ops             # drop it
omarchy-changes purge --path ~/.config/rclone/rclone.conf --dry-run
omarchy-changes purge --path ~/.config/rclone/rclone.conf
```

`purge --path` works only for a note-only file that is no longer in the latest
recorded state. It uses git objects alone: the file on disk is never read.

### Other agents

`omarchy-changes context [--since 24h] [--agent NAME]` tells one agent what
others changed lately: agent and model, time, files and title, as data
marked as such. Request texts are never part of it (a title that is just the
request becomes the file names), and private entries are left out entirely.

An optional rule makes Claude Code's Read tool stay out of the log's folder.
It makes reading harder, it is no guarantee: a shell command can still read
the folder.

```bash
omarchy-changes setup --claude-deny    # --no-claude-deny takes it out again
```

### What private cannot do

- Anything running as your user (every agent with a shell) can still read
  `entries.json` and the repository. Private hides things from the screen,
  the summarizer and `context`, not from programs.
- A summary already sent cannot be called back. Marking an entry private
  later only hides it from now on.
- The agents' own logs (`~/.claude/projects/…`, `~/.grok/sessions/…`) keep
  everything, private or not. This plugin does not touch them.
- An entry you make private by hand has no pattern a detector would find.
  Its lines can show up as context lines in the next change to the same
  file. That is why the final text is checked against private entries'
  lines before anything is sent; on screen, that later entry shows them
  until it is private too.

## Forget and purge

Two strengths of deleting, both final:

| | What goes | What stays |
|---|---|---|
| **Forget** | The entry: its request, commands, summary and its view of the changes. A tombstone (id, agent, session, request id, times, no content) keeps it from coming back. | The stored file states in the repository, unseen. The change itself stays in effect. |
| **Purge** | Content out of every stored state of every file, in every commit: the lines an entry added, a text you give, or every old state of a note-only file. | Everything else; the latest recorded state is identical before and after. |

```bash
omarchy-changes forget ID --dry-run               # what forgetting would drop
omarchy-changes forget ID
omarchy-changes forget --before 30d --agent grok  # all that match every filter given; also --private
omarchy-changes purge ID --dry-run                # the lines entry ID added, everywhere
omarchy-changes purge ID --forget                 # purge, then forget the entry
omarchy-changes purge --text "DE89 3704" --dry-run
omarchy-changes purge --path ~/.config/rclone/rclone.conf --dry-run
```

In the panel, `d` opens the same preview for the selected entry: `t` switches
between forgetting and also purging, `y` confirms, `esc` cancels.

A purge is refused while the content is still in a file on disk or in the
latest recorded state: change the file or undo the change first, then purge.
The preview names the other entries whose diff changes; they, and the entry
itself, can no longer be undone for those files afterwards, because their
stored states are no longer the exact ones.

How a purge works: the history is rebuilt with git plumbing only (a temporary
index, `read-tree` without `-u`, `update-index`, `write-tree`, `commit-tree`
with the original authors, dates and messages), and git gets an empty
throwaway folder as its work tree, so no file in your home is written. Every
step is journalled: a purge that stops half way is rolled back, or finished
once its checks have passed, by the next purge or forget, the timer, or
`omarchy-changes purge --repair`. Before the old objects are dropped, it
checks that the latest state is unchanged, that `git grep` finds the content in
no commit, and that only the entries named in the preview read differently.

What a purge cannot reach, and says so:

- The agents' own logs (`~/.claude/projects/…`, `~/.grok/sessions/…`) keep
  everything. This plugin does not touch them.
- A summary already sent to the summarizer cannot be called back.
- Copies of the data folder (a `backup-*` folder inside it, say) keep the old
  states; the report names the ones it finds. Delete them yourself.
- A purge rewrites the log's history: commit ids change. Nothing outside the
  log refers to them, but a copy of the repository made earlier still holds
  everything.

## Configuration

Optional, in `~/.config/omarchy-changes/config.json`. All keys are optional.

```json
{
  "track": [".config/nvim", ".config/myapp/settings.json"],
  "untrack": [".claude/settings.json"],
  "etc": ["/etc/myapp.d"],
  "exclude": ["*.tmp"],
  "settings": [".config/myapp/settings.json"],
  "summaries": false,
  "summarizer": ["claude", "-p", "--model", "haiku", "--no-session-persistence"],
  "language": "de",
  "private": {
    "paths": ["~/Finance/**"],
    "keywords": ["Invoice", "Payslip*"],
    "note_only": [".config/rclone/rclone.conf"]
  }
}
```

| Key | Meaning |
|---|---|
| `track` | More files or folders under your home to record, relative to it. The defaults are Omarchy's own config (`~/.config/hypr`, `~/.config/omarchy`, terminals, `~/.local/bin`, shell startup files and so on); the full list is `DEFAULT_TRACKED` at the top of `bin/omarchy-changes`. Do not add browser profiles, caches or other large or fast-changing folders. |
| `untrack` | Defaults you do not want recorded. |
| `etc` | More files or folders under `/etc` to record. |
| `exclude` | More git ignore patterns. |
| `settings` | Files shown whole under "Further personal settings" in the comparison view. |
| `summaries` | `true` to let the summarizer write titles and summaries. |
| `summarizer` | The command to run. The prompt is appended as the last argument and the command must print a JSON object with `title`, `summary` and `notes`. |
| `language` | Language of stored titles. Default: Omarchy's language. |
| `private.paths` | Path rules that make an entry private: `*` within a folder, `**` across folders; relative to your home or under `/etc`. |
| `private.keywords` | Your words that make an entry private when they appear in a changed file line, as whole words, case ignored. A trailing `*` matches words that start with it. Choose words that are rare outside private matters. |
| `private.note_only` | Files (or folders) whose content is never stored, only that they changed. Wins over `track` and `settings`. |

Changes to this file apply from the next recording. New keywords and path
rules apply to new entries; `omarchy-changes scan` checks the older ones again
(`--dry-run` only counts).

## Commands

```bash
omarchy-changes list                  # the log as plain text
omarchy-changes checkpoint "Title"    # record everything pending as one entry, now
omarchy-changes undo ID --dry-run     # what undoing would do
omarchy-changes undo ID
omarchy-changes status                # what is set up
omarchy-changes backfill --dry-run    # what backfill would fill in
omarchy-changes backfill              # add model, request id and subagents to older entries
omarchy-changes mark ID private       # or normal; your choice wins over detection
omarchy-changes context --since 24h   # what changed lately, for another agent
omarchy-changes scan --dry-run        # how many entries detection would make private
omarchy-changes clear-ops --dry-run   # content older entries keep of note-only files
omarchy-changes forget ID --dry-run   # drop an entry for good (see Forget and purge)
omarchy-changes purge ID --dry-run    # take its lines out of every stored state
```

`checkpoint` is useful before an experiment: whatever you change afterwards
becomes a separate entry that can be undone on its own.

`backfill` is for logs started before version 1.1: it reads the Claude Code
transcripts that still exist and adds the model, the request id and the number
of subagents to the entries that lack them. It changes no files but the log,
and running it twice does nothing more.

The panel also answers to `omarchy-shell -q schnitti.changes toggle` (and
`open`, `close`, `detail 1|2|3`, `showView history|original`,
`showFilter all|agent|agent:<name>|manual|system`, for example
`showFilter agent:grok`, and `planDelete ID`, `confirmDelete forget|purge`,
`cancelDelete`).

Keys in the panel: `j`/`k` select, `Enter` open or close, `u` undo, `d` delete
(forget, or forget and purge), `p` private or normal, `1` `2` `3` detail, `f`
filter (it steps through each agent too), `v` view, `r` reload.

## Agents

| Agent | How its turns are recorded | What is read |
|---|---|---|
| Claude Code | its Stop hook | the session transcript and its subagents' transcripts (`<config>/projects/…/<session>.jsonl`, `…/<session>/subagents/agent-*.jsonl` and `…/subagents/workflows/*/agent-*.jsonl`); `CLAUDE_CONFIG_DIR` is honored |
| Grok | Claude Code's Stop hook, which Grok runs too; a hook file of its own only when that is missing or Grok is set to ignore it (`[compat.claude] hooks = false`) | the session's `updates.jsonl` under `$GROK_HOME/sessions` (default `~/.grok`) |

How a turn is told apart: the hook's data says which agent sent it (Grok's has
camelCase keys next to Claude's snake_case ones). Each entry stores the agent,
the model as the agent's log names it, the session, the request id and the
number of subagents that worked on it:

```json
"agent": {"name": "claude", "model": "claude-opus-5-5", "session": "…", "prompt_id": "…", "subagents": 2}
```

Manual entries have `"name": "human"`, system entries `"system"`. When
several models worked on one request (a subagent on a smaller model, say),
they are listed in `models`. Entries written before version 1.1 are upgraded
when the log is next saved: Claude Code entries get `"name": "claude"`, their
ids stay as they were; `backfill` adds the models.

A subagent's orders from the main agent are never shown as your requests;
only its file changes and commands count, for the request that started it.
While several agents work at once, each file goes to the session whose edits
or commands name it.

**Adding an agent.** An agent is a class in `bin/omarchy-changes` with the
same few methods as `Claude` and `Grok`: `detect(payload, env)` (does this
Stop hook call come from it?), `homes(env)`, `active_files(seconds)`,
`session_files(sid, transcript)`, `read(path, cursor)` (returns events
`prompt`, `op`, `command`, `model` and a new cursor), and `hook_installed()`,
`install_hook()`, `remove_hook()`. Add it to `ADAPTERS`, give it test data
made up in the shape of its real logs, and it shows up in the filter. Codex,
Gemini CLI, OpenCode, Hermes and pi have hooks or extensions that could call
`omarchy-changes hook --agent <name>`; none is built in yet.

## Remove

```bash
omarchy-changes uninstall             # timer, hook and command; keeps the log
omarchy-changes uninstall --purge     # also deletes ~/.local/share/omarchy-changes
omarchy plugin remove schnitti.changes
rm -r ~/.config/omarchy-changes       # your configuration, if you made one
```

Run `uninstall` before `omarchy plugin remove`: the timer and the hook point
into the plugin folder.

## How it works

```
Claude Code / Grok Stop hook ─┐
systemd timer (15 min) ───────┼─> bin/omarchy-changes ──> ~/.local/share/omarchy-changes/
checkpoint / undo / forget ───┘        │                    repo/          git history of tracked files
                                       │                    entries.json   one record per change
                                       ├─ json ──> Panel.qml (history, comparison, undo, delete)
                                       └─ purge ─> bin/omarchy-changes-purge (rewrites repo/)
```

- `bin/omarchy-changes` is the backend: one Python file, standard library
  only. Purging the history is a second file, `bin/omarchy-changes-purge`,
  which the backend loads only for `purge` and `forget --purge`; the hook
  never does. The panel finds the backend through its own path, so the plugin
  works wherever it was cloned to.
- A recording is a git commit of the tracked files (work tree is your home,
  untracked files are never shown or added). Readable files under the tracked
  `/etc` paths and the list of explicitly installed packages are mirrored into
  `state/` first, so git sees them too.
- After a commit, every changed file is given to the agent session whose
  edits or commands name it (read from the agents' logs, each file from where
  it was last read). What no session names becomes a "by hand" entry.
- The panel watches `entries.json` for the unseen count in the bar and runs the
  backend only when it is opened.
- All text, the backend's included, comes from `i18n/<language>.json`. Backend
  strings have keys starting with `backend.`.

## Limits

- Per-request entries exist for Claude Code and Grok. Changes by other agents
  are recorded by the timer as "by hand".
- While several agents work at the same time, a file none of them names (one
  changed by a script, say) can end up with the agent whose turn ended, or as
  "by hand".
- Grok changes recorded by version 1.0.1 stay "by hand"; `backfill` cannot
  tell them apart afterwards. The model of older Claude Code entries can only
  be filled in while their transcripts exist.
- Grok's subagents run as sessions of their own and are recorded as such, not
  counted under the request that started them.
- Undo restores files. It does not uninstall packages or reverse commands that
  ran (a Bluetooth pairing, say), and says so in the preview.
- A plugin or folder that is a git repository of its own is recorded by its
  commit, not file by file, and is not undone from here.
- Packages are read with `pacman`.
- Translated plural forms use "one" and "other" in backend strings.
- Private is about the screen, the summarizer and other agents, not about
  programs running as you: see [What private cannot do](#what-private-cannot-do).
  Detection is pattern matching. It misses what has no pattern, and a keyword
  that also has an everyday meaning makes harmless entries private; `p` sets
  them back.
- Note-only files cannot be undone. Their older states stay in the
  repository's history until `purge --path` removes them.
- Forget and purge cannot be undone. A purge reaches only the log's own
  repository and its own files: not the agents' logs, not summaries already
  sent, not copies of the data folder (see [Forget and purge](#forget-and-purge)).
- Purging an entry's lines takes out lines it added that are at least three
  characters long; lines a file already had before the entry stay. Use
  `--text` for anything shorter or more precise.

## Contributing

Run the tests before sending a change. They use a throwaway home folder and
touch nothing on your machine:

```bash
python3 -B tests/test_changes.py
omarchy plugin validate .
```

A translation is one file: copy `i18n/en.json` to `i18n/<code>.json` (codes as
in `$OMARCHY_PATH/default/i18n/locales.json`) and translate the values. Keep
the `%1` placeholders, and adjust the date formats (`format.*` use Qt's
format, `backend.format.datetime` uses strftime).

## License

MIT, see [LICENSE](LICENSE).

Written with the help of Claude Code, and used and tested daily on my own
Omarchy install.
