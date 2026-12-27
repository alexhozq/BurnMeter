@echo off
setlocal
cd /d "%~dp0"
rem The Git checkout keeps a single copy of the Zstandard runtime inside the release ZIP.
rem Extract only libzstd.dll. No downloaded executables or build scripts are run.
call source\build.cmd
if errorlevel 1 exit /b 1
set "BM_ARCHIVE=downloads\BurnMeter-Windows-x64-v1.1.1.zip"
set "BM_ZSTD=0d4b234dd8a6717768d82d6d121aff1904ceb539ac8943c6135a387620889115"
powershell.exe -NoLogo -NoProfile -NonInteractive -Command "$ErrorActionPreference='Stop'; Add-Type -AssemblyName System.IO.Compression.FileSystem; $zip=[IO.Compression.ZipFile]::OpenRead((Resolve-Path $env:BM_ARCHIVE).Path); try { $entry=$zip.GetEntry('libzstd.dll'); if (!$entry -or $entry.Length -ne 1233080) {throw 'Invalid Zstandard entry'}; $s=$entry.Open(); try { $sha=[Security.Cryptography.SHA256]::Create(); $hash=[BitConverter]::ToString($sha.ComputeHash($s)).Replace('-',''); if ($hash -ne $env:BM_ZSTD){throw 'Zstandard checksum mismatch'} } finally { $s.Dispose() }; [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, (Join-Path (Get-Location) 'source\dist\libzstd.dll'), $true) } finally { $zip.Dispose() }"
if errorlevel 1 exit /b 1
copy /y ..\LICENSE source\dist\LICENSE.txt >nul || exit /b 1
copy /y LICENSE-zstd.txt source\dist\LICENSE-zstd.txt >nul || exit /b 1
if /i "%~1"=="test" (
  call source\test.cmd
  if errorlevel 1 exit /b 1
)
echo Built windows\source\dist\BurnMeter.exe
exit /b 0
