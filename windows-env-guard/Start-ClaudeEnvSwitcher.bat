@echo off
set "CLAUDE_SWITCHER_SCRIPT=%~dp0claude_env_switcher.ps1"
powershell.exe -NoProfile -ExecutionPolicy Bypass -Command "$q=[char]34; Start-Process powershell.exe -Verb RunAs -WindowStyle Minimized -ArgumentList @('-NoProfile','-ExecutionPolicy','Bypass','-STA','-File',($q + $env:CLAUDE_SWITCHER_SCRIPT + $q))"
