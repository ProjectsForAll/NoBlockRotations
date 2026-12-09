#Requires -Version 5.1
<#
.SYNOPSIS
  Build NoBlockRotations packs and upload each Minecraft version to Modrinth.

.DESCRIPTION
  Builds dist/NoBlockRotations-<mc>-<pack-version>-<git-hash>.zip via Build-Packs.ps1
  (pack version from pack.properties), then creates one Modrinth version per zip
  (loaders: minecraft) with version_number <mc>-<pack-version>-<git-hash>.

.PARAMETER Token
  Modrinth personal access token (VERSION_CREATE scope).

.PARAMETER ProjectId
  Modrinth project ID or slug (default: dLFXbj4G, slug "noblockrotations").

.PARAMETER VersionType
  release | beta | alpha (default: release).

.PARAMETER Changelog
  Changelog markdown for every uploaded version.

.PARAMETER SkipBuild
  Upload existing dist zips for this pack version and git hash without rebuilding.

.PARAMETER DryRun
  Build (unless -SkipBuild) and print upload payloads; do not call the API.

.PARAMETER McVersion
  Upload a single Minecraft version only (e.g. 1.21.4).

.EXAMPLE
  .\Publish-Modrinth.ps1 -Token $env:MODRINTH_TOKEN

.EXAMPLE
  .\Publish-Modrinth.ps1 -Token $env:MODRINTH_TOKEN -McVersion 26.3 -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string] $Token,

    [string] $ProjectId = 'dLFXbj4G',

    [ValidateSet('release', 'beta', 'alpha')]
    [string] $VersionType = 'release',

    [string] $Changelog = 'Automated upload from git.',

    [switch] $SkipBuild,

    [switch] $DryRun,

    [string] $McVersion
)

$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

$Root = $PSScriptRoot
$DistDir = Join-Path $Root 'dist'
$BuildScript = Join-Path $Root 'Build-Packs.ps1'
$ApiBase = 'https://api.modrinth.com/v2'
$UserAgent = 'ProjectsForAll/NoBlockRotations (https://github.com/ProjectsForAll/NoBlockRotations)'

function Normalize-ModrinthToken {
    param([string] $Raw)

    $t = $Raw.Trim().Trim('"').Trim("'")
    if ($t -match '^(?i)Bearer\s+(.+)$') {
        $t = $Matches[1].Trim()
    }
    if ([string]::IsNullOrWhiteSpace($t)) {
        throw 'Modrinth token is empty after trimming.'
    }
    return $t
}

function Get-ModrinthHeaders {
    param([string] $AuthToken)
    return @{
        'User-Agent'    = $UserAgent
        'Authorization' = $AuthToken
    }
}

function Test-ModrinthAuth {
    param([string] $AuthToken)

    try {
        $user = Invoke-RestMethod -Method Get -Uri "$ApiBase/user" -Headers (Get-ModrinthHeaders -AuthToken $AuthToken)
    } catch {
        $status = $null
        $body = $_.Exception.Message
        if ($_.Exception.Response) {
            $status = [int]$_.Exception.Response.StatusCode
            try {
                $stream = $_.Exception.Response.GetResponseStream()
                $reader = New-Object System.IO.StreamReader($stream)
                $body = $reader.ReadToEnd()
                $reader.Dispose()
            } catch { }
        }

        if ($status -eq 401 -or $status -eq 403 -or $body -match 'unauthorized|Invalid Authentication') {
            throw @"
Modrinth authentication failed$(if ($status) { " (HTTP $status)" }).

$body

Fix:
  1. Create a personal access token at https://modrinth.com/settings/account
  2. Enable at least the VERSION_CREATE scope (missing scopes also return 401)
  3. Pass the raw token only (starts with mrp_) - do not wrap it in Bearer
  4. Example:
       `$env:MODRINTH_TOKEN = 'mrp_...'
       .\Publish-Modrinth.ps1 -Token `$env:MODRINTH_TOKEN -ProjectId YOUR_ID
"@
        }
        throw "Modrinth /user check failed: $body"
    }

    Write-Host "Authenticated as $($user.username) ($($user.id))"
    return $user
}

. (Join-Path $Root 'PackInfo.ps1')

function Get-ModrinthGameVersions {
    $response = Invoke-RestMethod -Method Get -Uri "$ApiBase/tag/game_version" -Headers @{
        'User-Agent' = $UserAgent
    }
    return @($response | ForEach-Object { $_.version })
}

function Resolve-ModrinthGameVersions {
    param(
        [string] $Mc,
        [string[]] $Available
    )

    if ($Available -contains $Mc) {
        return @($Mc)
    }

    # Unreleased targets (e.g. 26.3) may only have snapshot tags on Modrinth.
    $snapshotPattern = '^{0}-snapshot-(\d+)$' -f [regex]::Escape($Mc)
    $snaps = @(
        $Available |
            Where-Object { $_ -match $snapshotPattern } |
            Sort-Object {
                if ($_ -match $snapshotPattern) { [int]$Matches[1] } else { 0 }
            } -Descending
    )
    if ($snaps.Count -gt 0) {
        Write-Warning "Modrinth has no tag '$Mc'; using '$($snaps[0])' for game_versions."
        return @($snaps[0])
    }

    throw "No Modrinth game_versions tag found for Minecraft $Mc."
}

function Get-ZipMcVersion {
    param(
        [string] $FileName,
        [string] $BuildId
    )

    # NoBlockRotations-<mc>-<packVersion>-<gitHash>.zip; BuildId is "<packVersion>-<gitHash>".
    $escaped = [regex]::Escape($BuildId)
    if ($FileName -match "^NoBlockRotations-(.+)-$escaped\.zip$") {
        return $Matches[1]
    }
    return $null
}

function ConvertTo-ModrinthJson {
    param([hashtable] $Data)

    # PowerShell 6+ serializes typed arrays faithfully and has no System.Web.Extensions.
    if ($PSVersionTable.PSVersion.Major -ge 6) {
        return ConvertTo-Json -InputObject $Data -Depth 5 -Compress
    }
    # Windows PowerShell 5.1's ConvertTo-Json collapses single-element arrays.
    Add-Type -AssemblyName System.Web.Extensions
    $serializer = New-Object System.Web.Script.Serialization.JavaScriptSerializer
    $serializer.MaxJsonLength = 2MB
    return $serializer.Serialize($Data)
}

function Publish-PackVersion {
    param(
        [string] $ZipPath,
        [string] $Mc,
        [string] $BuildId,
        [string[]] $GameVersions,
        [bool] $Featured,
        [string] $AuthToken
    )

    $fileName = Split-Path -Leaf $ZipPath
    # <mc>-<packVersion>-<gitHash>: unique per Minecraft target and per commit.
    $versionNumber = "$Mc-$BuildId"
    $name = "NoBlockRotations $versionNumber"

    $data = @{
        name           = $name
        version_number = $versionNumber
        changelog      = $Changelog
        dependencies   = @()
        game_versions  = [string[]]@($GameVersions)
        version_type   = $VersionType
        loaders        = [string[]]@('minecraft')
        featured       = $Featured
        project_id     = $ProjectId
        file_parts     = [string[]]@('file')
        primary_file   = 'file'
    }
    $dataJson = ConvertTo-ModrinthJson -Data $data

    Write-Host "Uploading $fileName -> version_number=$versionNumber game_versions=$($GameVersions -join ', ')"

    if ($DryRun) {
        Write-Host "  [dry-run] $dataJson"
        return
    }

    # Use HttpClient multipart — curl's data=<file syntax breaks under Windows PowerShell.
    Add-Type -AssemblyName System.Net.Http
    $client = $null
    $content = $null
    $fileStream = $null
    $request = $null
    try {
        $client = New-Object System.Net.Http.HttpClient
        $client.Timeout = [TimeSpan]::FromMinutes(5)

        $content = New-Object System.Net.Http.MultipartFormDataContent

        # Modrinth expects the JSON metadata as a plain form field named "data".
        $dataContent = New-Object System.Net.Http.StringContent($dataJson, [System.Text.Encoding]::UTF8)
        $content.Add($dataContent, 'data')

        $fileStream = [System.IO.File]::OpenRead($ZipPath)
        $fileContent = New-Object System.Net.Http.StreamContent($fileStream)
        $fileContent.Headers.ContentType = [System.Net.Http.Headers.MediaTypeHeaderValue]::Parse('application/zip')
        $content.Add($fileContent, 'file', $fileName)

        $request = New-Object System.Net.Http.HttpRequestMessage([System.Net.Http.HttpMethod]::Post, "$ApiBase/version")
        $request.Headers.TryAddWithoutValidation('User-Agent', $UserAgent) | Out-Null
        $request.Headers.TryAddWithoutValidation('Authorization', $AuthToken) | Out-Null
        $request.Content = $content

        $response = $client.SendAsync($request).GetAwaiter().GetResult()
        $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        $status = [int]$response.StatusCode

        if (-not $response.IsSuccessStatusCode) {
            $hint = ''
            if ($status -eq 401 -or $status -eq 403) {
                $hint = @"

Your token can read /user but cannot create versions. On https://modrinth.com/settings/account edit the PAT and enable:
  - VERSION_CREATE (required)
  - VERSION_WRITE (optional, for later edits)
Also confirm you are a member of project $ProjectId with upload permission.
"@
            }
            throw "Modrinth upload failed for $fileName (HTTP $status)`n$body$hint"
        }

        $created = $body | ConvertFrom-Json
        Write-Host "  OK id=$($created.id) https://modrinth.com/project/$ProjectId/version/$($created.id)"
    } finally {
        if ($request) { $request.Dispose() }
        if ($fileStream) { $fileStream.Dispose() }
        if ($content) { $content.Dispose() }
        if ($client) { $client.Dispose() }
    }
}

# ---------------------------------------------------------------------------
# Main
# ---------------------------------------------------------------------------
if (-not (Test-Path $BuildScript)) {
    throw "Build-Packs.ps1 not found at $BuildScript"
}

$Token = Normalize-ModrinthToken -Raw $Token
if ($Token -notmatch '^(?i)mrp_') {
    Write-Warning "Token does not start with 'mrp_'. Modrinth personal access tokens usually look like mrp_...."
}

$packVersion = Get-PackVersion -Root $Root
$gitHash = Get-GitHash -Root $Root
$buildId = "$packVersion-$gitHash"
Write-Host "Pack version: $packVersion (git $gitHash)"
Write-Host "Project: $ProjectId"
if ($DryRun) {
    Write-Host 'Dry run enabled - no uploads will be sent.'
} else {
    # Only builds of a committed tree are released, so every Modrinth version
    # maps to an exact commit.
    if ($gitHash -like '*-dirty') {
        throw 'Working tree has uncommitted changes; commit them before publishing. (git status --short lists them.)'
    }
    # Fail fast on bad/insufficient tokens before spending time building.
    [void](Test-ModrinthAuth -AuthToken $Token)
}

if (-not $SkipBuild) {
    $buildArgs = @{
        PackVersion = $packVersion
        GitHash     = $gitHash
    }
    if ($McVersion) { $buildArgs['McVersion'] = $McVersion }
    Write-Host "Building packs..."
    & $BuildScript @buildArgs
} else {
    Write-Host 'Skipping build (-SkipBuild).'
}

if (-not (Test-Path $DistDir)) {
    throw "dist/ not found. Run without -SkipBuild first."
}

$zips = @(
    Get-ChildItem -LiteralPath $DistDir -Filter "NoBlockRotations-*-$buildId.zip" -File |
        Sort-Object Name
)
if ($McVersion) {
    $zips = @($zips | Where-Object { (Get-ZipMcVersion -FileName $_.Name -BuildId $buildId) -eq $McVersion })
}
if ($zips.Count -eq 0) {
    throw "No zips found in dist/ for build '$buildId'."
}

$availableGameVersions = Get-ModrinthGameVersions
$newestMc = Get-ZipMcVersion -FileName $zips[-1].Name -BuildId $buildId

foreach ($zip in $zips) {
    $mc = Get-ZipMcVersion -FileName $zip.Name -BuildId $buildId
    if (-not $mc) {
        Write-Warning "Skipping unrecognized zip name: $($zip.Name)"
        continue
    }

    $gameVersions = Resolve-ModrinthGameVersions -Mc $mc -Available $availableGameVersions
    $featured = ($mc -eq $newestMc)

    Publish-PackVersion `
        -ZipPath $zip.FullName `
        -Mc $mc `
        -BuildId $buildId `
        -GameVersions $gameVersions `
        -Featured $featured `
        -AuthToken $Token
}

Write-Host "Finished. Uploaded $($zips.Count) version(s) for build $buildId."
