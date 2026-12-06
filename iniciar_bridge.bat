@echo off
rem ASCII only: chcp 65001 makes cmd misread non-ASCII bytes in this file
chcp 65001 >nul
title ClaudeChat bridge
set PYTHONUTF8=1
cd /d "%~dp0"
:loop
python bridge\bridge.py %*
set code=%errorlevel%
rem 3 = bridge.py changed (restart now), 4 = another bridge is running (quit), other = crash (retry in 5s)
if "%code%"=="4" exit /b
if "%code%"=="3" goto loop
echo Bridge parou (codigo %code%). Tentando de novo em 5s... feche esta janela pra parar.
timeout /t 5 /nobreak >nul
goto loop
