<#
.SYNOPSIS
  Builds the FluentMPV bundle (dist/) and compiles the native Windows single-EXE installer.

.DESCRIPTION
  1. Runs `python build.py` to bundle src/ into dist/scripts/material-osc.lua and copy fonts, scripts, and configs.
  2. Verifies vendor/mpv/mpv.exe, vendor/yt-dlp.exe, assets/fluentmpv.ico, and dist/scripts/material-osc.lua exist.
  3. Compiles installer/FluentMPV.iss with Inno Setup 6 (ISCC.exe) -> dist/FluentMPV-Setup-1.0.0.exe.
#>

[CmdletBinding()]
param(
    [switch]$SkipBundle,
    [string]$IsccPath = "C:\Users\Lenovo\AppData\Local\Programs\Inno Setup 6\ISCC.exe"
)

$ErrorActionPreference = "Stop"
$Root = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $Root

if (-not $SkipBundle) {
    $buildScript = Join-Path $Root "build.py"
    if (-not (Test-Path $buildScript)) {
        throw "build.py not found at $buildScript"
    }
    Write-Host "==> Running python build.py..." -ForegroundColor Cyan
    & python $buildScript
    if ($LASTEXITCODE -ne 0) {
        throw "build.py failed with exit code $LASTEXITCODE"
    }
}

$required = @(
    "vendor\mpv\mpv.exe",
    "vendor\mpv\mpv.com",
    "vendor\yt-dlp.exe",
    "assets\fluentmpv.ico",
    "dist\scripts\material-osc.lua",
    "dist\fonts",
    "installer\FluentMPV.iss"
)

foreach ($rel in $required) {
    $full = Join-Path $Root $rel
    if (-not (Test-Path $full)) {
        throw "Required build input missing: $rel"
    }
}

if (-not (Test-Path $IsccPath)) {
    $cmd = Get-Command "ISCC.exe" -ErrorAction SilentlyContinue
    if ($cmd) {
        $IsccPath = $cmd.Source
    } else {
        throw "Inno Setup 6 compiler (ISCC.exe) not found at '$IsccPath' or on PATH."
    }
}

Write-Host "==> Compiling installer via Inno Setup 6..." -ForegroundColor Cyan
& $IsccPath (Join-Path $Root "installer\FluentMPV.iss")
if ($LASTEXITCODE -ne 0) {
    throw "ISCC.exe failed with exit code $LASTEXITCODE"
}

$setupExe = Join-Path $Root "dist\FluentMPV-Setup-1.0.0.exe"
if (-not (Test-Path $setupExe)) {
    throw "Expected installer output not found: $setupExe"
}

$info = Get-Item $setupExe
$sizeMB = [math]::Round($info.Length / 1MB, 2)
Write-Host "==> Success: $($info.FullName) ($sizeMB MB)" -ForegroundColor Green
