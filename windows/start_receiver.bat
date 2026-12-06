@echo off
chcp 65001 >nul
cd /d "%~dp0"
py -m pip install --quiet cryptography
if errorlevel 1 (
  echo.
  echo Python est introuvable ou pip a echoue. Installe Python depuis python.org
  echo en cochant "Add python.exe to PATH", puis relance ce fichier.
  pause
  exit /b 1
)
py receiver.py
pause
