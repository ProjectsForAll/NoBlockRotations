#Requires -Version 5.1
<#
.SYNOPSIS
  Regenerate blockstates/ from the vanilla Minecraft client jars.

.DESCRIPTION
  Downloads the client jar of every version in PackInfo.ps1's Get-McVersions from
  Mojang and finds every block whose blockstate picks randomly between several
  models or rotations. Each random list is reduced to its first entry, so the
  block looks the same at every position. A folder blockstates/<mc-version>/ is
  written only when the files differ from the previous version's.

  Nothing in blockstates/ is touched until every version has been processed.

.PARAMETER DryRun
  Print the affected blocks per version without writing anything.

.EXAMPLE
  .\Update-Blockstates.ps1

.EXAMPLE
  .\Update-Blockstates.ps1 -DryRun
#>
[CmdletBinding()]
param(
    [switch] $DryRun
)

$ErrorActionPreference = 'Stop'
# The progress bar makes Invoke-WebRequest very slow in Windows PowerShell 5.1.
$ProgressPreference = 'SilentlyContinue'
Set-StrictMode -Version Latest

Add-Type -AssemblyName System.IO.Compression
Add-Type -AssemblyName System.IO.Compression.FileSystem

$Root = $PSScriptRoot
$StatesDir = Join-Path $Root 'blockstates'
$ManifestUrl = 'https://piston-meta.mojang.com/mc/game/version_manifest_v2.json'
$Prefix = 'assets/minecraft/blockstates/'
# ConvertFrom-Json rejects empty property names, which vanilla uses for blocks
# without properties, so they carry this name while parsed.
$EmptyKey = '__empty__'

. (Join-Path $Root 'PackInfo.ps1')

function Select-FirstModel {
    # Reduces the model list held by a property to its first entry. Returns
    # whether the property held a random choice.
    param($Property)

    if ($Property.Value -isnot [array] -or $Property.Value.Count -lt 2) { return $false }
    $first = $Property.Value[0]
    # A weight only means something inside a list.
    $first.PSObject.Properties.Remove('weight')
    $Property.Value = $first
    return $true
}

function Get-FixedBlockstate {
    # Returns the blockstate JSON without random choices, or $null when the
    # vanilla file has none.
    param([string] $Json)

    $state = $Json -replace '""\s*:', "`"$EmptyKey`":" | ConvertFrom-Json
    $changed = $false
    if ($state.PSObject.Properties['variants']) {
        foreach ($variant in $state.variants.PSObject.Properties) {
            if (Select-FirstModel -Property $variant) { $changed = $true }
        }
    }
    if ($state.PSObject.Properties['multipart']) {
        foreach ($part in $state.multipart) {
            if (Select-FirstModel -Property $part.PSObject.Properties['apply']) { $changed = $true }
        }
    }
    if (-not $changed) { return $null }
    return (ConvertTo-Json -InputObject $state -Depth 20 -Compress).Replace("`"$EmptyKey`":", '"":')
}

function Get-FixedBlockstates {
    param([string] $JarPath)

    $result = [ordered]@{}
    $zip = [System.IO.Compression.ZipFile]::OpenRead($JarPath)
    try {
        $entries = $zip.Entries |
            Where-Object { $_.FullName.StartsWith($Prefix) -and $_.FullName.EndsWith('.json') } |
            Sort-Object FullName
        foreach ($entry in $entries) {
            $reader = New-Object System.IO.StreamReader($entry.Open())
            try { $json = $reader.ReadToEnd() } finally { $reader.Dispose() }
            $fixed = Get-FixedBlockstate -Json $json
            if ($fixed) { $result[$entry.Name] = $fixed }
        }
    } finally {
        $zip.Dispose()
    }
    return $result
}

$manifest = Invoke-RestMethod -Uri $ManifestUrl
$folders = [ordered]@{}
$previous = $null

foreach ($v in Get-McVersions) {
    $mc = $v.Mc
    $listed = $manifest.versions | Where-Object { $_.id -eq $mc }
    if (-not $listed) { throw "Minecraft $mc is not in Mojang's version manifest." }
    $client = (Invoke-RestMethod -Uri $listed.url).downloads.client

    $jar = Join-Path ([System.IO.Path]::GetTempPath()) "nbr-$([guid]::NewGuid()).jar"
    try {
        Invoke-WebRequest -Uri $client.url -OutFile $jar -UseBasicParsing
        if ((Get-FileHash -LiteralPath $jar -Algorithm SHA1).Hash -ne $client.sha1) {
            throw "Client jar for $mc does not match Mojang's checksum."
        }
        $states = Get-FixedBlockstates -JarPath $jar
    } finally {
        if (Test-Path -LiteralPath $jar) { Remove-Item -LiteralPath $jar -Force }
    }
    if ($states.Count -eq 0) { throw "No random blockstates found in Minecraft $mc." }

    $signature = ($states.GetEnumerator() | ForEach-Object { "$($_.Key)=$($_.Value)" }) -join "`n"
    if ($signature -ceq $previous) {
        Write-Host "  $mc same as previous ($($states.Count) blocks)"
    } else {
        Write-Host "  $mc $($states.Count) blocks: $(($states.Keys -replace '\.json$', '') -join ', ')"
        $folders[$mc] = $states
        $previous = $signature
    }
}

if ($DryRun) {
    Write-Host 'Dry run: nothing written.'
    return
}

if (Test-Path -LiteralPath $StatesDir) { Remove-Item -LiteralPath $StatesDir -Recurse -Force }
$utf8 = New-Object System.Text.UTF8Encoding $false
foreach ($mc in $folders.Keys) {
    $dir = Join-Path $StatesDir $mc
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
    foreach ($file in $folders[$mc].GetEnumerator()) {
        [System.IO.File]::WriteAllText((Join-Path $dir $file.Key), "$($file.Value)`n", $utf8)
    }
}
Write-Host "Done. Wrote $($folders.Count) folder(s) to $StatesDir"
