@echo off
setlocal

powershell -NoProfile -ExecutionPolicy Bypass -STA -File "%~dp0install-gui.ps1"
