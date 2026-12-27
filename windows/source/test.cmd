@echo off
setlocal
cd /d "%~dp0"
call build.cmd
if errorlevel 1 exit /b 1
if not exist checks mkdir checks
"%WINDIR%\Microsoft.NET\Framework64\v4.0.30319\csc.exe" /nologo /target:exe /out:checks\Fixture.exe tests\Fixture.cs
if errorlevel 1 exit /b 1
start /wait "" dist\BurnMeter.exe --test --fixture %*
if errorlevel 1 (type checks\test.txt & exit /b 1)
type checks\test.txt
start /wait "" dist\BurnMeter.exe --smoke
if errorlevel 1 (type checks\smoke.txt & exit /b 1)
type checks\smoke.txt
