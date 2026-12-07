# 把共用根 CA 加入 Windows 本地计算机受信任根证书存储。需要管理员权限。
# 注意：本文件必须保存为 UTF-8 with BOM，否则 Windows PowerShell 5.1 会把中文按 ANSI 解析导致乱码。
[CmdletBinding()]
param(
  [switch]$NoPause
)

$ErrorActionPreference = 'Stop'
$script:failed = $false

# 统一控制台编码，保证中文输出不乱码
try {
  [Console]::OutputEncoding = [System.Text.Encoding]::UTF8
  $OutputEncoding = [System.Text.Encoding]::UTF8
} catch { }

function Test-Admin {
  $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
  $principal = New-Object Security.Principal.WindowsPrincipal($identity)
  return $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

# 按任意键退出；非交互宿主（如 ISE、重定向）无法读取按键时退回回车方式
function Wait-AnyKey {
  Write-Host "按任意键退出..." -ForegroundColor DarkGray
  try {
    $null = $Host.UI.RawUI.ReadKey('NoEcho,IncludeKeyDown')
  } catch {
    $null = Read-Host
  }
}

# 非管理员时自动请求提权，避免双击后闪退且无提示
if (-not (Test-Admin)) {
  Write-Host "当前不是管理员权限，正在请求提权，请在弹窗中点击“是”..." -ForegroundColor Yellow
  $argumentList = @('-NoProfile', '-ExecutionPolicy', 'Bypass', '-File', "`"$PSCommandPath`"")
  try {
    Start-Process -FilePath 'powershell.exe' -Verb RunAs -ArgumentList $argumentList
  } catch {
    Write-Host "[失败] 提权被取消或失败：$($_.Exception.Message)" -ForegroundColor Red
    if (-not $NoPause) { Wait-AnyKey }
  }
  exit
}

try {
  $certPath = Join-Path $PSScriptRoot 'root-ca.crt'
  if (-not (Test-Path $certPath)) {
    throw "缺少证书文件：$certPath"
  }

  Write-Host "即将把根 CA 安装到【本地计算机\受信任的根证书颁发机构】" -ForegroundColor Cyan
  Write-Host "证书文件：$certPath"
  Write-Host ""

  $cert = Import-Certificate -FilePath $certPath -CertStoreLocation Cert:\LocalMachine\Root

  Write-Host "[成功] 已加入 LocalMachine\Root" -ForegroundColor Green
  Write-Host "  主题：$($cert.Subject)"
  Write-Host "  指纹：$($cert.Thumbprint)"
  Write-Host "  到期：$($cert.NotAfter)"
} catch {
  Write-Host "[失败] $($_.Exception.Message)" -ForegroundColor Red
  $script:failed = $true
} finally {
  if (-not $NoPause) {
    Write-Host ""
    Wait-AnyKey
  }
}

if ($script:failed) { exit 1 }
