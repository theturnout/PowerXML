# WinPS 5.1 compatibility: define platform variables that only exist in PS Core 6+
if (-not (Get-Variable IsWindows -Scope Global -ErrorAction SilentlyContinue)) {
    $global:IsWindows = $true
    $global:IsLinux = $false
    $global:IsMacOS = $false
}

# WinPS 5.1 compatibility: System.Xml.Linq is auto-loaded in .NET Core but not .NET Framework
Add-Type -AssemblyName System.Xml.Linq -ErrorAction SilentlyContinue

. "$PSScriptRoot\xproc.ps1"
. "$PSScriptRoot\xslt.ps1"

<#
.PARAMETER InputObject
The input to resolve, which can be an XML object or a string containing XML content.
.PARAMETER Extension
The file extension to use for the temporary file if the input is XML content. Default is "xml". Only matters if the processor handles files of certain extensions differently.
.PARAMETER TargetEncoding
The target encoding to use when writing the XML content to a temporary file. Default is "UTF8". Supported encodings include "UTF8", "UTF16", "UTF16LE", "UTF16BE", "ISO-8859-1", and "US-ASCII".
.NOTES
Any XML input will be rewritten to a temporary file with the given extension and encoding, and the path to that file will be returned. Non-XML input (e.g. a file path or URI) is returned as-is. A path-like string that matches no existing file throws: passing it through unchanged would make the processor treat the path text as document content, surfacing later as a confusing XML parse error.
Standalone callers own returned generated paths and must remove them after use.
Invoke-PXXml supplies an ownership list and removes generated files per record,
including on failure. Existing paths and package-cache artifacts are never owned.
#>
function Resolve-PXXmlInput {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        $InputObject,
        [string]$Extension = "xml",        
        [string]$TargetEncoding = "UTF8",
		[System.Collections.Generic.List[string]]$TemporaryFiles
    )
	$ownsFiles = $null -eq $TemporaryFiles
	if ($ownsFiles) { $TemporaryFiles = [System.Collections.Generic.List[string]]::new() }
	$completed = $false
	try {
    $xmlTypes = @(
        'System.Xml.XmlDocument',
        'System.Xml.Linq.XDocument',
        'System.Xml.Linq.XElement',
        'System.Xml.XmlElement',
        'System.Xml.XmlNode'
    )
    $isXml = $false
    if ($null -ne $InputObject) {
        if ($InputObject -is [array]) {
            $resolvedArray = @()
            foreach ($item in $InputObject) {
				$resolveParams = @{
					InputObject = $item
					Extension = $Extension
					TargetEncoding = $TargetEncoding
					TemporaryFiles = $TemporaryFiles
				}
				$resolvedArray += Resolve-PXXmlInput @resolveParams
            }
			$completed = $true
            return $resolvedArray
        }
        if ($xmlTypes -contains $InputObject.GetType().FullName) {
            $isXml = $true
        }
        elseif ($InputObject -is [string] -and $InputObject -like "pkg:*") {
            # Package URLs resolve through PolyglotPM to a local file (#31)
            return Resolve-PXPurlInput -PurlString $InputObject
        }
        elseif ($InputObject -is [string]) {
            # try to parse the string as XML
            try {
                [xml]$tryXml = $InputObject
                if ($tryXml.DocumentElement -or $tryXml.Root) {
                    $isXml = $true
                }
            }
            catch {
                $isXml = $false
            }
        }
    }
    if ($isXml) {
		$tempFile = New-PXTemporaryFile -Extension ".$Extension" -TemporaryFiles $TemporaryFiles
        $encoding = $TargetEncoding.ToUpperInvariant()
        if ($InputObject -is [string]) {
            $xmlContent = $tryXml.OuterXml
        }
        elseif ($InputObject -is [System.Xml.Linq.XNode]) {
            # System.Xml.Linq types (XDocument, XElement) use ToString(),
            # and the declaration must be prepended for XDocument.
            if ($InputObject -is [System.Xml.Linq.XDocument] -and $InputObject.Declaration) {
                $xmlContent = $InputObject.Declaration.ToString() + "`n" + $InputObject.ToString()
            }
            else {
                $xmlContent = $InputObject.ToString()
            }
        }
        else {
            $xmlContent = $InputObject.OuterXml
        }
        if ($encoding -eq "UTF8") {
            [System.IO.File]::WriteAllText($tempFile, $xmlContent, [System.Text.UTF8Encoding]::new($false))
        }
        else {
            $writeParams = @{
                Path = $tempFile
                Value = $xmlContent
                Encoding = $encoding
                ErrorAction = "Stop"
            }
            Set-Content @writeParams
        }
		$completed = $true
        return $tempFile
    }
    else {
        # Fail fast: a path-like string that matches no existing file is almost
        # certainly a mistake. Passing it through unchanged makes the processor
        # treat the path text as document content, which surfaces later as a
        # confusing XML parse error ("Data at the root level is invalid") far
        # from the actual problem. URIs are passed through (processors can
        # fetch them), and so is text that does not look like a path.
        if ($InputObject -is [string]) {
            $isUri = $InputObject -match '^[A-Za-z][A-Za-z0-9+.-]*://'
            $looksLikePath = (-not $isUri) -and
                (($InputObject -match '[\\/]') -or ($InputObject -match '\.[A-Za-z0-9]{1,5}$'))
            if ($looksLikePath -and -not (Test-Path -LiteralPath $InputObject -PathType Leaf)) {
                throw "Input '$InputObject' is not valid XML and does not match an existing file. Bind an existing file path, a URI, or well-formed XML content."
            }
        }
        return $InputObject
    }
	}
	finally {
		if ($ownsFiles -and -not $completed) {
			Remove-PXTemporaryFiles -Paths $TemporaryFiles.ToArray()
		}
	}
}
<#
.SYNOPSIS
Resolves a Package URL input to a local file path.
.DESCRIPTION
Resolves the purl through PolyglotPM (fetching it into the local repository if not
already cached) and locates the requested file within the installed package: via
the purl #subpath (relative to the package directory), via the filename qualifier
for package types where it has no download meaning (maven, nuget — searched
recursively within the package directory), or the artifact itself when the purl
resolves to a single file. For github, codeberg, and sourceforge purls the filename
qualifier names the downloadable asset; use #subpath to select a file within those
packages.
.PARAMETER PurlString
The Package URL, e.g. "pkg:maven/org.example/lib@1.0?filename=convert.xpl".
.OUTPUTS
The local file path.
#>
function Resolve-PXPurlInput {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PurlString
    )
    $purl = ConvertFrom-PkgUri $PurlString
    $paths = Get-PackageFromPurl -Purl $purl
    $packagePath = if ($paths -is [array]) { $paths[0] } else { $paths }
    if ($packagePath -and (Test-Path $packagePath -PathType Leaf) -and
        ([System.IO.Path]::GetExtension($packagePath) -in @('.zip', '.nupkg'))) {
        $packagePath = Install-Package -DownloadedPath $packagePath `
            -Name $purl.Name -Version $purl.Version
    }

    if (-not $packagePath -or -not (Test-Path $packagePath)) {
        throw "The purl did not resolve to an installed package (purl: $PurlString). For github, codeberg, and sourceforge purls the filename qualifier names the downloadable asset; use #subpath to select a file inside the package."
    }

    $subpath = if ($purl.Subpath) { $purl.Subpath.TrimStart("#") } else { $null }
    $fileName = if ($null -ne $purl.QualifiersParsed) { $purl.QualifiersParsed["filename"] } else { $null }

    if ($subpath) {
        $candidate = Join-Path $packagePath $subpath
        if (Test-Path $candidate -PathType Leaf) {
            return $candidate
        }
        throw "File '$subpath' not found within package at '$packagePath' (purl: $PurlString)."
    }

    # For types where the filename qualifier has no download meaning (maven, nuget),
    # it selects the file inside the installed package
    $downloadTypes = @("github", "codeberg", "sourceforge")
    if ($fileName -and $purl.Type -notin $downloadTypes) {
        $matches = @(Get-ChildItem -Path $packagePath -Filter $fileName -Recurse -File -ErrorAction SilentlyContinue)
        if ($matches.Count -eq 0) {
            throw "File '$fileName' not found within package at '$packagePath' (purl: $PurlString)."
        }
        if ($matches.Count -gt 1) {
            $found = ($matches | ForEach-Object { $_.FullName }) -join "', '"
            throw "File '$fileName' is ambiguous within package at '$packagePath': '$found'. Use a #subpath instead."
        }
        return $matches[0].FullName
    }

    if (Test-Path $packagePath -PathType Leaf) {
        return $packagePath
    }
    throw "The purl resolves to a directory at '$packagePath'; specify ?filename= or a #subpath to select a file within it (purl: $PurlString)."
}
<#
.SYNOPSIS
Detects the primary port of an XProc pipeline.
.DESCRIPTION
Returns the name of the pipeline's primary input or output port by inspecting the top-level p:declare-step declaration. Preference order: the port marked primary="true", the only declared port when there is exactly one, and finally the conventional fallback ("source" for inputs, "result" for outputs). Unparseable or non-XProc documents also fall back to the convention.
.PARAMETER PipelinePath
Path to the XProc pipeline document.
.PARAMETER Direction
Whether to inspect input or output ports.
.OUTPUTS
The port name as a string.
#>
function Get-PXPrimaryPort {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$PipelinePath,
        [Parameter(Mandatory = $true)]
        [ValidateSet("Input", "Output")]
        [string]$Direction
    )
    $fallback = if ($Direction -eq "Input") { "source" } else { "result" }
    try {
        [xml]$pipelineXml = Get-Content -Path $PipelinePath -Raw -ErrorAction Stop
    }
    catch {
        return $fallback
    }
    $namespace = @{ p = "http://www.w3.org/ns/xproc" }
    $ports = @(Select-Xml -Xml $pipelineXml -XPath "/p:declare-step/p:$($Direction.ToLower())" -Namespace $namespace)
    if ($ports.Count -eq 0) {
        return $fallback
    }
    foreach ($port in $ports) {
        if ($port.Node.GetAttribute("primary") -in @("true", "1")) {
            return $port.Node.GetAttribute("port")
        }
    }
    if ($ports.Count -eq 1) {
        return $ports[0].Node.GetAttribute("port")
    }
    return $fallback
}
# Session-scoped namespace registry, populated by Register-PXNamespace and merged
# into Invoke-PXXml invocations (explicit -Namespace entries take precedence)
$script:NamespaceRegistry = @{}

# Session-scoped composition registry, populated by Register-PXComposition (#12).
# Invoke-PXXml uses the selected default composition when no -PackageResolution
# is given, and caches resolved paths so the PolyglotPM engine runs once per
# composition instead of on every call
$script:PXCompositionRegistry = @{}
$script:PXPDefaultComposition = $null

<#
.SYNOPSIS
Registers a named software composition for the session.
.DESCRIPTION
Stores the composition's resolution settings under a session-scoped name for use
by Invoke-PXXml (via Select-PXComposition). The composition is resolved
through PolyglotPM on first use and the resolved paths are cached for subsequent
calls. Re-register to refresh a cached composition (relevant with -GetLatest).
.PARAMETER Name
The session-scoped composition name.
.PARAMETER TargetComposition
The composition in the SBOM to resolve. Defaults to the first composition.
.PARAMETER SbomPath
Path to a CycloneDX SBOM XML file. Defaults to the bundled sbom.xml.
.PARAMETER GetLatest
Resolves the latest version for supported package types.
.PARAMETER AdditionalPackages
Purl strings merged into the SBOM before resolution.
.PARAMETER ValidateSbom
Runs XSD schema validation when loading the SBOM.
#>
function Register-PXComposition {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidatePattern("^[A-Za-z_][\w.-]*$")]
        [string]$Name,
        [string]$TargetComposition,
        [string]$SbomPath,
        [switch]$GetLatest,
        [string[]]$AdditionalPackages,
        [switch]$ValidateSbom
    )
    if ($script:PXCompositionRegistry.ContainsKey($Name)) {
        Write-Warning "Composition '$Name' is already registered; overwriting."
    }
    $resolution = @{}
    if ($SbomPath) { $resolution.SbomPath = $SbomPath }
    if ($TargetComposition) { $resolution.TargetComposition = $TargetComposition }
    if ($GetLatest) { $resolution.GetLatest = $true }
    if ($AdditionalPackages) { $resolution.AdditionalPackages = @($AdditionalPackages) }
    if ($ValidateSbom) { $resolution.ValidateSbom = $true }
    $script:PXCompositionRegistry[$Name] = @{
        Resolution = $resolution
        Paths      = $null
    }
}

<#
.SYNOPSIS
Removes registered software compositions from the session.
.DESCRIPTION
Unregisters one or more named compositions. Unknown names are ignored (a verbose
message is written). Removing the selected default clears that selection.
#>
function Unregister-PXComposition {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [string[]]$Name
    )
    process {
        foreach ($compositionName in $Name) {
            if ($script:PXCompositionRegistry.ContainsKey($compositionName)) {
                $script:PXCompositionRegistry.Remove($compositionName)
                if ($script:PXPDefaultComposition -eq $compositionName) {
                    $script:PXPDefaultComposition = $null
                }
            }
            else {
                Write-Verbose "Composition '$compositionName' was not registered."
            }
        }
    }
}

<#
.SYNOPSIS
Gets the software compositions registered for the session.
.PARAMETER Name
Optional name filter. When omitted, all registered compositions are returned.
.OUTPUTS
One object per registered composition with Name, TargetComposition, SbomPath,
GetLatest, AdditionalPackages, ValidateSbom, Resolved, and Paths properties.
#>
function Get-PXComposition {
    [CmdletBinding()]
    param(
        [string]$Name
    )
    $keys = if ($Name) {
        @($script:PXCompositionRegistry.Keys | Where-Object { $_ -eq $Name })
    }
    else {
        @($script:PXCompositionRegistry.Keys)
    }
    foreach ($key in ($keys | Sort-Object)) {
        $entry = $script:PXCompositionRegistry[$key]
        [PSCustomObject]@{
            Name               = $key
            TargetComposition  = $entry.Resolution.TargetComposition
            SbomPath           = $entry.Resolution.SbomPath
            GetLatest          = [bool]$entry.Resolution.GetLatest
            AdditionalPackages = $entry.Resolution.AdditionalPackages
            ValidateSbom       = [bool]$entry.Resolution.ValidateSbom
            Resolved           = ($null -ne $entry.Paths)
            Paths              = $entry.Paths
            IsDefault          = ($script:PXPDefaultComposition -eq $key)
        }
    }
}

<#
.SYNOPSIS
Selects the default software composition for the session.
.DESCRIPTION
Sets the registered composition used by Invoke-PXXml when no -PackageResolution
is given. Explicit -PackageResolution entries always take precedence.
.PARAMETER Name
The registered composition to select.
#>
function Select-PXComposition {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [string]$Name
    )
    if (-not $script:PXCompositionRegistry.ContainsKey($Name)) {
        throw "Composition '$Name' is not registered. Register it with Register-PXComposition first."
    }
    $script:PXPDefaultComposition = $Name
}

<#
.SYNOPSIS
Registers a namespace prefix for the session.
.DESCRIPTION
Adds a prefix-to-URI mapping to the session-scoped registry. Invoke-PXXml merges the registry with its -Namespace parameter (explicit parameter entries take precedence) when invoking XProc processors.
.PARAMETER Prefix
The namespace prefix, e.g. "pre" for use with namespaced options like "pre:opt".
.PARAMETER Uri
The namespace URI the prefix maps to.
#>
function Register-PXNamespace {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ValidatePattern("^[A-Za-z_][\w.-]*$")]
        [string]$Prefix,
        [Parameter(Mandatory = $true)]
        [string]$Uri
    )
    if ($script:NamespaceRegistry.ContainsKey($Prefix) -and $script:NamespaceRegistry[$Prefix] -ne $Uri) {
        Write-Warning "Prefix '$Prefix' was registered to '$($script:NamespaceRegistry[$Prefix])'; overwriting with '$Uri'."
    }
    $script:NamespaceRegistry[$Prefix] = $Uri
}

<#
.SYNOPSIS
Removes namespace prefixes from the session registry.
.DESCRIPTION
Unregisters one or more prefixes. Unknown prefixes are ignored (a verbose message is written). Accepts pipeline input from Get-PXNamespace.
.PARAMETER Prefix
The namespace prefix(es) to remove.
#>
function Unregister-PXNamespace {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true, ValueFromPipelineByPropertyName = $true)]
        [string[]]$Prefix
    )
    process {
        # NOTE: the loop variable must not differ from $Prefix by case alone —
        # PowerShell variables are case-insensitive, so a [string[]]-typed
        # parameter would coerce each element back into an array on assignment
        foreach ($prefixName in $Prefix) {
            if ($script:NamespaceRegistry.ContainsKey($prefixName)) {
                $script:NamespaceRegistry.Remove($prefixName)
            }
            else {
                Write-Verbose "Prefix '$prefixName' was not registered."
            }
        }
    }
}

<#
.SYNOPSIS
Gets the namespace prefixes registered for the session.
.PARAMETER Prefix
Optional prefix filter. When omitted, all registered prefixes are returned.
.OUTPUTS
One object per registered prefix with Prefix and Uri properties.
#>
function Get-PXNamespace {
    [CmdletBinding()]
    param(
        [string]$Prefix
    )
    $keys = if ($Prefix) {
        @($script:NamespaceRegistry.Keys | Where-Object { $_ -eq $Prefix })
    }
    else {
        @($script:NamespaceRegistry.Keys)
    }
    foreach ($key in ($keys | Sort-Object)) {
        [PSCustomObject]@{
            Prefix = $key
            Uri    = $script:NamespaceRegistry[$key]
        }
    }
}
<#
.SYNOPSIS
Transforms inputs using XML technologies
.PARAMETER InputObject
An XML object passed through the PowerShell pipeline. Each pipeline record is a separate transformation invocation.
.PARAMETER Processing
The kind of processing to run. Default xproc.
.PARAMETER Processor
The engine to use. XProc supports xmlcalabash and morganaxproc; XSLT supports dotnet, msxml, altova, xsltproc, and phoenixml, subject to each engine's runtime requirements.
.PARAMETER PackageResolution
Package resolution settings for XProc and the Phoenixml XSLT processor. Other
XSLT processors do not use package resolution:
  SbomPath            - Path to a CycloneDX SBOM XML file. Defaults to the bundled sbom.xml.
  TargetComposition   - The composition in the SBOM to resolve. An explicit package-resolution hashtable defaults to the first composition; otherwise the selected session composition is used before the bundled first composition.
  GetLatest           - When $true, resolves the latest version for supported package types
                        (codeberg, github) via their release API, replacing the SBOM-pinned version.
  AdditionalPackages  - A PURL string or array of PURLs to merge into the selected SBOM.
                        Matching components have their version replaced and hashes removed;
                        non-matching PURLs are added as new components.
  ValidateSbom        - When $true, runs XSD schema validation against the CycloneDX bom-1.5.xsd
                        schema when loading the SBOM. Throws on validation errors.
.PARAMETER Pipeline
An XProc pipeline or XSLT stylesheet, supplied as a file path, XML content string, or XML object. Mutually exclusive with Step.
.PARAMETER Step
An XProc step QName or unprefixed step name to run directly. Mutually exclusive with Pipeline and unsupported for XSLT.
.PARAMETER InPort
A hashtable of ports bound to inputs, e.g. @{input1='file1.xml', input2='file2.xml}. A single value (a path, XML string or object, or an array of documents for sequences) binds to the pipeline's primary input port.
.PARAMETER OutPort
A hashtable of ports bound to outputs, e.g. @{result='output.xml'}. A single value (a path) binds to the pipeline's primary output port.
.PARAMETER Catalog
XProc only. The path to an XML catalog file to use for resolving XML resources.
.PARAMETER Passthrough
XProc only. An array of parameters passed directly to the processor.
.PARAMETER PassthroughJava
XProc only. An array of parameters passed directly to the Java JVM.
.PARAMETER MergeOutput
XProc only. Merges the STDOUT and STDERR of the processor into a single stream. Default is true.
.PARAMETER Namespace
XProc only. A hashtable of namespace prefixes and URIs to use when processing the pipeline, e.g. @{ pre = "http://example.com/pre" }. Merged with the session-scoped registry (see Register-PXNamespace); explicit entries here take precedence.
.PARAMETER Configuration
XProc only. A path to an existing processor configuration, or a hashtable of settings. When omitted, PowerXML supplies Morgana defaults and XML Calabash uses its own defaults. With -ClassPath, no configuration is generated.
.PARAMETER MultiplexOutput
XProc only. When set, all outputs (STDOUT documents plus any bound output ports) are additionally written to this file as a multipart/mixed message with an X-Port header per part, suitable for feeding back as input. STDOUT documents are labeled with the conventional "result" port.
.PARAMETER ClassPath
XProc only. A ready-made Java classpath used verbatim (order preserved), bypassing PolyglotPM dependency resolution and processor discovery entirely — for tools that manage their own jars. Use -PassthroughJava for JVM options such as javaagents and -Configuration to supply a processor config file. When -ClassPath is given without -Configuration, no config is generated.
.PARAMETER Options
Literal string, boolean, or numeric XProc option values, or existing XSLT parameter bindings. Strings are never inferred to be XPath expressions.
.PARAMETER OptionExpressions
XProc only. A hashtable of explicit XPath expressions evaluated without a context item using the effective namespace bindings. Ordinary -Options values are literal strings, booleans, or numbers; an option cannot appear in both dictionaries.
.PARAMETER CollectOutput
For XProc, reads documents written to bound output-port files and includes them with the standard output documents in the returned result. Does not remove or change the output files.
.OUTPUTS
XProc emits strings or XmlDocuments from standard output, one value per
document; CollectOutput appends documents from bound output files. MultiplexOutput
writes a MIME file without suppressing standard output. XSLT emits a string
unless OutPort writes the result to a file, in which case it emits no value.
Use an array subexpression to preserve zero, one, or multiple output values.
#>
function Invoke-PXXml {
    [CmdletBinding(DefaultParameterSetName = "Pipeline")]
    param(
        [Parameter(ValueFromPipeline = $true)]
        $InputObject,        
        [ValidateSet("xproc", "xslt")]
        $Processing = "xproc",
        [ValidateSet("xmlcalabash", "morganaxproc", "dotnet", "msxml", "altova", "xsltproc", "phoenixml")]
        $Processor = "xmlcalabash",
        [hashtable]$PackageResolution,
        [Parameter(Mandatory = $true, ParameterSetName = "Pipeline")]
        $Pipeline,
        [Parameter(Mandatory = $true, ParameterSetName = "Step")]
        [string]$Step,
        [Alias("parameters")]
        [hashtable]$Options,
        [hashtable]$OptionExpressions,
        $InPort,
        $OutPort,
        [string]$Catalog,
        [array]$Passthrough,
        [array]$PassthroughJava,
        [bool]$MergeOutput = $true,
        [hashtable]$Namespace,
        $Configuration,
        [switch]$CollectOutput,
        [string]$MultiplexOutput,
        [string]$ClassPath
    )

    begin {
        # The body below runs once per pipeline record and reassigns these
        $originalInPort = $InPort
        $originalOutPort = $OutPort
    }

    process {
    $InPort = $originalInPort
    $OutPort = $originalOutPort
	$temporaryFiles = [System.Collections.Generic.List[string]]::new()
	try {

	if ($Processing -eq "xproc" -and $Processor -notin @("xmlcalabash", "morganaxproc")) {
	    throw "Processor '$Processor' is not supported for XProc processing. Supported processors: xmlcalabash, morganaxproc."
	}
	if ($Processing -eq "xslt" -and $Processor -notin @("dotnet", "msxml", "altova", "xsltproc", "phoenixml")) {
	    throw "Processor '$Processor' is not supported for XSLT processing. Supported processors: dotnet, msxml, altova, xsltproc, phoenixml."
	}
    if ($PSCmdlet.ParameterSetName -eq "Step" -and $Processing -ne "xproc") {
        throw "-Step is only supported for XProc processing. Use -Pipeline to run XSLT stylesheets."
    }
	if ($Processing -eq "xslt") {
	    $xprocOnlyParameters = @("Catalog", "Configuration", "MergeOutput", "Namespace", "Passthrough", "PassthroughJava")
	    foreach ($parameterName in $xprocOnlyParameters) {
	        if ($PSBoundParameters.ContainsKey($parameterName)) {
	            throw "-$parameterName is only supported for XProc processing."
	        }
	    }
	    if ($CollectOutput) {
	        throw "-CollectOutput is only supported for XProc processing."
	    }
	    if ($PSBoundParameters.ContainsKey("PackageResolution") -and $Processor -ne "phoenixml") {
	        throw "-PackageResolution is only supported for XProc processing and the Phoenixml XSLT processor."
	    }
	}
    if ($MultiplexOutput -and $Processing -ne "xproc") {
        throw "-MultiplexOutput is only supported for XProc processing."
    }
    if ($ClassPath -and $Processing -ne "xproc") {
        throw "-ClassPath is only supported for XProc processing."
    }
    if ($PSBoundParameters.ContainsKey("OptionExpressions") -and
        ($Processing -ne "xproc" -or $Processor -notin @("xmlcalabash", "morganaxproc"))) {
        throw "-OptionExpressions is only supported for the XML Calabash and Morgana XProc processors."
    }

    # Merge the session-scoped namespace registry (Register-PXNamespace) with the
    # -Namespace parameter; explicit parameter entries take precedence
    $registeredNamespaces = @(Get-PXNamespace)
    $effectiveNamespace = $null
    if ($Namespace -or $registeredNamespaces.Count -gt 0) {
        $effectiveNamespace = @{}
        foreach ($registered in $registeredNamespaces) {
            $effectiveNamespace[$registered.Prefix] = $registered.Uri
        }
        if ($Namespace) {
            foreach ($key in $Namespace.Keys) {
                $effectiveNamespace[$key] = $Namespace[$key]
            }
        }
    }
    if ($Processing -eq "xproc" -and $Processor -in @("xmlcalabash", "morganaxproc")) {
        $optionParams = @{
            Options = $Options
            OptionExpressions = $OptionExpressions
            Namespace = $effectiveNamespace
        }
        Get-PXXProcOptionBindings @optionParams | Out-Null
    }

    $pipelinePath = $null
    if ($PSCmdlet.ParameterSetName -eq "Pipeline") {
		$resolveParams = @{
			InputObject = $Pipeline
			Extension = $(if ($Processing -eq "xslt") { "xsl" } else { "xpl" })
			TemporaryFiles = $temporaryFiles
		}
		$pipelinePath = Resolve-PXXmlInput @resolveParams
    }

    # Resolve the step QName for direct step execution; unprefixed names get "p:"
    # and prefixes resolve through the effective namespace map ("p" is built in)
    $stepQName = $null
    if ($PSCmdlet.ParameterSetName -eq "Step") {
        $stepPrefix, $stepLocal = $Step -split ":", 2
        if (-not $stepLocal) {
            $stepQName = "p:$Step"
        }
        else {
            $xprocNamespace = "http://www.w3.org/ns/xproc"
            $prefixUri = if ($stepPrefix -eq "p") {
                $xprocNamespace
            }
            elseif ($effectiveNamespace -and $effectiveNamespace.ContainsKey($stepPrefix)) {
                $effectiveNamespace[$stepPrefix]
            }
            else {
                $null
            }
            if (-not $prefixUri) {
                throw "Step namespace prefix '$stepPrefix' is not bound. Register it with Register-PXNamespace or pass -Namespace."
            }
            $stepQName = $Step
        }
    }

    # Normalize single values (or arrays of documents) into default-port bindings.
    # Named hashtables are passed through unchanged. Direct step execution binds
    # to the conventional ports since there is no pipeline to introspect.
    if ($null -ne $InPort -and $InPort -isnot [hashtable] -and $InPort -isnot [System.Collections.Specialized.OrderedDictionary] -and @($InPort).Count -gt 0) {
        $portName = if ($Processing -eq "xproc") {
            if ($stepQName) { "source" } else { Get-PXPrimaryPort -PipelinePath $pipelinePath -Direction Input }
        }
        else {
            "source"
        }
        $InPort = @{ $portName = $InPort }
    }
    if ($null -ne $OutPort -and $OutPort -isnot [hashtable] -and $OutPort -isnot [System.Collections.Specialized.OrderedDictionary] -and @($OutPort).Count -gt 0) {
        $portName = if ($Processing -eq "xproc") {
            if ($stepQName) { "result" } else { Get-PXPrimaryPort -PipelinePath $pipelinePath -Direction Output }
        }
        else {
            "result"
        }
        $OutPort = @{ $portName = $OutPort }
    }
    # Multipart/mixed input files are parsed and their parts routed to ports by
    # their X-Port headers; parts without an X-Port go to the port the file was
    # bound to (#35)
    if ($InPort) {
        $expandedInPort = @{}
        foreach ($key in @($InPort.Keys)) {
            $val = $InPort[$key]
            $candidate = if ($val -is [string] -and $val.IndexOfAny([System.IO.Path]::GetInvalidPathChars()) -lt 0) { $val } else { $null }
            $isMime = $false
            $boundary = $null
            if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) {
                $firstLine = (Get-Content -Path $candidate -TotalCount 1 -Encoding UTF8 -ErrorAction SilentlyContinue)
                if ($firstLine -and $firstLine.Trim().StartsWith("--")) {
                    # Strip exactly the leading "--" delimiter; the boundary itself
                    # may legitimately begin with dashes
                    $boundary = $firstLine.Trim().Substring(2)
                    $mimeString = Get-Content -Path $candidate -Raw -Encoding UTF8
                    # Confirm it is really a multipart message via the end marker
                    $isMime = $mimeString.Contains("--$boundary--")
                }
            }
            if ($isMime) {
                foreach ($mimePart in @(ConvertFrom-PXMimeMultipart -MimeString $mimeString -Boundary $boundary)) {
                    $partPort = if ($mimePart.Headers["X-Port"]) { $mimePart.Headers["X-Port"] } else { $key }
                    $contentType = $mimePart.Headers["Content-Type"]
                    $mediaType = if ($contentType) { ($contentType -split ';', 2)[0].Trim() } else { '' }
                    $isXmlPart = $mediaType -in @('application/xml', 'text/xml') -or $mediaType -like '*+xml'
                    $extension = if ($isXmlPart) { '.xml' } else { '.txt' }
					$partFile = New-PXTemporaryFile -Extension $extension -TemporaryFiles $temporaryFiles
                    if ($isXmlPart) {
                        if ($contentType -match 'charset\s*=') {
                            # A MIME charset overrides XML encoding detection, so re-encode
                            # as UTF-8 and make the XML declaration say so
                            $xmlBytes = [byte[]](Get-PXMimePartBytes -MimePart $mimePart)
                            $xmlText = (Get-PXMimeCharset -Headers $mimePart.Headers).GetString($xmlBytes).TrimStart([char]0xFEFF)
                            $declaration = '<?xml version="1.0" encoding="UTF-8"?>'
                            if ($xmlText -match '^\s*<\?xml\s+version\s*=\s*([''"])([^''"]*)\1') {
                                $declaration = '<?xml version="' + $matches[2] + '" encoding="UTF-8"?>'
                                $xmlText = $xmlText -replace '^\s*<\?xml[^?]*\?>', ''
                            }
                            [System.IO.File]::WriteAllText($partFile, $declaration + $xmlText, (New-Object System.Text.UTF8Encoding($false)))
                        }
                        else {
                            # Decoded bytes keep the document's declared encoding intact
                            [System.IO.File]::WriteAllBytes($partFile, [byte[]](Get-PXMimePartBytes -MimePart $mimePart))
                        }
                    }
                    elseif ($mediaType -match '^text/|^application/json$|^application/.*\+json$') {
                        $partText = Get-PXMimePartText -MimePart $mimePart
                        [System.IO.File]::WriteAllText($partFile, $partText, (New-Object System.Text.UTF8Encoding($false)))
                    }
                    else {
                        [System.IO.File]::WriteAllBytes($partFile, [byte[]](Get-PXMimeBinaryBytes -MimePart $mimePart -MimeType $mediaType))
                    }
                    if ($expandedInPort.ContainsKey($partPort)) {
                        $existing = $expandedInPort[$partPort]
                        $expandedInPort[$partPort] = if ($existing -is [array]) { $existing + $partFile } else { @($existing, $partFile) }
                    }
                    else {
                        $expandedInPort[$partPort] = $partFile
                    }
                }
            }
            else {
                $expandedInPort[$key] = $val
            }
        }
        $InPort = $expandedInPort
    }
    
    $inPortProcessed = $null
    if ($InPort) {
        $inPortProcessed = @{}
        foreach ($key in $InPort.Keys) {
            $val = $InPort[$key]
			$resolveParams = @{
				InputObject = $val
				Extension = "xml"
				TemporaryFiles = $temporaryFiles
			}
			$inPortProcessed[$key] = Resolve-PXXmlInput @resolveParams
        }
    }
    if ($Processing -eq "xproc") {
        $localRepository = Get-LocalRepositoryPath

        # A ready-made classpath bypasses dependency resolution and processor
        # discovery entirely — the caller owns the jars (#8)
        if ($ClassPath) {
            [array]$Paths = @()
        }
        else {
            # Effective resolution (#12): explicit -PackageResolution wins, then the
            # session default composition (Select-PXComposition), then bundled defaults.
            # Registered compositions resolve once and cache their paths.
            $effectiveResolution = $PackageResolution
            $registryEntry = $null
            if (-not $effectiveResolution -and $script:PXPDefaultComposition) {
                $registryEntry = $script:PXCompositionRegistry[$script:PXPDefaultComposition]
                if ($registryEntry) {
                    $effectiveResolution = $registryEntry.Resolution
                }
            }

            if ($registryEntry -and $registryEntry.Paths) {
                [array]$Paths = $registryEntry.Paths
            }
            else {
                $sbomPath = if ($effectiveResolution -and $effectiveResolution.SbomPath) { $effectiveResolution.SbomPath } else { "$PSScriptRoot\sbom.xml" }
                $targetComposition = if ($effectiveResolution) { $effectiveResolution.TargetComposition } else { $null }
                $getLatest = if ($effectiveResolution) { [bool]$effectiveResolution.GetLatest } else { $false }
                $additionalPackages = if ($effectiveResolution -and $effectiveResolution.AdditionalPackages) {
                    @($effectiveResolution.AdditionalPackages)
                }
                else { $null }
                $validateSbom = if ($effectiveResolution) { [bool]$effectiveResolution.ValidateSbom } else { $false }

                $compositionParams = @{
                    SbomPath        = $sbomPath
                    LocalRepository = $localRepository
                }
                if ($targetComposition) {
                    $compositionParams.TargetComposition = $targetComposition
                }
                if ($getLatest) {
                    $compositionParams.GetLatest = $true
                }
                if ($additionalPackages) {
                    $compositionParams.AdditionalPackages = $additionalPackages
                }
                if ($validateSbom) {
                    $compositionParams.ValidateSbom = $true
                }

                [array]$Paths = Copy-SoftwareComposition @compositionParams | Select-Object -Unique
                if ($registryEntry) {
                    $registryEntry.Paths = $Paths
                }
            }
        }

        $result = $null
        if ($Processor -eq "xmlcalabash") {
            $result = Invoke-XmlCalabash `
                -Paths $Paths `
                -ClassPath $ClassPath `
                -Configuration $Configuration `
                -InputObject $InputObject `
                -Step $stepQName `
                -Pipeline $pipelinePath `
                -Options $Options `
                -OptionExpressions $OptionExpressions `
                -InPort $inPortProcessed `
                -OutPort $OutPort `
                -Catalog $Catalog `
                -Passthrough $Passthrough `
                -PassthroughJava $PassthroughJava `
                -MergeOutput $MergeOutput `
                -Namespace $effectiveNamespace `
                -CollectOutput:($CollectOutput -and -not $MultiplexOutput)
        }
        elseif ($Processor -eq "morganaxproc") {
            # MorganaXProc has no step-run CLI: synthesize a wrapper pipeline (#9)
            $morganaPipelinePath = $pipelinePath
            if ($stepQName) {
                $shellParams = @{
                    Step = $stepQName
                    Namespaces = $effectiveNamespace
                    InPort = $inPortProcessed
                    OutPort = $OutPort
                    Options = $Options
                    OptionExpressions = $OptionExpressions
					TemporaryFiles = $temporaryFiles
                }
                $morganaPipelinePath = New-PXStepShell @shellParams
            }
                $result = Invoke-MorganaXProc `
                    -Paths $Paths `
                    -ClassPath $ClassPath `
                    -InputObject $InputObject `
                    -Pipeline $morganaPipelinePath `
                    -Options $Options `
                    -OptionExpressions $OptionExpressions `
                    -InPort $inPortProcessed `
                    -OutPort $OutPort `
                    -Catalog $Catalog `
                    -Passthrough $Passthrough `
                    -PassthroughJava $PassthroughJava `
                    -MergeOutput $MergeOutput `
                    -Namespace $effectiveNamespace `
                    -Configuration $Configuration `
                    -CollectOutput:($CollectOutput -and -not $MultiplexOutput)
        }
        else {
            throw "Unsupported processor $Processor for processing type $Processing"
        }

        # Collect all outputs (STDOUT plus bound output ports) into one
        # multipart/mixed file with X-Port headers per part (#35)
        if ($MultiplexOutput) {
            $parts = @()
            $collectedFromFiles = @()
            foreach ($doc in @($result)) {
                $parts += @{ Port = "result"; Content = $doc }
            }
            if ($OutPort) {
                foreach ($key in @($OutPort.Keys)) {
                    $filePath = $OutPort[$key]
                    if ($filePath -is [string] -and (Test-Path $filePath -PathType Leaf)) {
                        $fileContent = Get-Content -Path $filePath -Raw
                        foreach ($doc in @($fileContent | Get-PXMultiXmlDocuments)) {
                            $parts += @{ Port = $key; Content = $doc }
                            if ($CollectOutput) {
                                $collectedFromFiles += $doc
                            }
                        }
                    }
                }
            }
            ConvertTo-PXMimeMultipart -Parts $parts -Path $MultiplexOutput | Out-Null
            if ($CollectOutput) {
                $result = @($result | Where-Object { $null -ne $_ }) + $collectedFromFiles
            }
        }
        return $result
    }
    elseif ($Processing -eq "xslt") {
        # For XSLT processing:
        # - pipeline parameter is the stylesheet
        # - inPort with 'source' key is the input XML
        # - outPort with 'result' key is the output file (optional)
        # - options are XSLT parameters
        
        $stylesheetPath = $pipelinePath
        
        # Get input XML from inPort 'source' key, or use first value
        $inputXmlPath = $null
        if ($null -ne $InputObject -and -not ($inPortProcessed -and $inPortProcessed.Count -gt 0)) {
			$resolveParams = @{
				InputObject = $InputObject
				Extension = "xml"
				TemporaryFiles = $temporaryFiles
			}
            $inPortProcessed = @{ source = Resolve-PXXmlInput @resolveParams }
        }
        if ($inPortProcessed -and $inPortProcessed.Count -gt 0) {
            if ($inPortProcessed.ContainsKey('source')) {
                $inputXmlPath = $inPortProcessed['source']
            }
            else {
                $inputXmlPath = $inPortProcessed.Values | Select-Object -First 1
            }
        }
        
        if (-not $inputXmlPath) {
            throw "XSLT processing requires input XML. Use -InPort @{source = 'input.xml'}"
        }
        
        # Get output file from outPort 'result' key, or use first value
        $outputFilePath = $null
        if ($OutPort -and $OutPort.Count -gt 0) {
            if ($OutPort.ContainsKey('result')) {
                $outputFilePath = $OutPort['result']
            }
            else {
                $outputFilePath = $OutPort.Values | Select-Object -First 1
            }
        }
        
        if ($Processor -eq "dotnet") {
            return Invoke-DotNetXslt `
                -Stylesheet $stylesheetPath `
                -InputXml $inputXmlPath `
                -OutputFile $outputFilePath `
                -Parameters $Options
        }
        elseif ($Processor -eq "msxml") {
            return Invoke-MsxmlXslt `
                -Stylesheet $stylesheetPath `
                -InputXml $inputXmlPath `
                -OutputFile $outputFilePath `
                -Parameters $Options
        }
        elseif ($Processor -eq "xsltproc") {
            return Invoke-XsltprocXslt `
                -Stylesheet $stylesheetPath `
                -InputXml $inputXmlPath `
                -OutputFile $outputFilePath `
                -Parameters $Options
        }
        elseif ($Processor -eq "altova") {
            return Invoke-AltovaXslt `
                -Stylesheet $stylesheetPath `
                -InputXml $inputXmlPath `
                -OutputFile $outputFilePath `
                -Parameters $Options
        }
        elseif ($Processor -eq "phoenixml") {
            # Phoenixml requires NuGet package resolution. The PhoenixmlDb
            # packages come from an SBOM: an explicit -PackageResolution.SbomPath,
            # or the bundled sbom.xml by default.
            $localRepository = Get-LocalRepositoryPath
            $sbomPath = if ($PackageResolution -and $PackageResolution.SbomPath) { $PackageResolution.SbomPath } else { "$PSScriptRoot\sbom.xml" }
            $targetComposition = if ($PackageResolution) { $PackageResolution.TargetComposition } else { $null }
            $getLatest = if ($PackageResolution) { [bool]$PackageResolution.GetLatest } else { $false }
            $additionalPackages = if ($PackageResolution -and $PackageResolution.AdditionalPackages) {
                @($PackageResolution.AdditionalPackages)
            }
            else { $null }
            $validateSbom = if ($PackageResolution) { [bool]$PackageResolution.ValidateSbom } else { $false }
			$null = Test-PXPhoenixmlPrerequisites

            $compositionParams = @{
                LocalRepository = $localRepository
                SbomPath        = $sbomPath
            }
            # Without an explicit target, resolve the SBOM's "phoenixml"
            # composition (the first composition would be an XProc one)
            if (-not $targetComposition) {
                $targetComposition = "phoenixml"
            }
            $compositionParams.TargetComposition = $targetComposition
			$compositionParams.RequireNuGetDependencies = $true
            if ($getLatest) {
                $compositionParams.GetLatest = $true
            }
            if ($validateSbom) {
                $compositionParams.ValidateSbom = $true
            }
            if ($additionalPackages) {
                $compositionParams.AdditionalPackages = $additionalPackages
            }

            [array]$Paths = Copy-SoftwareComposition @compositionParams | Select-Object -Unique

            return Invoke-PhoenixmlXslt `
                -Stylesheet $stylesheetPath `
                -InputXml $inputXmlPath `
                -OutputFile $outputFilePath `
                -Parameters $Options `
                -AssemblyPaths $Paths
        }
        else {
            throw "Unsupported processor '$Processor' for processing type 'xslt'. Supported processors: dotnet, msxml, xsltproc, altova, phoenixml"
        }
    }
    else {
        throw "Unsupported processing type '$Processing'. Supported types: xproc, xslt"
    }
	}
	finally {
		Remove-PXTemporaryFiles -Paths $temporaryFiles.ToArray()
	}
    }
}
