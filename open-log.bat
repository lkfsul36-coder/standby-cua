@echo off
cd /d "%~dp0"
if exist audit.log (start "" notepad audit.log) else (echo No audit.log yet. & pause)
