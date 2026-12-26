@echo off
chcp 65001 >nul
title 拼音键盘 · 词库同步服务
cd /d "%~dp0"

where python >nul 2>nul
if errorlevel 1 (
  echo 没有找到 python，请先安装 Python 3 并勾选 "Add to PATH"。
  pause
  exit /b 1
)

echo.
echo ============================================
echo   电脑上下载好的服务会显示一个二维码
echo   用 iPhone 打开 App - "同步" 页 - 扫码
echo   扫完两边词库就一致了
echo ============================================
echo.

python sync_server.py
if errorlevel 1 pause
