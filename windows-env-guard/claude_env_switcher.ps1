#requires -Version 5.1
<#
  Claude Environment Switcher & Kill-Switch Guard (Open-Source Sanitized Edition)
  功能：
    1. 实时体检：固定出口 IP / 国家、EDNS 防泄露、IPv6 禁用状态、时区/语言/区域、Clash Verge Rev 模式
    2. 一键切换目标纯净模式：Kill-Switch 安全拦截（IP/DNS/IPv6 任一异常绝不启动 Claude）+ 切时区/区域/语言顺序（保留原有输入法）+ 环境变量 + 启动 Claude
    3. 一键恢复日常模式：先安全关闭运行中的 Claude 客户端、Cowork 服务与独立 Chrome，再重置 CoworkVMService 手动启动并还原日常环境
    4. 内置独立零插件 Chrome 启动入口与 Edge 扩展管理快捷入口

  使用前：请复制同目录下的 config.example.json 为 config.json，填入你自己的静态出口 IP、区域与代理端口。
#>

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

# Win32 API: High DPI + Console Hide + Force Show Window + Broadcast WM_SETTINGCHANGE
Add-Type @"
using System;
using System.Runtime.InteropServices;
public class Win32EnvHelper {
    [DllImport("user32.dll")]
    public static extern bool SetProcessDPIAware();

    [DllImport("kernel32.dll")]
    public static extern IntPtr GetConsoleWindow();

    [DllImport("user32.dll")]
    public static extern bool ShowWindow(IntPtr hWnd, int nCmdShow);

    [DllImport("user32.dll")]
    public static extern bool SetForegroundWindow(IntPtr hWnd);

    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Auto)]
    public static extern IntPtr SendMessageTimeout(
        IntPtr hWnd, uint Msg, UIntPtr wParam, string lParam,
        uint fuFlags, uint uTimeout, out UIntPtr lpdwResult);

    public static void HideConsole() {
        IntPtr h = GetConsoleWindow();
        if (h != IntPtr.Zero) {
            ShowWindow(h, 0);
        }
    }

    public static void ForceShow(IntPtr hWnd) {
        if (hWnd != IntPtr.Zero) {
            ShowWindow(hWnd, 9);
            ShowWindow(hWnd, 5);
            SetForegroundWindow(hWnd);
        }
    }

    public static void BroadcastChange(string area) {
        UIntPtr result;
        SendMessageTimeout((IntPtr)0xFFFF, 0x001A, UIntPtr.Zero, area, 0x0002, 2000, out result);
    }
}
"@

[void][Win32EnvHelper]::SetProcessDPIAware()
[void][Win32EnvHelper]::HideConsole()
[System.Windows.Forms.Application]::EnableVisualStyles()

# 自动清理残留的旧切换器实例，避免重复窗口
try {
    Get-CimInstance Win32_Process -Filter "Name='powershell.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.ProcessId -ne $PID -and $_.CommandLine -match '(?i)-File\s+"?[^"]*claude_env_switcher\.ps1"?' } |
        ForEach-Object { Stop-Process -Id $_.ProcessId -Force -ErrorAction SilentlyContinue }
} catch {}

# ---------------- 路径与外置配置加载 ----------------
$ToolDir            = Split-Path -Parent $MyInvocation.MyCommand.Path
$UserConfigPath     = Join-Path $ToolDir "config.json"
$ExampleConfigPath  = Join-Path $ToolDir "config.example.json"
$BackupStatePath    = Join-Path $ToolDir "state_backup.json"
$CleanBrowserDir    = Join-Path $ToolDir "ClaudeBrowserProfile"

$UsingExampleConfig = $false
$CfgFileToLoad = $null
if (Test-Path $UserConfigPath) {
    $CfgFileToLoad = $UserConfigPath
} elseif (Test-Path $ExampleConfigPath) {
    $CfgFileToLoad = $ExampleConfigPath
    $UsingExampleConfig = $true
}

$AppCfg = $null
if ($CfgFileToLoad) {
    try {
        $AppCfg = Get-Content -Path $CfgFileToLoad -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        [System.Windows.Forms.MessageBox]::Show("配置文件解析失败：$CfgFileToLoad`r`n$($_.Exception.Message)", "配置错误", "OK", "Error") | Out-Null
    }
}

$ExpectedIP         = if ($AppCfg -and $AppCfg.expected_ip) { [string]$AppCfg.expected_ip } else { "" }
$ExpectedLoc        = if ($AppCfg -and $AppCfg.expected_loc) { [string]$AppCfg.expected_loc } else { "JP" }
$ExpectedDnsCountry = if ($AppCfg -and $AppCfg.expected_dns_country) { [string]$AppCfg.expected_dns_country } else { "Japan" }
$TargetNodeLabel    = if ($AppCfg -and $AppCfg.target_node_label) { [string]$AppCfg.target_node_label } else { "YOUR_STATIC_NODE" }
$ProxyMode          = if ($AppCfg -and $AppCfg.proxy_mode) { [string]$AppCfg.proxy_mode } else { "auto" }
$ProxyUrl           = if ($AppCfg -and $AppCfg.proxy_url) { [string]$AppCfg.proxy_url } else { "http://127.0.0.1:28491" }
$ClaudeAppId        = if ($AppCfg -and $AppCfg.claude_app_id) { [string]$AppCfg.claude_app_id } else { "Claude_pzs8sxrjxfjjc!Claude" }
$DefaultAutoLaunch  = if ($AppCfg -and $null -ne $AppCfg.auto_launch_claude) { [bool]$AppCfg.auto_launch_claude } else { $true }

$TargetRegionName   = if ($AppCfg -and $AppCfg.target_region -and $AppCfg.target_region.name) { [string]$AppCfg.target_region.name } else { "目标纯净模式" }
$TargetTzId         = if ($AppCfg -and $AppCfg.target_region -and $AppCfg.target_region.timezone_id) { [string]$AppCfg.target_region.timezone_id } else { "Tokyo Standard Time" }
$TargetIanaTz       = if ($AppCfg -and $AppCfg.target_region -and $AppCfg.target_region.iana_tz) { [string]$AppCfg.target_region.iana_tz } else { "Asia/Tokyo" }
$TargetGeoId        = if ($AppCfg -and $AppCfg.target_region -and $AppCfg.target_region.geo_id) { [int]$AppCfg.target_region.geo_id } else { 122 }

$HomeRegionName     = if ($AppCfg -and $AppCfg.home_region -and $AppCfg.home_region.name) { [string]$AppCfg.home_region.name } else { "中国日常模式" }
$HomeTzId           = if ($AppCfg -and $AppCfg.home_region -and $AppCfg.home_region.timezone_id) { [string]$AppCfg.home_region.timezone_id } else { "China Standard Time" }
$HomeCulture        = if ($AppCfg -and $AppCfg.home_region -and $AppCfg.home_region.culture) { [string]$AppCfg.home_region.culture } else { "zh-CN" }
$HomeGeoId          = if ($AppCfg -and $AppCfg.home_region -and $AppCfg.home_region.geo_id) { [int]$AppCfg.home_region.geo_id } else { 45 }
$HomeLangOrder      = if ($AppCfg -and $AppCfg.home_region -and $AppCfg.home_region.language_order) { @($AppCfg.home_region.language_order) } else { @("zh-Hans-CN", "ja", "en-US") }
$HomeEdgeAccept     = if ($AppCfg -and $AppCfg.home_region -and $AppCfg.home_region.edge_accept_languages) { [string]$AppCfg.home_region.edge_accept_languages } else { "zh-CN,en,en-GB,en-US,ja" }
$HomeEdgeSelected   = if ($AppCfg -and $AppCfg.home_region -and $AppCfg.home_region.edge_selected_languages) { [string]$AppCfg.home_region.edge_selected_languages } else { "zh-CN,en,en-GB,en-US,ja" }

$TargetLocales = @()
if ($AppCfg -and $AppCfg.target_region -and $AppCfg.target_region.locales -and $AppCfg.target_region.locales.Count -gt 0) {
    $TargetLocales = @($AppCfg.target_region.locales)
} else {
    $TargetLocales = @(
        [pscustomobject]@{
            label            = "日本語 优先（贴合日本节点，保留中文输入法）"
            culture          = "ja-JP"
            app_locale       = "ja"
            ui_locale        = "ja-JP"
            lang_env         = "ja_JP.UTF-8"
            accept_languages = "ja,en-US,en"
            language_order   = @("ja", "en-US", "zh-Hans-CN")
        },
        [pscustomobject]@{
            label            = "English (US) 优先（英文界面易读，保留中文输入法）"
            culture          = "en-US"
            app_locale       = "en-US"
            ui_locale        = "en-US"
            lang_env         = "en_US.UTF-8"
            accept_languages = "en-US,en,ja"
            language_order   = @("en-US", "ja", "zh-Hans-CN")
        }
    )
}

$ClaudeAliasPath   = Join-Path $env:LOCALAPPDATA "Microsoft\WindowsApps\claude-desktop.exe"
$ClashConfigYaml   = Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev\config.yaml"
$ClashRuntimeYaml  = Join-Path $env:APPDATA "io.github.clash-verge-rev.clash-verge-rev\clash-verge.yaml"
$ClaudePrefPath    = Join-Path $env:LOCALAPPDATA "Claude-Data\claude_pzs8sxrjxfjjc\Preferences"
$ClaudeConfigPath  = Join-Path $env:LOCALAPPDATA "Claude-Data\claude_pzs8sxrjxfjjc\config.json"
$EdgePrefPath      = Join-Path $env:LOCALAPPDATA "Microsoft\Edge\User Data\Default\Preferences"

$ChromeExePath = "C:\Program Files\Google\Chrome\Application\chrome.exe"
if (-not (Test-Path $ChromeExePath)) {
    $ChromeExePath = "C:\Program Files (x86)\Google\Chrome\Application\chrome.exe"
}
$EdgeExePath = "C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe"
if (-not (Test-Path $EdgeExePath)) {
    $EdgeExePath = "C:\Program Files\Microsoft\Edge\Application\msedge.exe"
}

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)

# 是否启用严格静态 IP 校验（留空或示例保留段 203.0.113.* 时自动降级为仅校验国家代码与一致性）
$StrictIpCheck = (-not [string]::IsNullOrWhiteSpace($ExpectedIP)) -and ($ExpectedIP -notmatch '^(203\.0\.113\.|YOUR_)')

# ---------------- 核心功能函数 ----------------
function Write-Log {
    param([string]$Message)
    $ts = (Get-Date).ToString("HH:mm:ss")
    if ($script:LogBox -and -not $script:LogBox.IsDisposed) {
        $script:LogBox.AppendText("[$ts] $Message`r`n")
        $script:LogBox.SelectionStart = $script:LogBox.Text.Length
        $script:LogBox.ScrollToCaret()
        [System.Windows.Forms.Application]::DoEvents()
    }
}

function Get-ClashStatus {
    $res = @{ Mode = "未知"; IPv6 = "未知"; Running = $false }
    $cv = Get-Process -Name "clash-verge" -ErrorAction SilentlyContinue
    $mi = Get-Process -Name "verge-mihomo" -ErrorAction SilentlyContinue
    $res.Running = [bool]($cv -or $mi)
    foreach ($f in @($ClashConfigYaml, $ClashRuntimeYaml)) {
        if (Test-Path $f) {
            $lines = Get-Content -Encoding UTF8 $f -TotalCount 35 -ErrorAction SilentlyContinue
            foreach ($l in $lines) {
                if ($res.Mode -eq "未知" -and $l -match '^\s*mode:\s*(\S+)') { $res.Mode = $Matches[1].Trim().ToLower() }
                if ($res.IPv6 -eq "未知" -and $l -match '^\s*ipv6:\s*(\S+)') { $res.IPv6 = $Matches[1].Trim().ToLower() }
            }
        }
    }
    return $res
}

function Get-EdgeIntlPrefs {
    $res = @{ Accept = ""; Selected = "" }
    if (Test-Path $EdgePrefPath) {
        try {
            $j = Get-Content $EdgePrefPath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.intl) {
                $res.Accept   = [string]$j.intl.accept_languages
                $res.Selected = [string]$j.intl.selected_languages
            }
        } catch {}
    }
    return $res
}

function Set-EdgeIntlPrefs {
    param(
        [string]$AcceptLang,
        [string]$SelectedLang,
        [string]$PrefFile = $EdgePrefPath,
        [string]$Label = "默认 Edge"
    )
    if (-not (Test-Path $PrefFile)) { return $false }
    if ($PrefFile -eq $EdgePrefPath) {
        if (Get-Process -Name "msedge" -ErrorAction SilentlyContinue) {
            Write-Log "提示：Edge 正在运行，已跳过修改 $Label 语言（关闭 Edge 后再切换会自动同步）。"
            return $false
        }
    } else {
        $cleanRunning = Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue |
            Where-Object { $_.CommandLine -like "*ClaudeBrowserProfile*" }
        if ($cleanRunning) {
            Write-Log "提示：纯净 Chrome 正在运行，已跳过写入其语言文件。"
            return $false
        }
    }
    try {
        $bak = "$PrefFile.before-claude-switcher.bak"
        if (-not (Test-Path $bak)) {
            Copy-Item $PrefFile $bak -Force
        }
        $raw = [System.IO.File]::ReadAllText($PrefFile, [System.Text.Encoding]::UTF8)
        $m = [regex]::Match($raw, '"intl"\s*:\s*\{[^}]*\}')
        if (-not $m.Success) {
            Write-Log "提示：未在 $Label Preferences 找到 intl 节点，已安全跳过。"
            return $false
        }
        $intlBlock = $m.Value
        $newBlock = $intlBlock
        if ($newBlock -match '"accept_languages"\s*:\s*"[^"]*"') {
            $newBlock = [regex]::Replace($newBlock, '"accept_languages"\s*:\s*"[^"]*"', "`"accept_languages`":`"$AcceptLang`"")
        }
        if ($newBlock -match '"selected_languages"\s*:\s*"[^"]*"') {
            $newBlock = [regex]::Replace($newBlock, '"selected_languages"\s*:\s*"[^"]*"', "`"selected_languages`":`"$SelectedLang`"")
        }
        if ($newBlock -ne $intlBlock) {
            $updated = $raw.Substring(0, $m.Index) + $newBlock + $raw.Substring($m.Index + $m.Length)
            [System.IO.File]::WriteAllText($PrefFile, $updated, (New-Object System.Text.UTF8Encoding($false)))
        }
        Write-Log "已无损同步 $Label 首选语言 -> $AcceptLang"
        return $true
    } catch {
        Write-Log "警告：更新 $Label 语言偏好失败：$($_.Exception.Message)"
        return $false
    }
}

function Set-JsonLocalStateLocale {
    param([string]$LocalStateFile, [string]$AppLocale, [string]$Label = "纯净 Chrome")
    if (-not (Test-Path $LocalStateFile)) { return $false }
    try {
        $raw = [System.IO.File]::ReadAllText($LocalStateFile, [System.Text.Encoding]::UTF8)
        if ($raw -match '"intl"\s*:\s*\{[^}]*\}') {
            $m = [regex]::Match($raw, '"intl"\s*:\s*\{[^}]*\}')
            $blk = $m.Value
            if ($blk -match '"app_locale"\s*:\s*"[^"]*"') {
                $newBlk = [regex]::Replace($blk, '"app_locale"\s*:\s*"[^"]*"', "`"app_locale`":`"$AppLocale`"")
            } else {
                $newBlk = $blk.Substring(0, $blk.Length - 1) + ",`"app_locale`":`"$AppLocale`"}"
            }
            $upd = $raw.Substring(0, $m.Index) + $newBlk + $raw.Substring($m.Index + $m.Length)
        } elseif ($raw.TrimEnd().EndsWith("}")) {
            $idx = $raw.LastIndexOf("}")
            $upd = $raw.Substring(0, $idx) + ",`"intl`":{`"app_locale`":`"$AppLocale`"}}"
        } else {
            return $false
        }
        [System.IO.File]::WriteAllText($LocalStateFile, $upd, (New-Object System.Text.UTF8Encoding($false)))
        Write-Log "已同步 $Label app_locale -> $AppLocale"
        return $true
    } catch {
        Write-Log "警告：更新 $Label Local State 失败：$($_.Exception.Message)"
        return $false
    }
}

function Set-ClaudeDesktopIntlPrefs {
    param([string]$AcceptLang, [string]$UiLocale = "ja-JP", [switch]$Remove)
    if (Get-Process -Name "Claude" -ErrorAction SilentlyContinue) {
        Write-Log "提示：Claude 客户端正在运行，跳过写入其语言配置。"
        return $false
    }
    $ok = $false
    if (Test-Path $ClaudePrefPath) {
        try {
            $bak = "$ClaudePrefPath.before-claude-switcher.bak"
            if (-not (Test-Path $bak)) { Copy-Item $ClaudePrefPath $bak -Force }
            $j = [System.IO.File]::ReadAllText($ClaudePrefPath, [System.Text.Encoding]::UTF8) | ConvertFrom-Json
            if ($Remove) {
                if ($j.PSObject.Properties.Name -contains "intl") {
                    $j.PSObject.Properties.Remove("intl")
                }
                Write-Log "已恢复 Claude 客户端 Preferences 语言为默认"
            } else {
                $intlObj = [pscustomobject]@{
                    accept_languages   = $AcceptLang
                    selected_languages = $AcceptLang
                }
                if ($j.PSObject.Properties.Name -contains "intl") {
                    $j.intl = $intlObj
                } else {
                    $j | Add-Member -NotePropertyName "intl" -NotePropertyValue $intlObj
                }
                Write-Log "已同步 Claude 客户端 Preferences 首选语言 -> $AcceptLang"
            }
            $out = $j | ConvertTo-Json -Depth 10 -Compress
            [System.IO.File]::WriteAllText($ClaudePrefPath, $out, (New-Object System.Text.UTF8Encoding($false)))
            $ok = $true
        } catch {
            Write-Log "警告：更新 Claude 客户端 Preferences 失败：$($_.Exception.Message)"
        }
    }
    if ((-not $Remove) -and (Test-Path $ClaudeConfigPath)) {
        try {
            $craw = [System.IO.File]::ReadAllText($ClaudeConfigPath, [System.Text.Encoding]::UTF8)
            if ($craw -match '"locale"\s*:\s*"[^"]*"') {
                $craw = [regex]::Replace($craw, '"locale"\s*:\s*"[^"]*"', "`"locale`": `"$UiLocale`"")
            } elseif ($craw.TrimEnd().EndsWith("}")) {
                $idx = $craw.LastIndexOf("}")
                $craw = $craw.Substring(0, $idx) + ",`r`n`t`"locale`": `"$UiLocale`"`r`n}"
            }
            [System.IO.File]::WriteAllText($ClaudeConfigPath, $craw, (New-Object System.Text.UTF8Encoding($false)))
            Write-Log "已同步 Claude 客户端 config.json locale -> $UiLocale"
            $ok = $true
        } catch {
            Write-Log "警告：更新 Claude 客户端 config.json 失败：$($_.Exception.Message)"
        }
    }
    return $ok
}

function Get-LiveCultureName {
    try {
        $regVal = (Get-ItemProperty 'HKCU:\Control Panel\International' -Name 'LocaleName' -ErrorAction SilentlyContinue).LocaleName
        if ($regVal) { return [string]$regVal }
    } catch {}
    return (Get-Culture).Name
}

function Save-OriginalSnapshot {
    if (Test-Path $BackupStatePath) {
        try {
            $existing = Get-Content $BackupStatePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($existing -and $existing.TimeZoneId -eq $HomeTzId) {
                return
            }
        } catch {}
    }
    $tz = (Get-TimeZone).Id
    if ($tz -ne $HomeTzId) {
        return
    }
    $langTags = @((Get-WinUserLanguageList) | ForEach-Object { $_.LanguageTag })
    $edgeIntl = Get-EdgeIntlPrefs
    $snap = [ordered]@{
        SavedAt               = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
        TimeZoneId            = $tz
        Culture               = Get-LiveCultureName
        HomeLocationGeoId     = (Get-WinHomeLocation).GeoId
        LanguageOrder         = $langTags
        EdgeAcceptLanguages   = $edgeIntl.Accept
        EdgeSelectedLanguages = $edgeIntl.Selected
    }
    $json = $snap | ConvertTo-Json -Depth 5
    [System.IO.File]::WriteAllText($BackupStatePath, $json, (New-Object System.Text.UTF8Encoding($false)))
    Write-Log "已保存日常环境备份快照 -> state_backup.json"
}

function Set-ReorderedLanguageList {
    param([string[]]$DesiredOrder)
    $current = Get-WinUserLanguageList
    $newList = New-Object 'System.Collections.Generic.List[Microsoft.InternationalSettings.Commands.WinUserLanguage]'
    $used = @{}

    foreach ($tag in $DesiredOrder) {
        $match = $current | Where-Object { $_.LanguageTag -ieq $tag } | Select-Object -First 1
        if ($match -and -not $used[$match.LanguageTag.ToLower()]) {
            $newList.Add($match)
            $used[$match.LanguageTag.ToLower()] = $true
        }
    }
    foreach ($item in $current) {
        if (-not $used[$item.LanguageTag.ToLower()]) {
            $newList.Add($item)
            $used[$item.LanguageTag.ToLower()] = $true
        }
    }
    if ($newList.Count -gt 0) {
        Set-WinUserLanguageList -LanguageList $newList -Force
    }
}

function Resolve-ProbeArgs {
    $res = @{ Mode = "system_proxy"; Label = $ProxyUrl; Args = @("-x", $ProxyUrl) }
    $tunUp = @(Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.Status -eq "Up" -and ($_.InterfaceDescription -match '(?i)Meta|Wintun' -or $_.Name -match '(?i)Mihomo|NetAdapter')
    }).Count -gt 0

    if ($ProxyMode -ieq "tun" -or ($ProxyMode -ieq "auto" -and $tunUp)) {
        $res.Mode  = "tun"
        $res.Label = "TUN 透明直连"
        $res.Args  = @("--noproxy", "*")
        return $res
    }

    if ($ProxyMode -ieq "auto") {
        try {
            $inet = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
            if ($inet -and $inet.ProxyEnable -eq 1 -and $inet.ProxyServer) {
                $srv = [string]$inet.ProxyServer
                if ($srv -notmatch '^https?://') { $srv = "http://$srv" }
                $res.Mode  = "system_proxy"
                $res.Label = $srv
                $res.Args  = @("-x", $srv)
                return $res
            }
        } catch {}
    }
    return $res
}

function Invoke-TraceCheck {
    param([string]$Url, [hashtable]$Probe)
    $info = @{ Ok = $false; IP = ""; Colo = ""; Loc = ""; Raw = "" }
    try {
        $curlArgs = @("-sS", "--max-time", "6") + $Probe.Args + @($Url)
        $out = & curl.exe @curlArgs 2>&1 | Out-String
        $info.Raw = $out.Trim()
        if ($out -match '(?m)^ip=([^\r\n]+)')   { $info.IP   = $Matches[1].Trim() }
        if ($out -match '(?m)^colo=([^\r\n]+)') { $info.Colo = $Matches[1].Trim() }
        if ($out -match '(?m)^loc=([^\r\n]+)')  { $info.Loc  = $Matches[1].Trim() }
        if ($info.IP) { $info.Ok = $true }
    } catch {}
    return $info
}

function Invoke-EdnsCheck {
    param([hashtable]$Probe)
    $info = @{ Ok = $false; Geo = ""; IP = "" }
    try {
        $curlArgs = @("-sSL", "--max-time", "7") + $Probe.Args + @("https://edns.ip-api.com/json")
        $out = & curl.exe @curlArgs 2>&1 | Out-String
        $j = $out | ConvertFrom-Json
        if ($j -and $j.dns) {
            $info.Ok  = $true
            $info.Geo = [string]$j.dns.geo
            $info.IP  = [string]$j.dns.ip
        }
    } catch {}
    return $info
}

function Get-SystemHygieneAudit {
    $warnings = New-Object System.Collections.Generic.List[string]
    $notices  = New-Object System.Collections.Generic.List[string]

    # 1. 常见默认代理端口监听检测
    $knownPorts = @(7890, 7891, 7897, 7898, 7899, 9090, 9097, 10808, 10809)
    $openKnown = @(Get-NetTCPConnection -State Listen -ErrorAction SilentlyContinue |
        Where-Object { $_.LocalPort -in $knownPorts } |
        Select-Object -ExpandProperty LocalPort -Unique | Sort-Object)
    if ($openKnown.Count -gt 0) {
        $warnings.Add("默认代理端口监听(" + ($openKnown -join ",") + ")")
    }

    # 2. 常驻代理环境变量检测
    $proxyEnvFound = @()
    foreach ($v in @("HTTP_PROXY", "HTTPS_PROXY", "ALL_PROXY")) {
        $uv = [Environment]::GetEnvironmentVariable($v, "User")
        $mv = [Environment]::GetEnvironmentVariable($v, "Machine")
        if ($uv -or $mv) { $proxyEnvFound += $v }
    }
    if ($proxyEnvFound.Count -gt 0) {
        $warnings.Add("全局代理变量(" + ($proxyEnvFound -join ",") + ")")
    }

    # 3. 系统代理开关检测
    $sysProxyOn = $false
    $sysProxySrv = ""
    try {
        $inet = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings" -ErrorAction SilentlyContinue
        if ($inet -and $inet.ProxyEnable -eq 1) {
            $sysProxyOn = $true
            $sysProxySrv = [string]$inet.ProxyServer
            if ($sysProxySrv -match ':(7890|7897|7898|7899|10808|10809)\b') {
                $warnings.Add("系统代理指向默认端口($sysProxySrv)")
            } else {
                $notices.Add("系统代理已开启($sysProxySrv)")
            }
        }
    } catch {}

    # 4. TUN 网卡名称检测
    $tunNic = Get-NetAdapter -ErrorAction SilentlyContinue | Where-Object {
        $_.Status -eq "Up" -and ($_.InterfaceDescription -match '(?i)Meta|Wintun' -or $_.Name -match '(?i)Mihomo|NetAdapter')
    } | Select-Object -First 1
    $tunName = if ($tunNic) { [string]$tunNic.Name } else { "" }
    if ($tunName -and ($tunName -match '(?i)mihomo|clash|sing-?box')) {
        $warnings.Add("TUN网卡使用默认关键词($tunName)")
    }

    # 5. NTP 服务器检测
    $ntpSrv = ""
    try {
        $ntpSrv = [string](Get-ItemProperty "HKLM:\SYSTEM\CurrentControlSet\Services\W32Time\Parameters" -Name "NtpServer" -ErrorAction SilentlyContinue).NtpServer
    } catch {}
    if ($ntpSrv -match '(?i)aliyun|cn\.pool|ntsc|tencent|baidu|edu\.cn') {
        $warnings.Add("NTP为国内服务器($ntpSrv)")
    }

    # 6. hosts 文件自定义项检测
    $hostsCount = 0
    $hostsPath = "$env:SystemRoot\System32\drivers\etc\hosts"
    if (Test-Path $hostsPath) {
        $hostsLines = @(Get-Content $hostsPath -ErrorAction SilentlyContinue | Where-Object { $_.Trim() -and $_.Trim() -notmatch '^#' })
        $hostsCount = $hostsLines.Count
        if ($hostsCount -gt 0) {
            $notices.Add("hosts含${hostsCount}条自定义规则")
        }
    }

    # 7. 用户区非标准本地自签根证书只读提醒
    $customCerts = @()
    try {
        $customCerts = @(Get-ChildItem Cert:\CurrentUser\Root -ErrorAction SilentlyContinue |
            Where-Object { $_.Subject -match '(?i)Local CA|SteamTools|Fiddler|Charles|mitmproxy|Burp|Proxyman|Clash|Surge' } |
            ForEach-Object {
                if ($_.Subject -match 'CN=([^,]+)') { $Matches[1].Trim() } else { $_.Subject }
            })
    } catch {}
    if ($customCerts.Count -gt 0) {
        $notices.Add("$($customCerts.Count)个本地工具根证书(" + ($customCerts -join ", ") + ")")
    }

    # 8. RDP / OpenSSH 服务状态只读提醒
    $remoteSvcs = @()
    foreach ($sn in @("TermService", "sshd")) {
        $s = Get-Service -Name $sn -ErrorAction SilentlyContinue
        if ($s -and $s.Status -eq "Running") { $remoteSvcs += $sn }
    }
    if ($remoteSvcs.Count -gt 0) {
        $notices.Add("远程服务运行中(" + ($remoteSvcs -join ",") + ")")
    }

    return [pscustomobject]@{
        Warnings        = @($warnings)
        Notices         = @($notices)
        OpenKnownPorts  = $openKnown
        ProxyEnvVars    = $proxyEnvFound
        SysProxyEnabled = $sysProxyOn
        SysProxyServer  = $sysProxySrv
        TunName         = $tunName
        NtpServer       = $ntpSrv
        HostsCount      = $hostsCount
        CustomCerts     = $customCerts
        RemoteServices  = $remoteSvcs
    }
}

function Get-FullAudit {
    $tz        = Get-TimeZone
    $culture   = Get-LiveCultureName
    $geo       = Get-WinHomeLocation
    $langs     = @((Get-WinUserLanguageList) | ForEach-Object { $_.LanguageTag })
    $firstLang = if ($langs.Count -gt 0) { $langs[0] } else { "未知" }
    $v6Routes  = @(Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue).Count
    $v6Adapts  = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue |
        Where-Object { $_.Status -eq 'Up' } |
        ForEach-Object { Get-NetAdapterBinding -Name $_.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue } |
        Where-Object { $_.Enabled })
    $clash     = Get-ClashStatus
    $claudeRun = @(Get-Process -Name "Claude" -ErrorAction SilentlyContinue).Count -gt 0
    $edgeIntl  = Get-EdgeIntlPrefs
    $userTz    = [Environment]::GetEnvironmentVariable("TZ", "User")
    $userLang  = [Environment]::GetEnvironmentVariable("LANG", "User")

    $probe     = Resolve-ProbeArgs
    $trClaude  = Invoke-TraceCheck "https://claude.ai/cdn-cgi/trace" $probe
    $trApi     = Invoke-TraceCheck "https://api.anthropic.com/cdn-cgi/trace" $probe
    $edns      = Invoke-EdnsCheck $probe
    $hygiene   = Get-SystemHygieneAudit

    $ipMatch = $trClaude.Ok -and $trApi.Ok -and ($trClaude.IP -eq $trApi.IP) -and ($trClaude.Loc -eq $ExpectedLoc) -and ($trApi.Loc -eq $ExpectedLoc)
    if ($StrictIpCheck) {
        $ipMatch = $ipMatch -and ($trClaude.IP -eq $ExpectedIP) -and ($trApi.IP -eq $ExpectedIP)
    }

    $dnsMatch = $edns.Ok -and ($edns.Geo -match [regex]::Escape($ExpectedDnsCountry))

    $netSafe = (
        $ipMatch -and
        $v6Routes -eq 0 -and $v6Adapts.Count -eq 0 -and
        $dnsMatch
    )

    $homePrimaryLang = if ($HomeLangOrder.Count -gt 0) { $HomeLangOrder[0] } else { "zh-Hans-CN" }
    $isTargetEnv = ($tz.Id -eq $TargetTzId) -and ($geo.GeoId -eq $TargetGeoId) -and ($firstLang -ine $homePrimaryLang)
    $isHomeEnv   = ($tz.Id -eq $HomeTzId)   -and ($geo.GeoId -eq $HomeGeoId)   -and ($firstLang -ieq $homePrimaryLang)

    return [pscustomobject]@{
        TimeZoneId    = $tz.Id
        TimeZoneName  = $tz.DisplayName
        Culture       = $culture
        GeoId         = $geo.GeoId
        GeoName       = $geo.HomeLocation
        LangOrder     = ($langs -join " > ")
        FirstLang     = $firstLang
        UserTZ        = $userTz
        UserLang      = $userLang
        EdgeAccept    = $edgeIntl.Accept
        V6Routes      = $v6Routes
        V6EnabledNICs = $v6Adapts.Count
        ClashRunning  = $clash.Running
        ClashMode     = $clash.Mode
        ClashIPv6     = $clash.IPv6
        ProbeMode     = $probe.Mode
        ProbeLabel    = $probe.Label
        ClaudeRunning = $claudeRun
        ClaudeTrace   = $trClaude
        ApiTrace      = $trApi
        Edns          = $edns
        Hygiene       = $hygiene
        IpMatch       = $ipMatch
        DnsMatch      = $dnsMatch
        NetSafe       = $netSafe
        IsTargetEnv   = $isTargetEnv
        IsHomeEnv     = $isHomeEnv
    }
}

# ---------------- UI 界面构建（自适应高分屏 DPI 缩放） ----------------
$gDpi = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
$DpiScale = [math]::Max(1.0, ($gDpi.DpiX / 96.0))
$gDpi.Dispose()
function S([int]$v) { return [int][math]::Round($v * $DpiScale) }

$ColorBg      = [System.Drawing.Color]::FromArgb(17, 24, 39)
$ColorCard    = [System.Drawing.Color]::FromArgb(31, 41, 55)
$ColorText    = [System.Drawing.Color]::FromArgb(243, 244, 246)
$ColorMuted   = [System.Drawing.Color]::FromArgb(156, 163, 175)
$ColorGreen   = [System.Drawing.Color]::FromArgb(52, 211, 153)
$ColorAmber   = [System.Drawing.Color]::FromArgb(251, 191, 36)
$ColorRed     = [System.Drawing.Color]::FromArgb(248, 113, 113)
$ColorBlueBtn = [System.Drawing.Color]::FromArgb(37, 99, 235)
$ColorGrnBtn  = [System.Drawing.Color]::FromArgb(5, 150, 105)
$ColorSlate   = [System.Drawing.Color]::FromArgb(55, 65, 81)

$FontTitle = New-Object System.Drawing.Font("Microsoft YaHei UI", 13.0, [System.Drawing.FontStyle]::Bold)
$FontSub   = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.0,  [System.Drawing.FontStyle]::Regular)
$FontBold  = New-Object System.Drawing.Font("Microsoft YaHei UI", 9.0,  [System.Drawing.FontStyle]::Bold)
$FontMono  = New-Object System.Drawing.Font("Consolas", 9.0, [System.Drawing.FontStyle]::Regular)

$Form = New-Object System.Windows.Forms.Form
$Form.Text = "Claude 纯净环境切换器 ($TargetRegionName)"
$Form.ClientSize = New-Object System.Drawing.Size((S 820), (S 695))
$Form.StartPosition = "CenterScreen"
$Form.BackColor = $ColorBg
$Form.ForeColor = $ColorText
$Form.FormBorderStyle = "FixedDialog"
$Form.MaximizeBox = $false

$LblTitle = New-Object System.Windows.Forms.Label
$LblTitle.Text = "Claude 纯净环境切换器 ($TargetRegionName)"
$LblTitle.Font = $FontTitle
$LblTitle.ForeColor = $ColorText
$LblTitle.Location = New-Object System.Drawing.Point((S 22), (S 16))
$LblTitle.AutoSize = $true
$Form.Controls.Add($LblTitle)

$LblAdminBadge = New-Object System.Windows.Forms.Label
$LblAdminBadge.Text = if ($IsAdmin) { "● 管理员权限就绪（可切换时区）" } else { "● 非管理员权限（切换时区将受限）" }
$LblAdminBadge.Font = $FontSub
$LblAdminBadge.ForeColor = if ($IsAdmin) { $ColorGreen } else { $ColorRed }
$LblAdminBadge.Location = New-Object System.Drawing.Point((S 520), (S 21))
$LblAdminBadge.Size = New-Object System.Drawing.Size((S 278), (S 24))
$LblAdminBadge.TextAlign = "MiddleRight"
$Form.Controls.Add($LblAdminBadge)

$LblModeBanner = New-Object System.Windows.Forms.Label
$LblModeBanner.Text = "正在体检当前网络与系统环境..."
$LblModeBanner.Font = $FontBold
$LblModeBanner.ForeColor = $ColorAmber
$LblModeBanner.Location = New-Object System.Drawing.Point((S 22), (S 52))
$LblModeBanner.Size = New-Object System.Drawing.Size((S 776), (S 26))
$Form.Controls.Add($LblModeBanner)

$PanelStatus = New-Object System.Windows.Forms.Panel
$PanelStatus.Location = New-Object System.Drawing.Point((S 22), (S 86))
$PanelStatus.Size = New-Object System.Drawing.Size((S 776), (S 258))
$PanelStatus.BackColor = $ColorCard
$Form.Controls.Add($PanelStatus)

function Add-StatusRow {
    param([int]$Y, [string]$KeyText)
    $k = New-Object System.Windows.Forms.Label
    $k.Text = $KeyText
    $k.Font = $FontSub
    $k.ForeColor = $ColorMuted
    $k.Location = New-Object System.Drawing.Point((S 16), (S $Y))
    $k.Size = New-Object System.Drawing.Size((S 176), (S 24))
    $PanelStatus.Controls.Add($k)

    $v = New-Object System.Windows.Forms.Label
    $v.Text = "检测中..."
    $v.Font = $FontBold
    $v.ForeColor = $ColorText
    $v.Location = New-Object System.Drawing.Point((S 196), (S $Y))
    $v.Size = New-Object System.Drawing.Size((S 566), (S 24))
    $PanelStatus.Controls.Add($v)
    return $v
}

$ValClaudeIP  = Add-StatusRow 14  "Claude / API 出口 IP："
$ValDns       = Add-StatusRow 44  "DNS 解析出口 (EDNS)："
$ValIPv6      = Add-StatusRow 74  "IPv6 泄露防护："
$ValClash     = Add-StatusRow 104 "Clash Verge 状态："
$ValTimeZone  = Add-StatusRow 134 "Windows 系统时区："
$ValLocale    = Add-StatusRow 164 "区域 / 首选语言顺序："
$ValClient    = Add-StatusRow 194 "Claude 客户端 / 变量："
$ValHygiene   = Add-StatusRow 224 "环境卫生 / 代理特征："

$PanelOpt = New-Object System.Windows.Forms.Panel
$PanelOpt.Location = New-Object System.Drawing.Point((S 22), (S 356))
$PanelOpt.Size = New-Object System.Drawing.Size((S 776), (S 52))
$PanelOpt.BackColor = $ColorCard
$Form.Controls.Add($PanelOpt)

$LblLangChoice = New-Object System.Windows.Forms.Label
$LblLangChoice.Text = "目标模式首选语言："
$LblLangChoice.Font = $FontSub
$LblLangChoice.ForeColor = $ColorText
$LblLangChoice.Location = New-Object System.Drawing.Point((S 16), (S 15))
$LblLangChoice.Size = New-Object System.Drawing.Size((S 138), (S 24))
$PanelOpt.Controls.Add($LblLangChoice)

$CmbLang = New-Object System.Windows.Forms.ComboBox
$CmbLang.DropDownStyle = "DropDownList"
$CmbLang.Font = $FontSub
$CmbLang.Location = New-Object System.Drawing.Point((S 156), (S 12))
$CmbLang.Size = New-Object System.Drawing.Size((S 295), (S 28))
foreach ($locOpt in $TargetLocales) {
    [void]$CmbLang.Items.Add([string]$locOpt.label)
}
if ($CmbLang.Items.Count -gt 0) { $CmbLang.SelectedIndex = 0 }
$PanelOpt.Controls.Add($CmbLang)

$ChkAutoLaunch = New-Object System.Windows.Forms.CheckBox
$ChkAutoLaunch.Text = "切入纯净模式后自动启动 Claude 客户端"
$ChkAutoLaunch.Font = $FontSub
$ChkAutoLaunch.ForeColor = $ColorText
$ChkAutoLaunch.Location = New-Object System.Drawing.Point((S 472), (S 14))
$ChkAutoLaunch.Size = New-Object System.Drawing.Size((S 292), (S 26))
$ChkAutoLaunch.Checked = $DefaultAutoLaunch
$PanelOpt.Controls.Add($ChkAutoLaunch)

function New-FlatButton {
    param([int]$X, [int]$Y, [int]$W, [int]$H, [string]$Text, [System.Drawing.Color]$Bg)
    $b = New-Object System.Windows.Forms.Button
    $b.Location = New-Object System.Drawing.Point((S $X), (S $Y))
    $b.Size = New-Object System.Drawing.Size((S $W), (S $H))
    $b.Text = $Text
    $b.Font = $FontBold
    $b.BackColor = $Bg
    $b.ForeColor = [System.Drawing.Color]::White
    $b.FlatStyle = "Flat"
    $b.FlatAppearance.BorderSize = 0
    $b.Cursor = [System.Windows.Forms.Cursors]::Hand
    return $b
}

$BtnTarget  = New-FlatButton 22  420 380 48 "一键进入 $TargetRegionName" $ColorGrnBtn
$BtnHome    = New-FlatButton 418 420 380 48 "一键恢复 $HomeRegionName" $ColorBlueBtn
$BtnRefresh = New-FlatButton 22  478 250 38 "重新体检 (IP / DNS / 卫生)" $ColorSlate
$BtnCleanEd = New-FlatButton 285 478 256 38 "打开纯净无插件 Chrome (登录用)" $ColorSlate
$BtnExtMgr  = New-FlatButton 554 478 244 38 "打开默认 Edge 扩展管理页" $ColorSlate

$Form.Controls.AddRange(@($BtnTarget, $BtnHome, $BtnRefresh, $BtnCleanEd, $BtnExtMgr))

$script:LogBox = New-Object System.Windows.Forms.TextBox
$script:LogBox.Multiline = $true
$script:LogBox.ReadOnly = $true
$script:LogBox.ScrollBars = "Vertical"
$script:LogBox.BackColor = [System.Drawing.Color]::FromArgb(12, 17, 29)
$script:LogBox.ForeColor = [System.Drawing.Color]::FromArgb(209, 213, 219)
$script:LogBox.Font = $FontMono
$script:LogBox.BorderStyle = "FixedSingle"
$script:LogBox.Location = New-Object System.Drawing.Point((S 22), (S 528))
$script:LogBox.Size = New-Object System.Drawing.Size((S 776), (S 148))
$Form.Controls.Add($script:LogBox)

function Set-ButtonsEnabled {
    param([bool]$Enabled)
    $BtnTarget.Enabled  = $Enabled
    $BtnHome.Enabled    = $Enabled
    $BtnRefresh.Enabled = $Enabled
    $BtnCleanEd.Enabled = $Enabled
    $BtnExtMgr.Enabled  = $Enabled
    [System.Windows.Forms.Application]::DoEvents()
}

function Update-Dashboard {
    Set-ButtonsEnabled $false
    $LblModeBanner.Text = "正在执行实时体检，请稍候..."
    $LblModeBanner.ForeColor = $ColorAmber
    [System.Windows.Forms.Application]::DoEvents()

    $a = Get-FullAudit
    $script:LastAudit = $a

    if ($a.IpMatch) {
        $modeTag = if ($StrictIpCheck) { "严格静态 IP 一致" } else { "Web 与 API 出口一致 ($ExpectedLoc)" }
        $ValClaudeIP.Text = "通过  $($a.ClaudeTrace.IP) (colo=$($a.ClaudeTrace.Colo), loc=$($a.ClaudeTrace.Loc)) - $modeTag"
        $ValClaudeIP.ForeColor = $ColorGreen
    } else {
        $cIp = if ($a.ClaudeTrace.IP) { "$($a.ClaudeTrace.IP) ($($a.ClaudeTrace.Loc))" } else { "连接失败" }
        $aIp = if ($a.ApiTrace.IP)    { "$($a.ApiTrace.IP) ($($a.ApiTrace.Loc))" }    else { "连接失败" }
        $expHint = if ($StrictIpCheck) { "$ExpectedIP / $ExpectedLoc" } else { "同一 $ExpectedLoc 静态出口" }
        $ValClaudeIP.Text = "异常  claude.ai=$cIp | api=$aIp（期望 $expHint）"
        $ValClaudeIP.ForeColor = $ColorRed
    }

    if ($a.DnsMatch) {
        $ValDns.Text = "通过  $($a.Edns.Geo) ($($a.Edns.IP))"
        $ValDns.ForeColor = $ColorGreen
    } elseif ($a.Edns.Ok) {
        $ValDns.Text = "泄露警告  $($a.Edns.Geo) ($($a.Edns.IP))（期望 $ExpectedDnsCountry）"
        $ValDns.ForeColor = $ColorRed
    } else {
        $ValDns.Text = "检测超时或代理未通 ($ProxyUrl)"
        $ValDns.ForeColor = $ColorRed
    }

    if ($a.V6Routes -eq 0 -and $a.V6EnabledNICs -eq 0) {
        $ValIPv6.Text = "通过  活动物理网卡 IPv6 已关，默认 IPv6 路由 = 0"
        $ValIPv6.ForeColor = $ColorGreen
    } else {
        $ValIPv6.Text = "注意  IPv6 默认路由=$($a.V6Routes)，仍启用 IPv6 物理网卡=$($a.V6EnabledNICs)"
        $ValIPv6.ForeColor = $ColorRed
    }

    if ($a.ClashRunning) {
        $modeTip = if ($a.ClashMode -eq "global") { "全局模式" } elseif ($a.ClashMode -eq "rule") { "规则模式 (Script.js 锁节点)" } else { $a.ClashMode }
        $tunTip  = if ($a.Hygiene.TunName) { "TUN=$($a.Hygiene.TunName)" } else { "TUN=未开" }
        $ValClash.Text = "运行中  $modeTip | $tunTip | 探测=$($a.ProbeLabel) | IPv6=$($a.ClashIPv6)"
        $ValClash.ForeColor = if ($a.ClashIPv6 -eq "false") { $ColorGreen } else { $ColorAmber }
    } else {
        $ValClash.Text = "未运行！请先启动 Clash Verge Rev 并确认选中 $TargetNodeLabel"
        $ValClash.ForeColor = $ColorRed
    }

    $ValTimeZone.Text = "$($a.TimeZoneId)  ($($a.TimeZoneName))"
    $ValTimeZone.ForeColor = if ($a.TimeZoneId -eq $TargetTzId) { $ColorGreen } else { $ColorText }

    $ValLocale.Text = "地区=$($a.GeoName)($($a.GeoId)) | 格式=$($a.Culture) | 语言=$($a.LangOrder)"
    $ValLocale.ForeColor = if ($a.IsTargetEnv) { $ColorGreen } else { $ColorText }

    $cState = if ($a.ClaudeRunning) { "运行中" } else { "未运行" }
    $envStr = if ($a.UserTZ) { "TZ=$($a.UserTZ), LANG=$($a.UserLang)" } else { "TZ/LANG=默认" }
    $ValClient.Text = "Claude 客户端: $cState | 用户变量: $envStr"
    $ValClient.ForeColor = $ColorText

    $h = $a.Hygiene
    if ($h.Warnings.Count -eq 0 -and $h.Notices.Count -eq 0) {
        $ValHygiene.Text = "极净  无默认代理端口 / 无代理变量 / NTP 与 hosts 正常"
        $ValHygiene.ForeColor = $ColorGreen
    } elseif ($h.Warnings.Count -eq 0) {
        $ValHygiene.Text = "良好  零默认代理特征 | 提示: $($h.Notices.Count) 项 (详见下方日志)"
        $ValHygiene.ForeColor = $ColorGreen
    } else {
        $ValHygiene.Text = "建议优化  $($h.Warnings -join ' ; ')"
        $ValHygiene.ForeColor = $ColorAmber
    }

    if ($UsingExampleConfig) {
        $LblModeBanner.Text = "提示：正在使用 config.example.json（未配置 config.json，建议复制并填入你的静态 IP）"
        $LblModeBanner.ForeColor = $ColorAmber
    } elseif ($a.IsTargetEnv -and $a.NetSafe) {
        $LblModeBanner.Text = "当前状态：$TargetRegionName（所有防泄露指标通过，可放心使用）"
        $LblModeBanner.ForeColor = $ColorGreen
    } elseif ($a.IsHomeEnv) {
        $LblModeBanner.Text = "当前状态：$HomeRegionName（使用 Claude 前请点下方「一键进入 $TargetRegionName」）"
        $LblModeBanner.ForeColor = $ColorAmber
    } else {
        $LblModeBanner.Text = "当前状态：混合/异常状态（请检查上方标红或标黄项目）"
        $LblModeBanner.ForeColor = if ($a.NetSafe) { $ColorAmber } else { $ColorRed }
    }

    Write-Log "体检完成 | 探测=$($a.ProbeLabel) | IP=$($a.ClaudeTrace.IP) | DNS=$($a.Edns.Geo) | 时区=$($a.TimeZoneId) | 首位语言=$($a.FirstLang)"
    $hSummary = "卫生自检 | NTP=$($h.NtpServer) | hosts自定义=$($h.HostsCount) | 默认端口=$($h.OpenKnownPorts.Count) | 代理变量=$($h.ProxyEnvVars.Count)"
    if ($h.Warnings.Count -gt 0) { $hSummary += " | 建议: " + ($h.Warnings -join "; ") }
    if ($h.Notices.Count -gt 0)  { $hSummary += " | 提示: " + ($h.Notices -join "; ") }
    Write-Log $hSummary
    Set-ButtonsEnabled $true
}

# ---------------- 按钮事件 ----------------
$BtnRefresh.Add_Click({
    Update-Dashboard
})

$BtnTarget.Add_Click({
    if (-not $IsAdmin) {
        [System.Windows.Forms.MessageBox]::Show("当前未以管理员身份运行，无法切换 Windows 时区。请通过 Start-ClaudeEnvSwitcher.bat 双击打开。", "需要管理员权限", "OK", "Warning") | Out-Null
        return
    }
    Set-ButtonsEnabled $false
    Write-Log "开始执行进入 $TargetRegionName 前的安全体检..."
    $a = Get-FullAudit

    if (-not $a.NetSafe) {
        $expIpText = if ($StrictIpCheck) { "$ExpectedIP / $ExpectedLoc" } else { "一致的 $ExpectedLoc 出口" }
        $msg = "安全拦截：检测到网络防泄露体检未通过，已中止启动 Claude！`r`n`r`n" +
               "- claude.ai 出口 IP: $($a.ClaudeTrace.IP) ($($a.ClaudeTrace.Loc))（期望 $expIpText）`r`n" +
               "- api.anthropic.com 出口 IP: $($a.ApiTrace.IP) ($($a.ApiTrace.Loc))`r`n" +
               "- DNS 出口: $($a.Edns.Geo)（期望包含 $ExpectedDnsCountry）`r`n" +
               "- IPv6 默认路由数: $($a.V6Routes) / 启用 IPv6 网卡数: $($a.V6EnabledNICs)（必须为 0）`r`n`r`n" +
               "请先检查 Clash Verge Rev 节点 ($TargetNodeLabel) 及 Windows IPv6 加固状态后重试。"
        Write-Log "拦截：网络体检未通过，未修改环境也未启动 Claude。"
        [System.Windows.Forms.MessageBox]::Show($msg, "安全防泄露拦截", "OK", "Error") | Out-Null
        Update-Dashboard
        return
    }

    $needRestartClaude = $false
    if ($a.ClaudeRunning -and (-not $a.IsTargetEnv)) {
        $ans = [System.Windows.Forms.MessageBox]::Show(
            "检测到 Claude 客户端正在运行（启动于旧时区/旧语言）。`r`n是否先关闭它，待切完目标时区和语言后再重新启动以彻底生效？",
            "重启 Claude 客户端", "YesNo", "Question"
        )
        if ($ans -eq "Yes") {
            Write-Log "正在关闭旧进程中的 Claude 客户端..."
            Stop-Process -Name "Claude" -Force -ErrorAction SilentlyContinue
            Start-Sleep -Milliseconds 1200
            $needRestartClaude = $true
        }
    }

    Save-OriginalSnapshot

    $selIdx = [math]::Max(0, [math]::Min($CmbLang.SelectedIndex, $TargetLocales.Count - 1))
    $locCfg = $TargetLocales[$selIdx]
    $targetCulture = [string]$locCfg.culture
    $targetOrder   = @($locCfg.language_order)
    $targetLangEnv = [string]$locCfg.lang_env
    $targetEdgeLng = [string]$locCfg.accept_languages
    $targetAppLoc  = [string]$locCfg.app_locale
    $targetUiLoc   = [string]$locCfg.ui_locale

    try {
        Write-Log "正在切换系统时区 -> $TargetTzId..."
        & tzutil.exe /s $TargetTzId
        if ($LASTEXITCODE -ne 0) { throw "tzutil 切换时区失败 (ExitCode=$LASTEXITCODE)" }
        [System.TimeZoneInfo]::ClearCachedData()

        Write-Log "正在切换系统国家/地区 -> GeoId=$TargetGeoId..."
        Set-WinHomeLocation -GeoId $TargetGeoId

        Write-Log "正在切换区域格式 -> $targetCulture..."
        Set-Culture $targetCulture

        Write-Log "正在调整首选语言顺序 -> $($targetOrder -join ' > ')（原有输入法完整保留）..."
        Set-ReorderedLanguageList -DesiredOrder $targetOrder

        Write-Log "正在写入用户级环境变量 TZ=$TargetIanaTz, LANG=$targetLangEnv..."
        [Environment]::SetEnvironmentVariable("TZ", $TargetIanaTz, "User")
        [Environment]::SetEnvironmentVariable("LANG", $targetLangEnv, "User")
        [Environment]::SetEnvironmentVariable("LC_ALL", $targetLangEnv, "User")

        [void](Set-ClaudeDesktopIntlPrefs -AcceptLang $targetEdgeLng -UiLocale $targetUiLoc)
        [void](Set-EdgeIntlPrefs -AcceptLang $targetEdgeLng -SelectedLang $targetEdgeLng)
        $cleanPref = Join-Path $CleanBrowserDir "Default\Preferences"
        $cleanLS   = Join-Path $CleanBrowserDir "Local State"
        if (Test-Path $cleanPref) {
            [void](Set-EdgeIntlPrefs -AcceptLang $targetEdgeLng -SelectedLang $targetEdgeLng -PrefFile $cleanPref -Label "纯净 Chrome")
        }
        if (Test-Path $cleanLS) {
            [void](Set-JsonLocalStateLocale -LocalStateFile $cleanLS -AppLocale $targetAppLoc -Label "纯净 Chrome")
        }

        [Win32EnvHelper]::BroadcastChange("Environment")
        [Win32EnvHelper]::BroadcastChange("intl")
        Write-Log "已向系统广播时区与语言变更事件。"

        if ($ChkAutoLaunch.Checked -or $needRestartClaude) {
            if (-not (Get-Process -Name "Claude" -ErrorAction SilentlyContinue)) {
                Write-Log "正在启动 Claude 客户端（--lang=$targetAppLoc --accept-lang=$targetEdgeLng）..."
                if (Test-Path $ClaudeAliasPath) {
                    Start-Process -FilePath $ClaudeAliasPath -ArgumentList @("--lang=$targetAppLoc", "--accept-lang=$targetEdgeLng")
                } else {
                    Start-Process "explorer.exe" -ArgumentList "shell:AppsFolder\$ClaudeAppId"
                }
                Start-Sleep -Milliseconds 1200
            } else {
                Write-Log "Claude 客户端已在运行中。"
            }
        }
        Write-Log "已成功进入 $TargetRegionName！"
    } catch {
        Write-Log "切换失败：$($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show("切换过程中出错：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
    }

    Update-Dashboard
})

$BtnHome.Add_Click({
    if (-not $IsAdmin) {
        [System.Windows.Forms.MessageBox]::Show("当前未以管理员身份运行，无法恢复 Windows 时区。请通过 Start-ClaudeEnvSwitcher.bat 双击打开。", "需要管理员权限", "OK", "Warning") | Out-Null
        return
    }
    Set-ButtonsEnabled $false

    $runningClaudeProcs = @(Get-Process -Name "Claude","cowork-svc" -ErrorAction SilentlyContinue)
    $runningCleanBrowser = @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" -ErrorAction SilentlyContinue |
        Where-Object { $_.CommandLine -like "*ClaudeBrowserProfile*" })
    if ($runningClaudeProcs.Count -gt 0 -or $runningCleanBrowser.Count -gt 0) {
        $ans = [System.Windows.Forms.MessageBox]::Show(
            "检测到 Claude 客户端或纯净登录 Chrome 仍在运行！`r`n为防止切回日常时区的一瞬间向服务器发送心跳，必须先关闭它们。`r`n`r`n是否立即自动关闭并恢复 $HomeRegionName？",
            "先关闭 Claude 再恢复", "YesNo", "Warning"
        )
        if ($ans -ne "Yes") {
            Write-Log "已取消恢复操作（请先手动退出 Claude 客户端与纯净 Chrome 后再恢复）。"
            Set-ButtonsEnabled $true
            return
        }
        Write-Log "正在关闭 Claude 客户端、Cowork 服务与纯净 Chrome..."
        Stop-Service -Name "CoworkVMService" -Force -ErrorAction SilentlyContinue
        Stop-Process -Name "Claude","cowork-svc" -Force -ErrorAction SilentlyContinue
        foreach ($cb in $runningCleanBrowser) {
            Stop-Process -Id $cb.ProcessId -Force -ErrorAction SilentlyContinue
        }
        Start-Sleep -Milliseconds 1200
    }

    # 防反弹：若 Claude 更新后重新将 CoworkVMService 设为自动开机启动，则按回手动按需启动 (Start=3)
    try {
        $cwRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\CoworkVMService"
        if (Test-Path $cwRegPath) {
            $curStart = (Get-ItemProperty -Path $cwRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
            if ($curStart -ne 3) {
                Set-ItemProperty -Path $cwRegPath -Name "Start" -Value 3 -Type DWord -Force
                Write-Log "已将 CoworkVMService 服务重置为手动按需启动（Start=3，禁止开机自启）。"
            }
        }
    } catch {}

    $tzId       = $HomeTzId
    $cult       = $HomeCulture
    $geoId      = $HomeGeoId
    $langOrder  = $HomeLangOrder
    $edgeAcc    = $HomeEdgeAccept
    $edgeSel    = $HomeEdgeSelected

    if (Test-Path $BackupStatePath) {
        try {
            $snap = Get-Content $BackupStatePath -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($snap.TimeZoneId)            { $tzId      = $snap.TimeZoneId }
            if ($snap.Culture)               { $cult      = $snap.Culture }
            if ($snap.HomeLocationGeoId)     { $geoId     = [int]$snap.HomeLocationGeoId }
            if ($snap.LanguageOrder)         { $langOrder = @($snap.LanguageOrder) }
            if ($snap.EdgeAcceptLanguages)   { $edgeAcc   = $snap.EdgeAcceptLanguages }
            if ($snap.EdgeSelectedLanguages) { $edgeSel   = $snap.EdgeSelectedLanguages }
        } catch {}
    }

    try {
        Write-Log "正在恢复系统时区 -> $tzId..."
        & tzutil.exe /s $tzId
        if ($LASTEXITCODE -ne 0) { throw "tzutil 恢复时区失败 (ExitCode=$LASTEXITCODE)" }
        [System.TimeZoneInfo]::ClearCachedData()

        Write-Log "正在恢复系统国家/地区 -> GeoId=$geoId..."
        Set-WinHomeLocation -GeoId $geoId

        Write-Log "正在恢复区域格式 -> $cult..."
        Set-Culture $cult

        Write-Log "正在恢复语言列表顺序 -> $($langOrder -join ' > ')..."
        Set-ReorderedLanguageList -DesiredOrder $langOrder

        Write-Log "正在清理临时环境变量 TZ / LANG / LC_ALL（保留代理环境变量不变）..."
        [Environment]::SetEnvironmentVariable("TZ", $null, "User")
        [Environment]::SetEnvironmentVariable("LANG", $null, "User")
        [Environment]::SetEnvironmentVariable("LC_ALL", $null, "User")

        [void](Set-ClaudeDesktopIntlPrefs -Remove)
        [void](Set-EdgeIntlPrefs -AcceptLang $edgeAcc -SelectedLang $edgeSel)

        [Win32EnvHelper]::BroadcastChange("Environment")
        [Win32EnvHelper]::BroadcastChange("intl")
        Write-Log "已完整恢复 $HomeRegionName！"
    } catch {
        Write-Log "恢复失败：$($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show("恢复过程中出错：$($_.Exception.Message)", "错误", "OK", "Error") | Out-Null
    }

    Update-Dashboard
})

$BtnCleanEd.Add_Click({
    if (-not (Test-Path $ChromeExePath)) {
        [System.Windows.Forms.MessageBox]::Show("未找到 Google Chrome 可执行文件。", "提示", "OK", "Warning") | Out-Null
        return
    }
    $curTz = (Get-TimeZone).Id
    if ($curTz -ne $TargetTzId) {
        $ans = [System.Windows.Forms.MessageBox]::Show(
            "当前系统仍处于非目标时区 ($curTz)，尚未进入 $TargetRegionName！`r`n强烈建议先点「一键进入 $TargetRegionName」再打开 Claude 登录页。`r`n`r`n确定要直接打开吗？",
            "时区未切换提醒", "YesNo", "Warning"
        )
        if ($ans -ne "Yes") { return }
    }
    $selIdx    = [math]::Max(0, [math]::Min($CmbLang.SelectedIndex, $TargetLocales.Count - 1))
    $locCfg    = $TargetLocales[$selIdx]
    $langFlag  = [string]$locCfg.app_locale
    $acceptStr = [string]$locCfg.accept_languages
    $defSubDir = Join-Path $CleanBrowserDir "Default"
    if (-not (Test-Path $defSubDir)) {
        New-Item -ItemType Directory -Force -Path $defSubDir | Out-Null
    }
    $cleanPref = Join-Path $defSubDir "Preferences"
    $cleanLS   = Join-Path $CleanBrowserDir "Local State"
    if (-not (Test-Path $cleanLS)) {
        [System.IO.File]::WriteAllText($cleanLS, "{`"intl`":{`"app_locale`":`"$langFlag`"}}", (New-Object System.Text.UTF8Encoding($false)))
    } else {
        [void](Set-JsonLocalStateLocale -LocalStateFile $cleanLS -AppLocale $langFlag -Label "纯净 Chrome")
    }
    if (-not (Test-Path $cleanPref)) {
        [System.IO.File]::WriteAllText($cleanPref, "{`"intl`":{`"accept_languages`":`"$acceptStr`",`"selected_languages`":`"$acceptStr`"},`"browser`":{`"has_seen_welcome_page`":true}}", (New-Object System.Text.UTF8Encoding($false)))
    } else {
        [void](Set-EdgeIntlPrefs -AcceptLang $acceptStr -SelectedLang $acceptStr -PrefFile $cleanPref -Label "纯净 Chrome")
    }
    Write-Log "正在启动独立零插件无同步 Chrome（--lang=$langFlag，Accept-Language=$acceptStr）..."
    $argsList = @(
        "--user-data-dir=`"$CleanBrowserDir`"",
        "--lang=$langFlag",
        "--accept-lang=$acceptStr",
        "--disable-extensions",
        "--disable-sync",
        "--no-first-run",
        "--no-default-browser-check",
        "https://claude.ai"
    )
    Start-Process -FilePath $ChromeExePath -ArgumentList $argsList
})

$BtnExtMgr.Add_Click({
    if (-not (Test-Path $EdgeExePath)) {
        [System.Windows.Forms.MessageBox]::Show("未找到 Microsoft Edge 可执行文件。", "提示", "OK", "Warning") | Out-Null
        return
    }
    Write-Log "正在打开默认 Edge 扩展管理页 (edge://extensions)..."
    Start-Process -FilePath $EdgeExePath -ArgumentList "edge://extensions"
})

$InitTimer = New-Object System.Windows.Forms.Timer
$InitTimer.Interval = 150
$InitTimer.Add_Tick({
    $InitTimer.Stop()
    $InitTimer.Dispose()
    Update-Dashboard
})

$Form.Add_Shown({
    $Form.WindowState = "Normal"
    $Form.TopMost = $true
    [Win32EnvHelper]::ForceShow($Form.Handle)
    $Form.Activate()
    $Form.TopMost = $false
    [System.Windows.Forms.Application]::DoEvents()
    $InitTimer.Start()
})

[void]$Form.ShowDialog()
