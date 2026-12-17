# Polyglot

A PowerShell module for polyglot package management using [CycloneDX](https://cyclonedx.org/) Software Bill of Materials (SBOM) and [Package URL (PURL)](https://github.com/package-url/purl-spec) specifications.

## Overview

Polyglot enables downloading and managing software dependencies from multiple package ecosystems through a unified interface. It uses CycloneDX SBOM files to define software compositions and resolves dependencies via PURL identifiers.

## Features

- **PURL Support**: Parse and resolve Package URLs for multiple ecosystems:
  - Maven Central & custom Maven repositories
  - NuGet
  - GitHub Releases
  - Codeberg Releases
  - SourceForge
- **CycloneDX SBOM**: Define software compositions in CycloneDX 1.x XML format
- **Maven Dependency Resolution**: Recursively resolve and download transitive dependencies from POM files
- **NuGet Dependency Resolution**: Resolve transitive dependencies via the AnyPackage.NuGet provider
- **Local Repository**: Cache downloaded artifacts in a local repository

## Installation

Import the module directly:

```powershell
Import-Module ./polyglot.psm1 -Force
```

## Configuration

Set the local repository path via environment variable (defaults to `~/.polyglotpm`):

```powershell
$env:polyglotpm = "C:\path\to\your\repo"
```

## Usage

### Download a Package via PURL

```powershell
# Maven artifact
$purl = ConvertFrom-PkgUri "pkg:maven/org.xmlresolver/xmlresolver@6.0.12"
Get-PackageFromPurl -Purl $purl

# GitHub release
$purl = ConvertFrom-PkgUri "pkg:github/nineml/coffeefilter@3.3.4"
Get-PackageFromPurl -Purl $purl

# Codeberg release with specific asset
$purl = ConvertFrom-PkgUri "pkg:codeberg/xmlcalabash/xmlcalabash3@3.0.24?filename=xmlcalabash-3.0.24.zip"
Get-PackageFromPurl -Purl $purl
```

### NuGet Packages

NuGet packages are downloaded from the NuGet v3 flat-container API and installed
as extracted `.nupkg` archives:

```powershell
$purl = ConvertFrom-PkgUri "pkg:nuget/PhoenixmlDb.Xslt@2.9.0"
Get-PackageFromPurl -Purl $purl
```

Nuances to keep in mind:

- **Transitive dependencies resolve automatically.** With the
  [AnyPackage.NuGet](https://github.com/anypackage/nuget) provider installed,
  `Get-PackageFromPurl` resolves each package's complete dependency closure
  with NuGet's own rules (version ranges, nearest framework group, lowest
  applicable version, prerelease handling) and materializes it in the local
  repository — the counterpart of the Maven POM walk. The target framework is
  derived from the .NET runtime hosting PowerShell (`net10.0` on .NET 10,
  `netstandard2.0` on Windows PowerShell 5.1); override it with
  `$env:POWERXML_NUGET_FRAMEWORK`. A `{Name}-{Version}.deps.json` marker
  records the resolved closure so later calls skip resolution entirely while
  every listed dependency is still installed and the recorded framework matches
  the current target framework. Without the provider,
  resolution is skipped with a warning and the composition must list its
  complete closure. **Phoenixml is an exception:** its compositions require the
  provider and a complete dependency marker, and fail rather than falling back to
  the root packages. See [Phoenixml setup](../USAGE.md#phoenixml-setup-and-runtime-support).
- **Install layout.** The `.nupkg` (a ZIP archive) is extracted into
  `{Name}-{Version}/`, preserving the package's internal structure
  (`lib/{tfm}/...`). Consumers pick a target-framework directory from there.
- **Casing.** NuGet package IDs are case-insensitive, but the purl's name
  casing determines the cached file and directory names; the download URL is
  always lowercased.
- **GetLatest.** `-GetLatest` takes the last version in the flat-container
  index, which may be a prerelease, and does not check compatibility with the
  rest of the composition — pinned versions are safer when a closure is
  listed by hand.
- **Hashes.** Components without `<hashes>` install with a warning. Adding a
  SHA-256 pins the artifact and is verified on install and by
  `Test-Composition`. Resolved transitive dependencies are not SBOM
  components and carry no hashes; the root component's hashes pin the entry
  package.

### Download from SBOM Composition

```powershell
Copy-SoftwareComposition -SbomPath "sbom.xml" -TargetComposition "oscal"
```

### Validate an Installed Composition

```powershell
Test-Composition -SbomPath "sbom.xml" -TargetComposition "oscal"
```

Reports per-dependency status (`Installed`, `Missing`, `HashMismatch`, `NoHashes`, or `UnknownComponent`) without downloading anything.

### Download GitHub Release Directly

```powershell
Copy-GitHubRelease -RepoOwner "nineml" -RepoName "coffeefilter" `
    -Version "3.3.4" `
    -Assets @("coffeefilter-3.3.4.zip") `
    -libPath "./lib"
```
Note: `lib` is an illustrative output path in this example; create it first or replace it with your preferred target directory.

### List GitHub Releases

```powershell
Get-GitHubReleases -RepoOwner "nineml" -RepoName "coffeefilter"
```

### Manipulate CycloneDX SBOMs

```powershell
# Load an existing SBOM
$sbom = Get-SBOM -Path "sbom.xml"

# Add a component with distribution URL and hash
Add-SBOMComponent -Sbom $sbom `
    -BomRef "my-library" `
    -Name "My Library" `
    -Purl "pkg:maven/com.example/my-library@1.0.0" `
    -DistributionUrl "pkg:github/example/my-library@1.0.0?filename=my-library-1.0.0.zip" `
    -DistributionHash "67e8fa31b76eb5cded20482b711a415e4db9a9d3fce160ed15e4612c333281db"

# Add a component with component-level hash
Add-SBOMComponent -Sbom $sbom `
    -BomRef "other-lib" `
    -Name "Other Library" `
    -Purl "pkg:maven/org.example/other@2.0" `
    -Hash "abc123..."

# Add a composition referencing components
Add-SBOMComposition -Sbom $sbom `
    -BomRef "my-app" `
    -Dependencies @("my-library", "other-lib")

# Add a dependency to an existing composition
Add-SBOMCompositionDependency -Sbom $sbom `
    -CompositionRef "my-app" `
    -DependencyRef "new-dependency"

# Save the SBOM
Save-SBOM -Sbom $sbom -Path "output-sbom.xml"
```

## Module Structure

| File | Purpose |
|------|---------|
| `polyglot.psm1` | Main module entry point |
| `cyclonedx.ps1` | CycloneDX SBOM manipulation (add components/compositions) |
| `polyglot-pm.ps1` | Core package manager logic |
| `purl.ps1` | PURL parsing (`ConvertFrom-PkgUri`) |
| `pom.ps1` | Maven POM parsing and dependency resolution |
| `nuget.ps1` | NuGet transitive dependency resolution (`Resolve-NuGetDependencies`) |
| `sbom.ps1` | CycloneDX SBOM validation |
| `download-deps.ps1` | Artifact downloading utilities |

## Exported Functions

| Function | Description |
|----------|-------------|
| `ConvertFrom-PkgUri` | Parse a PURL string into a structured object |
| `Get-PackageFromPurl` | Download a package and its dependencies from a PURL |
| `Copy-SoftwareComposition` | Download all dependencies from an SBOM composition |
| `Test-Composition` | Validate that a composition's dependencies are installed and match their SBOM hashes |
| `Copy-GitHubRelease` | Download release assets from GitHub |
| `Get-GitHubReleases` | List available releases for a GitHub repository |
| `Get-MavenArtifact` | Download a Maven artifact (JAR + POM) |
| `Resolve-Dependencies` | Resolve the runtime dependency closure of a Maven POM. Each call returns a complete, deduplicated list of artifact folders with its own traversal state, so repeated calls and cycles are safe. Not a full Maven resolver: parent POMs, `dependencyManagement` versions, property interpolation, version ranges, exclusions, and scope mediation are unsupported (test/system/optional dependencies are skipped) |
| `Resolve-NuGetDependencies` | Resolve and install the transitive dependencies of a NuGet package |
| `Test-SBOM` | Validate a CycloneDX SBOM document |
| `Get-SBOM` | Load an existing CycloneDX SBOM file |
| `Save-SBOM` | Save an SBOM document to a file |
| `Add-SBOMComponent` | Add a component (with optional hash, distribution URL) |
| `Add-SBOMComposition` | Add a composition with dependencies |
| `Add-SBOMCompositionDependency` | Add a dependency to an existing composition |

## SBOM Format

The module expects CycloneDX 1.x XML format. Example structure:

```xml
<bom xmlns="http://cyclonedx.org/schema/bom/1.5">
  <components>
    <component type="library" bom-ref="my-lib">
      <name>my-library</name>
      <purl>pkg:maven/org.example/my-library@1.0.0</purl>
    </component>
  </components>
  <compositions>
    <composition bom-ref="my-composition">
      <dependencies>
        <dependency ref="my-lib"/>
      </dependencies>
    </composition>
  </compositions>
</bom>
```

## Testing

Tests use the [Pester](https://pester.dev/) framework:

```powershell
# Unit tests
Invoke-Pester ./polyglot.tests.ps1

# Integration tests (downloads real artifacts)
Invoke-Pester ./polyglot.integration.tests.ps1
```

## Limitations

- NuGet transitive dependency resolution requires the AnyPackage.NuGet module; without it, compositions must list the complete dependency closure
- Parent POM resolution is not currently supported
- Dependency management sections in POMs are parsed but not fully resolved
- Some package ecosystems (npm, pypi, etc.) are not yet implemented

## License

Part of the [PowerXML](https://github.com/John/PowerXML) project.
