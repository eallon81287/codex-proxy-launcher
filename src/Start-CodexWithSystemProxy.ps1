<#
.SYNOPSIS
    Starts the Codex desktop app with the Windows system proxy configured,
    after a pre-flight check and cleanup.

.DESCRIPTION
    Codex desktop (Electron + Rust backend) does not reliably use the Windows
    WinINET system proxy for every network stack. On networks where OpenAI
    endpoints are blocked or need a proxy, launching Codex directly produces
    errors such as "workspace routing discovery failed",
    "ERR_CONNECTION_CLOSED" or "Unable to load workspace settings".

    This launcher:
      1. Completely exits running Codex desktop processes in the current user
         session FIRST (including tray residents and child processes), before
         any proxy check or network request, so an old session cannot keep
         sending requests through a newly switched proxy node. System services
         in session 0 (e.g. codex-windows-sandbox-service) are never touched.
      2. Resolves the proxy from -ProxyUrl, the Windows system proxy
         (HKCU Internet Settings) or inherited HTTP(S)_PROXY variables.
         TUN / VPN / PAC-only setups without a static HTTP proxy can start
         directly (proxy variables are cleared for the child process).
      3. Verifies the proxy endpoint is reachable over TCP (when a proxy is used).
      4. Detects the current egress IP through the proxy and compares it with
         the last recorded node; if the node changed, asks the user to confirm
         with a Yes/No dialog (default: No, do not launch).
      5. Launches Codex with HTTP_PROXY / HTTPS_PROXY / NO_PROXY (or ALL_PROXY
         for SOCKS) set for the new process tree.
      6. Optionally performs a best-effort post-launch check against Codex
         desktop logs (hasAccount=true / workspace routing discovery failed).

    The script only operates locally. It does not collect or transmit any data.

.PARAMETER ProxyUrl
    Explicit proxy URL, e.g. "http://127.0.0.1:7897", "127.0.0.1:7897" or
    "socks5h://127.0.0.1:1080". When omitted, the Windows system proxy is used,
    then inherited HTTP_PROXY / HTTPS_PROXY variables.

.PARAMETER NoProxy
    Do not use any proxy variables. Useful for TUN / VPN / transparent proxy
    setups. Conflict with -ProxyUrl.

.PARAMETER RequireProxy
    Fail if no usable HTTP proxy is found instead of falling back to direct
    launch. Default: fall back to direct launch with a warning.

.PARAMETER ExecutablePath
    Path to the Codex desktop launcher. When omitted, the script tries the
    Windows app execution alias and the installed OpenAI.Codex package.

.PARAMETER LogPath
    Path to the log file. Defaults to .\logs\launcher.log next to this script.

.PARAMETER NodeStatePath
    Path to the local node state file used to remember the last egress IP.
    Defaults to .\logs\last-node.json next to this script.

.PARAMETER NodeCheckTimeoutSeconds
    Timeout in seconds for each egress IP lookup request. Default: 8.

.PARAMETER SkipNodeCheck
    Skip the proxy node change detection before launching.

.PARAMETER NoPostCheck
    Skip the post-launch log check.

.PARAMETER PostCheckTimeoutSeconds
    How long to wait for the account-ready marker in Codex logs. Default: 25.

.PARAMETER NoCleanup
    Skip closing running Codex processes. Use with care: an already running
    instance keeps its old environment and will not receive the proxy settings.

.PARAMETER NoLaunch
    Run the pre-flight checks and cleanup only; do not launch Codex.

.PARAMETER Diagnose
    Print environment, proxy, executable and matching-process diagnostics
    without killing processes or launching Codex.

.PARAMETER Quiet
    Do not write log lines to the console (the log file is still written).

.PARAMETER ExtraProcessNames
    Additional process names (no .exe) that should be treated as Codex
    desktop processes and closed before launching.

.PARAMETER ExcludeProcessNames
    Process names that must never be closed. Defaults to
    codex-windows-sandbox-service, a SYSTEM service introduced in newer
    Codex versions that cannot and should not be terminated by users.

.EXAMPLE
    .\Start-CodexWithSystemProxy.ps1

.EXAMPLE
    .\Start-CodexWithSystemProxy.ps1 -ProxyUrl http://127.0.0.1:7890

.EXAMPLE
    .\Start-CodexWithSystemProxy.ps1 -NoProxy

.EXAMPLE
    .\Start-CodexWithSystemProxy.ps1 -Diagnose

.NOTES
    Exit codes:
      0  Pre-flight OK and (unless -NoLaunch / -Diagnose) launch completed.
      1  Pre-flight or launch failed. See log for details.
      2  Node changed and the user did not confirm launching with the new node.
#>
[CmdletBinding()]
param(
    [string]$ProxyUrl,
    [switch]$NoProxy,
    [switch]$RequireProxy,
    [string]$ExecutablePath,
    [string]$LogPath,
    [string]$NodeStatePath,
    [int]$NodeCheckTimeoutSeconds = 8,
    [switch]$SkipNodeCheck,
    [int]$PostCheckTimeoutSeconds = 25,
    [string[]]$ExtraProcessNames = @(),
    [string[]]$ExcludeProcessNames = @('codex-windows-sandbox-service'),
    [switch]$NoPostCheck,
    [switch]$NoCleanup,
    [switch]$NoLaunch,
    [switch]$Diagnose,
    [switch]$Quiet
)

$ErrorActionPreference = 'Stop'
$scriptDir = $PSScriptRoot

if ([string]::IsNullOrWhiteSpace($LogPath)) {
    $LogPath = Join-Path (Join-Path $scriptDir 'logs') 'launcher.log'
}
if ([string]::IsNullOrWhiteSpace($NodeStatePath)) {
    $NodeStatePath = Join-Path (Join-Path $scriptDir 'logs') 'last-node.json'
}
$logDir = Split-Path -Parent $LogPath
if ($logDir -and -not (Test-Path -LiteralPath $logDir)) {
    New-Item -ItemType Directory -Path $logDir -Force | Out-Null
}
$logEncoding = New-Object System.Text.UTF8Encoding($false)

# Codex desktop log markers (internal / undocumented; kept best-effort on purpose).
$SuccessPattern = 'hasAccount=true'
$FailurePattern = 'workspace routing discovery failed'
$DefaultNoProxy = @('localhost', '127.0.0.1', '::1', '10.0.0.0/8', '172.16.0.0/12', '192.168.0.0/16')

function Write-Log {
    param(
        [string]$Message,
        [ValidateSet('INFO', 'WARN', 'ERROR')]
        [string]$Level = 'INFO'
    )
    $line = '[{0}] [{1}] {2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Level, $Message
    try { [System.IO.File]::AppendAllText($LogPath, $line + "`r`n", $logEncoding) } catch { }
    if (-not $Quiet) { Write-Host $line }
}

function Fail {
    param([string]$Message)
    Write-Log $Message 'ERROR'
    exit 1
}

function Protect-ProxyText {
    param([string]$Text)
    if ([string]::IsNullOrEmpty($Text)) { return $Text }
    return ($Text -replace '(?<=://)[^/@\s]+@', '***@')
}

function ConvertTo-ProxyEndpoint {
    param([string]$Text)
    # 支持 http://user:pass@host:port / host:port / socks5h://host:port / 含认证的 socks5h://user:pass@host:port
    # 返回 @{ Scheme; UserInfo; Host; Port } 或 $null
    $t = $Text.Trim()
    if ($t -match '^(?:(https?|socks5h?|socks4a?)://)?(?:([^/@\s]+)@)?(\[[^\]]+\]|[^:/\s]+):(\d+)/?$') {
        $scheme = 'http'
        if ($Matches[1]) { $scheme = $Matches[1].ToLowerInvariant() }
        $h = $Matches[3].Trim('[', ']')
        return @{ Scheme = $scheme; UserInfo = [string]$Matches[2]; Host = $h; Port = [int]$Matches[4] }
    }
    return $null
}

function Format-UrlHost {
    param([string]$TargetHost, [int]$Port)
    if ($TargetHost -like '*:*') { return ('[{0}]:{1}' -f $TargetHost, $Port) }
    return ('{0}:{1}' -f $TargetHost, $Port)
}

function Get-WinInetProxyRaw {
    $settings = Get-ItemProperty 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings'
    return @{
        Enabled   = [bool]$settings.ProxyEnable
        Server    = [string]$settings.ProxyServer
        Override  = [string]$settings.ProxyOverride
        AutoConfig = [string]$settings.AutoConfigURL
    }
}

function Resolve-ProxyInfo {
    param(
        [string]$ExplicitUrl,
        [switch]$NoProxyMode
    )

    if ($NoProxyMode -and -not [string]::IsNullOrWhiteSpace($ExplicitUrl)) {
        Fail '参数冲突：-NoProxy 与 -ProxyUrl 不能同时使用。'
    }
    if ($NoProxyMode) {
        return @{ Mode = 'Direct'; Source = '-NoProxy'; RawText = '' }
    }
    if (-not [string]::IsNullOrWhiteSpace($ExplicitUrl)) {
        $ep = ConvertTo-ProxyEndpoint $ExplicitUrl
        if (-not $ep) { Fail ("参数无效：-ProxyUrl 应为 http://host:port 或 socks5h://host:port（当前：{0}）。" -f (Protect-ProxyText $ExplicitUrl)) }
        $mode = if ($ep.Scheme -like 'socks*') { 'Socks' } else { 'Http' }
        return @{ Mode = $mode; Scheme = $ep.Scheme; UserInfo = $ep.UserInfo; Host = $ep.Host; Port = $ep.Port; Source = '-ProxyUrl'; RawText = (Protect-ProxyText $ExplicitUrl) }
    }

    # 1) Windows 系统代理（WinINET）
    $wininet = Get-WinInetProxyRaw
    if ($wininet.Enabled -and -not [string]::IsNullOrWhiteSpace($wininet.Server)) {
        $parts = @($wininet.Server -split ';' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
        $httpPart = $null
        $socksPart = $null
        foreach ($part in $parts) {
            if ($part -match '^http=(.+)$') { $httpPart = $Matches[1].Trim() }
            elseif ($part -match '^socks(?:5h?)?=(.+)$') { $socksPart = $Matches[1].Trim() }
        }
        $serverText = $null
        if ($httpPart) { $serverText = $httpPart }
        elseif ($socksPart) { $serverText = 'socks5h://' + ($socksPart -replace '^socks5?h?://', '') }
        else { $serverText = $wininet.Server.Trim() }

        $ep = ConvertTo-ProxyEndpoint $serverText
        if ($ep) {
            $mode = if ($ep.Scheme -like 'socks*') { 'Socks' } else { 'Http' }
            return @{ Mode = $mode; Scheme = $ep.Scheme; UserInfo = $ep.UserInfo; Host = $ep.Host; Port = $ep.Port; Source = 'Windows 系统代理'; RawText = (Protect-ProxyText $serverText); Override = $wininet.Override }
        }
        Write-Log ("提示：系统代理值无法解析为 HTTP/SOCKS 地址（{0}），继续检查其它来源。" -f (Protect-ProxyText $wininet.Server)) 'WARN'
    }

    # 2) 继承的环境变量
    foreach ($name in @('HTTPS_PROXY', 'HTTP_PROXY', 'https_proxy', 'http_proxy', 'ALL_PROXY', 'all_proxy')) {
        $val = [Environment]::GetEnvironmentVariable($name)
        if (-not [string]::IsNullOrWhiteSpace($val)) {
            $ep = ConvertTo-ProxyEndpoint $val
            if ($ep) {
                $mode = if ($ep.Scheme -like 'socks*') { 'Socks' } else { 'Http' }
                return @{ Mode = $mode; Scheme = $ep.Scheme; UserInfo = $ep.UserInfo; Host = $ep.Host; Port = $ep.Port; Source = "环境变量 $name"; RawText = (Protect-ProxyText $val) }
            }
        }
    }

    # 3) 无静态代理（TUN / VPN / 仅 PAC / 直连）
    $note = ''
    if ($wininet.AutoConfig) { $note = '检测到 PAC（自动配置脚本），脚本无法求值 PAC，将按无代理方式启动；如需代理请用 -ProxyUrl 显式指定。' }
    elseif ($wininet.Enabled -and [string]::IsNullOrWhiteSpace($wininet.Server)) { $note = 'Windows 系统代理已开启但没有静态 HTTP 地址，将按无代理方式启动。' }
    return @{ Mode = 'Direct'; Source = '未检测到静态 HTTP 代理'; RawText = ''; Note = $note }
}

function Test-TcpPort {
    param([string]$TargetHost, [int]$Port, [int]$TimeoutMs = 2500)
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($TargetHost, $Port, $null, $null)
        if (-not $iar.AsyncWaitHandle.WaitOne($TimeoutMs, $false)) { return $false }
        $client.EndConnect($iar)
        return $true
    } catch {
        return $false
    } finally {
        $client.Close()
    }
}

function Get-CodexPackageInfo {
    try {
        $pkg = Get-AppxPackage -Name 'OpenAI.Codex' -ErrorAction SilentlyContinue | Sort-Object Version -Descending | Select-Object -First 1
        if ($pkg) {
            return @{ Version = [string]$pkg.Version; InstallLocation = [string]$pkg.InstallLocation }
        }
    } catch { }
    return $null
}

function Resolve-CodexExecutable {
    param([string]$OverridePath)
    if (-not [string]::IsNullOrWhiteSpace($OverridePath)) {
        if (Test-Path -LiteralPath $OverridePath) { return $OverridePath }
        return $null
    }
    $candidates = @(
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\chatgpt-desktop.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\ChatGPT.exe'),
        (Join-Path $env:LOCALAPPDATA 'Microsoft\WindowsApps\Codex.exe')
    )
    foreach ($c in $candidates) {
        if (Test-Path -LiteralPath $c) { return $c }
    }
    $pkg = Get-CodexPackageInfo
    if ($pkg -and $pkg.InstallLocation) {
        foreach ($rel in @('app\ChatGPT.exe', 'app\Codex.exe')) {
            $p = Join-Path $pkg.InstallLocation $rel
            if (Test-Path -LiteralPath $p) { return $p }
        }
    }
    return $null
}

function Get-TargetProcesses {
    $excluded = @{}
    foreach ($n in $ExcludeProcessNames) { $excluded[$n.ToLowerInvariant()] = $true }
    $extra = @{}
    foreach ($n in $ExtraProcessNames) { $extra[$n.ToLowerInvariant()] = $true }

    $all = @(Get-Process -ErrorAction SilentlyContinue)
    $byId = @{}
    foreach ($p in $all) { $byId[$p.Id] = $p }

    $targets = @{}
    foreach ($p in $all) {
        if ($p.Id -eq $PID) { continue }
        # 会话 0 是系统服务/会话隔离进程（如新版 codex-windows-sandbox-service），始终跳过
        try { if ($p.SessionId -eq 0) { continue } } catch { }
        $lower = $p.ProcessName.ToLowerInvariant()
        if ($excluded.ContainsKey($lower)) { continue }

        $matched = $false
        if ($lower -eq 'chatgpt' -or $lower -eq 'codex' -or $p.ProcessName -like 'codex-*') { $matched = $true }
        if ($extra.ContainsKey($lower)) { $matched = $true }
        if (-not $matched) {
            $path = $null
            try { $path = $p.Path } catch { }
            if ($path -and ($path -like '*\OpenAI\Codex\*' -or $path -like '*\WindowsApps\OpenAI.Codex_*')) { $matched = $true }
        }
        if ($matched) { $targets[$p.Id] = $p }
    }

    # 通过进程树补齐新版可能新增的子进程（即使进程名不在匹配规则内）
    try {
        $procInfo = @(Get-CimInstance Win32_Process -ErrorAction SilentlyContinue | Select-Object ProcessId, ParentProcessId)
        $changed = $true
        while ($changed) {
            $changed = $false
            foreach ($pi in $procInfo) {
                $cid = [int]$pi.ProcessId
                $par = [int]$pi.ParentProcessId
                if ($targets.ContainsKey($cid)) { continue }
                if (-not $targets.ContainsKey($par)) { continue }
                $cp = $byId[$cid]
                if (-not $cp) { continue }
                try { if ($cp.SessionId -eq 0) { continue } } catch { }
                $lower = $cp.ProcessName.ToLowerInvariant()
                if ($excluded.ContainsKey($lower)) { continue }
                # 只补入 Codex 自己的子进程，避免误伤 conhost / 通用 node 等无关进程
                $cpPath = $null
                try { $cpPath = $cp.Path } catch { }
                $childMatched = $false
                if ($lower -eq 'chatgpt' -or $lower -eq 'codex' -or $lower -eq 'node_repl' -or $cp.ProcessName -like 'codex-*') { $childMatched = $true }
                if (-not $childMatched -and $cpPath -and ($cpPath -like '*\OpenAI\Codex\*' -or $cpPath -like '*\WindowsApps\OpenAI.Codex_*')) { $childMatched = $true }
                if (-not $childMatched) { continue }
                $targets[$cid] = $cp
                $changed = $true
            }
        }
    } catch { }

    return @($targets.Values)
}

function Format-ProcessList {
    param($List)
    return (($List | Sort-Object Id | ForEach-Object { '{0}({1})' -f $_.ProcessName, $_.Id }) -join ', ')
}

function Clear-ProxyEnvironment {
    foreach ($name in @('HTTP_PROXY', 'HTTPS_PROXY', 'ALL_PROXY')) {
        Remove-Item -Path ("Env:" + $name) -ErrorAction SilentlyContinue
    }
}

function Build-NoProxyList {
    param([string]$ProxyOverride)
    $tokens = New-Object System.Collections.ArrayList
    foreach ($d in $DefaultNoProxy) { [void]$tokens.Add($d) }
    $existing = [Environment]::GetEnvironmentVariable('NO_PROXY')
    if (-not [string]::IsNullOrWhiteSpace($existing)) {
        foreach ($t in ($existing -split '[,;]')) { if ($t.Trim()) { [void]$tokens.Add($t.Trim()) } }
    }
    if (-not [string]::IsNullOrWhiteSpace($ProxyOverride)) {
        foreach ($t in ($ProxyOverride -split ';')) {
            $v = $t.Trim()
            if (-not $v) { continue }
            if ($v -eq '<local>') { foreach ($d in @('localhost', '127.0.0.1', '::1', '*.local')) { [void]$tokens.Add($d) }; continue }
            if ($v -like '<*') { continue }
            [void]$tokens.Add($v)
        }
    }
    return ((@($tokens | Select-Object -Unique)) -join ',')
}

function Get-CurlProxyArg {
    param($Proxy)
    if (-not $Proxy -or $Proxy.Mode -eq 'Direct') { return '' }
    $scheme = 'http'
    if ($Proxy.Mode -eq 'Socks') {
        $scheme = [string]$Proxy.Scheme
        if ([string]::IsNullOrWhiteSpace($scheme)) { $scheme = 'socks5h' }
    }
    $authPrefix = ''
    if ($Proxy.UserInfo) { $authPrefix = $Proxy.UserInfo + '@' }
    return ('{0}://{1}{2}' -f $scheme, $authPrefix, (Format-UrlHost -TargetHost $Proxy.Host -Port $Proxy.Port))
}

function Invoke-CurlText {
    param(
        [string]$Url,
        [string]$ProxyArg,
        [int]$TimeoutSeconds = 8
    )
    $curl = Get-Command 'curl.exe' -ErrorAction SilentlyContinue
    if (-not $curl) {
        return @{ Success = $false; Text = ''; Error = '未找到 curl.exe，无法检测出口节点' }
    }
    $safeProxy = ''
    $noProxyArg = '--noproxy "*"'
    if (-not [string]::IsNullOrWhiteSpace($ProxyArg)) {
        $safeProxy = '--proxy "' + ($ProxyArg -replace '"', '') + '"'
        $noProxyArg = '--noproxy ""'
    }
    try {
        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = $curl.Source
        $psi.Arguments = ('-fsSL --max-time {0} --connect-timeout 5 {1} {2} "{3}"' -f $TimeoutSeconds, $noProxyArg, $safeProxy, $Url)
        $psi.UseShellExecute = $false
        $psi.RedirectStandardOutput = $true
        $psi.RedirectStandardError = $true
        $psi.CreateNoWindow = $true
        $p = [System.Diagnostics.Process]::Start($psi)
        $outTask = $p.StandardOutput.ReadToEndAsync()
        $errTask = $p.StandardError.ReadToEndAsync()
        $p.WaitForExit()
        $out = $outTask.Result
        $err = $errTask.Result
        if ($p.ExitCode -ne 0) {
            $msg = ($err -replace '\s+', ' ').Trim()
            if (-not $msg) { $msg = 'curl 退出码 ' + $p.ExitCode }
            return @{ Success = $false; Text = ''; Error = (Protect-ProxyText $msg) }
        }
        return @{ Success = $true; Text = $out.Trim(); Error = '' }
    } catch {
        return @{ Success = $false; Text = ''; Error = (Protect-ProxyText $_.Exception.Message) }
    }
}

function Get-EgressNodeInfo {
    param(
        $Proxy,
        [int]$TimeoutSeconds = 8
    )
    $proxyArg = Get-CurlProxyArg $Proxy
    $lastError = ''
    foreach ($url in @('https://api.ipify.org', 'https://ipinfo.io/ip')) {
        $res = Invoke-CurlText -Url $url -ProxyArg $proxyArg -TimeoutSeconds $TimeoutSeconds
        if (-not $res.Success) {
            $lastError = $res.Error
            continue
        }
        $text = ($res.Text -replace '\s+', '').Trim()
        $isIp = ($text -match '^(?:\d{1,3}\.){3}\d{1,3}$') -or ($text -match '^[0-9a-fA-F]{0,4}(?::[0-9a-fA-F]{0,4}){2,7}$')
        if ($isIp) {
            return @{ Success = $true; Ip = $text; Url = $url; Error = '' }
        }
        $lastError = '节点检测接口返回了非 IP 内容'
    }
    if ([string]::IsNullOrWhiteSpace($lastError)) { $lastError = '未知错误' }
    return @{ Success = $false; Ip = ''; Url = ''; Error = (Protect-ProxyText $lastError) }
}

function Read-NodeState {
    param([string]$Path)
    try {
        if (-not (Test-Path -LiteralPath $Path)) { return $null }
        $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
        if ([string]::IsNullOrWhiteSpace($raw)) { return $null }
        $j = $raw | ConvertFrom-Json
        if ($j -and $j.ip) {
            return @{ ip = [string]$j.ip; updatedAt = [string]$j.updatedAt; source = [string]$j.source }
        }
    } catch {
        Write-Log ("提示：读取节点状态文件失败（{0}）：{1}" -f $Path, $_.Exception.Message) 'WARN'
    }
    return $null
}

function Save-NodeState {
    param(
        [string]$Path,
        [string]$Ip,
        [string]$Source,
        $Proxy
    )
    try {
        $dir = Split-Path -Parent $Path
        if ($dir -and -not (Test-Path -LiteralPath $dir)) {
            New-Item -ItemType Directory -Path $dir -Force | Out-Null
        }
        $endpoint = ''
        if ($Proxy -and $Proxy.Host) { $endpoint = Format-UrlHost -TargetHost $Proxy.Host -Port $Proxy.Port }
        $obj = [ordered]@{
            ip            = $Ip
            updatedAt     = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
            source        = $Source
            proxyMode     = [string]$Proxy.Mode
            proxyEndpoint = $endpoint
        }
        $json = ($obj | ConvertTo-Json) + "`r`n"
        [System.IO.File]::WriteAllText($Path, $json, (New-Object System.Text.UTF8Encoding($false)))
    } catch {
        Write-Log ("提示：写入节点状态文件失败（{0}）：{1}" -f $Path, $_.Exception.Message) 'WARN'
    }
}

function Show-NodeChangePrompt {
    param(
        [string]$PreviousIp,
        [string]$CurrentIp,
        [string]$LastUpdated
    )
    try {
        Add-Type -AssemblyName System.Windows.Forms
        if ([string]::IsNullOrWhiteSpace($LastUpdated)) { $LastUpdated = '未知' }
        $message = @"
检测到代理节点已变化，是否使用新节点启动 Codex？

上一次节点出口 IP：$PreviousIp
本次节点出口 IP：$CurrentIp
上次记录时间：$LastUpdated

点击“是”使用新节点启动；点击“否”或关闭窗口将取消启动（默认不启动）。
"@
        $result = [System.Windows.Forms.MessageBox]::Show(
            $message,
            'Codex Proxy Launcher - 节点变更确认',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning,
            [System.Windows.Forms.MessageBoxDefaultButton]::Button2,
            [System.Windows.Forms.MessageBoxOptions]::DefaultDesktopOnly
        )
        return ($result -eq [System.Windows.Forms.DialogResult]::Yes)
    } catch {
        Write-Log ("弹窗显示失败：{0}；按默认策略不启动。" -f $_.Exception.Message) 'ERROR'
        return $false
    }
}

# ---------- 诊断模式（只读，不杀进程、不启动） ----------
if ($Diagnose) {
    Write-Host '=== Codex Proxy Launcher 诊断 ==='
    Write-Host ('时间: ' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    $pkg = Get-CodexPackageInfo
    if ($pkg) { Write-Host ('Codex 包: OpenAI.Codex {0}' -f $pkg.Version); Write-Host ('安装目录: ' + $pkg.InstallLocation) } else { Write-Host 'Codex 包: 未通过 Get-AppxPackage 找到' }
    $exe = Resolve-CodexExecutable -OverridePath $ExecutablePath
    if ($exe) { Write-Host ('启动入口: ' + $exe) } else { Write-Host '启动入口: 未找到' }
    $wininet = Get-WinInetProxyRaw
    Write-Host ('系统代理: ProxyEnable={0} ProxyServer="{1}" AutoConfigURL="{2}"' -f $wininet.Enabled, $wininet.Server, $wininet.AutoConfig)
    $info = Resolve-ProxyInfo -ExplicitUrl $ProxyUrl -NoProxyMode:$NoProxy
    Write-Host ('解析结果: Mode={0} Source={1} Url={2}' -f $info.Mode, $info.Source, $info.RawText)
    if ($info.Host) { Write-Host ('端口可达: ' + (Test-TcpPort -TargetHost $info.Host -Port $info.Port)) }
    $lastNode = Read-NodeState -Path $NodeStatePath
    if ($lastNode) { Write-Host ('上次节点出口 IP: {0}（记录时间：{1}）' -f $lastNode.ip, $lastNode.updatedAt) }
    else { Write-Host '上次节点出口 IP: 尚无记录' }
    if ($SkipNodeCheck) {
        Write-Host '当前节点出口 IP: 已指定 -SkipNodeCheck，跳过检测'
    } else {
        $egress = Get-EgressNodeInfo -Proxy $info -TimeoutSeconds $NodeCheckTimeoutSeconds
        if ($egress.Success) { Write-Host ('当前节点出口 IP: ' + $egress.Ip) }
        else { Write-Host ('当前节点出口 IP: 检测失败（' + $egress.Error + '）') }
    }
    $procs = @(Get-TargetProcesses)
    Write-Host ('匹配到的 Codex 桌面进程（{0} 个）: {1}' -f $procs.Count, (Format-ProcessList $procs))
    $logRoot = Join-Path $env:LOCALAPPDATA 'Codex\Logs'
    Write-Host ('日志根目录: {0} (exists={1})' -f $logRoot, (Test-Path -LiteralPath $logRoot))
    if (Test-Path -LiteralPath $logRoot) {
        $latest = Get-ChildItem -LiteralPath $logRoot -Recurse -Filter '*.log' -File -ErrorAction SilentlyContinue | Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($latest) { Write-Host ('最新日志: {0} ({1:yyyy-MM-dd HH:mm:ss})' -f $latest.FullName, $latest.LastWriteTime) }
    }
    exit 0
}

# ---------- 正常启动流程 ----------
Write-Log '=== 启动前自检开始 ==='

# 0) 第一优先级：在做任何代理检查/网络请求之前，先完全退出旧 Codex 进程。
#    如果代理节点已经切换，旧 Codex 多运行一秒就多一秒通过新节点发请求的风控暴露。
if ($NoCleanup) {
    Write-Log '已指定 -NoCleanup，跳过退出旧进程（注意：已运行的旧实例不会获得新的代理环境变量）。' 'WARN'
} else {
$running = @(Get-TargetProcesses)
if ($running.Count -gt 0) {
    Write-Log ("发现正在运行的 Codex 进程 {0} 个：{1}，优先完全退出。" -f $running.Count, (Format-ProcessList $running))
    foreach ($p in $running) {
        try {
            if ($p.ProcessName -eq 'ChatGPT' -and $p.MainWindowHandle -ne [IntPtr]::Zero) { [void]$p.CloseMainWindow() }
        } catch { }
    }
    $deadline = (Get-Date).AddSeconds(4)
    while ((Get-Date) -lt $deadline) {
        if (@(Get-TargetProcesses).Count -eq 0) { break }
        Start-Sleep -Milliseconds 300
    }
    foreach ($p in @(Get-TargetProcesses)) {
        try { Stop-Process -Id $p.Id -Force -ErrorAction SilentlyContinue } catch { }
    }
    $deadline = (Get-Date).AddSeconds(10)
    while ((Get-Date) -lt $deadline) {
        if (@(Get-TargetProcesses).Count -eq 0) { break }
        Start-Sleep -Milliseconds 300
    }
    $left = @(Get-TargetProcesses)
    if ($left.Count -gt 0) {
        Fail ("自检失败：以下 Codex 进程无法退出：{0}" -f (Format-ProcessList $left))
    }
    Write-Log '自检通过：原 Codex 进程已全部退出（含托盘驻留）。'
} else {
    Write-Log '自检通过：当前没有运行中的 Codex 进程。'
}
}

$pkgInfo = Get-CodexPackageInfo
if ($pkgInfo) { Write-Log ('检测到 Codex 版本：{0}' -f $pkgInfo.Version) }

# 1) 代理解析与自检
$proxy = Resolve-ProxyInfo -ExplicitUrl $ProxyUrl -NoProxyMode:$NoProxy

if ($proxy.Mode -eq 'Direct') {
    if ($RequireProxy) {
        $msg = '自检失败：未检测到可用的 HTTP 系统代理，且指定了 -RequireProxy。请开启系统代理或用 -ProxyUrl 指定。'
        if ($proxy.Note) { $msg += ' ' + $proxy.Note }
        Fail $msg
    }
    if ($proxy.Note) { Write-Log ('提示：' + $proxy.Note) 'WARN' }
    Write-Log '提示：未检测到静态 HTTP 代理，将以无代理方式启动（适用于 TUN / VPN / 直连）。' 'WARN'
    Clear-ProxyEnvironment
} else {
    if (-not (Test-TcpPort -TargetHost $proxy.Host -Port $proxy.Port)) {
        Fail ("自检失败：代理 {0}:{1} 端口不可达，请确认代理软件正在运行且端口/节点可用。" -f $proxy.Host, $proxy.Port)
    }
    Write-Log ("自检通过：{0} {1}:{2}（来源：{3}）已开启且端口可达。" -f $proxy.Mode, $proxy.Host, $proxy.Port, $proxy.Source)
    if ($proxy.Mode -eq 'Socks') {
        Write-Log '提示：检测到 SOCKS 代理，将设置 ALL_PROXY；Codex 对 SOCKS 的支持取决于其内部组件，如不可用请改用 HTTP/mixed 端口或 TUN 模式。' 'WARN'
    }
}

# 旧 Codex 已在流程最开始退出，这里无需再次清理。

if ($NoLaunch) {
    Write-Log '已指定 -NoLaunch，仅完成自检，不启动 Codex。'
    exit 0
}

# 2.5) 节点变更检测：旧 Codex 已完全退出，若出口 IP 与上次不一致则必须用户确认才启动
if (-not $SkipNodeCheck) {
    Write-Log '正在检测当前代理节点出口 IP...'
    $egress = Get-EgressNodeInfo -Proxy $proxy -TimeoutSeconds $NodeCheckTimeoutSeconds
    if (-not $egress.Success) {
        Write-Log ("提示：无法检测当前出口节点（{0}），跳过节点变更比对。" -f $egress.Error) 'WARN'
    } else {
        $lastNode = Read-NodeState -Path $NodeStatePath
        $curIp = $egress.Ip
        if (-not $lastNode) {
            Write-Log ("首次记录当前节点出口 IP：{0}（后续启动将自动比对节点变化）。" -f $curIp)
            Save-NodeState -Path $NodeStatePath -Ip $curIp -Source $egress.Url -Proxy $proxy
        } elseif ($lastNode.ip -ne $curIp) {
            Write-Log ("检测到节点变化：上一次 {0} → 本次 {1}。" -f $lastNode.ip, $curIp) 'WARN'
            $confirmed = Show-NodeChangePrompt -PreviousIp $lastNode.ip -CurrentIp $curIp -LastUpdated $lastNode.updatedAt
            if (-not $confirmed) {
                Write-Log '用户未确认使用新节点，已取消启动（默认不启动；旧 Codex 已提前退出）。' 'WARN'
                exit 2
            }
            Write-Log '用户已确认使用新节点，继续启动。'
            Save-NodeState -Path $NodeStatePath -Ip $curIp -Source $egress.Url -Proxy $proxy
        } else {
            Write-Log ("节点未变化：出口 IP {0}。" -f $curIp)
            Save-NodeState -Path $NodeStatePath -Ip $curIp -Source $egress.Url -Proxy $proxy
        }
    }
}

# 3) 注入代理环境变量并启动
$exe = Resolve-CodexExecutable -OverridePath $ExecutablePath
if (-not $exe) {
    Fail '启动失败：找不到 Codex 应用入口（已尝试 WindowsApps 别名与 OpenAI.Codex 安装包），请用 -ExecutablePath 指定。'
}

Clear-ProxyEnvironment
if ($proxy.Mode -eq 'Http') {
    $authPrefix = ''
    if ($proxy.UserInfo) { $authPrefix = $proxy.UserInfo + '@' }
    $proxyHttpUrl = 'http://{0}{1}' -f $authPrefix, (Format-UrlHost -TargetHost $proxy.Host -Port $proxy.Port)
    $env:HTTP_PROXY = $proxyHttpUrl
    $env:HTTPS_PROXY = $proxyHttpUrl
    $env:NO_PROXY = Build-NoProxyList -ProxyOverride $proxy.Override
    Write-Log ("代理环境变量已设置：HTTP_PROXY / HTTPS_PROXY = {0}（日志已隐藏凭据，如有）" -f (Protect-ProxyText $proxyHttpUrl))
} elseif ($proxy.Mode -eq 'Socks') {
    $scheme = $proxy.Scheme
    if (-not $scheme) { $scheme = 'socks5h' }
    $authPrefix = ''
    if ($proxy.UserInfo) { $authPrefix = $proxy.UserInfo + '@' }
    $proxySocksUrl = '{0}://{1}{2}' -f $scheme, $authPrefix, (Format-UrlHost -TargetHost $proxy.Host -Port $proxy.Port)
    $env:ALL_PROXY = $proxySocksUrl
    $env:NO_PROXY = Build-NoProxyList -ProxyOverride $proxy.Override
    Write-Log ("代理环境变量已设置：ALL_PROXY = {0}" -f (Protect-ProxyText $proxySocksUrl))
} else {
    Write-Log '未设置代理环境变量（无代理 / TUN / VPN 模式）。'
}

$startedAt = Get-Date
$info = New-Object System.Diagnostics.ProcessStartInfo
$info.FileName = $exe
$info.UseShellExecute = $false
$proc = [System.Diagnostics.Process]::Start($info)
Write-Log ("已启动 Codex（PID {0}，入口：{1}）。" -f $proc.Id, $exe)

Start-Sleep -Seconds 2
$alive = @(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -eq 'ChatGPT' -or $_.ProcessName -eq 'Codex' })
if ($alive.Count -eq 0) {
    Fail '启动失败：Codex 应用启动后立即退出。'
}

if ($NoPostCheck) {
    Write-Log '已指定 -NoPostCheck，跳过启动后日志确认。'
    exit 0
}

# 4) 启动后确认（只读最近日志，best-effort；Codex 日志格式随版本可能变化）
$ok = $false
$routingFailed = $false
$deadline = (Get-Date).AddSeconds($PostCheckTimeoutSeconds)
$logRoot = Join-Path $env:LOCALAPPDATA 'Codex\Logs'
while ((Get-Date) -lt $deadline) {
    Start-Sleep -Seconds 1
    if (-not (Test-Path -LiteralPath $logRoot)) { continue }
    # 直接递归扫描所有日志，不再假设日期目录结构（Codex 曾使用 UTC 日期目录）
    $files = @(Get-ChildItem -LiteralPath $logRoot -Recurse -Filter '*.log' -File -ErrorAction SilentlyContinue | Where-Object { $_.LastWriteTime -ge $startedAt.AddSeconds(-3) })
    foreach ($f in $files) {
        $text = ''
        $fs = $null
        $sr = $null
        try {
            # Codex 运行中会独占日志文件，必须用 FileShare.ReadWrite 只读打开
            $fs = [System.IO.File]::Open($f.FullName, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
            $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
            $text = $sr.ReadToEnd()
        } catch {
            continue
        } finally {
            if ($sr) { $sr.Close() }
            if ($fs) { $fs.Close() }
        }
        if ($text -match [regex]::Escape($SuccessPattern)) { $ok = $true; break }
        if ($text -match [regex]::Escape($FailurePattern)) { $routingFailed = $true; break }
    }
    if ($ok -or $routingFailed) { break }
}
if ($ok) {
    Write-Log '自检通过：新会话已成功读取账号（hasAccount=true），Codex 可正常使用。'
} elseif ($routingFailed) {
    Write-Log '自检警告：新会话日志出现 workspace routing discovery failed，代理链路可能不通或节点不稳定。' 'WARN'
} else {
    Write-Log ("提示：{0} 秒内未确认到账号就绪日志，请打开窗口看是否已正常进入；如仍报错请检查代理节点稳定性。" -f $PostCheckTimeoutSeconds) 'WARN'
}
exit 0