@echo off
rem ASCII only: chcp 65001 makes cmd misread non-ASCII bytes in this file
chcp 65001 >nul
title ClaudeChat - recuperar caminhos
set PYTHONUTF8=1
cd /d "%~dp0"
echo Procurando os dados antigos do ClaudeChat...
python bridge\recuperar_nav.py
echo.
pause
