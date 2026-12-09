# Session Summary Display

> **Status: v0.1.1.** Small extension, APIs and file layout may change.

**Session Summary Display** is a small Cursor / VS Code extension, built on the VS Code extension API, that shows a project's recent work history inside the editor.

When a project opens, it:

1. runs `scripts/generate-session-summary.sh --refresh` in the workspace, which rebuilds `.project-state/last-session-summary.md` from the project's timeline, `docs/project/timeline.md` (the last 5 timeline entries), and
2. opens `.project-state/last-session-summary.md` in an editor tab.

After that it watches `docs/project/timeline.md`. When the timeline is created or changed, it regenerates the summary (debounced by 400 ms) and reloads the open summary tab. If the summary file itself changes on disk, the open tab is reloaded too. A summary tab with unsaved edits is not reloaded.

It is **layer 4 (per-project IDE panel)** of the [agent-timeline-stack](https://github.com/RCP-DNA/agent-timeline-stack) overview.

## How it works

```
docs/project/timeline.md   (timestamped entries written by AI agents / you)
        │
        │  scripts/generate-session-summary.sh --refresh
        │    └─ scripts/session-summary-timeline.py   picks the last 5 entries
        ▼
.project-state/last-session-summary.md
        │
        ▼
extension.js  → opens / reloads the file in an editor tab
```

Details from the code (`extension.js`):

- It uses only the **first workspace folder**. If there is no workspace folder, it does nothing.
- It only activates its behavior if `<workspace>/scripts/generate-session-summary.sh` **exists**. Without that script it does nothing (no tab, no file). The activation events in `package.json` are `onStartupFinished` and `workspaceContains:scripts/generate-session-summary.sh`.
- On startup it waits about 800 ms, runs the generator with `--refresh`, then opens the summary in a normal (non-preview) editor tab and focuses it.
- If the summary file does not exist yet, it creates it with a short Japanese placeholder ("初回起動 — まだ作業記録がありません。…").
- It writes a small activity log to `.project-state/workspace-open-summary.log`.
- The extension has no settings, commands or views of its own.

## Requirements

- Cursor or VS Code `^1.74.0` (the `engines.vscode` value in `package.json`)
- In each project where you want the panel:
  - `scripts/generate-session-summary.sh` plus its helpers `scripts/session-summary-timeline.py` and `scripts/loop-mode-lib.sh` (included in [`examples/scripts/`](examples/scripts))
  - `docs/project/timeline.md`
- `bash` and `python3` for the generator scripts (the extension runs the generator directly, so the script must be executable)

## Install

The extension is not published to a marketplace (`"private": true` in `package.json`). Install it by copying the two extension files into the editor's user extensions folder, the same way the original installer script does:

```bash
git clone https://github.com/RCP-DNA/session-summary-display.git
cd session-summary-display

# Cursor
mkdir -p ~/.cursor/extensions/rcp-dna.session-summary-display-0.1.1
cp extension.js package.json ~/.cursor/extensions/rcp-dna.session-summary-display-0.1.1/

# VS Code (instead of Cursor)
mkdir -p ~/.vscode/extensions/rcp-dna.session-summary-display-0.1.1
cp extension.js package.json ~/.vscode/extensions/rcp-dna.session-summary-display-0.1.1/
```

Then reload the editor window (for example with **Developer: Reload Window**).

To add the generator to a project:

```bash
cd /path/to/your-project
mkdir -p scripts docs/project
cp /path/to/session-summary-display/examples/scripts/* scripts/
chmod +x scripts/generate-session-summary.sh
touch docs/project/timeline.md
```

Keep `.project-state/` out of version control if you do not want generated summaries and logs committed.

## Example

[`examples/`](examples) is a small sample workspace:

```
examples/
  scripts/
    generate-session-summary.sh     # generator (from the public devtime repo)
    session-summary-timeline.py     # reads and orders timeline entries
    loop-mode-lib.sh                # helper sourced by the generator
  docs/project/timeline.md          # 5 generic sample entries
  .project-state/last-session-summary.md   # generated output (sample)
```

Run it yourself:

```bash
cd examples
./scripts/generate-session-summary.sh --refresh
cat .project-state/last-session-summary.md
```

To see it in the editor, install the extension, open the `examples/` folder as the workspace, and reload the window.

### Timeline entry format

The summary reads entries whose first line is a list item starting with a bracketed timestamp, for example `- [2026-01-05 10:00:00] ...`. The parser accepts `20YY-MM-DD`, an optional time (`HH:MM` or `HH:MM:SS`), and an optional zone (`UTC`, `JST`, `Z` or `+09:00`). Indented lines and blank lines directly under an entry belong to that entry. Entries are ordered by time; the last 5 are shown.

### Sample output

Generated with `--refresh` from [`examples/docs/project/timeline.md`](examples/docs/project/timeline.md). The `生成:` ("generated") line is the time the script ran, so it changes on every run. The headings are Japanese: `セッションサマリー` = "session summary", `5件の作業記録 （直近5件）` = "5 work records (last 5)".

````markdown
# セッションサマリー
生成: 2026-12-09 23:23:03

5件の作業記録 （直近5件）

- [2026-01-05 10:00:00] Added retry backoff to the API client.
  - Request: Network calls fail occasionally under load.
  - Done: Added exponential backoff with jitter, capped at 3 retries.
  - Verified: Unit tests for retry limits passed.

- [2026-01-05 11:00:00] Fixed flaky test in the date formatter.
  - Request: CI failed intermittently on the date formatter test.
  - Done: Replaced the real clock with a fixed clock in the test.
  - Verified: Ran the test 50 times in a loop, no failures.

- [2026-01-05 13:00:00] Added pagination to the items list endpoint.
  - Request: The list endpoint returned every item at once.
  - Done: Added `limit` and `cursor` query parameters.
  - Verified: Checked first, middle and last pages with sample data.

- [2026-01-05 15:00:00] Updated README setup instructions.
  - Request: New contributors could not get the project running.
  - Done: Documented required versions and the setup commands.
  - Verified: Followed the steps in a fresh checkout.

- [2026-01-05 17:00:00] Refactored config loading into a single module.
  - Request: Config was read in three different places.
  - Done: Moved config loading into one module used by all callers.
  - Verified: Existing tests passed; no behavior change observed.
````

## The generator script

The three scripts in `examples/scripts/` are copied unchanged from the public [devtime](https://github.com/RCP-DNA/devtime) repository (`scripts/`). `generate-session-summary.sh` has several modes:

| Invocation | What it does |
| --- | --- |
| `--refresh` | Writes the last 5 entries to `.project-state/last-session-summary.md`. Used by this extension. |
| `--preview` | Prints the last 5 entries to stdout without changing any files. |
| `--manual` (or no arguments in a terminal) | Prints the last 5 entries and updates the watermark `.project-state/last-summary-at.txt`. |
| No arguments, stdin piped | sessionStart-hook mode: prints a JSON object with `additional_context` for an agent session, containing the last 5 entries and the entries since the previous summary. |

If `DEVTIME_SESSION_SUMMARY_SCRIPT` or `DEVTIME_REPO` points to another copy of the generator, the script hands over to that copy (except in `--preview` mode).

## Related

- [agent-timeline-stack](https://github.com/RCP-DNA/agent-timeline-stack) — overview of the five-layer stack; this extension is **layer 4**, the per-project IDE panel.
- [devtime](https://github.com/RCP-DNA/devtime) — MCP server that gives agents the real time and appends timestamped entries to `docs/project/timeline.md`; source of the generator scripts.
- [all-projects-dashboard](https://github.com/RCP-DNA/all-projects-dashboard) — web dashboard that shows the timelines of many projects in one view.

## License

MIT — see [LICENSE](LICENSE).
