#Requires -Version 5.1
<#
.SYNOPSIS
  Generate per-Minecraft-version NoBlockRotations packs and zip them for in-game import.

.DESCRIPTION
  Writes packs/<mc-version>/ with the fixed blockstates for that version (copied from
  blockstates/, see Update-Blockstates.ps1) + pack.mcmeta, then creates
  dist/NoBlockRotations-<mc-version>-<pack-version>-<git-hash>.zip with pack.mcmeta at
  the zip root (required for Minecraft resource pack import). The pack version is read
  from pack.properties; the hash is the short git commit hash.

.PARAMETER PackVersion
  Override the pack version from pack.properties (e.g. 1.0.1).

.PARAMETER GitHash
  Override the git hash part of the file name (default: current short commit hash).

.PARAMETER SkipZip
  Only regenerate packs/, do not write dist/*.zip.

.PARAMETER McVersion
  Build a single Minecraft version (e.g. 1.21.4). Default: all.

.EXAMPLE
  .\Build-Packs.ps1

.EXAMPLE
  .\Build-Packs.ps1 -McVersion 26.3

.EXAMPLE
  .\Build-Packs.ps1 -PackVersion 1.0.1 -SkipZip
#>
[CmdletBinding()]
param(
    [string] $PackVersion,
    [string] $GitHash,
    [switch] $SkipZip,
    [string] $McVersion
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root = $PSScriptRoot
$PacksDir = Join-Path $Root 'packs'
$DistDir = Join-Path $Root 'dist'
$PackPng = Join-Path $Root 'pack.png'

. (Join-Path $Root 'PackInfo.ps1')

if (-not $PackVersion) { $PackVersion = Get-PackVersion -Root $Root }
if (-not $GitHash) { $GitHash = Get-GitHash -Root $Root }
if (-not (Test-Path $PackPng)) { throw "pack.png missing at $PackPng" }

$Versions = Get-McVersions

function New-PackMcmeta {
    param(
        [string] $Mc,
        $Format,
        [bool] $NewMeta
    )
    $desc = "NoBlockRotations for Minecraft $Mc - base coordinates leaked no more!"
    if ($NewMeta) {
        # 1.21.9+ / format 65+: min_format + max_format. These accept an integer or a
        # [major, minor] array, never a float. A bare integer min means <major>.0 and a
        # bare integer max means any <major>.x, so one integer covers the whole major.
        $fmtJson = "$([int]$Format)"
        return $(@"
{
  "pack": {
    "description": "$desc",
    "min_format": $fmtJson,
    "max_format": $fmtJson
  }
}
"@)
    }

    $fmtInt = [int][math]::Floor([double]$Format)
    return $(@"
{
  "pack": {
    "pack_format": $fmtInt,
    "description": "$desc"
  }
}
"@)
}

function Write-Utf8NoBom {
    param([string] $Path, [string] $Content)
    $dir = Split-Path -Parent $Path
    if (-not (Test-Path $dir)) {
        New-Item -ItemType Directory -Path $dir -Force | Out-Null
    }
    # Output is always LF, whatever line endings this script was checked out
    # with, so rebuilding the tracked NoBlockRotations/ copy leaves git clean.
    $Content = $Content -replace "`r`n", "`n"
    $utf8 = New-Object System.Text.UTF8Encoding $false
    [System.IO.File]::WriteAllText($Path, $Content, $utf8)
}

function Build-Pack {
    param([hashtable] $V)

    $mc = $V.Mc
    $packRoot = Join-Path $PacksDir $mc
    $states = Join-Path $packRoot 'assets\minecraft\blockstates'

    if (Test-Path $packRoot) {
        Remove-Item -LiteralPath $packRoot -Recurse -Force
    }
    New-Item -ItemType Directory -Path $states -Force | Out-Null

    $newMeta = $V.ContainsKey('NewMeta') -and [bool]$V['NewMeta']
    $meta = New-PackMcmeta -Mc $mc -Format $V.Format -NewMeta $newMeta
    Write-Utf8NoBom -Path (Join-Path $packRoot 'pack.mcmeta') -Content $meta
    Copy-Item -LiteralPath $PackPng -Destination (Join-Path $packRoot 'pack.png') -Force

    $source = Get-BlockstatesDir -Root $Root -Mc $mc
    Copy-Item -Path (Join-Path $source '*.json') -Destination $states -Force

    return $packRoot
}

function Compress-PackZip {
    param(
        [string] $PackRoot,
        [string] $ZipPath
    )

    Add-Type -AssemblyName System.IO.Compression
    Add-Type -AssemblyName System.IO.Compression.FileSystem

    if (Test-Path $ZipPath) {
        Remove-Item -LiteralPath $ZipPath -Force
    }
    $zipDir = Split-Path -Parent $ZipPath
    if (-not (Test-Path $zipDir)) {
        New-Item -ItemType Directory -Path $zipDir -Force | Out-Null
    }

    # ZipFile.CreateFromDirectory can embed backslashes on Windows; write entries manually.
    $zip = [System.IO.Compression.ZipFile]::Open($ZipPath, [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        $files = Get-ChildItem -LiteralPath $PackRoot -Recurse -File
        foreach ($file in $files) {
            $relative = $file.FullName.Substring($PackRoot.Length).TrimStart('\', '/')
            $entryName = $relative.Replace('\', '/')
            [void][System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $zip,
                $file.FullName,
                $entryName,
                [System.IO.Compression.CompressionLevel]::Optimal
            )
        }
    } finally {
        $zip.Dispose()
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
$targets = $Versions
if ($McVersion) {
    $targets = @($Versions | Where-Object { $_.Mc -eq $McVersion })
    if ($targets.Count -eq 0) {
        throw "Unknown McVersion '$McVersion'. Valid: $($Versions.Mc -join ', ')"
    }
}

Write-Host "Building NoBlockRotations $PackVersion-$GitHash for $($targets.Count) Minecraft version(s)..."

if (-not (Test-Path $PacksDir)) {
    New-Item -ItemType Directory -Path $PacksDir -Force | Out-Null
}

$built = @()
foreach ($v in $targets) {
    Write-Host "  pack $($v.Mc) (format $($v.Format))"
    $packRoot = Build-Pack -V $v
    $built += [pscustomobject]@{ Mc = $v.Mc; Path = $packRoot }
}

if (-not $SkipZip) {
    if (-not (Test-Path $DistDir)) {
        New-Item -ItemType Directory -Path $DistDir -Force | Out-Null
    }

    # Remove stale zips for versions we just built
    foreach ($b in $built) {
        $zipName = "NoBlockRotations-$($b.Mc)-$PackVersion-$GitHash.zip"
        $zipPath = Join-Path $DistDir $zipName
        Write-Host "  zip  $zipName"
        Compress-PackZip -PackRoot $b.Path -ZipPath $zipPath
    }
}

# Refresh convenience "latest" folder (highest Mc in this build)
$latest = $built[-1]
$latestDir = Join-Path $Root 'NoBlockRotations'
if (Test-Path $latestDir) {
    Get-ChildItem -LiteralPath $latestDir -Force | Remove-Item -Recurse -Force -ErrorAction SilentlyContinue
} else {
    New-Item -ItemType Directory -Path $latestDir -Force | Out-Null
}
Copy-Item -Path (Join-Path $latest.Path '*') -Destination $latestDir -Recurse -Force
Write-Host "Latest convenience copy: NoBlockRotations/ <- $($latest.Mc)"

Write-Host "Done. Packs: $PacksDir"
if (-not $SkipZip) { Write-Host "Zips:  $DistDir" }
