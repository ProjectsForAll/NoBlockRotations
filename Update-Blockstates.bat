@echo off
setlocal
rem Regenerate blockstates/ from the vanilla Minecraft client jars.
rem Usage: Update-Blockstates.bat [-DryRun]

set "SCRIPT=%~dp0Update-Blockstates.ps1"
if not exist "%SCRIPT%" (
    echo Update-Blockstates.ps1 not found next to this file.
    exit /b 1
)

where pwsh >nul 2>nul
if %ERRORLEVEL%==0 (
    pwsh -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-Blockstates.ps1" %*
) else (
    powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0Update-Blockstates.ps1" %*
)
exit /b %ERRORLEVEL%
