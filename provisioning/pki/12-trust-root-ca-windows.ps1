# 把共用根 CA 加入 Windows 本地计算机受信任根证书存储。需要管理员权限。
$ErrorActionPreference = 'Stop'
$certPath = Join-Path $PSScriptRoot 'root-ca.crt'
if (-not (Test-Path $certPath)) { throw "缺少 $certPath" }

$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
  throw "请用管理员身份运行 PowerShell"
}

Import-Certificate -FilePath $certPath -CertStoreLocation Cert:\LocalMachine\Root | Out-Null
Write-Host "已加入 LocalMachine\\Root"
