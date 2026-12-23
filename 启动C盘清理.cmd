@echo off
chcp 65001 >nul
title C2Cleaning CLI Launcher
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\start-cleanup.ps1"
if errorlevel 1 pause
