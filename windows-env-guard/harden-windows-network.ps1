#requires -Version 5.1
<#
  Windows 底层防泄露加固脚本（需管理员权限运行）
  作用：
    1. 禁用物理网卡 IPv6 (ms_tcpip6)，防止双栈环境下 IPv6 出口泄露，并记录原始状态以便还原
    2. 设置注册表 DisableSmartNameResolution=1，关闭 Windows SMHNR 多宿主并发 DNS 解析泄露
    3. 将 Claude Desktop 附属的 CoworkVMService 服务设为手动按需启动 (Start=3)，防止开机静默后台连网

  用法：
    以管理员身份打开 PowerShell，运行：
      .\harden-windows-network.ps1           # 执行加固
      .\harden-windows-network.ps1 -WhatIf   # 仅预览将做的修改，不实际改动系统
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param()

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $IsAdmin) {
    Write-Error "请以管理员身份运行本脚本。"
    exit 1
}

$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$BackupPath = Join-Path $ScriptDir "network_harden_backup.json"

$backup = [ordered]@{
    SavedAt               = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss")
    Ipv6DisabledAdapters  = @()
    PrevSmartDnsValue     = $null
    PrevCoworkStartValue  = $null
}

# 1. 禁用物理网卡 IPv6
$adapters = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue)
foreach ($nic in $adapters) {
    $binding = Get-NetAdapterBinding -Name $nic.Name -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
    if ($binding -and $binding.Enabled) {
        $backup.Ipv6DisabledAdapters += $nic.Name
        if ($PSCmdlet.ShouldProcess($nic.Name, "Disable IPv6 (ms_tcpip6)")) {
            Disable-NetAdapterBinding -Name $nic.Name -ComponentID ms_tcpip6 -Confirm:$false
            Write-Host "[OK] 已禁用网卡 IPv6: $($nic.Name)"
        }
    }
}

# 2. 关闭 Windows Smart Multi-Homed Name Resolution (SMHNR) 防止多网卡 DNS 泄露
$dnsPolicyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient"
if (Test-Path $dnsPolicyPath) {
    $prev = (Get-ItemProperty -Path $dnsPolicyPath -Name "DisableSmartNameResolution" -ErrorAction SilentlyContinue).DisableSmartNameResolution
    if ($null -ne $prev) { $backup.PrevSmartDnsValue = [int]$prev }
}
if ($PSCmdlet.ShouldProcess($dnsPolicyPath, "Set DisableSmartNameResolution=1")) {
    if (-not (Test-Path $dnsPolicyPath)) {
        New-Item -Path $dnsPolicyPath -Force | Out-Null
    }
    Set-ItemProperty -Path $dnsPolicyPath -Name "DisableSmartNameResolution" -Value 1 -Type DWord -Force
    Write-Host "[OK] 已设置 DisableSmartNameResolution = 1 (防 SMHNR DNS 泄露)"
}

# 3. 将 CoworkVMService 改为手动启动 (Start=3)，防止开机自启
$cwRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\CoworkVMService"
if (Test-Path $cwRegPath) {
    $curStart = (Get-ItemProperty -Path $cwRegPath -Name "Start" -ErrorAction SilentlyContinue).Start
    if ($null -ne $curStart) { $backup.PrevCoworkStartValue = [int]$curStart }
    if ($curStart -ne 3) {
        if ($PSCmdlet.ShouldProcess("CoworkVMService", "Set Registry Start=3 (Manual)")) {
            Set-ItemProperty -Path $cwRegPath -Name "Start" -Value 3 -Type DWord -Force
            Write-Host "[OK] 已将 CoworkVMService 启动类型设为手动 (Start=3)"
        }
    } else {
        Write-Host "[INFO] CoworkVMService 已是手动启动 (Start=3)"
    }
} else {
    Write-Host "[INFO] 本机未检测到 CoworkVMService，已跳过"
}

if (-not $WhatIfPreference) {
    if (-not (Test-Path $BackupPath)) {
        $json = $backup | ConvertTo-Json -Depth 4
        [System.IO.File]::WriteAllText($BackupPath, $json, (New-Object System.Text.UTF8Encoding($false)))
        Write-Host "[OK] 已保存原始状态备份 -> $BackupPath"
    }
    Write-Host "加固完成！建议执行一次 ipconfig /flushdns。"
}
