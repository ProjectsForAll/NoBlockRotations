#Requires -Version 5.1
<#
.SYNOPSIS
  Shared helpers: Minecraft version matrix, blockstate lookup, pack version, git hash. Dot-source this file.

.DESCRIPTION
  Release artifacts are named <mc-version>-<pack-version>-<git-hash>, e.g.
  26.3-1.0.0-abc1234. The pack version comes from pack.properties (key "version");
  the hash is the short git commit hash, suffixed with "-dirty" when the working
  tree has uncommitted changes.
#>

function Get-PackProperties {
    param([string] $Path)

    if (-not (Test-Path -LiteralPath $Path)) { throw "pack.properties missing at $Path" }
    $props = @{}
    foreach ($line in Get-Content -LiteralPath $Path) {
        $t = $line.Trim()
        if (-not $t -or $t.StartsWith('#') -or $t.StartsWith('!')) { continue }
        $idx = $t.IndexOfAny([char[]]@('=', ':'))
        if ($idx -lt 1) { continue }
        $props[$t.Substring(0, $idx).Trim()] = $t.Substring($idx + 1).Trim()
    }
    return $props
}

function Get-PackVersion {
    param([string] $Root)

    $props = Get-PackProperties -Path (Join-Path $Root 'pack.properties')
    if (-not $props.ContainsKey('version') -or -not $props['version']) {
        throw "pack.properties has no 'version' entry."
    }
    return $props['version']
}

function Get-GitHash {
    param([string] $Root)

    Push-Location $Root
    try {
        $hash = (git rev-parse --short HEAD 2>$null)
        if (-not $hash) { throw 'Not a git repository (or git is unavailable).' }
        $hash = "$hash".Trim()
        if (git status --porcelain 2>$null) {
            Write-Warning 'Working tree is dirty; build hash gets a -dirty suffix.'
            return "$hash-dirty"
        }
        return $hash
    } finally {
        Pop-Location
    }
}

function Get-McVersions {
    # One entry per downloadable Minecraft target, oldest first. Format is the
    # resource pack format (major version). NewMeta marks 1.21.9+, whose
    # pack.mcmeta uses min_format/max_format.
    return @(
        @{ Mc = '1.8'; Format = 1 }
        @{ Mc = '1.9'; Format = 2 }
        @{ Mc = '1.10'; Format = 2 }
        @{ Mc = '1.11'; Format = 3 }
        @{ Mc = '1.12'; Format = 3 }
        @{ Mc = '1.13'; Format = 4 }
        @{ Mc = '1.14'; Format = 4 }
        @{ Mc = '1.15'; Format = 5 }
        @{ Mc = '1.16'; Format = 5 }
        @{ Mc = '1.16.2'; Format = 6 }
        @{ Mc = '1.17'; Format = 7 }
        @{ Mc = '1.18'; Format = 8 }
        @{ Mc = '1.19'; Format = 9 }
        @{ Mc = '1.19.3'; Format = 12 }
        @{ Mc = '1.19.4'; Format = 13 }
        @{ Mc = '1.20'; Format = 15 }
        @{ Mc = '1.20.2'; Format = 18 }
        @{ Mc = '1.20.3'; Format = 22 }
        @{ Mc = '1.20.4'; Format = 22 }
        @{ Mc = '1.20.5'; Format = 32 }
        @{ Mc = '1.20.6'; Format = 32 }
        @{ Mc = '1.21'; Format = 34 }
        @{ Mc = '1.21.1'; Format = 34 }
        @{ Mc = '1.21.2'; Format = 42 }
        @{ Mc = '1.21.3'; Format = 42 }
        @{ Mc = '1.21.4'; Format = 46 }
        @{ Mc = '1.21.5'; Format = 55 }
        @{ Mc = '1.21.6'; Format = 63 }
        @{ Mc = '1.21.7'; Format = 64 }
        @{ Mc = '1.21.8'; Format = 64 }
        @{ Mc = '1.21.9'; Format = 69; NewMeta = $true }
        @{ Mc = '1.21.10'; Format = 69; NewMeta = $true }
        @{ Mc = '1.21.11'; Format = 75; NewMeta = $true }
        @{ Mc = '26.1'; Format = 84; NewMeta = $true }
        @{ Mc = '26.1.1'; Format = 84; NewMeta = $true }
        @{ Mc = '26.1.2'; Format = 84; NewMeta = $true }
        @{ Mc = '26.2'; Format = 88; NewMeta = $true }
        # 26.3 ships resource pack format 97.1.
        @{ Mc = '26.3'; Format = 97; NewMeta = $true }
        @{ Mc = '26.4'; Format = 104; NewMeta = $true }
        @{ Mc = '26.4.1'; Format = 104; NewMeta = $true }
    )
}

function Get-BlockstatesDir {
    param([string] $Root, [string] $Mc)

    # blockstates/ only has a folder for versions where the files changed, so
    # each version uses the newest folder that is not newer than itself.
    $dir = Get-ChildItem -LiteralPath (Join-Path $Root 'blockstates') -Directory |
        Where-Object { [version]$_.Name -le [version]$Mc } |
        Sort-Object { [version]$_.Name } |
        Select-Object -Last 1
    if (-not $dir) { throw "No blockstates for Minecraft $Mc. Run Update-Blockstates.ps1." }
    return $dir.FullName
}
