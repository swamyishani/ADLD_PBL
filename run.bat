@echo off
rem ---------------------------------------------------------------
rem  run.bat - build and run selfmod.asm on Windows through WSL
rem  Put this file in the same folder as selfmod.asm and double-click it.
rem ---------------------------------------------------------------
setlocal
cd /d "%~dp0"

if not exist selfmod.asm (
    echo selfmod.asm not found next to run.bat.
    goto :fail
)

where wsl >nul 2>nul
if errorlevel 1 (
    echo WSL is not installed.
    echo Open PowerShell as Administrator, run:  wsl --install
    echo Restart the PC, then run this file again.
    goto :fail
)

rem Install nasm and ld inside WSL if they are missing.
wsl bash -c "command -v nasm >/dev/null && command -v ld >/dev/null"
if errorlevel 1 (
    echo Installing nasm and binutils inside WSL. You may be asked for your Linux password.
    wsl sudo apt-get update
    wsl sudo apt-get install -y nasm binutils
    if errorlevel 1 goto :fail
)

echo Assembling...
wsl nasm -f elf64 selfmod.asm -o selfmod.o
if errorlevel 1 goto :fail

echo Linking...
wsl ld -N --no-warn-rwx-segments selfmod.o -o selfmod 2>nul
if errorlevel 1 (
    rem Older ld versions do not know --no-warn-rwx-segments.
    wsl ld -N selfmod.o -o selfmod
    if errorlevel 1 goto :fail
)

echo.
wsl ./selfmod
echo.
pause
exit /b 0

:fail
echo.
echo Build failed. See the messages above.
pause
exit /b 1
