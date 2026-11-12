#Requires -Version 5.1
<#
.SYNOPSIS
  Shared helpers for reading the pack version and git hash. Dot-source this file.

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
