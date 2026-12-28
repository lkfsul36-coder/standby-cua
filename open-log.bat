@echo off
cd /d "%~dp0"
if exist cua-audit.log (start "" notepad cua-audit.log) else (echo No cua-audit.log yet. & pause)
