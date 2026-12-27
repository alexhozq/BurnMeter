$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot
& .\build.cmd test
if ($LASTEXITCODE -ne 0) { throw 'Build or tests failed' }

Add-Type -AssemblyName System.IO.Compression.FileSystem
$archive = Join-Path $PSScriptRoot 'downloads\BurnMeter-Windows-x64-v1.1.2.zip'
if (Test-Path -LiteralPath $archive) { throw "Archive already exists, choose another output or remove it explicitly before packaging" }
$zip = [IO.Compression.ZipFile]::Open($archive, [IO.Compression.ZipArchiveMode]::Create)
try {
    $entries = @{}
    foreach ($name in @('BurnMeter.exe', 'BurnMeter.exe.config', 'libzstd.dll', 'LICENSE.txt', 'LICENSE-zstd.txt')) {
        $entries[$name] = Join-Path $PSScriptRoot ("source\dist\" + $name)
    }
    $entries['README.txt'] = Join-Path $PSScriptRoot 'PORTABLE.txt'
    foreach ($file in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'source') -File) {
        if ($file.Extension -in @('.cs', '.cmd', '.ico', '.config')) { $entries['source/' + $file.Name] = $file.FullName }
    }
    $entries['source/tests/Fixture.cs'] = Join-Path $PSScriptRoot 'source\tests\Fixture.cs'
    foreach ($name in ($entries.Keys | Sort-Object)) {
        [IO.Compression.ZipFileExtensions]::CreateEntryFromFile($zip, $entries[$name], $name, [IO.Compression.CompressionLevel]::Optimal) | Out-Null
    }
} finally { $zip.Dispose() }
$hash = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
[IO.File]::WriteAllText($archive + '.sha256', $hash + '  ' + [IO.Path]::GetFileName($archive) + [Environment]::NewLine, [Text.Encoding]::ASCII)
Write-Output $hash
