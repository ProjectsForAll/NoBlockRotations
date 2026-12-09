> **Note:** This file was written specifically for Claude (Claude Code), so
> some wording may not fit other agents exactly — e.g. Claude-specific tool
> names, skills, or features. Interpret those in terms of your own equivalents.
>
> The master copy of the global rules these instructions build on lives at
> `{USER HOME}/.claude/CLAUDE.md` (e.g. `C:\Users\<user>\.claude\CLAUDE.md`).
> Read it as well; rules there apply unless this file overrides them.

# NoBlockRotations

Minecraft Java resource pack that removes random block rotations (so screenshots
can't leak base coordinates). One pack is generated per Minecraft version.

## Modrinth

- Project: `noblockrotations`, **project ID `dLFXbj4G`**
  (https://modrinth.com/resourcepack/noblockrotations).
- `Publish-Modrinth.ps1` defaults `-ProjectId` to `dLFXbj4G`.
- The token comes from `$env:MODRINTH_TOKEN` (needs the VERSION_CREATE scope).
  Never print or echo it.

## Versioning

- Artifacts are named `<mc-version>-<pack-version>-<git-hash>`, e.g.
  `NoBlockRotations-26.3-1.0.0-abc1234.zip`. The Modrinth `version_number` is
  the same without the `NoBlockRotations-` prefix and `.zip`.
- The pack version is `version=` in `pack.properties`. The hash is the short
  commit hash, with a `-dirty` suffix if the working tree has uncommitted
  changes. Commit before building a release.
- **Only clean versions are published.** `Publish-Modrinth.ps1` refuses to
  upload a `-dirty` build (dry runs still work). Never upload one by other
  means; commit first.
- `.gitattributes` keeps every text file LF and the build writes LF, so a
  rebuild of the tracked `NoBlockRotations/` copy does not dirty the tree.
- `PackInfo.ps1` holds the shared version/hash helpers (dot-sourced by both
  scripts).

## Layout

- `Build-Packs.ps1`: the source of truth. Its `$Versions` table maps each
  Minecraft version to its resource pack format, naming era and model style.
- `packs/` and `dist/` are generated and git-ignored.
- `NoBlockRotations/` is a **tracked** copy of the newest pack in the build.
  Building a single older version (`-McVersion 1.21.9`) overwrites it and
  dirties the tree. Run a full build afterwards to restore it.
- For 1.21.9+ (format 65+), `pack.mcmeta` uses `min_format`/`max_format`.
  They accept an integer or a `[major, minor]` array, never a float. Write
  the major as an integer: an integer max covers every minor version.

## Adding a Minecraft version

1. Look up the resource pack format on https://minecraft.wiki/w/Pack_format.
2. Add a row to `$Versions` in `Build-Packs.ps1`. Check the version's
   changelog for renamed blocks or models among the ones this pack overrides.
3. Update the supported range in `README.md`.

## Scripts

```powershell
.\Build-Packs.ps1                                  # all versions
.\Build-Packs.ps1 -McVersion 26.3                  # one version
.\Build-Packs.ps1 -PackVersion 1.0.1 -SkipZip      # override version, no zips
.\Publish-Modrinth.ps1 -Token $env:MODRINTH_TOKEN -DryRun
.\Publish-Modrinth.ps1 -Token $env:MODRINTH_TOKEN                # build + upload all
.\Publish-Modrinth.ps1 -Token $env:MODRINTH_TOKEN -McVersion 26.3
```
