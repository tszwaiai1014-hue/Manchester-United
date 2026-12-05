@echo off
chcp 65001 >nul
cd /d "%~dp0"
echo ====================================================
echo   紅魔日報 Red Devils Daily — 正在更新今日曼聯新聞
echo ====================================================
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\update_daily.ps1" -OpenBrowser
if %ERRORLEVEL% NEQ 0 (
    echo.
    echo [錯誤] 更新過程發生異常，請查看上方訊息。
    pause
)
