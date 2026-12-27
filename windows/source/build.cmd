@echo off
setlocal
cd /d "%~dp0"
set "NET=%WINDIR%\Microsoft.NET\Framework64\v4.0.30319"
if not exist dist mkdir dist
if exist ..\libzstd.dll copy /y ..\libzstd.dll dist\ >nul
if exist ..\LICENSE.txt copy /y ..\LICENSE*.txt dist\ >nul
set "ICON="
if exist BurnMeter.ico set ICON=/win32icon:BurnMeter.ico
"%NET%\csc.exe" /nologo /codepage:65001 /target:winexe /platform:x64 /optimize+ /out:dist\BurnMeter.exe %ICON% /lib:"%NET%\WPF" /r:WindowsBase.dll /r:System.Xaml.dll /r:PresentationCore.dll /r:PresentationFramework.dll /r:System.Web.Extensions.dll /r:System.Security.dll /r:System.Drawing.dll /r:System.Windows.Forms.dll *.cs
if errorlevel 1 exit /b 1
copy /y BurnMeter.exe.config dist\BurnMeter.exe.config >nul
exit /b %errorlevel%
