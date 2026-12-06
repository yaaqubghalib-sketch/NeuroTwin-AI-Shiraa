@echo off
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0launch_neuoma_yaaqub.ps1"
if errorlevel 1 pause
