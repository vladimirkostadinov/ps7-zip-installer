# Install-PowerShell.bat

Offline-friendly installer and updater for **PowerShell 7+ (x64)** on Windows, using only native Windows utilities: `curl.exe`, `certutil.exe`, `tar.exe`, `robocopy.exe`, and `reg.exe`.

It exists because, [as the PowerShell Team announced](https://devblogs.microsoft.com/powershell/powershell-msi-deprecation/), beginning with PowerShell 7.7-preview.1 the MSIX package is the primary installation method on Windows and no MSI package ships for new releases (PowerShell 7.6 LTS keeps its MSI for its support lifecycle). Many organizations block or restrict the Microsoft Store and MSIX for security and privacy reasons. This script installs or updates PowerShell from the official GitHub ZIP release instead — no Store, no winget, no admin rights required (for user scope).

## Requirements

- Windows 10 1809+ / Windows 11 / Windows Server 2019+ (tar.exe and curl.exe are inbox)
- For **system** scope: a CMD prompt **Run as administrator**
- Internet access to `github.com` (only when downloading; local ZIP mode works fully offline)

## Usage

```bat
Install-PowerShell.bat [version|ZIP|user|system] [user|system]
```

| Command | Effect |
| --- | --- |
| `Install-PowerShell.bat` | Install/update latest stable, auto-detect scope (existing install wins, else user) |
| `Install-PowerShell.bat 7.7.0` | Install/update a specific version |
| `Install-PowerShell.bat 7.7.0 system` | Specific version, system-wide (`%ProgramFiles%\PowerShell\7`) |
| `Install-PowerShell.bat user` | Latest stable, per-user (`%LOCALAPPDATA%\Microsoft\PowerShell\7`) |
| `Install-PowerShell.bat system` | Latest stable, machine-wide, requires elevated CMD |
| `Install-PowerShell.bat C:\pkg\PowerShell-7.7.0-win-x64.zip` | Install from a local/offline ZIP |

Exit codes: `0` success, `1` failure (with cleanup/rollback attempt), `2` usage error.

## Install locations

| Scope | Path | Elevation |
| --- | --- | --- |
| User | `%LOCALAPPDATA%\Microsoft\PowerShell\7` | No |
| System | `%ProgramFiles%\PowerShell\7` | Yes |

## What it does

1. Resolves the latest stable release tag from `github.com/PowerShell/PowerShell/releases/latest`, or uses the given version / local ZIP.
2. Downloads the official `PowerShell-<version>-win-x64.zip` and the matching `hashes.sha256` manifest.
3. Verifies the downloaded ZIP against the official SHA256 manifest via `certutil`. Length and hex-format of the expected hash are validated before comparison; any mismatch aborts the install.
4. Extracts with `tar.exe` and sanity-checks `pwsh.exe -Version` before touching the target directory.
5. **Update mode**: moves the existing installation to `<install>.backup`, copies the new files with `robocopy`, and verifies `pwsh.exe` runs. On any failure it rolls back from the backup.
6. **PATH handling (fail closed)**: an existing persistent user/system `PATH` value is never rewritten. A `PATH` value is created only if none exists. Sign out/in (or restart the terminal) to refresh.
7. **VS Code integration (non-destructive)**: if VS Code user settings exist and are empty (or absent), it writes PowerShell 7 terminal profile settings (backing up first). If settings are non-empty, it leaves them untouched and writes a suggested snippet to `%APPDATA%\Code\User\powershell7-settings-to-add.txt` for manual merge.

## Security properties

- **No third-party tools** — only inbox Windows binaries; nothing to bootstrap or trust beyond Microsoft-signed OS components.
- **Checksum verification** against the vendor manifest for every download (skipped only in explicit local-ZIP mode, which prints a warning).
- **Fail closed PATH policy** — never rewrites existing persistent PATH entries, avoiding the classic corrupted-PATH disaster from `reg add`-based scripts.
- **Atomic-ish update with rollback** — the previous install is preserved as `.backup` until the new one is verified.
- **Refuses to run** if any `pwsh.exe` process is running (update mode), if the target directory is unexpectedly non-empty (install mode), or if a stale `.backup` exists.
- **Temporary working directory** is removed on both success and failure.

## Operational notes

- After an update, confirm the new version works, then delete the retained `<install>.backup` folder. A leftover `.backup` intentionally blocks the next update.
- To force a scope different from the auto-detected one, pass it explicitly (`user` or `system` as the second argument, or as the only argument).
- Local ZIP mode performs no checksum verification by design — use it only with ZIPs you trust (e.g. internally mirrored and hashed by your own tooling).
- PATH creation only happens when no persistent PATH value exists; on typical machines, an existing PATH means you must launch via full path or add the directory to PATH through your standard tooling (e.g. GPO, Intune, or manually).
- The script targets x64 ZIPs only, matching the official PowerShell release layout.

## Exit conditions and errors

All errors print an `[ERROR]` line and exit `1` after cleaning the temporary directory. Common ones:

- Missing inbox utility (curl/tar/robocopy/certutil) — very old Windows build.
- SHA256 mismatch — download corrupted or manifest unexpected; install refused.
- Running `pwsh.exe` processes during update — close all PowerShell 7 sessions first.
- Target non-empty on fresh install — clean it up or choose another scope.
- Existing `.backup` — remove it (after verifying the current install) and rerun.
- Non-elevated CMD for `system` scope — rerun CMD as administrator.
