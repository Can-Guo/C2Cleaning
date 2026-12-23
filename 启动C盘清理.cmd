@echo off
chcp 65001 >nul
title C Cleanup Launcher
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0start-cleanup.ps1"
if errorlevel 1 pause
