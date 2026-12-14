<#
.SYNOPSIS
  Captures the Microsoft Store screenshots (1920x1080, en + vi) of AI Disk Keeper against a throwaway profile.

.DESCRIPTION
  For every language and shot it (1) rebuilds a fixture profile from tests/fixtures/store-home/files.json under
  $WorkDir, (2) starts the app with USERPROFILE/APPDATA/LOCALAPPDATA/TEMP pointing at it and ADK_LANG,
  ADK_THEME and ADK_SHOT set, (3) waits for the app to write the ADK_SHOT_READY file, (4) saves a screen
  capture and (5) stops only the process it started. Nothing outside $WorkDir is touched; the history shot moves
  fixture files to the Recycle Bin through the app's normal cleanup. Run on a disposable machine (CI runner or VM).

.PARAMETER AppExe   Path to DiskKeeperApp.exe (a published, self-contained build).
.PARAMETER OutDir   Where the PNGs go (<lang>/<NN>-<shot>.png).
.PARAMETER Shots    Shot names, in order.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)] [string] $AppExe,
    [Parameter(Mandatory)] [string] $OutDir,
    [string] $WorkDir = (Join-Path $env:SystemDrive 'adk-shots'),
    [string[]] $Languages = @('en', 'vi'),
    [string] $Theme = 'light',
    [string[]] $Shots = @('firstrun', 'results', 'legend', 'detail', 'preview', 'history'),
    [int] $Width = 1920,
    [int] $Height = 1080,
    [int] $TimeoutSeconds = 150
)
$ErrorActionPreference = 'Stop'
$WorkDir = [IO.Path]::GetFullPath($WorkDir)
$OutDir = [IO.Path]::GetFullPath($OutDir)
$AppExe = [IO.Path]::GetFullPath($AppExe)
Add-Type -AssemblyName System.Drawing, System.Windows.Forms

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AdkDisplay {
  [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Ansi)]
  public struct DEVMODE {
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmDeviceName;
    public short dmSpecVersion, dmDriverVersion, dmSize, dmDriverExtra;
    public int dmFields;
    public int dmPositionX, dmPositionY, dmDisplayOrientation, dmDisplayFixedOutput;
    public short dmColor, dmDuplex, dmYResolution, dmTTOption, dmCollate;
    [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 32)] public string dmFormName;
    public short dmLogPixels;
    public int dmBitsPerPel, dmPelsWidth, dmPelsHeight, dmDisplayFlags, dmDisplayFrequency;
    public int dmICMMethod, dmICMIntent, dmMediaType, dmDitherType, dmReserved1, dmReserved2, dmPanningWidth, dmPanningHeight;
  }
  [DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern int EnumDisplaySettings(string dev, int mode, ref DEVMODE dm);
  [DllImport("user32.dll", CharSet = CharSet.Ansi)] public static extern int ChangeDisplaySettings(ref DEVMODE dm, int flags);
  public static int Set(int w, int h) {
    DEVMODE dm = new DEVMODE(); dm.dmSize = (short)Marshal.SizeOf(typeof(DEVMODE));
    if (EnumDisplaySettings(null, -1, ref dm) == 0) return -100;
    dm.dmPelsWidth = w; dm.dmPelsHeight = h; dm.dmFields = 0x80000 | 0x100000;
    return ChangeDisplaySettings(ref dm, 0);
  }
}
'@

$repoRoot = Resolve-Path (Join-Path $PSScriptRoot '..\..\..')
$manifestPath = Join-Path $repoRoot 'windows\tests\fixtures\store-home\files.json'
$manifest = Get-Content -Raw $manifestPath | ConvertFrom-Json

$screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
Write-Host "Screen is $($screen.Width)x$($screen.Height); wanted ${Width}x${Height}."
if ($screen.Width -ne $Width -or $screen.Height -ne $Height) {
    $rc = [AdkDisplay]::Set($Width, $Height)
    Start-Sleep -Seconds 2
    $screen = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds
    Write-Host "ChangeDisplaySettings returned $rc; screen is now $($screen.Width)x$($screen.Height)."
}
if ($screen.Width -lt $Width -or $screen.Height -lt $Height) {
    throw "The display is $($screen.Width)x$($screen.Height), smaller than ${Width}x${Height}; cannot capture full-size shots."
}

$MarkerName = '.adk-screenshot-fixture'

# Never delete a folder unless it carries the marker this script wrote; refuse otherwise.
function Remove-Fixture([string] $root) {
    if (-not (Test-Path $root)) { return }
    if (-not (Test-Path (Join-Path $root $MarkerName))) {
        throw "Refusing to delete '$root': it exists but has no $MarkerName marker (not a fixture this script created)."
    }
    Remove-Item -Recurse -Force $root
}

function New-Fixture([string] $root) {
    Remove-Fixture $root
    New-Item -ItemType Directory -Force $root | Out-Null
    Set-Content -Path (Join-Path $root $MarkerName) -Value 'AI Disk Keeper screenshot fixture; safe to delete'
    foreach ($f in $manifest.files) {
        $full = Join-Path $root ($f.path -replace '/', '\')
        New-Item -ItemType Directory -Force (Split-Path $full) | Out-Null
        & fsutil file createnew $full ([int64]$f.mb * 1MB) | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "fsutil failed for $full" }
        $age = if ($null -ne $f.ageDays) { [int]$f.ageDays } else { 45 }
        if ($age -gt 0) {
            $when = (Get-Date).AddDays(-$age)
            $item = Get-Item $full
            $item.CreationTime = $when; $item.LastWriteTime = $when; $item.LastAccessTime = $when
            # Back-date the folders between the file and the profile root too (deepest first).
            $dir = $item.Directory
            while ($dir -and $dir.FullName.Length -gt $root.Length) {
                $dir.CreationTime = $when; $dir.LastWriteTime = $when; $dir.LastAccessTime = $when
                $dir = $dir.Parent
            }
        }
    }
    New-Item -ItemType Directory -Force (Join-Path $root 'AppData\Local\Temp') | Out-Null
    New-Item -ItemType Directory -Force (Join-Path $root 'AppData\Local\AIDiskKeeper') | Out-Null
}

New-Item -ItemType Directory -Force $OutDir | Out-Null
$index = 0
foreach ($shot in $Shots) {
    $index++
    foreach ($lang in $Languages) {
        $profile = Join-Path $WorkDir "dev"   # one short, neutral profile path shows in every screenshot
        New-Fixture $profile
        $local = Join-Path $profile 'AppData\Local'
        # Every shot except the first-run panel starts as a returning user.
        if ($shot -ne 'firstrun') {
            Set-Content -Path (Join-Path $local 'AIDiskKeeper\settings.json') -Value '{ "FirstRunCompleted": true }'
        }
        $ready = Join-Path $profile '.adk-ready.txt'   # must stay inside the fake profile; the app refuses otherwise

        $psi = New-Object System.Diagnostics.ProcessStartInfo $AppExe
        $psi.UseShellExecute = $false
        $psi.WorkingDirectory = Split-Path $AppExe
        $vars = @{
            USERPROFILE = $profile; APPDATA = Join-Path $profile 'AppData\Roaming'; LOCALAPPDATA = $local
            TEMP = Join-Path $local 'Temp'; TMP = Join-Path $local 'Temp'
            ADK_LANG = $lang; ADK_THEME = $Theme; ADK_SHOT = $shot; ADK_SHOT_READY = $ready
        }
        foreach ($k in $vars.Keys) { $psi.Environment[$k] = $vars[$k] }
        $proc = [System.Diagnostics.Process]::Start($psi)
        try {
            $deadline = (Get-Date).AddSeconds($TimeoutSeconds)
            while (-not (Test-Path $ready)) {
                if ($proc.HasExited) {
                    if (Test-Path "$ready.crash") { Write-Host (Get-Content -Raw "$ready.crash") }
                    Get-WinEvent -FilterHashtable @{ LogName = 'Application'; StartTime = (Get-Date).AddMinutes(-3) } -ErrorAction SilentlyContinue |
                        Where-Object { $_.Message -match 'DiskKeeperApp' } | Select-Object -First 3 |
                        ForEach-Object { Write-Host "event: $($_.Message)" }
                    throw "app exited early (code $($proc.ExitCode)) during $lang/$shot"
                }
                if ((Get-Date) -gt $deadline) { throw "timed out waiting for $lang/$shot" }
                Start-Sleep -Milliseconds 500
            }
            $status = (Get-Content -Raw $ready).Trim()
            if ($status -notlike 'ok *') { throw "driver failed for $lang/$shot : $status" }
            Start-Sleep -Seconds 1

            $dir = Join-Path $OutDir $lang
            New-Item -ItemType Directory -Force $dir | Out-Null
            $file = Join-Path $dir ('{0:D2}-{1}.png' -f $index, $shot)
            $bmp = New-Object System.Drawing.Bitmap $Width, $Height
            $g = [System.Drawing.Graphics]::FromImage($bmp)
            $g.CopyFromScreen(0, 0, 0, 0, $bmp.Size)
            $g.Dispose(); $bmp.Save($file, [System.Drawing.Imaging.ImageFormat]::Png); $bmp.Dispose()
            Write-Host "captured $file"
        }
        finally {
            if (-not $proc.HasExited) { Stop-Process -Id $proc.Id -Force }
            Start-Sleep -Seconds 1
            # Free the fixture (about 2.7 GB) before the next shot.
            Remove-Fixture $profile
        }
    }
}
Write-Host "Done: $($Shots.Count * $Languages.Count) screenshots in $OutDir"
