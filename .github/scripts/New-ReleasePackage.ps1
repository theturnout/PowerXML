[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)]
    [string]$SourceRoot,
    [Parameter(Mandatory = $true)]
    [string]$DestinationPath,
    [ValidatePattern('^\d+\.\d+\.\d+$')]
    [string]$ModuleVersion
)

$ErrorActionPreference = "Stop"

$releaseFiles = @(
    "powerxml.psd1",
    "powerxml.psm1",
    "powerxml.ps1",
    "utilities.ps1",
    "xproc.ps1",
    "xslt.ps1",
    "sbom.xml",
    "LICENSE",
    "README.md",
    "USAGE.md",
    "PROCESSORS.md",
    "COMPATIBILITY.md",
    "polyglot\polyglot.psm1",
    "polyglot\cyclonedx.ps1",
    "polyglot\download-deps.ps1",
    "polyglot\install-package.ps1",
    "polyglot\nuget.ps1",
    "polyglot\polyglot-pm.ps1",
    "polyglot\pom.ps1",
    "polyglot\purl.ps1",
    "polyglot\sbom.ps1",
    "polyglot\resources\cyclonedx\bom-1.5.xsd"
)

$sourceRootPath = (Resolve-Path -LiteralPath $SourceRoot -ErrorAction Stop).ProviderPath
$destinationFullPath = [System.IO.Path]::GetFullPath($DestinationPath)
if (Test-Path -LiteralPath $destinationFullPath) {
    throw "Package destination '$destinationFullPath' already exists."
}

$directoryParams = @{
    ItemType = "Directory"
    Path = $destinationFullPath
    ErrorAction = "Stop"
}
$null = New-Item @directoryParams

foreach ($relativePath in $releaseFiles) {
    $sourcePath = Join-Path -Path $sourceRootPath -ChildPath $relativePath
    if (-not (Test-Path -LiteralPath $sourcePath -PathType Leaf)) {
        throw "Required release file '$relativePath' is missing from '$sourceRootPath'."
    }

    $destinationFile = Join-Path -Path $destinationFullPath -ChildPath $relativePath
    $destinationDirectory = Split-Path -Path $destinationFile -Parent
    if (-not (Test-Path -LiteralPath $destinationDirectory -PathType Container)) {
        $directoryParams = @{
            ItemType = "Directory"
            Path = $destinationDirectory
            ErrorAction = "Stop"
        }
        $null = New-Item @directoryParams
    }

    $copyParams = @{
        LiteralPath = $sourcePath
        Destination = $destinationFile
        ErrorAction = "Stop"
    }
    Copy-Item @copyParams
}

$stagedManifestPath = Join-Path -Path $destinationFullPath -ChildPath "powerxml.psd1"
if ($PSBoundParameters.ContainsKey("ModuleVersion")) {
    $updateParams = @{
        Path = $stagedManifestPath
        ModuleVersion = $ModuleVersion
        ErrorAction = "Stop"
    }
    Update-ModuleManifest @updateParams
}

$readParams = @{
    LiteralPath = $stagedManifestPath
    Raw = $true
    Encoding = "utf8"
    ErrorAction = "Stop"
}
$manifestContent = Get-Content @readParams
$encodingParams = @{
    LiteralPath = $stagedManifestPath
    Value = $manifestContent
    Encoding = "utf8BOM"
    NoNewline = $true
    ErrorAction = "Stop"
}
Set-Content @encodingParams

$sourceManifestPath = Join-Path -Path $sourceRootPath -ChildPath "powerxml.psd1"
$sourceManifest = Import-PowerShellDataFile -Path $sourceManifestPath
$stagedManifest = Import-PowerShellDataFile -Path $stagedManifestPath
$expectedVersion = if ($PSBoundParameters.ContainsKey("ModuleVersion")) {
    $ModuleVersion
}
else {
    [string]$sourceManifest.ModuleVersion
}
if ([string]$stagedManifest.ModuleVersion -ne $expectedVersion) {
    throw "Staged module version '$($stagedManifest.ModuleVersion)' does not match expected version '$expectedVersion'."
}

$manifestParams = @{
    Path = $stagedManifestPath
    ErrorAction = "Stop"
}
$manifestInfo = Test-ModuleManifest @manifestParams
if ([string]$manifestInfo.Version -ne $expectedVersion) {
    throw "Validated module version '$($manifestInfo.Version)' does not match expected version '$expectedVersion'."
}

$destinationPrefix = $destinationFullPath
if (-not $destinationPrefix.EndsWith([System.IO.Path]::DirectorySeparatorChar.ToString())) {
    $destinationPrefix += [System.IO.Path]::DirectorySeparatorChar
}
$getChildItemParams = @{
    LiteralPath = $destinationFullPath
    File = $true
    Recurse = $true
    ErrorAction = "Stop"
}
$actualFiles = @(
    Get-ChildItem @getChildItemParams | ForEach-Object {
        $_.FullName.Substring($destinationPrefix.Length).Replace("\", "/")
    }
)
$expectedFiles = @($releaseFiles | ForEach-Object { $_.Replace("\", "/") })
$missingFiles = @($expectedFiles | Where-Object { $_ -notin $actualFiles })
$unexpectedFiles = @($actualFiles | Where-Object { $_ -notin $expectedFiles })
if ($missingFiles.Count -gt 0 -or $unexpectedFiles.Count -gt 0) {
    throw "Staged file list mismatch. Missing: $($missingFiles -join ', '); unexpected: $($unexpectedFiles -join ', ')."
}

Write-Output "Staged PowerXML $expectedVersion with $($actualFiles.Count) allowlisted files."
