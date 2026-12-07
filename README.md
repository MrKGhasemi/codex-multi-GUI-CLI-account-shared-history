# Codex Multi-Account Shared History

Run multiple Codex CLI accounts on one machine with separate logins while sharing the same local conversation history. On Windows, you also get numbered **ChatGPT / Codex Desktop** shortcuts (`ChatGPT - Account 1..N`) backed by those same profiles, plus a terminal `/status` launcher and a local usage dashboard.

This is an unofficial local utility. It does not create accounts, pool quotas, share `auth.json`, or sync ChatGPT web/cloud chats.

## What is in the repo

Download or clone the whole repository and keep the `.bat` files next to `scripts/` (the batch files are launchers and will not work on their own).

| Launcher | What it does |
| --- | --- |
| [setup-codex-accounts.bat](setup-codex-accounts.bat) | Configures 1 to 99 CLI profiles, wires up shared local history, and creates numbered desktop shortcuts when the Windows ChatGPT app is installed. |
| [open-codex-limits.bat](open-codex-limits.bat) | Opens one Windows Terminal tab per CLI profile and runs `/status` without sending any model prompt. |
| [open-codex-dashboard.bat](open-codex-dashboard.bat) | Starts a local browser dashboard (`127.0.0.1:47631`) tracking usage limits and reset times across all configured CLI profiles. |

### Requirements (Windows)

- Windows PowerShell on an NTFS volume (for junctions and hardlinks)
- Codex CLI on `PATH` (if it is missing, setup can offer to install `@openai/codex` via `npm`)
- Bundled Codex Python or Python 3.11+ (used for SQLite migration, desktop project sync, status launcher, and dashboard)
- **Windows Terminal and Git** if you want to use `open-codex-limits.bat`
- Any browser for `open-codex-dashboard.bat` (does not need Windows Terminal or Git)

## Getting started on Windows

### 1. Set up profiles and shared history

Close Codex Desktop and any running Codex CLI or IDE sessions before the first run, then run:

```bat
setup-codex-accounts.bat 6
```

(Or double-click [setup-codex-accounts.bat](setup-codex-accounts.bat) and enter the total number of accounts when prompted.)

What setup does:

- Creates or reuses `%USERPROFILE%\.codex-plus-1` through `.codex-plus-N`.
- Gives new or unlogged CLI profiles separate file-backed credentials (`cli_auth_credentials_store = "file"`), while leaving existing working keyring logins untouched.
- Checks each profile with `codex login status` and only offers sign-in for profiles that are actually missing a login.
- Preserves existing SQLite history and connects all profiles to `%USERPROFILE%\.codex-shared-history`.
- Can be rerun later with a higher number to add more accounts; it does not silently shrink an existing set or overwrite existing logins.

After setup (and any queued history recovery) finishes, open a new PowerShell window (helpers work in both Windows PowerShell and PowerShell 7):

```powershell
codex1 resume --all      # open profile 1 with sessions across all directories
codexaccount 2           # run profile 2
codexui resume --all     # run CLI against the default desktop profile
codexsharedstatus        # inspect shared junctions and SQLite links
codex1 login status
codex1 login             # sign in later if you skipped a profile during setup
```

### 2. Numbered ChatGPT / Codex Desktop shortcuts

If the Windows ChatGPT desktop app (`OpenAI.Codex`) is installed, setup automatically places **ChatGPT - Account 1** through **ChatGPT - Account N** on your desktop.

Each shortcut launches the app with its own Electron data directory (`%USERPROFILE%\.codex-switcher\desktop-data\account-N`) paired with the matching `.codex-plus-N` profile and the shared SQLite store. Local Codex chats appear across both the desktop windows and the CLI helpers, while cloud chats stay tied to whichever ChatGPT account is signed in.

Before opening a numbered desktop window, `sync-desktop-projects.py` refreshes that account's local **Projects** list (folder paths, order, and local thread assignments) from your main desktop app (`.codex`). Cloud projects, remote device threads, and private account settings stay isolated. Make changes to shared local projects in the main app, then quit (`File -> Quit` or `Ctrl+Q`) and reopen a numbered window to pick them up.

#### Switching desktop accounts inside the same chat

Keep **one active writer per chat**:

1. Wait for the current response to finish, then quit the owning app with **File -> Quit** or **Ctrl+Q** (clicking **X** often leaves the app and its Codex engine running in the background holding the lock).
2. Open the same chat from **Recents** in the other account. If it was already open and shows **This is open in another app**, click **Retry**.
3. Continue in the same thread. Use **Branch chat** only when you intentionally want a separate fork.

See [COMMANDS.md](COMMANDS.md#switch-desktop-accounts-in-the-same-chat) for details.

### 3. Check limits in Windows Terminal tabs

```bat
open-codex-limits.bat
open-codex-limits.bat -Account 3
open-codex-limits.bat -PlanOnly
```

By default, each tab opens a fresh read-only Codex session in an empty Git workspace under `%LOCALAPPDATA%\CodexAccountStatus` and runs `/status` once the composer is ready. It sends no prompts and does not fork saved chats (pass `-Fork` only if you specifically want to fork a random saved chat). If a profile needs sign-in, complete it in that tab; if the TUI layout changes or times out after five minutes, type `/status` manually.

### 4. Monitor usage in the local browser dashboard

```bat
open-codex-dashboard.bat
```

The launcher starts a local server on `http://127.0.0.1:47631/` and opens it in your browser. It queries each configured CLI profile (`codex1..codexN`, not the separate default desktop login) through its Codex app-server without sending model prompts.

- Auto-refreshes roughly once a minute, plus manual refresh (**به‌روزرسانی الآن**) and per-account refresh buttons.
- Shows each profile's email, plan, remaining five-hour and weekly percentages, live countdowns, exact reset times in your local timezone, and available reset credit counts (read-only; never redeems credits).
- Lets you search by profile number, alias, or email; sort by account number or soonest reset; filter by ready, blocked, credits available, or needs login; toggle between cards and a compact table; hide emails on screen; and enable recovery alerts while the tab is open.
- Uses a Persian interface with the bundled [Vazirmatn font](scripts/windows/limits-dashboard/Vazirmatn-OFL.txt).

Keep the launcher console open while monitoring and press **Ctrl+C** to stop the server (closing the browser tab alone leaves it running). Rerunning the BAT reopens the running dashboard.

## How local sharing works

On Windows, the desktop profile (`%USERPROFILE%\.codex`) and all numbered profiles (`.codex-plus-1..N`) point straight to the same files—no background copy job is needed:

- `sessions`, `archived_sessions`, `session_index.jsonl`, command history, and SQLite databases live under `%USERPROFILE%\.codex-shared-history`.
- Native `thread-writer-locks` are linked back to `%USERPROFILE%\.codex\thread-writer-locks` so desktop and CLI share the same lock files.
- Managed PowerShell helpers verify the shared links and `sqlite_home` before every launch, prefer the installed desktop Codex engine when available, and block flags like `--remote` or `-c sqlite_home=...` that would bypass the shared store.
- Setup's `-Force` skips interactive pauses, but still refuses to migrate while an active writer holds a lock or to overwrite divergent copies of the same rollout file.

Backups from first-time migration are saved under `%USERPROFILE%\codex-backup-before-shared-links-*`. If damaged local history is detected on a system with the desktop engine installed, setup queues a background recovery job that logs progress to `%USERPROFILE%\.codex-switcher\history-recovery.log` (and errors to `history-recovery-errors.log`). Keep all backups private; if you ever roll back, close Codex first and never recursively delete through live junctions.

Because local chats are visible from every configured profile, do not use this setup to keep conversations confidential between accounts on the same PC.

## LICENSE

MIT
