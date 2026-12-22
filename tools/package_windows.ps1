# Exports the app as a ready-to-run Windows folder and zip in dist/.
# Build the extension first, including its template_release build (see README). Needs Godot's
# export templates for the same version.
#   powershell -ExecutionPolicy Bypass -File tools\package_windows.ps1 -Godot C:\path\Godot_console.exe
param([Parameter(Mandatory)][string]$Godot)
$ErrorActionPreference = 'Stop'
$repo = Split-Path $PSScriptRoot
$dist = Join-Path $repo 'dist'
$app = Join-Path $dist 'ProjectionMapper'
$exe = Join-Path $app 'ProjectionMapper.exe'
$zip = Join-Path $dist 'ProjectionMapper-windows.zip'

$bin = Join-Path $repo 'godot\bin'
foreach ($need in 'libprojection_core.release.dll', 'opencv_world*.dll', 'opencv_videoio_ffmpeg*.dll') {
    if (-not (Test-Path (Join-Path $bin $need))) { throw "Missing godot\bin\$need. Build the extension first." }
}

# Keep a .env someone filled in next to the app; everything else is rebuilt.
$savedEnv = $null
if (Test-Path "$app\.env") { $savedEnv = [IO.File]::ReadAllBytes("$app\.env") }
if (Test-Path $app) { Remove-Item $app -Recurse -Force }
if (Test-Path $zip) { Remove-Item $zip -Force }
New-Item -ItemType Directory -Force $app | Out-Null

try {
    # cmd keeps Godot's stderr from being turned into PowerShell errors.
    $log = cmd /c "`"$Godot`" --headless --path `"$repo\godot`" --export-release `"Windows Desktop`" `"$exe`" 2>&1"
    $code = $LASTEXITCODE
    $log | Write-Host
    # On GitHub's Windows runners the editor can crash while shutting down after a complete export.
    # Accept that only when the pack was fully written; run the exe afterwards to prove it works.
    $packed = [bool]($log -match 'DONE.*savepack')
    if ($code -ne 0 -and $packed -and (Test-Path $exe)) {
        Write-Warning "Godot exited with $code after finishing the export. Test the exe before using it."
        $code = 0
    }
    if ($code -ne 0 -or -not (Test-Path $exe)) {
        $lines = @($log | Where-Object { $_ -match '\S' -and $_ -notmatch 'no debug info in PE/COFF' })
        $crash = [array]::FindIndex([string[]]$lines, [Predicate[string]]{ param($l) $l -match 'CrashHandler|Program crashed|BACKTRACE' })
        $show = if ($crash -ge 0) { $lines[[math]::Max(0, $crash - 12)..[math]::Min($lines.Count - 1, $crash + 8)] } else { $lines | Select-Object -Last 15 }
        throw "Godot export failed (exit $code, exe written: $(Test-Path $exe)). Are the export templates installed?`n$($show -join "`n")"
    }
    # Godot copies the release extension itself; the debug one doesn't belong in a release.
    Copy-Item "$bin\*.dll" $app -Exclude 'opencv_world*d.dll', 'libprojection_core.dll'
    Copy-Item "$repo\.env.example" $app

    # OpenCV needs the Visual C++ runtime, which a clean PC may not have.
    $vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
    $vs = & $vswhere -latest -products * -property installationPath
    $crt = Get-ChildItem "$vs\VC\Redist\MSVC\*\x64\Microsoft.VC*.CRT" -Directory | Sort-Object FullName | Select-Object -Last 1
    if (-not $crt) { throw 'Visual C++ runtime files not found in the Visual Studio install.' }
    Copy-Item "$($crt.FullName)\*.dll" $app

    # Zip before any saved .env goes back, so a key can't end up in the zip.
    if (Test-Path "$app\.env") { throw 'Unexpected .env in the app folder.' }
    Compress-Archive $app $zip
} finally {
    if ($savedEnv -and (Test-Path $app)) { [IO.File]::WriteAllBytes("$app\.env", $savedEnv) }
}
'{0}  {1:N0} MB' -f $zip, ((Get-Item $zip).Length / 1MB)
