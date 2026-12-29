<#
.SYNOPSIS
    Creates (or updates) a desktop shortcut for the Codex system-proxy launcher.

.DESCRIPTION
    Creates a .lnk on the current user's desktop pointing to
    Start-CodexWithSystemProxy.cmd in the same folder, using the bundled stable
    icon (src\assets\codex-proxy.ico). The icon is stored in this repository so
    the shortcut keeps working after Codex updates change its WindowsApps path.

.PARAMETER ShortcutName
    Shortcut file name without .lnk. Default: "Codex (System Proxy)".

.PARAMETER ShortcutPath
    Full path of the shortcut .lnk. Overrides -ShortcutName when provided.

.PARAMETER Force
    Overwrite an existing shortcut with the same path.

.EXAMPLE
    .\Install-Shortcut.ps1

.EXAMPLE
    .\Install-Shortcut.ps1 -ShortcutName "Codex（系统代理）" -Force
#>
[CmdletBinding()]
param(
    [string]$ShortcutName = 'Codex (System Proxy)',
    [string]$ShortcutPath,
    [switch]$Force
)

$ErrorActionPreference = 'Stop'
$scriptDir = $PSScriptRoot
$targetCmd = Join-Path $scriptDir 'Start-CodexWithSystemProxy.cmd'
$iconPath = Join-Path (Join-Path $scriptDir 'assets') 'codex-proxy.ico'

if (-not (Test-Path -LiteralPath $targetCmd)) {
    throw "找不到启动脚本：$targetCmd"
}

$desktop = [Environment]::GetFolderPath('Desktop')
if ([string]::IsNullOrWhiteSpace($ShortcutPath)) {
    $ShortcutPath = Join-Path $desktop ($ShortcutName + '.lnk')
}
if ((Test-Path -LiteralPath $ShortcutPath) -and (-not $Force)) {
    throw "快捷方式已存在：$ShortcutPath。如需覆盖请加 -Force。"
}

$shell = New-Object -ComObject WScript.Shell
$shortcut = $shell.CreateShortcut($ShortcutPath)
$shortcut.TargetPath = $targetCmd
$shortcut.WorkingDirectory = $scriptDir
$shortcut.Description = 'Launch Codex desktop with the Windows system HTTP proxy'
if (Test-Path -LiteralPath $iconPath) {
    $shortcut.IconLocation = "$iconPath,0"
}
$shortcut.Save()

# Best-effort shell icon refresh
try { & ie4uinit.exe -show | Out-Null } catch { }

Write-Host "快捷方式已创建/更新：$ShortcutPath"
Write-Host "目标：$targetCmd"