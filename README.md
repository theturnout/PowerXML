# PowerXML - XProc and XSLT Processing Toolkit for PowerShell (Core and Windows)

A PowerShell toolkit for XML transformations using XProc 3.0 and XSLT processors with integrated dependency management.

## Overview

PowerXML provides a unified interface for executing XML transformations from PowerShell, supporting multiple processing engines:

**XProc 3.0 Processors:**
- [XML Calabash 3](https://xmlcalabash.com/) (default)
- [Morgana XProc IIIse](https://www.xml-project.com/morganaxproc-iii.html)

**XSLT Processors:**
- .NET `XslCompiledTransform` (XSLT 1.0)
- MSXML 6.0 COM (Windows only, XSLT 1.0)
- AltovaXML Community COM (Windows only, XSLT 2.0, Schema-aware)
- [xsltproc](https://man.freebsd.org/cgi/man.cgi?query=xsltproc&sektion=1&manpath=FreeBSD+5.2.1-RELEASE+and+Ports) (libxslt, XSLT 1.0)
- [PhoenixmlDb.Xslt](https://phoenixml.dev/) (PowerShell Core on .NET 8+, XSLT 3.0/4.0)

## Features

- **Unified API** – Single `Invoke-PXXml` CmdLet supports both XProc and XSLT processing
- **Composition Registry** – Register, select, and inspect software compositions per session; resolved paths are cached so PolyglotPM runs once per composition instead of on every call
- **Direct Step Execution** – Run a single XProc step (e.g. `-Step "p:xslt"`) without writing a pipeline; XML Calabash runs steps natively, MorganaXProc uses a synthesized wrapper
- **Flexible Input** – Accept file paths, URIs, Package URLs, XML strings, or .NET XML objects as input
- **Port Binding** – Route multiple inputs/outputs through named ports
- **Polyglot Package Manager** – Automatic dependency resolution using CycloneDX SBOM
- **Auto-Configuration** – Processor configs are auto-generated with detected defaults (Saxon connector detection, iXML connectors); override with a `-Configuration` hashtable
- **Multipart MIME** – Multi-document inputs and outputs travel as one `multipart/mixed` file with `X-Port` port routing (`-MultiplexOutput`, auto-detected input files)
- **Bring Your Own Jars** – `-ClassPath` runs XProc processors against a caller-managed Java classpath, bypassing PolyglotPM entirely

## Requirements

- Windows PowerShell or [PowerShell Core 7.5+](https://learn.microsoft.com/en-us/powershell/scripting/install/installing-powershell?view=powershell-7.5) 
- [Java JDK 17](https://learn.microsoft.com/en-us/java/openjdk/download)+ (for XProc processors)

Phoenixml additionally requires PowerShell 7.4+ on .NET 8+ and the
`AnyPackage.NuGet` resolver; it does not support Windows PowerShell 5.1.
See [Phoenixml setup and runtime support](USAGE.md#phoenixml-setup-and-runtime-support).
Hosted PowerShell environments, and which processors run in each, are in
[Runtime compatibility](COMPATIBILITY.md).

## Installation

### From GitHub Repository

```powershell
# Clone the repository
git clone https://github.com/theturnout/PowerXML.git

# Run from the repository root and import the manifest
Set-Location ./PowerXML
Import-Module ./powerxml.psd1 -Force
```

XProc examples require Java 17 or newer on `PATH`. XSLT engine prerequisites
are listed in [Runtime compatibility](COMPATIBILITY.md).

### From PowerShell Gallery

```powershell
Install-Module -Name powerxml -Scope CurrentUser
```

The published package includes the module runtime, SBOM, CycloneDX schema,
license, and user documentation. It excludes `test_data`, test scripts, and
the test harness. Examples using `./test_data` below are runnable from a
repository checkout; clone the repository or substitute your own pipeline,
stylesheet, and input files when using the installed package.

## Quick Start

### XProc Pipeline

```powershell
# Run a simple XProc pipeline
$resolution = @{ TargetComposition = "pester-tests" }
Invoke-PXXml -PackageResolution $resolution `
    -Pipeline "./test_data/helloWorld.xpl"

# With input and output ports
Invoke-PXXml -PackageResolution $resolution `
    -Pipeline "./test_data/xmlpassthru.xpl" `
    -InPort @{ source = "./test_data/order.xml" } `
    -OutPort @{ result = (Join-Path $env:TEMP "powerxml-order-total.xml") }

# Pass options to the pipeline
Invoke-PXXml -PackageResolution $resolution `
    -Pipeline "./test_data/optionalHelloWorld.xpl" `
    -Options @{ name = "World" }
```

### XSLT Transformation

```powershell
# Using .NET XSLT processor
Invoke-PXXml -Processing "xslt" -Processor "dotnet" `
    -Pipeline "./test_data/hello.xsl" `
    -InPort @{ source = "./test_data/order.xml" }

# Using MSXML (Windows)
Invoke-PXXml -Processing "xslt" -Processor "msxml" `
    -Pipeline "./test_data/hello.xsl" `
    -InPort @{ source = "./test_data/order.xml" } `
    -OutPort @{ result = (Join-Path $env:TEMP "powerxml-hello.xml") }
```

### Working with XML Objects

```powershell
# Pass .NET XML object as pipeline
[xml]$pipeline = Get-Content "./test_data/helloWorld.xpl" -Raw
Invoke-PXXml -Pipeline $pipeline

# Pass XML string as input
$xmlInput = "<root><item>Hello</item></root>"
Invoke-PXXml -Pipeline "./test_data/xmlpassthru.xpl" `
    -InPort @{ source = $xmlInput }
```
See [USAGE.md](USAGE.md) for more examples and advanced usage scenarios.

## API Reference

### Invoke-PXXml

Main function for XML transformations. Full documentation available via `Get-Help Invoke-PXXml`.

| Parameter | Type | Description |
|-----------|------|-------------|
| `-Pipeline` | string/xml | XProc pipeline or XSLT stylesheet (file path, XML string, or object); mutually exclusive with `-Step` |
| `-Step` | string | Run an XProc step directly, e.g. `p:xslt` or unprefixed `identity`; bound ports become the step's ports |
| `-Processing` | string | Processing type: `xproc` (default) or `xslt` |
| `-Processor` | string | Processor to use: `xmlcalabash`, `morganaxproc`, `dotnet`, `msxml`, `altova`, `xsltproc`, `phoenixml` |
| `-InputObject` | XML object | Pipeline input; each record starts one transformation |
| `-InPort` | hashtable/string/xml | Input port bindings: `@{ portName = "./test_data/order.xml" }`; a single value binds to the pipeline's primary input port |
| `-OutPort` | hashtable/string | Output port bindings: `@{ portName = (Join-Path $env:TEMP "result.xml") }`; a single value binds to the pipeline's primary output port |
| `-Options` | hashtable | Literal XProc options (strings, booleans, numbers), or existing XSLT parameter bindings |
| `-OptionExpressions` | hashtable | XProc only: explicit XPath option expressions; evaluated without a context item |
| `-PackageResolution` | hashtable | Dependency resolution settings: `SbomPath`, `TargetComposition`, `GetLatest`, `AdditionalPackages`, `ValidateSbom`; when omitted, the session default or bundled SBOM defaults apply |
| `-Namespace` | hashtable | Namespace bindings: `@{ prefix = "uri" }` |
| `-Catalog` | string | XML catalog file path |
| `-Passthrough` | array | Arguments passed directly to the processor |
| `-PassthroughJava` | array | Arguments passed to the JVM |
| `-MergeOutput` | bool | Include processor stderr with output (default `true`) |
| `-Configuration` | hashtable/string | XProc processor configuration as settings or an existing file |
| `-CollectOutput` | switch | XProc only: include documents written to bound output files in the returned result |
| `-MultiplexOutput` | string | XProc only: write all outputs (STDOUT + bound ports) to one multipart/mixed file with `X-Port` headers |
| `-ClassPath` | string | XProc only: a ready-made Java classpath used verbatim, bypassing PolyglotPM dependency resolution |

The PowerXML module exports `Invoke-PXXml`; `Register-PXComposition`,
`Unregister-PXComposition`, `Get-PXComposition`, and `Select-PXComposition`;
`Register-PXNamespace`, `Unregister-PXNamespace`, and `Get-PXNamespace`; and
the helpers `Get-PXClassPath`, `Get-PXMultiXmlDocuments`,
`Get-PXMorganaAutoConfig`, `ConvertTo-PXXmlConfig`, `ConvertTo-PXMimeMultipart`,
`ConvertFrom-PXMimeMultipart`, and `ConvertTo-PXNativeType`. Polyglot
package-manager commands such as `Test-Composition` require importing
`polyglot/polyglot.psm1` separately.

**Command-name migration:** before 1.0, `Transform-PXXml` was renamed to
`Invoke-PXXml`, and `Parse-PXMimeMultipart` was renamed to
`ConvertFrom-PXMimeMultipart`. Update scripts to use the new names; no
compatibility aliases are exported for the old names.

For both XProc processors, `Options = @{ name = "John" }` supplies the string `John`, while `OptionExpressions = @{ name = "concat('Jo', 'hn')" }` evaluates XPath. Strings are never inferred to be expressions: `"5 + 3"`, `"?5 + 3"`, and `"'John'"` remain literal strings. Numbers and booleans retain their value types. Nulls, arrays, maps, and other objects are rejected in `Options`; use explicit expressions for values such as `()`, `(1, 2)`, or `map { 'key': 'value' }`.

Literal and expression dictionaries can be mixed, but the same expanded option name cannot appear twice, including under different namespace prefixes. Names may be QNames or EQNames; prefixes resolve through `-Namespace` and the session registry. This also applies to direct step mode. `-OptionExpressions` is rejected for XSLT; existing XSLT parameter behavior is unchanged.

Literal types must be compatible with the pipeline or step's declared option types. For example, use `OptionExpressions = @{ "attribute-name" = "QName('', 'label')" }` for an `xs:QName` option rather than depending on processor-specific string coercion.

**Compatibility change:** migrate XPath previously supplied through `Options` to `OptionExpressions`. Remove Morgana-specific quoting around literal values (`"'John'"` becomes `"John"`), and remove Calabash's leading `?` when moving an expression to `OptionExpressions`.

Unicode literal strings are serialized using XPath code points to avoid native-argument loss in Java 17's Windows launcher. XProc JVMs default to UTF-8 for stdout; an explicit encoding property in `-PassthroughJava` takes precedence.

Generated XML inputs, processor configurations, and step wrappers use BOM-free UTF-8 consistently on Core and Windows PowerShell 5.1.

Calabash text output separators vary with temporary-path length. PowerXML recognizes short header padding and variable-width trailer lines when collecting document sequences.

On Windows PowerShell 5.1, merged Java stderr is collected as diagnostic output rather than terminating a successful run. Processor failures are determined by the process exit code, and dependency classpaths use absolute JAR paths on every host.

The nested Polyglot package manager uses `GITHUB_TOKEN`, when set, for GitHub
release metadata requests. Its package-manager commands are not exported by
the PowerXML module; import `polyglot/polyglot.psm1` to use them directly.

### Composition Registry

Session-scoped software compositions, used by `Invoke-PXXml` when no `-PackageResolution` is given (explicit entries take precedence). Compositions resolve once and cache their paths:

```powershell
Register-PXComposition -Name "my-tests" -TargetComposition "pester-tests"
Select-PXComposition -Name "my-tests"
Get-PXComposition
Unregister-PXComposition -Name "my-tests"
```

### Namespace Registry

Session-scoped namespace declarations, merged into every `Invoke-PXXml` XProc invocation (explicit `-Namespace` entries take precedence):

```powershell
Register-PXNamespace -Prefix "opt" -Uri "urn:powerxml:options"
Get-PXNamespace
Invoke-PXXml -Pipeline "./test_data/option-values.xpl" `
    -Options @{ "opt:label" = "registered namespace" }
Unregister-PXNamespace -Prefix "opt"
```

## Dependency Management

PowerXML uses CycloneDX SBOM format (`sbom.xml`) to declare and manage dependencies. Dependencies are automatically downloaded from:

- Maven Central
- NuGet
- GitHub Releases  
- Codeberg Releases
- SourceForge

Dependencies are stored in `~/.polyglotpm` by default. Set the `$env:polyglotpm` environment variable to customize the location.

### Software Compositions

The SBOM defines named "compositions" that group dependencies for specific use cases:

```xml
<composition bom-ref="pester-tests">
    <aggregate>complete</aggregate>
    <dependencies>
        <dependency ref="xmlcalabash-3.0.54"/>
        <dependency ref="morganaxproc-1.8.18"/>
    </dependencies>
</composition>
```

Select a composition through `-PackageResolution`:

```powershell
Invoke-PXXml -PackageResolution @{ TargetComposition = "pester-tests" } `
    -Pipeline "./test_data/helloWorld.xpl"
```

### Validating Compositions

`Test-Composition` belongs to the nested Polyglot module, not the public
PowerXML exports. Import that module explicitly to verify a composition without
downloading anything:

```powershell
Import-Module ./polyglot/polyglot.psm1 -Force
Test-Composition -SbomPath "./sbom.xml" -TargetComposition "pester-tests"
```

## Project Structure

```
PowerXML/
├── powerxml.psm1       # Module definition
├── powerxml.psd1       # Module manifest
├── powerxml.ps1        # Core Invoke-PXXml function
├── xproc.ps1           # XProc processor wrappers (XML Calabash, Morgana)
├── xslt.ps1            # XSLT processor wrappers (.NET, MSXML, Altova, xsltproc)
├── utilities.ps1       # MIME parsing, type conversion, helpers
├── sbom.xml            # CycloneDX dependency manifest (default)
├── test-harness.ps1    # Pester test runner with code coverage
├── polyglot/           # Package manager module
│   ├── polyglot-pm.ps1    # Main package manager
│   ├── cyclonedx.ps1      # CycloneDX SBOM manipulation
│   ├── download-deps.ps1  # Download utilities (GitHub, Codeberg, Maven, SourceForge)
│   ├── install-package.ps1 # Package installation and extraction
│   ├── sbom.ps1           # SBOM validation
│   ├── pom.ps1            # Maven POM resolution
│   └── purl.ps1           # Package URL (purl) parsing
└── test_data/          # Sample pipelines, stylesheets, and test fixtures
```

## Testing

PowerXML uses [Pester](https://pester.dev/) 5.7.1 or later for testing. The harness returns a failing process status for failed assertions, discovery failures, or an empty test selection. Run the full suite with code coverage:

```powershell
pwsh ./test-harness.ps1
```

Run the unit/local-processor suite without network-dependent processor tests:

```powershell
pwsh ./test-harness.ps1 -Suite Unit -NoCoverage
```

On Windows, run that same baseline on Windows PowerShell 5.1 as well:

```powershell
powershell -NoProfile -File .\test-harness.ps1 -Suite Unit -NoCoverage
```

The PowerShell Core unit run passes with 402 passed, 0 failed, and 5 skipped.
Those skips are the Windows PowerShell-only prerequisite check, three
real-network-only cases, and a Phoenixml type-already-loaded guard. The
Windows PowerShell 5.1 run passes with 373 passed, 0 failed, and 34 skipped.
Its additional skips include Core-only Phoenixml and CI-workflow validation
cases.
Skipped tests are reported rather than silently omitted.

Run the integration files separately (Java 17 and network access are required):

```powershell
pwsh ./test-harness.ps1 -Suite Integration -NoCoverage
```

The integration suite contains `powerxml.tests.ps1`, `polyglot.integration.tests.ps1`, and `phoenixml.integration.tests.ps1`; the remaining root and Polyglot test files form the unit suite. Some unit tests exercise locally installed optional processors and explicitly skip when those processors are unavailable. `-NoCache` uses a fresh dependency repository that is removed after the run. Reports default to `test_out`; use `-OutputPath` to change this. Coverage excludes tests and build output.

The 1.0 baseline work found and fixed a processor-scoping regression: NuGet
dependency resolution is required for Phoenixml, but remains optional for
other compositions that may list Phoenixml packages. This keeps unrelated
XProc compositions from requiring the Phoenixml resolver. The Phoenixml mock
package also uses a process-isolated directory so concurrent PowerShell hosts
cannot select stale framework folders, and the harness selection assertion
includes the additional Phoenixml integration file. Existing tests use the
current `Get-PXMultiXmlDocuments` name and real XProc step fixtures; archive
and NuGet fixtures pass on both Windows shells.

The [CI workflow](.github/workflows/ci.yml) runs both suites on Linux, macOS, Windows PowerShell Core, and Windows PowerShell 5.1 for pull requests and pushes to `develop`. Analyzer errors block the build; warnings are reported while existing debt is addressed. To run all validation without publishing, select **Actions > CI > Run workflow** and choose a branch or tag. Manual runs never publish.

Linux unit jobs install `xsltproc` through apt. macOS unit jobs use the system executable when available, otherwise install Homebrew `libxslt` and add its keg-only `bin` directory to `PATH`. Both jobs verify executable discovery and version before testing, so missing xsltproc coverage fails provisioning instead of silently skipping the six backend tests. Windows retains optional xsltproc detection.

The [Release workflow](.github/workflows/release.yml) runs only when a `v*.*.*` tag is pushed. It calls the same CI workflow against the tagged commit, then publishes the validated artifact only after all tests, the staged-module smoke test, and the required-validation check succeed. The staging and smoke-test scripts are also regression-tested in separate fresh processes, using native file paths for .NET on every host. CI has read-only permissions and receives no publication secrets; write permissions and the `PSGALLERY` secret are used only by the publishing job.

### Configuring the merge gate

Workflow checks alone do not prevent merging. Configure an active branch ruleset for `develop`:

1. Push the workflows and let a pull request run CI so GitHub can discover **CI / Required validation**.
2. In **Settings > Rules > Rulesets**, create a branch ruleset (or edit **Require CI validation on develop**, if already present), targeting `develop`.
3. Enable **Require a pull request before merging**. No approving review is required by this test gate.
4. Enable **Require status checks to pass**, select **CI / Required validation**, and select GitHub Actions as its source. Enable **Require branches to be up to date before merging**.
5. Leave the bypass list empty if the gate must apply to everyone, including administrators. Set enforcement to **Active** and save.

The required check runs even when dependencies fail and rejects failed, cancelled, skipped, or missing dependency results. Require this single aggregate check rather than each matrix job; it includes all test hosts and package validation. A disabled ruleset does not protect merges. Resolve known integration failures before activation if normal merges must remain possible. If a merge queue is introduced, add a `merge_group` trigger to CI before enabling it.

Or run individual test files:

```powershell
Invoke-Pester ./powerxml.tests.ps1
Invoke-Pester ./xslt.tests.ps1
Invoke-Pester ./xproc.tests.ps1
Invoke-Pester ./utilities.tests.ps1
```

## See Also

- [USAGE.md](USAGE.md) – Additional usage examples
- [PROCESSORS.md](PROCESSORS.md) – Processor access methods and evaluation of candidate processors
- [XProc 3.0 Specification](https://spec.xproc.org/3.0/xproc/)
- [XSLT 1.0 Specification](https://www.w3.org/TR/xslt-10/)

## License

See LICENSE file for details.

## Contributing

Contributions are welcome! Please open an issue or submit a pull request.
