@echo off
chcp 65001 >nul
title C Cleanup HTML Console
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-ui.ps1"
if errorlevel 1 pause
