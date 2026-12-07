param(
    [Parameter(Mandatory=$true)][ValidateRange(1,99)][int]$Account,
    [switch]$PauseOnError,
    [switch]$SyncProjectsOnly
)

$ErrorActionPreference = 'Stop'
$launchLock = $null
$lockHeld = $false
try {
    . (Join-Path $PSScriptRoot 'shared-store.ps1')

    $profileHome = Join-Path $env:USERPROFILE ".codex-plus-$Account"
    $primaryHome = Join-Path $env:USERPROFILE '.codex'
    $sharedHome = Join-Path $env:USERPROFILE '.codex-shared-history'
    Assert-CodexSharedStore -ProfileHome $profileHome -UiHome $primaryHome -SharedHome $sharedHome
    Assert-CodexSharedSqliteConfig -ProfileHome $profileHome -SharedHome $sharedHome

    $executable = Get-CodexDesktopExecutable
    if (!$executable) { throw 'Install the Windows ChatGPT desktop app, then retry this shortcut.' }

    $desktopRoot = Join-Path $env:USERPROFILE '.codex-switcher\desktop-data'
    $desktopData = Join-Path $desktopRoot "account-$Account"
    foreach ($path in @($profileHome, $desktopRoot, $desktopData)) {
        $entry = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
        if ($entry -and (!$entry.PSIsContainer -or ($entry.Attributes -band [IO.FileAttributes]::ReparsePoint))) {
            throw "The private account path '$path' must be a local directory."
        }
    }
    New-Item -ItemType Directory -Force -Path $desktopData | Out-Null

    # Only update desktop settings before this profile has a running app.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $launchLock = [Threading.Mutex]::new($false, "Local\CodexSharedDesktop-$sid-$Account")
    try { $lockHeld = $launchLock.WaitOne([TimeSpan]::FromSeconds(15)) }
    catch [Threading.AbandonedMutexException] { $lockHeld = $true }
    if (!$lockHeld) { throw "ChatGPT - Account $Account is already starting. Retry in a moment." }

    try {
        $appName = Split-Path -Leaf $executable
        $profileArgument = '(?i)(?:^|\s)--user-data-dir=(?:"' + [regex]::Escape($desktopData) +
            '"|' + [regex]::Escape($desktopData) + ')(?:\s|$)'
        $running = Get-CimInstance Win32_Process -Filter "Name = '$appName'" | Where-Object {
            $_.CommandLine -match $profileArgument
        } | Select-Object -First 1
        if ($running -and $SyncProjectsOnly) {
            Write-Host "Account $Account is open. Its local projects will refresh after you quit and reopen it."
        } elseif (!$running) {
            $python = Get-CodexSharedPython
            & $python -B (Join-Path $PSScriptRoot 'sync-desktop-projects.py') $primaryHome $profileHome
            if ($LASTEXITCODE -ne 0) { throw 'The local project list could not be refreshed.' }
        }
    } catch {
        if ($SyncProjectsOnly) { throw }
        Write-Warning $_.Exception.Message
    }
    if ($SyncProjectsOnly) { return }

    # ChatGPT uses both the Electron profile and CODEX_HOME to isolate local login state.
    # The Codex engine opens the same SQLite home, transcripts and writer locks as the CLI.
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $executable
    $start.WorkingDirectory = $env:USERPROFILE
    $start.Arguments = '--user-data-dir="' + $desktopData + '"'
    $start.UseShellExecute = $false
    $start.EnvironmentVariables['CODEX_ELECTRON_USER_DATA_PATH'] = $desktopData
    $start.EnvironmentVariables['CODEX_HOME'] = $profileHome
    $start.EnvironmentVariables['CODEX_SQLITE_HOME'] = Join-Path $sharedHome 'sqlite'
    foreach ($name in 'CODEX_ACCESS_TOKEN', 'CODEX_API_KEY', 'OPENAI_API_KEY', 'CODEX_CLI_PATH') {
        $start.EnvironmentVariables.Remove($name)
    }
    $process = [Diagnostics.Process]::Start($start)
    if (!$process) { throw "Windows did not start ChatGPT for account $Account." }
    $process.Dispose()
} catch {
    Write-Host "ChatGPT - Account $Account could not complete the requested action." -ForegroundColor Red
    Write-Host $_.Exception.Message -ForegroundColor Red
    if ($PauseOnError) { $null = Read-Host 'Press Enter to close' }
    exit 1
} finally {
    if ($lockHeld) { $launchLock.ReleaseMutex() }
    if ($launchLock) { $launchLock.Dispose() }
}
