<#
.SYNOPSIS
    Build a bootable Clonezilla Live (BIOS + UEFI) ISO with local repo modifications.

.DESCRIPTION
    Uses Docker or Podman to unpack an official Clonezilla Live ISO, install all scripts
    and live-boot hooks from this repository into filesystem.squashfs, and rebuild a
    hybrid bootable ISO ready for Rufus / USB / VM.

.EXAMPLE
    .\build-iso\build.ps1
    (Auto-detects the single .iso placed inside build-iso\base\)

.EXAMPLE
    .\build-iso\build.ps1 -BaseIso "C:\Users\Downloads\clonezilla-live-3.2.0-amd64.iso" -Fast -ExportSquashfs
#>
[CmdletBinding()]
param(
    [string]$BaseIso = "",
    [string]$OutIso = "",
    [ValidateSet("xz", "zstd", "gzip")]
    [string]$Compression = "xz",
    [switch]$Fast,
    [switch]$ExportSquashfs,
    [string]$VolumeLabel = "",
    [ValidateSet("auto", "docker", "podman")]
    [string]$Engine = "auto",
    [switch]$SkipSyntaxCheck,
    [switch]$NoCache
)

$ErrorActionPreference = "Stop"

$BuildIsoDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot    = Split-Path -Parent $BuildIsoDir
$BaseDir     = Join-Path $BuildIsoDir "base"
$OutDir      = Join-Path $BuildIsoDir "out"
$OverlayDir  = Join-Path $BuildIsoDir "iso-overlay"
$ImageName   = "sidekick-iso-builder:latest"

if ($Fast) {
    $Compression = "zstd"
}

if (-not (Test-Path $BaseDir))    { New-Item -ItemType Directory -Path $BaseDir    | Out-Null }
if (-not (Test-Path $OutDir))     { New-Item -ItemType Directory -Path $OutDir     | Out-Null }
if (-not (Test-Path $OverlayDir)) { New-Item -ItemType Directory -Path $OverlayDir | Out-Null }

# 1. Detect container engine (Docker or Podman)
function Test-EngineReady([string]$Cmd) {
    $found = Get-Command $Cmd -ErrorAction SilentlyContinue
    if (-not $found) { return $false }
    try {
        & $Cmd info *> $null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    }
}

$SelectedEngine = ""
if ($Engine -eq "auto") {
    if (Test-EngineReady "docker") {
        $SelectedEngine = "docker"
    } elseif (Test-EngineReady "podman") {
        $SelectedEngine = "podman"
    } else {
        Write-Host ""
        Write-Host "[ERROR] Docker maupun Podman belum berjalan!" -ForegroundColor Red
        Write-Host "Silakan jalankan salah satu terlebih dahulu:" -ForegroundColor Yellow
        Write-Host "  1) Buka aplikasi Docker Desktop dan tunggu sampai status 'Engine running'"
        Write-Host "  2) ATAU jalankan di terminal:  podman machine start"
        Write-Host ""
        exit 1
    }
} else {
    if (-not (Test-EngineReady $Engine)) {
        Write-Host "[ERROR] Container engine '$Engine' tidak tersedia atau belum berjalan." -ForegroundColor Red
        exit 1
    }
    $SelectedEngine = $Engine
}

Write-Host "[build.ps1] Container engine : $SelectedEngine" -ForegroundColor Cyan

# 2. Locate base Clonezilla Live ISO
if ([string]::IsNullOrWhiteSpace($BaseIso)) {
    $isoFiles = @(Get-ChildItem -Path $BaseDir -Filter "*.iso" -File -ErrorAction SilentlyContinue)
    if ($isoFiles.Count -eq 0) {
        Write-Host ""
        Write-Host "[ERROR] Tidak ditemukan file ISO base di: $BaseDir" -ForegroundColor Red
        Write-Host "Cara pakai:" -ForegroundColor Yellow
        Write-Host "  1) Taruh 1 file ISO Clonezilla Live resmi ke folder: $BaseDir"
        Write-Host "     lalu jalankan: .\build-iso\build.ps1"
        Write-Host "  2) ATAU langsung sebutkan path ISO-nya:"
        Write-Host '     .\build-iso\build.ps1 -BaseIso "D:\path\ke\clonezilla-live-xxx.iso"'
        Write-Host ""
        exit 1
    } elseif ($isoFiles.Count -gt 1) {
        Write-Host "[ERROR] Ada lebih dari 1 file .iso di $BaseDir. Pilih salah satu dengan -BaseIso:" -ForegroundColor Red
        foreach ($f in $isoFiles) {
            Write-Host "  - $($f.FullName)"
        }
        exit 1
    }
    $BaseIso = $isoFiles[0].FullName
}

if (-not (Test-Path $BaseIso -PathType Leaf)) {
    Write-Host "[ERROR] File BaseIso tidak ditemukan: $BaseIso" -ForegroundColor Red
    exit 1
}

$BaseIsoResolved = (Resolve-Path $BaseIso).Path
$BaseIsoDir      = Split-Path -Parent $BaseIsoResolved
$BaseIsoName     = Split-Path -Leaf $BaseIsoResolved

# 3. Resolve output ISO path
if ([string]::IsNullOrWhiteSpace($OutIso)) {
    $stamp   = Get-Date -Format "yyyyMMdd-HHmm"
    $OutIso  = Join-Path $OutDir "sidekick-clonezilla-$stamp.iso"
}

$OutIsoDir  = Split-Path -Parent $OutIso
$OutIsoName = Split-Path -Leaf $OutIso
if ([string]::IsNullOrWhiteSpace($OutIsoDir)) {
    $OutIsoDir = $OutDir
}
if (-not (Test-Path $OutIsoDir)) {
    New-Item -ItemType Directory -Path $OutIsoDir | Out-Null
}
$OutIsoDirResolved = (Resolve-Path $OutIsoDir).Path

Write-Host "[build.ps1] Base ISO         : $BaseIsoResolved" -ForegroundColor Cyan
Write-Host "[build.ps1] Output ISO       : $(Join-Path $OutIsoDirResolved $OutIsoName)" -ForegroundColor Cyan
Write-Host "[build.ps1] Compression      : $Compression" -ForegroundColor Cyan

# 4. Build (or reuse cached) builder image
Write-Host "[build.ps1] Memastikan builder image '$ImageName' siap..." -ForegroundColor Green
$buildArgs = @("build", "-t", $ImageName)
if ($NoCache) {
    $buildArgs += "--no-cache"
}
$buildArgs += $BuildIsoDir

& $SelectedEngine @buildArgs
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] Gagal membuat builder image." -ForegroundColor Red
    exit $LASTEXITCODE
}

# 5. Run ISO repack inside Linux container
$exportSqfsStr = if ($ExportSquashfs) { "yes" } else { "no" }
$skipSyntaxStr = if ($SkipSyntaxCheck) { "yes" } else { "no" }

$runArgs = @(
    "run", "--rm",
    "-v", "${RepoRoot}:/src:ro",
    "-v", "${BaseIsoDir}:/base:ro",
    "-v", "${OutIsoDirResolved}:/out",
    "-v", "${OverlayDir}:/overlay:ro",
    "-e", "BASE_ISO=/base/$BaseIsoName",
    "-e", "OUT_ISO=/out/$OutIsoName",
    "-e", "COMPRESSION=$Compression",
    "-e", "EXPORT_SQUASHFS=$exportSqfsStr",
    "-e", "VOLID=$VolumeLabel",
    "-e", "SKIP_SYNTAX_CHECK=$skipSyntaxStr",
    $ImageName
)

Write-Host "[build.ps1] Menjalankan proses build ISO..." -ForegroundColor Green
& $SelectedEngine @runArgs
if ($LASTEXITCODE -ne 0) {
    Write-Host "[ERROR] Proses build ISO gagal (exit code $LASTEXITCODE)." -ForegroundColor Red
    exit $LASTEXITCODE
}

Write-Host ""
Write-Host "[DONE] ISO siap di-Rufus atau diuji di VM:" -ForegroundColor Green
Write-Host "       $(Join-Path $OutIsoDirResolved $OutIsoName)" -ForegroundColor White
if ($ExportSquashfs) {
    Write-Host "       $(Join-Path $OutIsoDirResolved 'filesystem.squashfs')" -ForegroundColor White
}
