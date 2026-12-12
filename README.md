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
- **One entry per request**: with Claude Code, each request you make becomes
  one entry, with your request quoted. Everything else (your own edits, other
  tools) is picked up by a timer every 15 minutes as a "by hand" entry.
- **Undo**: sets an entry's files back to the state before it. A preview shows
  what would happen first; files changed again since are skipped; the undo is
  an entry of its own, so it can be undone too. Files under `/etc` are restored
  through a single password prompt.
- **Compared to original**: your config against Omarchy's defaults, your own
  plugins, scripts and hooks, changed system files, and programs you installed.
- **Secrets are masked** in the panel (click a line to reveal it) and before
  any text is handed to a summarizer.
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
  on, the diff of each entry (secrets masked by pattern, which is good but not
  a guarantee) is sent to the summarizer, by default Claude Code's `claude -p`
  with the Haiku model, to get a short title and summary:

  ```bash
  omarchy-changes setup --summaries on    # or off
  ```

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
  "language": "de"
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

Changes to this file apply from the next recording.

## Commands

```bash
omarchy-changes list                  # the log as plain text
omarchy-changes checkpoint "Title"    # record everything pending as one entry, now
omarchy-changes undo ID --dry-run     # what undoing would do
omarchy-changes undo ID
omarchy-changes status                # what is set up
```

`checkpoint` is useful before an experiment: whatever you change afterwards
becomes a separate entry that can be undone on its own.

The panel also answers to `omarchy-shell -q schnitti.changes toggle` (and
`open`, `close`, `detail 1|2|3`, `showView history|original`,
`showFilter all|agent|manual|system`).

Keys in the panel: `j`/`k` select, `Enter` open or close, `u` undo, `1` `2` `3`
detail, `f` filter, `v` view, `r` reload.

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
Claude Code Stop hook ─┐
systemd timer (15 min) ┼─> bin/omarchy-changes ──> ~/.local/share/omarchy-changes/
checkpoint / undo ─────┘        │                    repo/          git history of tracked files
                                │                    entries.json   one record per change
                                └─ json ──> Panel.qml (history, comparison, undo)
```

- `bin/omarchy-changes` is the whole backend: one Python file, standard
  library only. The panel finds it through its own path, so the plugin works
  wherever it was cloned to.
- A recording is a git commit of the tracked files (work tree is your home,
  untracked files are never shown or added). Readable files under the tracked
  `/etc` paths and the list of explicitly installed packages are mirrored into
  `state/` first, so git sees them too.
- After a commit, every changed file is given to the Claude Code session whose
  edits or commands name it (read from the session transcript). What no session
  names becomes a "by hand" entry.
- The panel watches `entries.json` for the unseen count in the bar and runs the
  backend only when it is opened.
- All text, the backend's included, comes from `i18n/<language>.json`. Backend
  strings have keys starting with `backend.`.

## Limits

- Per-request entries exist for Claude Code only. Grok runs the Stop hook in
  `~/.claude/settings.json` too and is recognized: its changes are recorded
  as soon as a Grok turn ends, but as "by hand", without the request or the
  model, and its transcript is not read yet. Changes by other agents are
  recorded by the timer as "by hand".
- While Claude Code and Grok work at the same time, a file neither names (one
  changed by a script, say) can still end up in the Claude Code entry.
- The log does not record which model made a change.
- Undo restores files. It does not uninstall packages or reverse commands that
  ran (a Bluetooth pairing, say), and says so in the preview.
- A plugin or folder that is a git repository of its own is recorded by its
  commit, not file by file, and is not undone from here.
- Packages are read with `pacman`.
- Translated plural forms use "one" and "other" in backend strings.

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
