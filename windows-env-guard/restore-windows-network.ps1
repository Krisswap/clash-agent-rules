#requires -Version 5.1
<#
  Windows 底层防泄露加固还原脚本（需管理员权限运行）
  作用：
    1. 恢复由 harden-windows-network.ps1 禁用的物理网卡 IPv6 (ms_tcpip6)
    2. 还原/移除注册表 DisableSmartNameResolution 策略值
    3. 如传入 -RestoreCoworkStart，则按备份值还原 CoworkVMService 启动类型

  用法：
    以管理员身份打开 PowerShell，运行：
      .\restore-windows-network.ps1
      .\restore-windows-network.ps1 -RestoreCoworkStart
#>
[CmdletBinding(SupportsShouldProcess = $true)]
param(
    [switch]$RestoreCoworkStart
)

$IsAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
if (-not $IsAdmin) {
    Write-Error "请以管理员身份运行本脚本。"
    exit 1
}

$ScriptDir  = Split-Path -Parent $MyInvocation.MyCommand.Path
$BackupPath = Join-Path $ScriptDir "network_harden_backup.json"
$backup = $null
if (Test-Path $BackupPath) {
    try {
        $backup = Get-Content -Path $BackupPath -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {}
}

# 1. 恢复网卡 IPv6
$targets = @()
if ($backup -and $backup.Ipv6DisabledAdapters -and $backup.Ipv6DisabledAdapters.Count -gt 0) {
    $targets = @($backup.Ipv6DisabledAdapters)
} else {
    $targets = @(Get-NetAdapter -Physical -ErrorAction SilentlyContinue | ForEach-Object { $_.Name })
}
foreach ($nicName in $targets) {
    $binding = Get-NetAdapterBinding -Name $nicName -ComponentID ms_tcpip6 -ErrorAction SilentlyContinue
    if ($binding -and (-not $binding.Enabled)) {
        if ($PSCmdlet.ShouldProcess($nicName, "Enable IPv6 (ms_tcpip6)")) {
            Enable-NetAdapterBinding -Name $nicName -ComponentID ms_tcpip6 -Confirm:$false
            Write-Host "[OK] 已恢复网卡 IPv6: $nicName"
        }
    }
}

# 2. 还原 DisableSmartNameResolution
$dnsPolicyPath = "HKLM:\SOFTWARE\Policies\Microsoft\Windows NT\DNSClient"
if (Test-Path $dnsPolicyPath) {
    if ($backup -and $null -ne $backup.PrevSmartDnsValue) {
        if ($PSCmdlet.ShouldProcess($dnsPolicyPath, "Restore DisableSmartNameResolution=$($backup.PrevSmartDnsValue)")) {
            Set-ItemProperty -Path $dnsPolicyPath -Name "DisableSmartNameResolution" -Value ([int]$backup.PrevSmartDnsValue) -Type DWord -Force
            Write-Host "[OK] 已恢复 DisableSmartNameResolution = $($backup.PrevSmartDnsValue)"
        }
    } else {
        $cur = Get-ItemProperty -Path $dnsPolicyPath -Name "DisableSmartNameResolution" -ErrorAction SilentlyContinue
        if ($null -ne $cur) {
            if ($PSCmdlet.ShouldProcess($dnsPolicyPath, "Remove DisableSmartNameResolution")) {
                Remove-ItemProperty -Path $dnsPolicyPath -Name "DisableSmartNameResolution" -ErrorAction SilentlyContinue
                Write-Host "[OK] 已移除 DisableSmartNameResolution 策略键"
            }
        }
    }
}

# 3. 可选还原 CoworkVMService
if ($RestoreCoworkStart) {
    $cwRegPath = "HKLM:\SYSTEM\CurrentControlSet\Services\CoworkVMService"
    $origStart = if ($backup -and $null -ne $backup.PrevCoworkStartValue) { [int]$backup.PrevCoworkStartValue } else { 2 }
    if (Test-Path $cwRegPath) {
        if ($PSCmdlet.ShouldProcess("CoworkVMService", "Restore Registry Start=$origStart")) {
            Set-ItemProperty -Path $cwRegPath -Name "Start" -Value $origStart -Type DWord -Force
            Write-Host "[OK] 已恢复 CoworkVMService 启动类型 -> Start=$origStart"
        }
    }
}

Write-Host "还原完成！"
