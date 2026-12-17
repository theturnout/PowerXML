#region MIME Multipart Parser
<#
.SYNOPSIS
    Parses a MIME multipart message and returns an array of hashtables representing each part.
.DESCRIPTION
    Accepts a string containing a MIME multipart message and a boundary string.
    Returns an array of hashtables with keys: Headers, Content.
#>
function ConvertFrom-PXMimeMultipart {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $MimeString,
        [Parameter(Mandatory)]
        [string] $Boundary
    )
    $parts = [System.Collections.ArrayList]::new()
    $startBoundary = "--$Boundary"
    $endBoundary = "--$Boundary--"
    
    # Split into lines that keep their terminators so payload bytes (including
    # CRLF versus LF) survive. The line break before a delimiter belongs to the
    # delimiter, not the payload (RFC 2046).
    $rawLines = [regex]::Split($MimeString, "(?<=\n)")
    
    $currentPart = $null
    $inHeaders = $false
    $headerLines = [System.Collections.ArrayList]::new()
    $contentLines = [System.Collections.ArrayList]::new()
    $foundEndBoundary = $false
    
    $joinPayload = {
        param($Lines)
        $payload = -join $Lines
        # Drop the single line break that precedes the delimiter
        if ($payload.EndsWith("`r`n")) { $payload.Substring(0, $payload.Length - 2) }
        elseif ($payload.EndsWith("`n")) { $payload.Substring(0, $payload.Length - 1) }
        else { $payload }
    }

    foreach ($rawLine in $rawLines) {
        if ($rawLine.Length -eq 0) { continue }
        $line = $rawLine -replace "\r?\n$", ""
        if ($line -eq $endBoundary -or $line.Trim() -eq $endBoundary) {
            # End of multipart - save current part if exists
            if ($null -ne $currentPart) {
                $currentPart.Content = & $joinPayload $contentLines
                [void]$parts.Add($currentPart)
            }
            $foundEndBoundary = $true
            break
        }
        elseif ($line -eq $startBoundary -or $line.Trim() -eq $startBoundary) {
            # Save previous part if exists
            if ($null -ne $currentPart) {
                $currentPart.Content = & $joinPayload $contentLines
                [void]$parts.Add($currentPart)
            }
            # Start new part
            $currentPart = @{ Headers = @{}; Content = "" }
            $inHeaders = $true
            $headerLines = [System.Collections.ArrayList]::new()
            $contentLines = [System.Collections.ArrayList]::new()
        }
        elseif ($null -ne $currentPart) {
            if ($inHeaders) {
                if ($line -eq "" -or $line -match "^\s*$") {
                    # Empty line marks end of headers
                    $inHeaders = $false
                    # Parse accumulated headers (already unfolded)
                    foreach ($headerLine in $headerLines) {
                        if ($headerLine -match "^([^:]+):\s*(.*)$") {
                            $currentPart.Headers[$matches[1].Trim()] = $matches[2].Trim()
                        }
                    }
                }
                elseif ($line -match "^[\s\t]+" -and $headerLines.Count -gt 0) {
                    # Folded header continuation - append to previous header line
                    # Replace leading whitespace with a single space per RFC 2822
                    $continuation = $line -replace "^[\s\t]+", " "
                    $lastIndex = $headerLines.Count - 1
                    $headerLines[$lastIndex] = $headerLines[$lastIndex] + $continuation
                }
                else {
                    [void]$headerLines.Add($line)
                }
            }
            else {
                [void]$contentLines.Add($rawLine)
            }
        }
    }
    
    # Handle case where message doesn't end with end boundary
    if (-not $foundEndBoundary -and $null -ne $currentPart) {
        $currentPart.Content = -join $contentLines
        [void]$parts.Add($currentPart)
    }
    
    # Output each part individually for proper pipeline support
    # This allows: ConvertFrom-PXMimeMultipart | ConvertTo-PXNativeType | ForEach-Object {...}
    foreach ($part in $parts) {
        Write-Output $part
    }
}
<#
.SYNOPSIS
    Builds a MIME multipart message from document parts.
.DESCRIPTION
    Produces the same multipart/mixed format that ConvertFrom-PXMimeMultipart reads:
    a generated boundary, a Content-Type header per part, and an X-Port header
    naming the port the part belongs to (so the message can be routed back to
    ports as input). XML documents and XML strings use application/xml content
    type. Native JSON objects are serialized as application/json; MIME wrappers
    retain their payload, content type, and transfer encoding. Returns the message
    as a string, or writes it to a file when -Path is given.
.PARAMETER Parts
    One or more objects with Port, Content, and optional ContentType properties.
.PARAMETER Path
    Optional file path to write the message to.
.OUTPUTS
    The multipart message string, or the file path when -Path is used.
#>
function ConvertTo-PXMimeMultipart {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [object[]]$Parts,
        [string]$Path
    )
    $boundary = "PowerXML-$([guid]::NewGuid().ToString('N'))"
    $lines = @()
    foreach ($part in $Parts) {
        $transferEncoding = $null
        $contentType = "text/plain"
        if ($part.Content -is [PowerXML.MimeContent]) {
            $wrapper = $part.Content
            $contentType = if ($wrapper.Headers['Content-Type']) { $wrapper.Headers['Content-Type'] } elseif ($wrapper.ContentType) { $wrapper.ContentType } else { "application/octet-stream" }
            $transferEncoding = $wrapper.Headers['Content-Transfer-Encoding']
            if ($null -ne $wrapper.RawContent) {
                $content = $wrapper.RawContent
            }
            else {
                $content = [Convert]::ToBase64String($wrapper.BinaryContent)
                $transferEncoding = "base64"
            }
        }
        elseif ($part.Content -is [System.Xml.XmlDocument]) {
            $content = $part.Content.OuterXml
            $contentType = "application/xml"
        }
        elseif ($part.Content -is [System.Management.Automation.PSCustomObject] -or
                $part.Content -is [System.Collections.IDictionary] -or
                $part.Content -is [array] -or $part.Content -is [System.ValueType]) {
            $content = ConvertTo-Json -InputObject $part.Content -Depth 100 -Compress
            $contentType = "application/json"
        }
        else {
            $content = [string]$part.Content
        }
        if ($part.ContentType) {
            $contentType = $part.ContentType
        }
        if (-not $part.ContentType -and $part.Content -is [string]) {
            $reader = $null
            try {
                $settings = [System.Xml.XmlReaderSettings]::new()
                $settings.DtdProcessing = [System.Xml.DtdProcessing]::Prohibit
                $settings.XmlResolver = $null
                $reader = [System.Xml.XmlReader]::Create([System.IO.StringReader]::new($content), $settings)
                $xml = [System.Xml.XmlDocument]::new()
                $xml.XmlResolver = $null
                $xml.Load($reader)
                if ($xml.DocumentElement) {
                    $contentType = "application/xml"
                }
            }
            catch [System.Xml.XmlException] {
                $contentType = "text/plain"
            }
            finally {
                if ($reader) { $reader.Dispose() }
            }
        }
        $lines += "--$boundary"
        $lines += "Content-Type: $contentType"
        if ($transferEncoding) {
            $lines += "Content-Transfer-Encoding: $transferEncoding"
        }
        if ($part.Port) {
            $lines += "X-Port: $($part.Port)"
        }
        $lines += ""
        $lines += $content
    }
    $lines += "--$boundary--"
    $message = $lines -join "`n"
    if ($Path) {
        Set-Content -Path $Path -Value $message -Encoding UTF8
        return $Path
    }
    return $message
}

#region MimeContent Wrapper Class
# Define a .NET class to wrap content when MIME type doesn't map to native types
if (-not ('PowerXML.MimeContent' -as [type])) {
    Add-Type -TypeDefinition @'
namespace PowerXML
{
    public class MimeContent
    {
        public string ContentType { get; set; }
        public string Charset { get; set; }
        public string ContentDisposition { get; set; }
        public string ContentDescription { get; set; }
        public string RawContent { get; set; }
        public byte[] BinaryContent { get; set; }
        public System.Collections.Generic.Dictionary<string, string> Headers { get; set; }

        public MimeContent()
        {
            Headers = new System.Collections.Generic.Dictionary<string, string>();
        }

        public override string ToString()
        {
            return string.Format("MimeContent[{0}]: {1} bytes", 
                ContentType ?? "unknown", 
                BinaryContent != null ? BinaryContent.Length : (RawContent != null ? RawContent.Length : 0));
        }
    }
}
'@
}
#endregion

#region MIME content decoding
function Resolve-PXMimeTransferEncoding {
    param([hashtable]$Headers)
    $declared = if ($Headers) { $Headers['Content-Transfer-Encoding'] } else { $null }
    if ([string]::IsNullOrWhiteSpace($declared)) { return 'identity' }
    $name = $declared.Trim().ToLowerInvariant()
    switch ($name) {
        { $_ -in @('7bit', '8bit', 'binary') } { return 'identity' }
        'base64' { return 'base64' }
        'quoted-printable' { return 'quoted-printable' }
        default { throw "Unsupported Content-Transfer-Encoding '$declared'. Supported encodings: 7bit, 8bit, binary, base64, quoted-printable." }
    }
}

function Get-PXMimeCharset {
    param([hashtable]$Headers)
    $charset = 'UTF-8'
    $contentType = if ($Headers) { $Headers['Content-Type'] } else { $null }
    if ($contentType -match 'charset\s*=\s*"?([^\s;"]+)') {
        $charset = $matches[1].Trim("'")
    }
    try {
        return [System.Text.Encoding]::GetEncoding($charset)
    }
    catch {
        # .NET Core needs the code-pages provider for names such as windows-1252
        $provider = 'System.Text.CodePagesEncodingProvider' -as [type]
        if ($provider) {
            [System.Text.Encoding]::RegisterProvider($provider::Instance)
            try { return [System.Text.Encoding]::GetEncoding($charset) } catch { }
        }
        throw "Unsupported charset '$charset' in Content-Type."
    }
}

function ConvertFrom-PXQuotedPrintable {
    param([string]$Content)
    $bytes = [System.Collections.Generic.List[byte]]::new()
    $text = $Content
    $i = 0
    while ($i -lt $text.Length) {
        $c = $text[$i]
        if ($c -eq '=') {
            if ($text.Substring($i, [Math]::Min(3, $text.Length - $i)) -match '^=\r?\n') {
                # Soft line break
                $i += $matches[0].Length
                continue
            }
            if ($i + 2 -lt $text.Length -and $text.Substring($i + 1, 2) -match '^[0-9A-Fa-f]{2}$') {
                $bytes.Add([Convert]::ToByte($text.Substring($i + 1, 2), 16))
                $i += 3
                continue
            }
            throw "Malformed quoted-printable content near position $i."
        }
        if ([int]$c -gt 127) {
            $bytes.AddRange([System.Text.Encoding]::UTF8.GetBytes([string]$c))
        }
        else {
            $bytes.Add([byte][int]$c)
        }
        $i++
    }
    return , $bytes.ToArray()
}

# Returns the part's decoded payload bytes
function Get-PXMimePartBytes {
    param([hashtable]$MimePart)
    $encoding = Resolve-PXMimeTransferEncoding -Headers $MimePart.Headers
    $content = [string]$MimePart.Content
    switch ($encoding) {
        'base64' {
            try {
                return , [Convert]::FromBase64String(($content -replace '\s', ''))
            }
            catch {
                throw "Malformed base64 content: $($_.Exception.Message)"
            }
        }
        'quoted-printable' {
            return , (ConvertFrom-PXQuotedPrintable -Content $content)
        }
        default {
            return , (Get-PXMimeCharset -Headers $MimePart.Headers).GetBytes($content)
        }
    }
}

# Binary media types historically accepted unlabeled base64 text; keep that
# only when no Content-Transfer-Encoding is declared
function Get-PXMimeBinaryBytes {
    param([hashtable]$MimePart, [string]$MimeType)
    $declared = $MimePart.Headers['Content-Transfer-Encoding']
    if ([string]::IsNullOrWhiteSpace($declared) -and
        $MimeType -match '^image/|^audio/|^video/|^application/octet-stream$') {
        try {
            return , [Convert]::FromBase64String(([string]$MimePart.Content -replace '\s', ''))
        }
        catch [System.FormatException] { }
    }
    return , (Get-PXMimePartBytes -MimePart $MimePart)
}

# Returns the part's payload as text, decoding the transfer encoding and charset
function Get-PXMimePartText {
    param([hashtable]$MimePart)
    if ((Resolve-PXMimeTransferEncoding -Headers $MimePart.Headers) -eq 'identity') {
        return [string]$MimePart.Content
    }
    $bytes = Get-PXMimePartBytes -MimePart $MimePart
    $text = (Get-PXMimeCharset -Headers $MimePart.Headers).GetString($bytes)
    return $text.TrimStart([char]0xFEFF)
}
#endregion

#region ConvertTo-PXNativeType
<#
.SYNOPSIS
    Attempts to convert MIME multipart content to native PowerShell/.NET types based on Content-Type.
.DESCRIPTION
    Given a MIME part (hashtable with Headers and Content), this function attempts to convert
    the content to an appropriate native type:
    - application/xml, text/xml -> [System.Xml.XmlDocument]
    - application/json -> PSCustomObject (via ConvertFrom-Json)
    - text/plain, text/html, text/* -> [string]
    - Unknown types are wrapped in a PowerXML.MimeContent object
.PARAMETER MimePart
    A hashtable containing Headers and Content keys, as returned by ConvertFrom-PXMimeMultipart.
.OUTPUTS
    The converted native type, or a PowerXML.MimeContent wrapper for unknown types.
#>
function ConvertTo-PXNativeType {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory, ValueFromPipeline)]
        [hashtable] $MimePart
    )
    
    process {
        $headers = $MimePart.Headers
        $content = $MimePart.Content
        
        # Parse Content-Type header
        $contentTypeHeader = $headers['Content-Type']
        $mimeType = $null
        $charset = 'UTF-8'  # Default charset
        
        if ($contentTypeHeader) {
            # Parse "application/json; charset=UTF-8" format
            $parts = $contentTypeHeader -split ';'
            $mimeType = $parts[0].Trim().ToLowerInvariant()
            
            foreach ($part in $parts[1..($parts.Count - 1)]) {
                if ($part -match 'charset\s*=\s*([^\s;]+)') {
                    $charset = $matches[1].Trim('"', "'")
                }
            }
        }
        
        # Attempt conversion based on MIME type. Transfer encodings are decoded
        # first; unsupported or malformed encodings throw rather than returning
        # corrupted payloads.
        $transferEncoding = Resolve-PXMimeTransferEncoding -Headers $headers
        switch -Regex ($mimeType) {
            '^application/xml$|^text/xml$|^application/.*\+xml$' {
                try {
                    $xmlDoc = [System.Xml.XmlDocument]::new()
                    if ($transferEncoding -eq 'identity') {
                        $xmlDoc.LoadXml($content)
                    }
                    else {
                        if ($headers['Content-Type'] -match '(?:^|;)\s*charset\s*=') {
                            $xmlDoc.LoadXml((Get-PXMimePartText -MimePart $MimePart))
                        }
                        else {
                            # Without a MIME charset, let XML detect its byte encoding.
                            $stream = [System.IO.MemoryStream]::new([byte[]](Get-PXMimePartBytes -MimePart $MimePart))
                            try { $xmlDoc.Load($stream) } finally { $stream.Dispose() }
                        }
                    }
                    return $xmlDoc
                }
                catch [System.Xml.XmlException] {
                    Write-Warning "Failed to parse XML content: $_"
                    # Fall through to wrapper
                }
            }
            
            '^application/json$|^application/.*\+json$' {
                $jsonText = Get-PXMimePartText -MimePart $MimePart
                try {
                    return ($jsonText | ConvertFrom-Json)
                }
                catch {
                    Write-Warning "Failed to parse JSON content: $_"
                    # Fall through to wrapper
                }
            }
            
            '^text/' {
                # Return text types as strings directly
                return (Get-PXMimePartText -MimePart $MimePart)
            }
        }
        
        # Binary and unknown types are wrapped; BinaryContent holds the decoded bytes
        $wrapper = [PowerXML.MimeContent]::new()
        $wrapper.ContentType = $mimeType
        $wrapper.Charset = $charset
        $wrapper.ContentDisposition = $headers['Content-Disposition']
        $wrapper.ContentDescription = $headers['Content-Description']
        $wrapper.RawContent = $content
        foreach ($key in $headers.Keys) {
            $wrapper.Headers[$key] = $headers[$key]
        }
        $wrapper.BinaryContent = [byte[]](Get-PXMimeBinaryBytes -MimePart $MimePart -MimeType $mimeType)
        
        return $wrapper
    }
}
#endregion

<#
.SYNOPSIS
Ensures PowerShell and required modules are installed.
#>
function Confirm-Prerequisites {
    [CmdletBinding()]
    param(
        [string]$RequirementsPath = (Join-Path -Path $PSScriptRoot -ChildPath '../requirements.psd1')
    )

    # Ensure PowerShell Core 7.4+
    # $psv = $PSVersionTable.PSVersion
    # if ($psv.Major -lt 7 -or ($psv.Major -eq 7 -and $psv.Minor -lt 4)) {
    #     throw "PowerShell Core 7.4 or later is required. Current version: $psv"
    # }

    Write-Host "PowerShell version $psv detected."

    # Read requirements.psd1
    if (-not (Test-Path $RequirementsPath)) {
        throw "Could not find requirements file at $RequirementsPath"
    }
    $ModuleRequirements = Import-PowerShellDataFile -Path $RequirementsPath

    foreach ($module in $ModuleRequirements.Keys) {
        $requiredVersion = $ModuleRequirements[$module]
        $installed = Get-Module -ListAvailable -Name $module | Where-Object {
            $_.Version -like $requiredVersion -or ($requiredVersion -eq '*' -or $_.Version.ToString() -like $requiredVersion)
        }
        if (-not $installed) {      
            #use native pwsh prompting confirm Y/N/A
            $confirm = Read-Host "Module $module ($requiredVersion) is not installed. Would you like to install it now? (yes/no)"        
            if ($confirm -notmatch '^[Yy]') {
                Write-Host "Installing module $module ($requiredVersion) from PowerShell Gallery..."
                $installParams = @{
                    Name            = $module
                    RequiredVersion = if ($requiredVersion -ne '*') { $requiredVersion } else { $null }
                    Force           = $true
                    AllowClobber    = $true
                    Scope           = 'CurrentUser'
                    AllowPrerelease = $true
                }
                if (-not $installParams.RequiredVersion) { $installParams.Remove('RequiredVersion') }
                Install-Module @installParams
            }
            else {
                $prerequisitesMet = $false
            }
        }    
        else {
            Write-Host "Module $module ($requiredVersion) is already installed."
        }
    }
    if (-not $prerequisitesMet) {
        throw "Not all prerequisites are satisfied. Please install the required modules and try again."
    }
    Write-Host "All prerequisites are satisfied."
}
function Import-EnvironmentVariables {
    [CmdletBinding()]
    param(
        [string]$path
    )
    $envData = Import-PowerShellDataFile $path
    $envData.GetEnumerator() | ForEach-Object {
        [Environment]::SetEnvironmentVariable($_.Key, $_.Value, "Process")
    }
}


function Start-SleepWithProgress {
    [Alias('s')]
    [CmdletBinding()]
    param(
        [int]$seconds
    )
    $cps = Get-CommonParameterSubset -Bound $PSBoundParameters
    # Loop Number of seconds you want to sleep
    for ($i = 0; $i -le $seconds; $i++) {
        $timeleft = ($seconds - $i);

        # Progress bar showing progress of the sleep
        Write-Progress -Activity "Sleeping" -CurrentOperation "$Timeleft More Seconds" -PercentComplete (($i / $seconds) * 100);

        # Sleep 1 second
        Start-Sleep -s 1
    }

    Write-Progress -Completed -Activity "Sleeping"
}

<#
.SYNOPSIS
    Retries a script block upon failure, with configurable delay and backoff strategies.
.PARAMETER ScriptBlock
    The script block to execute.
.PARAMETER MaxRetries
    The maximum number of retry attempts. Default is 10.
.PARAMETER DelaySeconds
    The initial delay in seconds before retrying. Default is 2 seconds. Will increase by 1 second on each retry.
.PARAMETER ExponentialBackoff
    If specified, the delay will double after each retry.
.PARAMETER IsTransientError
    A script block that checks if an error is transient. It receives the error
     record as a parameter and should return $true for transient errors. Only 
     transient errors will be retried.
#>
function Invoke-WithRetry {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)]
        [ScriptBlock] $ScriptBlock,
        [int] $MaxRetries = 20,
        [int] $DelaySeconds = 2,
        [switch] $ExponentialBackoff,
        [ScriptBlock] $IsTransientError = {
            param($errorRecord)
            # Default transient error check: network timeout or 5xx HTTP status      
            return ($errorRecord -match 'MsGraph|MS Graph|Specified HTTP method is not allowed|No such host is known|not found|does not exist|not iterable|timeout|temporarily|503|502|504|404|Retrying|invalid usage location')
        }
    )
    $cps = Get-CommonParameterSubset -Bound $PSBoundParameters
    $attempt = 0
    $success = $false
    $lastError = $null

    while (-not $success -and $attempt -lt $MaxRetries) {
        try {
            $attempt++
            Write-Verbose "Attempt $attempt of $MaxRetries..."
            return & $ScriptBlock
            $success = $true
        }
        catch {
            $lastError = $_
            if (& $IsTransientError $lastError) {
                Write-Verbose "Transient error encountered: $($lastError). Retrying..."
                if ($ExponentialBackoff) {
                    $DelaySeconds *= 2
                }
                else {
                    $DelaySeconds += $attempt
                }
                Start-SleepWithProgress -Seconds $DelaySeconds @cps
            }
            else {
                Write-Error "NON-transient error encountered. Not retrying."
                throw $lastError
            }
        }
    }

    throw "Operation failed after $MaxRetries attempts. Last error: $($lastError)"
}

function Get-CommonParameterSubset {
    param([hashtable]$Bound)

    $allowed = @('Verbose', 'Debug', 'ErrorAction', 'WarningAction', 'InformationAction', 'Confirm', 'WhatIf')
    $subset = @{}
    foreach ($key in $allowed) {
        if ($Bound.ContainsKey($key)) {
            $subset[$key] = $Bound[$key]
        }
    }
    return $subset
}

function Expect-NotNullOrEmpty {
    param(
        [Parameter(ValueFromPipeline = $true)]
        $Value,
        #404 is there to force a retry when used with Invoke-WithRetry
        [string] $Message = "Expected value to be not null. Retrying..."
    )
    if ($null -eq $Value -or $Value -is [array] -and $Value.Count -eq 0) {
        throw $Message
    }
    return $Value
}

<#
.SYNOPSIS
Loads a certificate from a PFX file.
.PARAMETER pfxPath
The path to the PFX file. Required.
.PARAMETER pfxPassword
The password for the PFX file. Required.
#>
function Get-Certificate {
    param(
        [string]$pfxPath,
        [securestring]$pfxPassword 
    )
    # Check file extension for .p12 or .pfx
    $ext = [System.IO.Path]::GetExtension($pfxPath)
    if ($ext -eq ".p12" -or $ext -eq ".pfx") {
        return New-Object System.Security.Cryptography.X509Certificates.X509Certificate2(
            $pfxPath,
            $pfxPassword, 
            [System.Security.Cryptography.X509Certificates.X509KeyStorageFlags]::Exportable
        )
    }
    else {
        throw "Unsupported certificate file extension: $ext. Only .pfx and .p12 are supported."
    }
}
function ConvertTo-HashString {
    param(
        [Parameter(Mandatory = $true)]
        [string] $InputString
    )
    $stringAsStream = [System.IO.MemoryStream]::new()
    $writer = [System.IO.StreamWriter]::new($stringAsStream)
    $writer.Write($InputString)
    $writer.Flush()
    $stringAsStream.Position = 0
    return (Get-FileHash -InputStream $stringAsStream).Hash
}
