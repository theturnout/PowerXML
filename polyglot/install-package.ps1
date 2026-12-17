<#
.SYNOPSIS
    Installs a downloaded package artifact into the local repository.
.DESCRIPTION
    Handles post-download concerns: hash verification, zip extraction,
    wrapper directory renaming, and cleanup. The archive's wrapper directory
    is auto-detected from its structure; archives without one are extracted
    directly into the canonical "$Name-$Version" directory. macOS packaging
    junk (the __MACOSX directory and AppleDouble ._* entries) is ignored and
    never installed. Idempotent — skips if the target directory already exists.
.PARAMETER DownloadedPath
    Path to the downloaded artifact file (e.g. a .zip or .jar).
.PARAMETER Name
    Canonical package name used for the installed directory.
.PARAMETER Version
    Package version used for the installed directory.
.PARAMETER ZipRoot
    Legacy metadata for the directory name inside the zip archive when it differs
    from "$Name-$Version". The wrapper directory is auto-detected from the archive
    structure; when ZipRoot disagrees with the detected root (or the archive has
    no wrapper), a warning is emitted and the detected structure wins.
.PARAMETER Hashes
    Array of hash objects (each with Algorithm and Hash properties) to verify against
    the downloaded file. Each entry is checked via Test-FileHash.
.PARAMETER LocalRepository
    Target directory where packages are installed. Defaults to Get-LocalRepositoryPath.
.OUTPUTS
    The full path to the installed package directory.
#>
# WinPS 5.1 compatibility: the zip API is auto-loaded in .NET Core but not .NET Framework
Add-Type -AssemblyName @("System.IO.Compression", "System.IO.Compression.FileSystem") -ErrorAction Stop

<#
.SYNOPSIS
    Detects the wrapper directory of a zip-format archive.
.DESCRIPTION
    Returns the single top-level directory name when every archive entry lives
    underneath it, and $null when the archive has no wrapper (entries at the
    archive root). macOS packaging junk (the __MACOSX resource-fork directory
    and AppleDouble ._* entries) is ignored, so Finder-created archives still
    detect their wrapper. Unreadable archives also return $null.
.PARAMETER Path
    Path to the archive file.
.OUTPUTS
    The wrapper directory name, or $null when there is none.
#>
function Get-ArchiveRoot {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Path
    )
    try {
        # Resolve PSDrive paths (e.g. TestDrive:\) to real filesystem paths
        # so the .NET zip API can open them
        $resolvedPath = Convert-Path -Path $Path -ErrorAction Stop
        $archive = [System.IO.Compression.ZipFile]::OpenRead($resolvedPath)
    }
    catch {
        return $null
    }
    try {
        $entryNames = @($archive.Entries | ForEach-Object { $_.FullName -replace "\\", "/" } | Where-Object { $_ })
        # macOS-created archives carry packaging junk alongside the real
        # content: the __MACOSX resource-fork tree and AppleDouble (._*)
        # metadata entries. They are not content, so they must not count as
        # archive roots — otherwise the archive appears to have multiple roots,
        # wrapper detection fails, and the package installs one level too deep.
        $entryNames = @($entryNames | Where-Object {
            $firstSegment = ($_ -split "/")[0]
            ($firstSegment -ne "__MACOSX") -and (-not $firstSegment.StartsWith("._"))
        })
        if ($entryNames.Count -eq 0) {
            return $null
        }
        $roots = @($entryNames | ForEach-Object { ($_ -split "/")[0] } | Sort-Object -Unique)
        if ($roots.Count -ne 1) {
            return $null
        }
        $root = $roots[0]
        # A single top-level entry name is only a wrapper directory when
        # entries actually live underneath it
        $nested = @($entryNames | Where-Object { $_.Length -gt $root.Length -and $_.StartsWith("$root/") })
        if ($nested.Count -eq 0) {
            return $null
        }
        return $root
    }
    finally {
        $archive.Dispose()
    }
}

# Publishes a fully staged directory as the canonical target. The move is the
# only step that makes the target visible; if a concurrent installer won the
# race, its complete directory is kept and ours is discarded.
function Publish-StagedPackage {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $Source,
        [Parameter(Mandatory = $true)]
        [string] $Target
    )
    try {
        $sourcePath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Source)
        $targetPath = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($Target)
        [System.IO.Directory]::Move($sourcePath, $targetPath)
    }
    catch {
        if (Test-Path -LiteralPath $Target -PathType Container) {
            Write-Verbose "Package already published at $Target by another installer."
            return
        }
        throw
    }
}

function Install-Package {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string] $DownloadedPath,
        [Parameter(Mandatory = $true)]
        [string] $Name,
        [Parameter(Mandatory = $true)]
        [string] $Version,
        [string] $ZipRoot,
        [PSCustomObject[]] $Hashes = @(),
        [string] $LocalRepository = (Get-LocalRepositoryPath)
    )

    $targetDir = Join-Path $LocalRepository "$Name-$Version"

    # Idempotent: already installed
    if (Test-Path $targetDir -PathType Container) {
        Write-Verbose "Package $Name-$Version already installed at $targetDir"
        return $targetDir
    }

    if (-not (Test-Path $DownloadedPath)) {
        throw "Downloaded artifact not found: $DownloadedPath"
    }

    # Hash verification
    foreach ($h in $Hashes) {
        $null = Test-FileHash -Path $DownloadedPath -ExpectedHash $h.Hash -Algorithm $h.Algorithm
    }

    # Extract if zip (nupkg files are also ZIP archives)
    $extension = [System.IO.Path]::GetExtension($DownloadedPath)
    if ($extension -in @(".zip", ".nupkg")) {
        $canonicalName = "$Name-$Version"
        # Determine the archive's wrapper directory: auto-detected from the
        # archive structure, with the -ZipRoot parameter kept for compatibility.
        $archiveRoot = Get-ArchiveRoot -Path $DownloadedPath
        if ($ZipRoot -and $archiveRoot -and ($ZipRoot -cne $archiveRoot)) {
            Write-Warning "ZipRoot '$ZipRoot' does not match the archive's actual root directory '$archiveRoot'; using the detected root."
        }
        if (-not $archiveRoot -and $ZipRoot) {
            Write-Warning "ZipRoot '$ZipRoot' was specified, but the archive has no wrapper directory; extracting directly into '$canonicalName'."
        }

        $archivePath = $DownloadedPath
        $temporaryZip = $null
        try {
            # Windows PowerShell 5.1 Expand-Archive accepts only the .zip extension.
            if ($extension -eq ".nupkg") {
                $temporaryZip = Join-Path ([System.IO.Path]::GetTempPath()) "$(New-Guid).zip"
                Copy-Item -LiteralPath $DownloadedPath -Destination $temporaryZip -ErrorAction Stop
                $archivePath = $temporaryZip
            }

            # Always extract into a private staging directory and publish the
            # canonical directory only after extraction succeeded, so an
            # interrupted or failed install never leaves a partial package.
            $stagingDir = Join-Path $LocalRepository "install-$(New-Guid)"
            $null = New-Item -ItemType Directory -Path $stagingDir -ErrorAction Stop
            try {
                if ($archiveRoot) {
                    $stagingDestination = $stagingDir
                    Expand-Archive -Path $archivePath -DestinationPath $stagingDestination -Force -ErrorAction Stop
                    $publishSource = Join-Path $stagingDir $archiveRoot
                }
                else {
                    # No wrapper directory: the contents belong directly in the canonical directory
                    $publishSource = Join-Path $stagingDir "contents"
                    Expand-Archive -Path $archivePath -DestinationPath $publishSource -Force -ErrorAction Stop
                    Write-Host "Archive has no wrapper directory; extracted contents into '$canonicalName'."
                }
                Publish-StagedPackage -Source $publishSource -Target $targetDir
            }
            finally {
                Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
            }
        }
        finally {
            if ($temporaryZip -and (Test-Path -LiteralPath $temporaryZip)) {
                Remove-Item -LiteralPath $temporaryZip -Force
            }
        }

    }
    else {
        # Non-zip: stage a copy of the file, publish the directory, then remove the original
        $stagingDir = Join-Path $LocalRepository "install-$(New-Guid)"
        $stagedContents = Join-Path $stagingDir "contents"
        $null = New-Item -ItemType Directory -Path $stagedContents -Force -ErrorAction Stop
        try {
            Copy-Item -LiteralPath $DownloadedPath -Destination (Join-Path $stagedContents (Split-Path $DownloadedPath -Leaf)) -ErrorAction Stop
            Publish-StagedPackage -Source $stagedContents -Target $targetDir
        }
        finally {
            Remove-Item -LiteralPath $stagingDir -Recurse -Force -ErrorAction SilentlyContinue
        }
        Remove-Item -LiteralPath $DownloadedPath -Force -ErrorAction SilentlyContinue
    }

    return $targetDir
}
