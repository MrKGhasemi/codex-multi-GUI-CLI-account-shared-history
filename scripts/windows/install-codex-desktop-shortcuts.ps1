param([Parameter(Mandatory=$true)][ValidateRange(1,99)][int]$AccountCount)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'shared-store.ps1')

$executable = Get-CodexDesktopExecutable
if (!$executable) {
    Write-Host 'ChatGPT desktop shortcuts will be available when the Windows ChatGPT app is installed and setup is rerun.'
    exit 0
}

$desktop = [Environment]::GetFolderPath('DesktopDirectory')
if (!$desktop) { throw 'Windows did not report a desktop directory for this user.' }
New-Item -ItemType Directory -Force -Path $desktop | Out-Null
$switcher = Join-Path $env:USERPROFILE '.codex-switcher'
$launcher = Join-Path $switcher 'launch-codex-desktop.ps1'
New-Item -ItemType Directory -Force -Path $switcher | Out-Null
foreach ($script in 'shared-store.ps1', 'launch-codex-desktop.ps1', 'sync-desktop-projects.py') {
    $source = Join-Path $PSScriptRoot $script
    $target = Join-Path $switcher $script
    if ($source -ne $target) { Copy-Item -LiteralPath $source -Destination $target -Force }
}

$shell = New-Object -ComObject WScript.Shell
$description = 'Codex shared local history desktop launcher'
$powerShell = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
for ($account = 1; $account -le $AccountCount; $account++) {
    $path = Join-Path $desktop "ChatGPT - Account $account.lnk"
    $shortcut = $shell.CreateShortcut($path)
    if ((Test-Path -LiteralPath $path) -and $shortcut.Description -ne $description) {
        throw "The shortcut '$path' already exists. Rename it to keep it before rerunning setup."
    }
    $shortcut.TargetPath = $powerShell
    $shortcut.Arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "' + $launcher + '" -Account ' + $account + ' -PauseOnError'
    $shortcut.WorkingDirectory = $env:USERPROFILE
    $shortcut.IconLocation = "$executable,0"
    $shortcut.Description = $description
    $shortcut.Save()
}

Write-Host "Created ChatGPT desktop shortcuts for accounts 1 through $AccountCount."
