param(
    [string]$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path,
    [switch]$SkipInstaller,
    [switch]$SkipPlayback
)

$ErrorActionPreference = "Stop"

$script:PassCount = 0
$script:FailCount = 0
$script:SkipCount = 0
$script:Results = @()

function Record-Result {
    param(
        [string]$Name,
        [ValidateSet("PASS", "FAIL", "SKIP")]
        [string]$Status,
        [string]$Detail = ""
    )
    $color = switch ($Status) {
        "PASS" { "Green"; $script:PassCount++ }
        "FAIL" { "Red"; $script:FailCount++ }
        "SKIP" { "Yellow"; $script:SkipCount++ }
    }
    $line = "[{0}] {1}" -f $Status, $Name
    if ($Detail) { $line += " :: $Detail" }
    Write-Host $line -ForegroundColor $color
    $script:Results += [PSCustomObject]@{
        Name   = $Name
        Status = $Status
        Detail = $Detail
    }
}

function Find-MpvCom {
    $candidates = @(
        (Join-Path $Root "vendor\mpv\mpv.com"),
        (Join-Path $Root "vendor\mpv\mpv.exe"),
        "C:\Program Files\MPV Player\mpv.com",
        "C:\Program Files\MPV Player\mpv.exe"
    )
    foreach ($c in $candidates) {
        if (Test-Path $c) { return $c }
    }
    $cmd = Get-Command mpv.com, mpv.exe, mpv -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    return $null
}

function Invoke-MpvCaptured {
    param(
        [string]$MpvPath,
        [string[]]$Arguments,
        [int]$TimeoutSec = 30
    )
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $MpvPath
    $psi.Arguments = ($Arguments | ForEach-Object {
        if ($_ -match '[\s"]') { '"' + ($_ -replace '"', '\"') + '"' } else { $_ }
    }) -join ' '
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $psi.EnvironmentVariables["FLUENTMPV_ROOT"] = $Root

    $proc = New-Object System.Diagnostics.Process
    $proc.StartInfo = $psi
    [void]$proc.Start()

    $stdoutTask = $proc.StandardOutput.ReadToEndAsync()
    $stderrTask = $proc.StandardError.ReadToEndAsync()

    $finished = $proc.WaitForExit($TimeoutSec * 1000)
    if (-not $finished) {
        try { $proc.Kill() } catch {}
        return [PSCustomObject]@{
            ExitCode = -1
            TimedOut = $true
            Output   = ($stdoutTask.Result + "`n" + $stderrTask.Result)
        }
    }
    return [PSCustomObject]@{
        ExitCode = $proc.ExitCode
        TimedOut = $false
        Output   = ($stdoutTask.Result + "`n" + $stderrTask.Result)
    }
}

$mpv = Find-MpvCom
if (-not $mpv) {
    Record-Result "env.mpv_binary" "FAIL" "Neither vendor/mpv/mpv.com nor C:\Program Files\MPV Player\mpv.com found"
    exit 1
}
Record-Result "env.mpv_binary" "PASS" $mpv

$distDir = Join-Path $Root "dist"
$tempCfg = Join-Path $env:TEMP ("fluentmpv-verify-" + [guid]::NewGuid().ToString("N"))

try {
    # ------------------------------------------------------------------
    # 1. Verify dist/ layout and isolate config-dir for Lua load check
    # ------------------------------------------------------------------
    $expectedScripts = @(
        "scripts\material-osc.lua",
        "scripts\thumbfast.lua",
        "scripts\watch-later-periodic.lua"
    )
    $missingScripts = @()
    foreach ($rel in $expectedScripts) {
        $p = Join-Path $distDir $rel
        if (-not (Test-Path $p)) { $missingScripts += $rel }
    }
    if ($missingScripts.Count -eq 0) {
        Record-Result "dist.scripts_present" "PASS" ($expectedScripts -join ", ")
    } else {
        Record-Result "dist.scripts_present" "FAIL" ("Missing: " + ($missingScripts -join ", "))
    }

    # Check bundled fonts
    $fontsDir = Join-Path $distDir "fonts"
    $fontFiles = if (Test-Path $fontsDir) { Get-ChildItem $fontsDir -File } else { @() }
    if ($fontFiles.Count -ge 2) {
        Record-Result "dist.fonts_present" "PASS" (($fontFiles.Name) -join ", ")
    } else {
        Record-Result "dist.fonts_present" "FAIL" "Expected >= 2 font files in dist/fonts"
    }

    # Create isolated temp config-dir mirroring dist/
    New-Item -ItemType Directory -Path $tempCfg -Force | Out-Null
    foreach ($sub in @("scripts", "fonts", "script-opts")) {
        $srcSub = Join-Path $distDir $sub
        if (Test-Path $srcSub) {
            Copy-Item -Path $srcSub -Destination (Join-Path $tempCfg $sub) -Recurse -Force
        }
    }
    foreach ($cfgFile in @("mpv.conf", "input.conf")) {
        $srcCfg = Join-Path $Root ("config\" + $cfgFile)
        $distCfg = Join-Path $distDir $cfgFile
        if (Test-Path $distCfg) {
            Copy-Item -Path $distCfg -Destination (Join-Path $tempCfg $cfgFile) -Force
        } elseif (Test-Path $srcCfg) {
            Copy-Item -Path $srcCfg -Destination (Join-Path $tempCfg $cfgFile) -Force
        }
    }

    # Check Lua syntax & module integrity in isolated mpv run
    $quitScript = Join-Path $tempCfg "auto_quit.lua"
    Set-Content -Path $quitScript -Encoding UTF8 -Value @'
local mp = require("mp")
mp.add_timeout(1.5, function() mp.commandv("quit", "0") end)
'@
    $logFile = Join-Path $tempCfg "lua-load.log"
    $luaRun = Invoke-MpvCaptured -MpvPath $mpv -TimeoutSec 20 -Arguments @(
        "--config-dir=$tempCfg",
        "--script=$quitScript",
        "--script-opts=material_osc-auto_update_ytdlp=no",
        "--idle=yes",
        "--force-window=no",
        "--vo=null",
        "--ao=null",
        "--msg-level=all=warn,cplayer=info",
        "--log-file=$logFile"
    )
    $luaLog = $luaRun.Output + "`n" + $(if (Test-Path $logFile) { Get-Content $logFile -Raw } else { "" })
    $errorPatterns = @(
        "\[e\]",
        "\[f\]",
        "Lua error",
        "stack traceback:",
        "more than 200 local variables",
        "cannot open",
        "error loading script",
        "syntax error"
    )
    $matchedErrors = @()
    foreach ($line in ($luaLog -split "`r?`n")) {
        foreach ($pat in $errorPatterns) {
            if ($line -match $pat) {
                $matchedErrors += $line.Trim()
                break
            }
        }
    }
    if (-not $luaRun.TimedOut -and $matchedErrors.Count -eq 0) {
        Record-Result "lua.isolated_load" "PASS" "Zero Lua/fatal errors loading dist/ scripts"
    } else {
        $detail = if ($luaRun.TimedOut) { "Timed out waiting for mpv to exit" } else { ($matchedErrors | Select-Object -First 8) -join " | " }
        Record-Result "lua.isolated_load" "FAIL" $detail
    }

    # Check material-osc.lua does not contain hardcoded RTX 2050
    $bundleFile = Join-Path $distDir "scripts\material-osc.lua"
    if (Test-Path $bundleFile) {
        $bundleContent = Get-Content $bundleFile -Raw
        if ($bundleContent -like "*NVIDIA GeForce RTX 2050*") {
            Record-Result "bundle.no_hardcoded_gpu" "FAIL" "Found hardcoded 'NVIDIA GeForce RTX 2050' in dist/scripts/material-osc.lua"
        } else {
            Record-Result "bundle.no_hardcoded_gpu" "PASS" "No hardcoded RTX 2050 string in bundle"
        }
    } else {
        Record-Result "bundle.no_hardcoded_gpu" "FAIL" "dist/scripts/material-osc.lua missing"
    }

    # ------------------------------------------------------------------
    # 2. Verify config/input.conf bindings
    # ------------------------------------------------------------------
    $inputConf = Join-Path $Root "config\input.conf"
    if (Test-Path $inputConf) {
        $inputLines = Get-Content $inputConf | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") }
        $parsedKeys = @{}
        foreach ($l in $inputLines) {
            if ($l -match '^(\S+)\s+(.+)$') {
                $parsedKeys[$Matches[1]] = $Matches[2].Trim()
            }
        }
        $required = @{
            "l"     = "seek 10"
            "j"     = "seek -10"
            "k"     = "cycle pause"
            "SPACE" = "cycle pause"
            ">"     = "add speed 0.25"
            "<"     = "add speed -0.25"
        }
        $forbidden = @("o", "u", "d", "a")
        $problems = @()
        foreach ($k in $required.Keys) {
            if (-not $parsedKeys.ContainsKey($k)) {
                $problems += "missing '$k'"
            } elseif ($parsedKeys[$k] -notmatch [regex]::Escape($required[$k])) {
                $problems += "'$k' bound to '$($parsedKeys[$k])' (expected '$($required[$k])')"
            }
        }
        foreach ($fk in $forbidden) {
            if ($parsedKeys.ContainsKey($fk)) {
                $problems += "forbidden bind '$fk' present"
            }
        }
        if ($problems.Count -eq 0) {
            Record-Result "config.input_conf" "PASS" "All 6 custom binds present; o/u/d/a absent"
        } else {
            Record-Result "config.input_conf" "FAIL" ($problems -join "; ")
        }
    } else {
        Record-Result "config.input_conf" "FAIL" "config/input.conf not found"
    }

    # ------------------------------------------------------------------
    # 3. Verify config/mpv.conf required options
    # ------------------------------------------------------------------
    $mpvConf = Join-Path $Root "config\mpv.conf"
    if (Test-Path $mpvConf) {
        $mpvLines = Get-Content $mpvConf | ForEach-Object { $_.Trim() } | Where-Object { $_ -and -not $_.StartsWith("#") }
        $requiredOpts = @(
            "osc=no",
            "save-position-on-quit=yes",
            "ignore-path-in-watch-later-config=yes",
            "keep-open=yes"
        )
        $missingOpts = @()
        foreach ($opt in $requiredOpts) {
            if (-not ($mpvLines | Where-Object { $_ -eq $opt })) {
                $missingOpts += $opt
            }
        }
        if ($missingOpts.Count -eq 0) {
            Record-Result "config.mpv_conf" "PASS" ($requiredOpts -join ", ")
        } else {
            Record-Result "config.mpv_conf" "FAIL" ("Missing: " + ($missingOpts -join ", "))
        }
    } else {
        Record-Result "config.mpv_conf" "FAIL" "config/mpv.conf not found"
    }

    # ------------------------------------------------------------------
    # 4. Real video playback test with hwdec=auto-safe
    # ------------------------------------------------------------------
    if ($SkipPlayback) {
        Record-Result "playback.hwdec_video" "SKIP" "Skipped via -SkipPlayback"
    } else {
        $preferredVideo = "C:\Users\Lenovo\Videos\Screen Recordings\Screen Recording 2026-12-08 222824.mp4"
        $videoPath = $null
        if (Test-Path $preferredVideo) {
            $videoPath = $preferredVideo
        } elseif (Test-Path "C:\Users\Lenovo\Videos\Screen Recordings") {
            $fallback = Get-ChildItem "C:\Users\Lenovo\Videos\Screen Recordings" -Filter "*.mp4" -File | Select-Object -First 1
            if ($fallback) { $videoPath = $fallback.FullName }
        }
        if (-not $videoPath) {
            Record-Result "playback.hwdec_video" "SKIP" "No test .mp4 found under C:\Users\Lenovo\Videos\Screen Recordings"
        } else {
            $pbLogFile = Join-Path $tempCfg "playback.log"
            $pbRun = Invoke-MpvCaptured -MpvPath $mpv -TimeoutSec 30 -Arguments @(
                "--config-dir=$tempCfg",
                "--frames=10",
                "--ao=null",
                "--hwdec=auto-safe",
                "--script-opts=material_osc-auto_update_ytdlp=no",
                "--msg-level=all=warn,vd=info,vo=info,cplayer=info",
                "--log-file=$pbLogFile",
                $videoPath
            )
            $pbLog = $pbRun.Output + "`n" + $(if (Test-Path $pbLogFile) { Get-Content $pbLogFile -Raw } else { "" })
            $hwdecOk = $pbLog -match "Using hardware decoding"
            $fatalLines = @()
            foreach ($line in ($pbLog -split "`r?`n")) {
                if ($line -match "\[f\]|Lua error|stack traceback:|more than 200 local variables") {
                    $fatalLines += $line.Trim()
                }
            }
            if (-not $pbRun.TimedOut -and $pbRun.ExitCode -eq 0 -and $hwdecOk -and $fatalLines.Count -eq 0) {
                Record-Result "playback.hwdec_video" "PASS" "hwdec active on $(Split-Path $videoPath -Leaf)"
            } else {
                $why = @()
                if ($pbRun.TimedOut) { $why += "timeout" }
                if ($pbRun.ExitCode -ne 0) { $why += "exit=$($pbRun.ExitCode)" }
                if (-not $hwdecOk) { $why += "no 'Using hardware decoding' message" }
                if ($fatalLines.Count -gt 0) { $why += ($fatalLines | Select-Object -First 4) -join " | " }
                Record-Result "playback.hwdec_video" "FAIL" ($why -join "; ")
            }
        }
    }

    # ------------------------------------------------------------------
    # 5. Headless Lua smoke test (tests/smoke_ui.lua)
    # ------------------------------------------------------------------
    $smokeScript = Join-Path $PSScriptRoot "smoke_ui.lua"
    if (Test-Path $smokeScript) {
        $smokeLogFile = Join-Path $tempCfg "smoke.log"
        $smokeRun = Invoke-MpvCaptured -MpvPath $mpv -TimeoutSec 20 -Arguments @(
            "--no-config",
            "--idle=yes",
            "--force-window=no",
            "--script=$smokeScript",
            "--log-file=$smokeLogFile"
        )
        $smokeLog = $smokeRun.Output + "`n" + $(if (Test-Path $smokeLogFile) { Get-Content $smokeLogFile -Raw } else { "" })
        $smokeFails = @($smokeLog -split "`r?`n" | Where-Object { $_ -match "\[SMOKE\]\[FAIL\]" })
        $smokeSummary = ($smokeLog -split "`r?`n" | Where-Object { $_ -match "\[SMOKE\]\[SUMMARY\]" } | Select-Object -Last 1)
        if (-not $smokeRun.TimedOut -and $smokeRun.ExitCode -eq 0 -and $smokeFails.Count -eq 0 -and $smokeSummary) {
            Record-Result "lua.smoke_ui" "PASS" $smokeSummary.Trim()
        } else {
            $detail = if ($smokeFails.Count -gt 0) {
                ($smokeFails | Select-Object -First 6) -join " | "
            } elseif ($smokeRun.TimedOut) {
                "Timed out"
            } else {
                "exit=$($smokeRun.ExitCode) summary='$smokeSummary'"
            }
            Record-Result "lua.smoke_ui" "FAIL" $detail
        }
    } else {
        Record-Result "lua.smoke_ui" "FAIL" "tests/smoke_ui.lua missing"
    }

    # ------------------------------------------------------------------
    # 6. Installer .exe verification & silent per-user install check
    # ------------------------------------------------------------------
    if ($SkipInstaller) {
        Record-Result "installer.exe_package" "SKIP" "Skipped via -SkipInstaller"
    } else {
        $setupExe = Join-Path $distDir "FluentMPV-Setup-1.0.0.exe"
        if (-not (Test-Path $setupExe)) {
            Record-Result "installer.exe_package" "FAIL" "Missing $setupExe"
        } else {
            $item = Get-Item $setupExe
            $sizeMB = [math]::Round($item.Length / 1MB, 2)
            $bytes = New-Object byte[] 2
            $fs = [System.IO.File]::OpenRead($setupExe)
            try { [void]$fs.Read($bytes, 0, 2) } finally { $fs.Close() }
            $isPE = ($bytes[0] -eq 0x4D -and $bytes[1] -eq 0x5A)
            if ($sizeMB -gt 40 -and $isPE) {
                Record-Result "installer.exe_package" "PASS" ("$sizeMB MB, valid MZ/PE header")
            } else {
                Record-Result "installer.exe_package" "FAIL" ("size=$sizeMB MB (need >40 MB), isPE=$isPE")
            }

            # Test silent per-user install into temp dir
            $testInstallDir = Join-Path $env:TEMP ("fluentmpv-inst-" + [guid]::NewGuid().ToString("N"))
            try {
                $instProc = Start-Process -FilePath $setupExe -ArgumentList @(
                    "/SILENT",
                    "/CURRENTUSER",
                    "/SUPPRESSMSGBOXES",
                    "/NORESTART",
                    "/NOICONS",
                    "/DIR=`"$testInstallDir`""
                ) -Wait -PassThru
                if ($instProc.ExitCode -ne 0) {
                    Record-Result "installer.silent_install" "FAIL" "Setup exited with code $($instProc.ExitCode)"
                } else {
                    $mustExist = @(
                        "mpv.exe",
                        "mpv.com",
                        "portable_config\yt-dlp.exe",
                        "portable_config\mpv.conf",
                        "portable_config\input.conf",
                        "portable_config\scripts\material-osc.lua",
                        "portable_config\scripts\thumbfast.lua",
                        "portable_config\scripts\watch-later-periodic.lua",
                        "portable_config\script-opts\material-osc.conf",
                        "portable_config\script-opts\ytdl_hook.conf",
                        "portable_config\fonts\material-osc_icons.otf",
                        "portable_config\fonts\material-osc_google_sans_flex.ttf"
                    )
                    # Check optional bundled ffmpeg binaries if present in vendor/ffmpeg
                    if (Test-Path (Join-Path $Root "vendor\ffmpeg\ffmpeg.exe")) {
                        $mustExist += "portable_config\ffmpeg.exe"
                    }
                    if (Test-Path (Join-Path $Root "vendor\ffmpeg\ffprobe.exe")) {
                        $mustExist += "portable_config\ffprobe.exe"
                    }
                    $missingInstalled = @()
                    foreach ($rel in $mustExist) {
                        if (-not (Test-Path (Join-Path $testInstallDir $rel))) {
                            $missingInstalled += $rel
                        }
                    }
                    # Verify ytdl_hook.conf points to installed yt-dlp.exe
                    $ytdlHookPath = Join-Path $testInstallDir "portable_config\script-opts\ytdl_hook.conf"
                    $ytdlHookOk = $false
                    if (Test-Path $ytdlHookPath) {
                        $ytdlHookText = Get-Content $ytdlHookPath -Raw
                        $expectedYtdl = Join-Path $testInstallDir "portable_config\yt-dlp.exe"
                        $ytdlHookOk = $ytdlHookText -like "*ytdl_path=*$expectedYtdl*"
                    }
                    if ($missingInstalled.Count -eq 0 -and $ytdlHookOk) {
                        Record-Result "installer.silent_install" "PASS" "All $($mustExist.Count) files installed & ytdl_hook.conf configured"
                    } else {
                        $issues = @()
                        if ($missingInstalled.Count -gt 0) { $issues += "missing: " + ($missingInstalled -join ", ") }
                        if (-not $ytdlHookOk) { $issues += "ytdl_hook.conf missing expected ytdl_path" }
                        Record-Result "installer.silent_install" "FAIL" ($issues -join "; ")
                    }
                }
            } finally {
                $uninst = Join-Path $testInstallDir "unins000.exe"
                if (Test-Path $uninst) {
                    Start-Process -FilePath $uninst -ArgumentList "/SILENT", "/SUPPRESSMSGBOXES", "/NORESTART" -Wait | Out-Null
                }
                if (Test-Path $testInstallDir) {
                    Remove-Item -Path $testInstallDir -Recurse -Force -ErrorAction SilentlyContinue
                }
            }
        }
    }
} finally {
    if (Test-Path $tempCfg) {
        Remove-Item -Path $tempCfg -Recurse -Force -ErrorAction SilentlyContinue
    }
}

Write-Host ""
Write-Host ("SUMMARY: PASS={0} FAIL={1} SKIP={2}" -f $script:PassCount, $script:FailCount, $script:SkipCount) -ForegroundColor Cyan
if ($script:FailCount -gt 0) {
    exit 1
}
exit 0
