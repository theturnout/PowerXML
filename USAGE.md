# PowerXML Usage Guide

## Transform-PXXml Usage Examples

`Transform-PXXml` runs XProc pipelines and XSLT stylesheets through the public
PowerXML API. These examples assume the current directory is the repository
root. Import the manifest once before running them:

```powershell
Import-Module ./powerxml.psd1 -Force
```

XProc examples need Java 17 or newer on `PATH`. Examples using only files under
`test_data` are runnable from a checkout; any other paths are explicitly
illustrative and must be replaced with files that exist in your environment.

---

### Run Pipeline with Raw XML String

```powershell
$rawXml = Get-Content "./test_data/helloWorld.xpl" -Raw
$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = $rawXml
}
Transform-PXXml @transformParams
```

---

### Run Pipeline with .NET XML Object

```powershell
[xml]$xmlObj = Get-Content "./test_data/helloWorld.xpl" -Raw
$transformParams = @{
	Processor = "morganaxproc"
	Pipeline = $xmlObj
}
Transform-PXXml @transformParams
```

### Pass Options to Pipeline

```powershell
$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = ".\test_data\optionalHelloWorld.xpl"
	Options = @{ name = "John" }
}
Transform-PXXml @transformParams
```

`Options` supplies literal strings, booleans, and numbers consistently on XML Calabash and Morgana. Do not add XPath quotes around a string. Strings such as `"5 + 3"` and `"?5 + 3"` stay strings.

For XPath, use `OptionExpressions` explicitly:

```powershell
$transformParams = @{
	Processor = "morganaxproc"
	Pipeline = ".\test_data\optionalHelloWorld.xpl"
	OptionExpressions = @{ name = "concat('Jo', 'hn')" }
}
Transform-PXXml @transformParams
```

You can mix `Options` and `OptionExpressions` for different options. Duplicate expanded names are rejected. Expressions use the effective namespace bindings and have no context item. Use expressions for sequences, maps, or an empty sequence; these values are not accepted as literal PowerShell objects. Expressions are XProc-only, including direct step mode; existing XSLT parameter behavior is unchanged.

When migrating existing code, move XPath from `Options` to `OptionExpressions`, remove Calabash's leading `?`, and replace Morgana's prequoted literal `"'John'"` with `"John"`.

### Output Result to File

```powershell
$outputPath = Join-Path $env:TEMP "powerxml-output.xml"
$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = "./test_data/xmlhelloWorld.xpl"
	OutPort = @{ result = $outputPath }
}
Transform-PXXml @transformParams
```

For XProc, `-CollectOutput` also reads documents written to bound `-OutPort`
files and includes them with standard output in the return value. The files are
left in place:

```powershell
$outputPath = Join-Path $env:TEMP "powerxml-collected.xml"
$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = "./test_data/xmlpassthru.xpl"
	InPort = @{ source = "./test_data/order.xml" }
	OutPort = @{ result = $outputPath }
	CollectOutput = $true
}
$results = @(Transform-PXXml @transformParams)
```

---

### Pass Input via File

```powershell
[xml]$xmlInput = "<?xml version='1.0' encoding='utf-8'?><root><message>Hello, World!</message></root>"
$inputPath = Join-Path $env:TEMP "powerxml-input.xml"
$outputPath = Join-Path $env:TEMP "powerxml-output.xml"
$xmlInput.Save($inputPath)
$transformParams = @{
	PackageResolution = @{ TargetComposition = "pester-tests" }
	Processor = "xmlcalabash"
	Pipeline = "./test_data/xmlpassthru.xpl"
	InPort = @{ source = $inputPath }
	OutPort = @{ result = $outputPath }
}
Transform-PXXml @transformParams
```

---

### Bind Single Values to the Default Port

When the pipeline has a primary input or output port, a single value can be passed directly without naming the port:

```powershell
$outputPath = Join-Path $env:TEMP "powerxml-output.xml"
$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = "./test_data/xmlpassthru.xpl"
	InPort = "./test_data/order.xml"
	OutPort = $outputPath
}
Transform-PXXml @transformParams
```

The primary port is detected from the pipeline (the `p:input`/`p:output` marked `primary="true"`, or the only declared port), falling back to the conventional `source`/`result` names. Arrays are treated as document sequences on the primary port. For XSLT processing, single values bind to the conventional `source`/`result` ports.

### Pass Input via Object

```powershell
[xml]$xmlInput = "<?xml version='1.0' encoding='utf-8'?><root><message>Hello, World!</message></root>"
$outputPath = Join-Path $env:TEMP "powerxml-output.xml"
$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = "./test_data/xmlpassthru.xpl"
	InPort = @{ source = $xmlInput }
	OutPort = @{ result = $outputPath }
}
Transform-PXXml @transformParams
```

---

### Specify Namespaced Option

The bundled `option-values.xpl` declares the `opt:label` option.

```powershell
$namespaces = @{ opt = "urn:powerxml:options" }
$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = "./test_data/option-values.xpl"
	Namespace = $namespaces
	Options = @{ "opt:label" = "namespaced option" }
}
Transform-PXXml @transformParams
```

### Run a Step Directly

Instead of writing a pipeline, run a single step. Your `-InPort`/`-OutPort` keys define the ports the step sees:

```powershell
# Run p:xslt directly on XML Calabash
Transform-PXXml `
	-Processor "xmlcalabash" `
	-Step "p:xslt" `
	-InPort @{ source = "./test_data/order.xml"; stylesheet = "./test_data/identity.xsl" }

# Unprefixed names get the p: namespace
Transform-PXXml `
	-Processor "morganaxproc" `
	-Step "identity" `
	-InPort "./test_data/order.xml"
```

XML Calabash runs the step natively (`run --step:`); for MorganaXProc, PowerXML synthesizes a wrapper pipeline behind the scenes. Extension steps need their prefix bound first (see Register Namespaces for the Session). Note that in step mode, `-Options` are limited to the step's declared options.

### Register Namespaces for the Session

Namespace prefixes registered for the session are merged into every XProc invocation; explicit `-Namespace` entries take precedence over the registry:

```powershell
Register-PXNamespace -Prefix "opt" -Uri "urn:powerxml:options"

$transformParams = @{
	Processor = "xmlcalabash"
	Pipeline = "./test_data/option-values.xpl"
	Options = @{ "opt:label" = "from the session registry" }
}
Transform-PXXml @transformParams
```

### Capture Output as a .NET XML Object

When a pipeline writes XML to stdout, you can cast or assign the result directly to `[xml]` and navigate the DOM with dot notation:

```powershell
[xml]$result = Transform-PXXml `
	-Processor "xmlcalabash" `
	-Pipeline "./test_data/xmlhelloWorld.xpl"

# Access elements via dot notation
$result.content  # => "Hello, World!"
```

---

### Inspect Processor Metadata via DOM

Because the output is a real `XmlDocument`, you can drill into any element:

```powershell
[xml]$info = Transform-PXXml `
	-PackageResolution @{ TargetComposition = "pester-tests" } `
	-Processor "xmlcalabash" `
	-Pipeline "./test_data/processor.xpl"

$info.supplemental."xproc-engine-name"  # => "XML Calabash"
```

---

### Pipe an XML Object into Transform-PXXml

You can pipe a .NET `[xml]` object directly into `Transform-PXXml` via the PowerShell pipeline:

```powershell
[xml]$xmlInput = "<root><message>Hello, World!</message></root>"

$xmlInput | Transform-PXXml `
	-PackageResolution @{ TargetComposition = "pester-tests" } `
	-Processor "xmlcalabash" `
	-Pipeline "./test_data/xmlpassthru.xpl" `
	-OutPort @{ result = (Join-Path $env:TEMP "powerxml-output.xml") }
```

Each piped record is a separate invocation, like other PowerShell cmdlets: `"<a/>", "<b/>" | Transform-PXXml ...` runs the pipeline twice and emits one result per record, and zero records run nothing. To pass several documents to a single run as a document sequence, bind them to a port with `-InPort @{ source = @($doc1, $doc2) }` (see below). If `-OutPort` names a file, each record's run overwrites it, so use stdout when piping multiple records.

---

### Document Sequences as Object Arrays

When a pipeline produces multiple documents, `Transform-PXXml` returns an array of `[xml]` objects. Each element is a fully navigable `XmlDocument`:

```powershell
[xml]$doc1 = "<root><message>Doc1</message></root>"
[xml]$doc2 = "<root><message>Doc2</message></root>"

$results = Transform-PXXml `
	-PackageResolution @{ TargetComposition = "pester-tests" } `
	-Processor "xmlcalabash" `
	-Pipeline "./test_data/xmlseqpassthru.xpl" `
	-InPort @{ source = @($doc1, $doc2) }

# Each result is a native [xml] object
$results[0].root.message  # => "Doc1"
$results[1].root.message  # => "Doc2"

# Use standard PowerShell pipeline operations
$results | ForEach-Object { $_.root.message }
```

---

### Chain Transforms with the PowerShell Pipeline

Since inputs and outputs are native .NET objects, you can chain transformations naturally:

```powershell
# Run a pipeline, then query the XML result
$doc1 = [xml]"<root><message>Doc1</message></root>"
$doc2 = [xml]"<root><message>Doc2</message></root>"
$messages = Transform-PXXml `
	-PackageResolution @{ TargetComposition = "pester-tests" } `
	-Processor "xmlcalabash" `
	-Pipeline "./test_data/xmlseqpassthru.xpl" `
	-InPort @{ source = @($doc1, $doc2) } |
	ForEach-Object { ([xml]$_).root.message }

# $messages is now a string array: @("Doc1", "Doc2")
```
For more details, see the module documentation or run `Get-Help Transform-PXXml` in PowerShell.

## Input Resolution

`Transform-PXXml` accepts inputs in several forms, resolved in this order:

- **Filesystem paths** via `-Pipeline` / `-InPort` (the default)
- **Direct XML content** via a parameter — strings and .NET XML objects are written to a temporary file automatically
- **STDIN** via the PowerShell pipeline (piped input is passed to the processor's default port)
- **URIs** — passed through to the processor, which fetches them. PowerXML does not validate or restrict URI schemes: what is supported depends on the target engine (the Java resource resolution used by the XProc processors, .NET/MSXML/libxml2 for the XSLT engines). `file://` and `http(s)://` are verified to work on both XProc processors
- **Package URLs** — values starting with `pkg:` are resolved through PolyglotPM into the local repository. Select a file inside the package with the `filename` qualifier (maven and nuget packages, where it has no download meaning) or a `#subpath` (any package type; for github/codeberg/sourceforge purls, where `filename` names the downloadable asset, use `#subpath`)

```powershell
# Illustrative: requires network access and a package containing helloWorld.xpl.
Transform-PXXml `
	-Processor "xmlcalabash" `
	-Pipeline "pkg:codeberg/xmlcalabash/xmlcalabash3@3.0.54?filename=xmlcalabash-3.0.54.zip#helloWorld.xpl"

# Illustrative: replace this example PURL and filename with an existing Maven package.
Transform-PXXml `
	-Processing "xslt" -Processor "dotnet" `
	-Pipeline "pkg:maven/nist.gov/oscal-thing?filename=convert.xsl"

# A file URI as input
$inputUri = ([uri](Resolve-Path "./test_data/order.xml").Path).AbsoluteUri
Transform-PXXml `
	-Processor "xmlcalabash" `
	-Step "p:identity" `
	-InPort @{ source = $inputUri }
```

When a purl resolves to a directory, a file selector is required; ambiguous `filename` matches throw. Single-file artifacts are used directly. Purls that fail to resolve throw a clear error naming the purl and the expected selectors.

## Temporary File Ownership

Each `Transform-PXXml` pipeline record owns its generated XML inputs,
stylesheets, MIME part files, and Morgana step shell. Processor adapters own
generated configurations and stdin files. These files are removed in `finally`
blocks on success and failure, after output has been read. Repeated calls do not
retain payloads, and creating an extension-specific file does not leave an empty
`.tmp` companion behind.

Existing input, stylesheet, catalog and configuration files remain caller-owned.
Output files (including multiplex output) and installed package-cache files also
remain in place. Cleanup targets only the exact paths created by the invocation;
it never scans or sweeps the shared temporary directory. Cleanup failures are
reported with the affected path.

When called directly, `ConvertTo-PXXmlConfig` intentionally returns a temporary
path whose lifetime belongs to the caller. Remove that path in your own `finally`
block. The same ownership contract applies to internal path-returning helpers
`Resolve-PXXmlInput` and `New-PXStepShell` when used outside a transformation.
If input materialization fails partway through a standalone call, files created
by that failed call are removed rather than transferred.

## Phoenixml Setup and Runtime Support

The bundled `phoenixml` composition pins PhoenixmlDb.Core 2.5.0 and
PhoenixmlDb.XQuery/Xslt 2.9.0. Their assemblies target .NET 8 and .NET 10.
PowerXML selects the newest library target compatible with the hosting runtime,
not the alphabetically last directory.

| Engine | PowerShell / runtime |
|---|---|
| Phoenixml | PowerShell 7.4+ on .NET 8+; Windows, Linux, and macOS |
| .NET XslCompiledTransform | Windows PowerShell 5.1 or PowerShell Core |
| MSXML / Altova COM | Windows, with the respective COM engine installed |
| xsltproc | Windows PowerShell or PowerShell Core, with `xsltproc` on PATH |

Install the resolver explicitly before using Phoenixml:

```powershell
$resolverParams = @{
	Name = "AnyPackage.NuGet"
	RequiredVersion = "0.1.0"
	Scope = "CurrentUser"
	Repository = "PSGallery"
	ErrorAction = "Stop"
}
Install-Module @resolverParams

$transformParams = @{
	Processing = "xslt"
	Processor = "phoenixml"
	Pipeline = "./test_data/hello.xsl"
	InPort = "./test_data/order.xml"
	Options = @{ greeting = "Hello"; name = "Phoenixml" }
}
Transform-PXXml @transformParams
```

The resolver downloads the transitive dependency closure from NuGet. The first
run requires network access; later runs reuse the installed packages while their
dependency markers match the target framework. Changing
`POWERXML_NUGET_FRAMEWORK` invalidates the markers. For Phoenixml, this override
must name a .NET 8+ target no newer than the host runtime; normally leave it unset.
The resolver remains required on cached runs so incomplete caches cannot silently
fall back to the three root packages.

Unsupported runtimes and missing resolvers fail before package downloads.
Incomplete dependency resolution and assembly-loading failures also stop the
transformation with actionable errors. Restart PowerShell after changing engine
package versions: loaded assemblies cannot be replaced in the same process.
CI provisions the resolver and runs fresh-process transformations with the real
pinned engine on its PowerShell Core hosts, checking returned results, parameters,
file output, and cache reuse. Mock-engine unit tests are not the compatibility gate.

## XSLT Output Serialization

The `dotnet` processor serializes according to the stylesheet's `xsl:output` (method, indent, omit-xml-declaration, encoding). Output is not indented unless the stylesheet asks for it. Files written through `-OutPort` use the stylesheet's encoding (BOM-free UTF-8 by default). Returned strings are UTF-16 in memory, so an XML declaration in a returned string reports `utf-16` even when the stylesheet requests another encoding.

## Running Without PolyglotPM

Tools that manage their own jars (or ship a processor layout that PolyglotPM's directory conventions do not match) can pass a ready-made Java classpath with `-ClassPath` (XProc only). The classpath is used verbatim — order is preserved — and dependency resolution, processor discovery, and config generation are all bypassed:

```powershell
# Illustrative: replace these paths with your installed jars and configuration.
Transform-PXXml `
	-Processor "morganaxproc" `
	-ClassPath "C:/tools/lib/xercesImpl.jar;C:/tools/libraries/*;C:/tools/MorganaXProc-IIIse.jar" `
	-Configuration "C:/tools/config/morgana.xml" `
	-Step "p:xslt" `
	-InPort @{ source = "./test_data/order.xml"; stylesheet = "./test_data/identity.xsl" }
```

Use `-PassthroughJava` for JVM options such as javaagents. When `-ClassPath` is given without `-Configuration`, no processor config is generated — supply your own if you need connectors.

## Multipart MIME

Documents can travel in and out of `Transform-PXXml` as a single `multipart/mixed` file, with an `X-Port` header naming the port each part belongs to.

**As input** — any `-InPort` value that points at a multipart file is detected automatically: parts are parsed and routed to the ports named by their `X-Port` headers (parts without an `X-Port` go to the port the file was bound to, in order, as a sequence):

```powershell
# Illustrative: routed.mime must contain source and stylesheet MIME parts.
Transform-PXXml `
	-Processor "xmlcalabash" `
	-Step "p:xslt" `
	-InPort @{ source = "./routed.mime" }
```

**As output** — `-MultiplexOutput` writes every output (STDOUT documents plus any bound output ports) to one multipart file, STDOUT documents labeled with the conventional `result` port:

```powershell
Transform-PXXml `
	-Processor "xmlcalabash" `
	-Step "p:xslt" `
	-InPort @{ source = "./test_data/order.xml"; stylesheet = "./test_data/identity.xsl" } `
	-MultiplexOutput (Join-Path $env:TEMP "powerxml-out.mime")
```

Use `ConvertTo-PXMimeMultipart` to build such files yourself from parts with `Port`, `Content`, and `ContentType` properties. This works identically on both XProc processors (PowerXML handles the multipart format itself rather than relying on engine-specific options).

**Payload fidelity** — `Parse-PXMimeMultipart` keeps each payload exactly as written: leading and trailing whitespace and CRLF/LF line breaks are preserved, and only the line break that belongs to the boundary delimiter is removed. A blank line before a delimiter is therefore part of the payload. `ConvertTo-PXNativeType` and multipart `-InPort` input decode `Content-Transfer-Encoding` (`7bit`, `8bit`, `binary`, `base64`, `quoted-printable`) before parsing XML or JSON, and honor the `charset` parameter for text. Unsupported encodings, malformed base64 or quoted-printable data, and unknown charsets throw instead of returning corrupted data. Binary media types (`image/*`, `audio/*`, `video/*`, `application/octet-stream`) with no declared encoding still accept base64 text for backward compatibility. Multipart files are read as UTF-8.

## Composition Registry

Register a named composition once per session and select it as the default; `Transform-PXXml` then uses it whenever no `-PackageResolution` is given, resolving it a single time and caching the resolved paths (so the PolyglotPM engine does not run on every call):

```powershell
Register-PXComposition -Name "my-work" -TargetComposition "oscal" -GetLatest
Select-PXComposition -Name "my-work"

Transform-PXXml `
	-Processor "xmlcalabash" `
	-Pipeline "./test_data/helloWorld.xpl"
```

Explicit `-PackageResolution` always wins over the session default. Re-register a composition to refresh its cached paths (relevant with `-GetLatest`).

## Configuration

`-Configuration` accepts three forms for the XProc processors:

- **Omitted** — MorganaXProc gets an auto-generated config: the XSLT/XQuery connector is auto-detected from the Saxon jar on the classpath (Saxon 12.3+ uses `Saxon12-3`, earlier 12.x uses `Saxon12`, etc.) and the NineML/MarkupBlitz invisible-XML connectors are registered (harmless when their jars are absent). XML Calabash generates its own mimetype configuration internally. With `-ClassPath`, neither processor generates a default configuration.
- **A hashtable** — settings 1-1 with the engine's XML/JSON shape, merged over the auto-detected defaults (explicit entries win). XML Calabash also accepts explicit hashtables with `-ClassPath`, without injecting the default mimetype settings:

```powershell
Transform-PXXml `
	-Processor "morganaxproc" `
	-Step "p:xslt" `
	-InPort @{ source = "./test_data/order.xml"; stylesheet = "./test_data/identity.xsl" } `
	-Configuration @{ "xslt-connector" = "Saxon12-3" }
```

- **A file path** — used as-is with no merging.

Use `ConvertTo-PXXmlConfig` to build a config file from a hashtable yourself
(keys become elements and `'@'`-prefixed keys become attributes). Call
`Get-PXMorganaAutoConfig -Paths $jarPaths` with an array of resolved jar paths
to inspect the detected Morgana connectors.

## Failure Behavior

When an XProc processor exits with a non-zero code (a failed or invalid pipeline, a missing step, or a connector error), `Transform-PXXml` throws with the engine's exit code and captured output instead of returning the error text as a result. Successful runs return the STDOUT documents as usual.

## 1.0 Parameter and Return Contract

The module manifest declares PowerShell 5.1 as the common engine floor and
supports the Desktop and Core editions. PowerShell Core support starts at 7.5;
Windows PowerShell 5.1 is also supported. The processor-specific OS, .NET,
Java, and external-tool requirements are listed in
[Runtime compatibility](COMPATIBILITY.md).

| Processing | Supported processors | Supported invocation |
|---|---|---|
| XProc | `xmlcalabash`, `morganaxproc` | `-Pipeline` or `-Step`; XProc options, configuration, catalogs, classpaths, passthrough arguments, and output collection apply. |
| XSLT | `dotnet`, `msxml`, `altova`, `xsltproc`, `phoenixml` | `-Pipeline` only; `-PackageResolution` is supported only with `phoenixml`. |

XProc-only parameters passed to XSLT, or a processor paired with the wrong
processing type, throw before dependency resolution or processor startup.
`-OptionExpressions` is limited to the two XProc processors. `-Step` is
XProc-only.

`Transform-PXXml` writes results to the PowerShell success-output stream; it
does not wrap them in a result object. Capture with `@(...)` when you need to
preserve zero, one, or multiple output values:

- XProc emits standard-output documents in order. XML recognized by the output
  parser is a `System.Xml.XmlDocument`; unframed single output remains a string.
  Engine framing can therefore affect the value type.
- A sequence emits one success-output value per document. Use
  `@($result).Count` to inspect its cardinality.
- XProc `-OutPort` writes files without adding their contents to the success
  stream. `-CollectOutput` appends parsed output-file documents after standard
  output and leaves the files in place.
- `-MultiplexOutput` writes standard-output and bound output-port documents to
  a multipart file without suppressing standard output. When combined with
  `-CollectOutput`, the output-port documents are also appended to the
  success-output stream.
- XSLT returns a string when no `-OutPort` is bound. With `-OutPort`, it writes
  the result file and emits no success-output value.

Some package-manager fallbacks are intentional: unsupported `GetLatest`
lookups warn and keep the SBOM-pinned version, and optional NuGet closure
resolution can warn and return the packages already listed in the SBOM.
Phoenixml requires a complete NuGet closure and throws if it cannot be
resolved. Invalid SBOMs, missing referenced components, unsupported PURL types,
and local repository creation failures throw catchable errors.

## Using CycloneDX SBOMs

PowerXML uses the CycloneDX Software Bill of Materials (SBOM) as a manifest format. PolyglotPM understands a small subset of CycloneDX structures, primarily components and compositions. Components are defined with Package URLs (PURLs) that specify where to retrieve them from various package ecosystems. Components can be grouped into named compositions and selected for XProc or Phoenixml processing through `-PackageResolution @{ TargetComposition = "name" }`.

Notes

- PolyglotPM resolves dependencies for XProc and for the Phoenixml XSLT processor. Other XSLT processors do not use package resolution.
- Commands such as `Test-Composition` are exported by the nested Polyglot module, not by PowerXML. Import `./polyglot/polyglot.psm1` explicitly before calling them.
