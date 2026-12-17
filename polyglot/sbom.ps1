function Test-SBOM {
    [CmdletBinding()]
    param (
        [xml]$sbom,
        [switch]$ValidateSchema,
        [string]$SchemaPath
    )

    if (-Not $sbom) {
        Write-Error "Invalid SBOM content."
        return $false
    }

    
    #check schema NS like "http://cyclonedx.org/schema/bom/1.X"
    if ($sbom.DocumentElement.NamespaceURI -notlike 'http://cyclonedx.org/schema/bom/1.?') {
        Write-Error "Invalid CycloneDX SBOM file: $FilePath"
        return $false
    }

    if ($ValidateSchema) {
        if (-not $SchemaPath) {
            $SchemaPath = Join-Path $PSScriptRoot 'resources\cyclonedx\bom-1.5.xsd'
        }
        $resolvedXsd = Resolve-Path $SchemaPath -ErrorAction Stop

        $schemaSet = New-Object System.Xml.Schema.XmlSchemaSet
        # Prevent .NET Framework from auto-resolving xs:import URIs (which would
        # re-add the SPDX types we supply via stub below, causing "already declared" errors).
        $schemaSet.XmlResolver = $null
        # Add a minimal SPDX stub so the xs:import in the CycloneDX XSD is satisfied
        # without requiring network access.
        $spdxStub = '<xs:schema xmlns:xs="http://www.w3.org/2001/XMLSchema" ' +
            'targetNamespace="http://cyclonedx.org/schema/spdx">' +
            '<xs:simpleType name="licenseId"><xs:restriction base="xs:string"/>' +
            '</xs:simpleType></xs:schema>'
        $spdxReader = [System.Xml.XmlReader]::Create(
            [System.IO.StringReader]::new($spdxStub))
        try { $schemaSet.Add('http://cyclonedx.org/schema/spdx', $spdxReader) | Out-Null } finally { $spdxReader.Close() }

        $xsdReader = [System.Xml.XmlReader]::Create([string]$resolvedXsd)
        try { $schemaSet.Add('http://cyclonedx.org/schema/bom/1.5', $xsdReader) | Out-Null } finally { $xsdReader.Close() }
        $schemaSet.Compile()

        $validationErrors = [System.Collections.Generic.List[string]]::new()
        $sbom.Schemas = $schemaSet
        $sbom.Validate({
            param($sender, $e)
            $validationErrors.Add($e.Message)
        })

        if ($validationErrors.Count -gt 0) {
            $errorList = $validationErrors -join "`n"
            throw "SBOM schema validation failed:`n$errorList"
        }

        # Schema validity does not cover cross-references: every composition
        # dependency must resolve to a component (bom-ref uniqueness is enforced
        # by the schema itself).
        $nsm = New-Object System.Xml.XmlNamespaceManager($sbom.NameTable)
        $nsm.AddNamespace("cdx", $sbom.DocumentElement.NamespaceURI)
        $semanticErrors = [System.Collections.Generic.List[string]]::new()
        $componentRefs = [System.Collections.Generic.HashSet[string]]::new()
        foreach ($node in $sbom.SelectNodes("//cdx:component[@bom-ref]", $nsm)) {
            $null = $componentRefs.Add($node.GetAttribute("bom-ref"))
        }
        foreach ($dep in $sbom.SelectNodes("//cdx:composition/cdx:dependencies/cdx:dependency", $nsm)) {
            $ref = $dep.GetAttribute("ref")
            if (-not $componentRefs.Contains($ref)) {
                $compositionRef = $dep.ParentNode.ParentNode.GetAttribute("bom-ref")
                $semanticErrors.Add("Composition '$compositionRef' references unknown component '$ref'.")
            }
        }
        if ($semanticErrors.Count -gt 0) {
            throw "SBOM semantic validation failed:`n$($semanticErrors -join "`n")"
        }
    }

    return $true
}
