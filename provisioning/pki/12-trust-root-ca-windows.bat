@echo off
chcp 65001 >nul
setlocal
title 安装根 CA 到 Windows 受信任的根证书颁发机构

rem 检查管理员权限，没有则请求提权后重新运行本脚本
net session >nul 2>&1
if not "%errorlevel%"=="0" (
    echo 当前不是管理员权限，正在请求提权，请在弹窗中点击“是”...
    powershell -NoProfile -Command "Start-Process -FilePath '%~f0' -Verb RunAs"
    exit /b
)

pushd "%~dp0"

echo 即将把根 CA 安装到【本地计算机\受信任的根证书颁发机构】
echo.

powershell -NoProfile -ExecutionPolicy Bypass -File "12-trust-root-ca-windows.ps1" -NoPause
set "RC=%errorlevel%"

echo.
if "%RC%"=="0" (
    echo === 完成 ===
) else (
    echo === 执行失败，退出码 %RC% ===
)
echo.

popd
pause
exit /b %RC%
