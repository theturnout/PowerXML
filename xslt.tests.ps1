# Remove and re-import PowerXML module
Remove-Module powerxml -ErrorAction SilentlyContinue
Import-Module "$PSScriptRoot/powerxml.psm1" -Force

Describe 'PowerXML module contract' {
    It 'declares the supported PowerShell editions and minimum version' {
        $manifest = Import-PowerShellDataFile -Path "$PSScriptRoot/powerxml.psd1"

        $manifest.PowerShellVersion | Should -Be '5.1'
        $manifest.CompatiblePSEditions | Should -Contain 'Desktop'
        $manifest.CompatiblePSEditions | Should -Contain 'Core'
    }

    It 'exports only the functions listed in the manifest' {
        $manifest = Import-PowerShellDataFile -Path "$PSScriptRoot/powerxml.psd1"
        $actualExports = @(Get-Command -Module powerxml -CommandType Function | Select-Object -ExpandProperty Name)

        $actualExports | Should -HaveCount $manifest.FunctionsToExport.Count
        foreach ($functionName in $manifest.FunctionsToExport) {
            $actualExports | Should -Contain $functionName
        }
        Get-Command Copy-SoftwareComposition -Module powerxml -ErrorAction SilentlyContinue | Should -BeNullOrEmpty
    }
}

Describe 'Processor and parameter compatibility contract' {
    It 'rejects processors paired with the wrong processing type before resolving dependencies' {
        Mock Copy-SoftwareComposition -ModuleName powerxml {
            throw 'Dependency resolution should not run.'
        }

        {
            Transform-PXXml -Processing xproc -Processor dotnet -Pipeline "$PSScriptRoot/test_data/helloWorld.xpl"
        } | Should -Throw "*not supported for XProc processing*"

        Should -Invoke Copy-SoftwareComposition -ModuleName powerxml -Times 0
    }

    It 'rejects XProc processors for XSLT before resolving the stylesheet' {
        {
            Transform-PXXml -Processing xslt -Processor xmlcalabash -Pipeline "$PSScriptRoot/missing.xsl"
        } | Should -Throw "*not supported for XSLT processing*"
    }

    It 'rejects XProc-only parameters for XSLT' -ForEach @(
        @{ Name = 'Catalog'; Value = 'catalog.xml' }
        @{ Name = 'Configuration'; Value = 'processor.xml' }
        @{ Name = 'MergeOutput'; Value = $false }
        @{ Name = 'Namespace'; Value = @{ p = 'urn:test' } }
        @{ Name = 'Passthrough'; Value = @('--option') }
        @{ Name = 'PassthroughJava'; Value = @('-Dtest=true') }
        @{ Name = 'CollectOutput'; Value = $true }
    ) {
        $parameters = @{
            Processing = 'xslt'
            Processor = 'dotnet'
            Pipeline = "$PSScriptRoot/test_data/identity.xsl"
            InPort = "$PSScriptRoot/test_data/order.xml"
        }
        $parameters[$_.Name] = $_.Value

        { Transform-PXXml @parameters } | Should -Throw "*-$($_.Name) is only supported for XProc processing*"
    }

    It 'rejects package resolution for non-Phoenixml XSLT' {
        $parameters = @{
            Processing = 'xslt'
            Processor = 'dotnet'
            Pipeline = "$PSScriptRoot/test_data/identity.xsl"
            InPort = "$PSScriptRoot/test_data/order.xml"
            PackageResolution = @{}
        }

        { Transform-PXXml @parameters } | Should -Throw "*-PackageResolution is only supported for XProc processing and the Phoenixml XSLT processor*"
    }
}

Describe 'Transform-PXXml XSLT Processing' {
    BeforeAll {
        Import-Module "$PSScriptRoot/powerxml.psm1" -Force -DisableNameChecking
    }
    
    Context "Run for each XSLT processor" -ForEach @(
        @{Name = "dotnet"; Description = ".NET XslCompiledTransform" },
        @{Name = "msxml"; Description = "MSXML 6.0 COM" }
    ) {
        
        It "$($_.Name) - Should run identity transform" {
            if ($_.Name -eq "msxml" -and (-not $IsWindows -and ($PSVersionTable.PSEdition -eq 'Core'))) {
                Set-ItResult -Skipped -Because "MSXML is only available on Windows"
                return
            }
            $inputFile = "$TestDrive/xslt_input.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><message>Hello, World!</message></root>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor $_.Name `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile }
            
            $result | Should -BeLike "*<root>*"
            $result | Should -BeLike "*<message>Hello, World!</message>*"
        }
        
        It "$($_.Name) - Should output to file" {
            if ($_.Name -eq "msxml" -and (-not $IsWindows -and ($PSVersionTable.PSEdition -eq 'Core'))) {
                Set-ItResult -Skipped -Because "MSXML is only available on Windows"
                return
            }
            $inputFile = "$TestDrive/xslt_input2.xml"
            $outputFile = "$TestDrive/xslt_output.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><data>Test Data</data></root>"
            $xmlInput.Save($inputFile)
            
            Transform-PXXml `
                -Processing "xslt" `
                -Processor $_.Name `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile } `
                -OutPort @{ result = $outputFile }
            
            Test-Path $outputFile | Should -Be $true
            $content = Get-Content $outputFile -Raw
            $content | Should -BeLike "*<data>Test Data</data>*"
        }
        
        It "$($_.Name) - Should pass XSLT parameters" {
            if ($_.Name -eq "msxml" -and (-not $IsWindows -and ($PSVersionTable.PSEdition -eq 'Core'))) {
                Set-ItResult -Skipped -Because "MSXML is only available on Windows"
                return
            }
            $inputFile = "$TestDrive/xslt_input3.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor $_.Name `
                -Pipeline "$PSScriptRoot/test_data/hello.xsl" `
                -InPort @{ source = $inputFile } `
                -Options @{ greeting = "Hi"; name = "Tester" }
            
            $result | Should -BeLike "*Hi, Tester!*"
        }
        
        It "$($_.Name) - Should use default XSLT parameters when none provided" {
            if ($_.Name -eq "msxml" -and (-not $IsWindows -and ($PSVersionTable.PSEdition -eq 'Core'))) {
                Set-ItResult -Skipped -Because "MSXML is only available on Windows"
                return
            }
            $inputFile = "$TestDrive/xslt_input4.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor $_.Name `
                -Pipeline "$PSScriptRoot/test_data/hello.xsl" `
                -InPort @{ source = $inputFile }
            
            $result | Should -BeLike "*Hello, World!*"
        }
        
        It "$($_.Name) - Should accept input XML as object" {
            if ($_.Name -eq "msxml" -and (-not $IsWindows -and ($PSVersionTable.PSEdition -eq 'Core'))) {
                Set-ItResult -Skipped -Because "MSXML is only available on Windows"
                return
            }
            [xml]$xmlInput = "<?xml version='1.0'?><root><item>Object Test</item></root>"
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor $_.Name `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $xmlInput }
            
            $result | Should -BeLike "*<item>Object Test</item>*"
        }
        
        It "$($_.Name) - Should accept stylesheet as raw XML string" {
            if ($_.Name -eq "msxml" -and (-not $IsWindows -and ($PSVersionTable.PSEdition -eq 'Core'))) {
                Set-ItResult -Skipped -Because "MSXML is only available on Windows"
                return
            }
            $inputFile = "$TestDrive/xslt_input5.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><data>String XSL Test</data></root>"
            $xmlInput.Save($inputFile)
            
            $xslString = Get-Content "$PSScriptRoot/test_data/identity.xsl" -Raw
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor $_.Name `
                -Pipeline $xslString `
                -InPort @{ source = $inputFile }
            
            $result | Should -BeLike "*<data>String XSL Test</data>*"
        }
        
        It "$($_.Name) - Should accept single values for InPort and OutPort" {
            if ($_.Name -eq "msxml" -and (-not $IsWindows -and ($PSVersionTable.PSEdition -eq 'Core'))) {
                Set-ItResult -Skipped -Because "MSXML is only available on Windows"
                return
            }
            $inputFile = "$TestDrive/xslt_defport_input.xml"
            $outputFile = "$TestDrive/xslt_defport_output.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><data>DefaultPort XSLT</data></root>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor $_.Name `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort $inputFile `
                -OutPort $outputFile
            
            $result | Should -BeNullOrEmpty
            Test-Path $outputFile | Should -Be $true
            $content = Get-Content $outputFile -Raw
            $content | Should -BeLike "*<data>DefaultPort XSLT</data>*"
        }
    }
    
    Context "AltovaXML processor (XSLT 2.0)" {
        BeforeAll {
            # Check if AltovaXML is available
            $script:AltovaAvailable = $false
            if ($IsWindows -or $PSVersionTable.PSEdition -ne 'Core') {
                try {
                    $null = New-Object -ComObject AltovaXML.Application
                    $script:AltovaAvailable = $true
                }
                catch {
                    $script:AltovaAvailable = $false
                }
            }
        }
        
        It "altova - Should run identity transform" {
            if (-not $script:AltovaAvailable) {
                Set-ItResult -Skipped -Because "AltovaXML is not installed or registered"
                return
            }
            $inputFile = "$TestDrive/altova_input.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><message>Hello, Altova!</message></root>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "altova" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile } `
                -Options @{ NoPrompt = $true }
            
            $result | Should -BeLike "*<root>*"
            $result | Should -BeLike "*<message>Hello, Altova!</message>*"
        }
        
        It "altova - Should output to file" {
            if (-not $script:AltovaAvailable) {
                Set-ItResult -Skipped -Because "AltovaXML is not installed or registered"
                return
            }
            $inputFile = "$TestDrive/altova_input2.xml"
            $outputFile = "$TestDrive/altova_output.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><data>Altova File Test</data></root>"
            $xmlInput.Save($inputFile)
            
            Transform-PXXml `
                -Processing "xslt" `
                -Processor "altova" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile } `
                -OutPort @{ result = $outputFile } `
                -Options @{ NoPrompt = $true }
            
            Test-Path $outputFile | Should -Be $true
            $content = Get-Content $outputFile -Raw
            $content | Should -BeLike "*<data>Altova File Test</data>*"
        }
        
        It "altova - Should pass XSLT parameters" {
            if (-not $script:AltovaAvailable) {
                Set-ItResult -Skipped -Because "AltovaXML is not installed or registered"
                return
            }
            $inputFile = "$TestDrive/altova_input3.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "altova" `
                -Pipeline "$PSScriptRoot/test_data/hello.xsl" `
                -InPort @{ source = $inputFile } `
                -Options @{ greeting = "Greetings"; name = "AltovaUser"; NoPrompt = $true }
            
            $result | Should -BeLike "*Greetings, AltovaUser!*"
        }
        
        It "altova - Should use default XSLT parameters when none provided" {
            if (-not $script:AltovaAvailable) {
                Set-ItResult -Skipped -Because "AltovaXML is not installed or registered"
                return
            }
            $inputFile = "$TestDrive/altova_input4.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "altova" `
                -Pipeline "$PSScriptRoot/test_data/hello.xsl" `
                -InPort @{ source = $inputFile } `
                -Options @{ NoPrompt = $true }
            
            $result | Should -BeLike "*Hello, World!*"
        }
        
        It "altova - Should process schema-aware XSLT 2.0 with typed values" {
            if (-not $script:AltovaAvailable) {
                Set-ItResult -Skipped -Because "AltovaXML is not installed or registered"
                return
            }
            $inputFile = "$TestDrive/order.xml"
            # Create order XML with typed numeric values
            $orderXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<order id="ORD-001">
    <item>
        <name>Widget</name>
        <quantity>5</quantity>
        <price>10.50</price>
    </item>
    <item>
        <name>Gadget</name>
        <quantity>2</quantity>
        <price>25.00</price>
    </item>
    <item>
        <name>Gizmo</name>
        <quantity>10</quantity>
        <price>5.25</price>
    </item>
</order>
"@
            [System.IO.File]::WriteAllText($inputFile, $orderXml, [System.Text.Encoding]::UTF8)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "altova" `
                -Pipeline "$PSScriptRoot/test_data/order-total.xsl" `
                -InPort @{ source = $inputFile } `
                -Options @{ NoPrompt = $true }
            
            # Verify XSLT 2.0 features worked:
            # - sum() with typed integer values: 5 + 2 + 10 = 17
            $result | Should -BeLike "*<item-count>17</item-count>*"
            # - for expression with typed decimal arithmetic: (5*10.50) + (2*25.00) + (10*5.25) = 52.50 + 50.00 + 52.50 = 155.00
            $result | Should -BeLike "*<total-value>155.00</total-value>*"
            # - Sorted by line total descending: Widget (52.50), Gizmo (52.50), Gadget (50.00)
            $result | Should -BeLike "*<order-summary*id=`"ORD-001`"*"
        }
        
        It "altova - Should fail schema-aware XSLT 2.0 when input doesn't match schema" {
            if (-not $script:AltovaAvailable) {
                Set-ItResult -Skipped -Because "AltovaXML is not installed or registered"
                return
            }
            $inputFile = "$TestDrive/invalid_order.xml"
            # Create invalid order XML:
            # - quantity should be xs:integer but contains text
            # - price should be xs:decimal but contains text
            # - missing required 'id' attribute on order element
            $invalidOrderXml = @"
<?xml version="1.0" encoding="UTF-8"?>
<order>
    <item>
        <name>Widget</name>
        <quantity>not-a-number</quantity>
        <price>invalid</price>
    </item>
</order>
"@
            [System.IO.File]::WriteAllText($inputFile, $invalidOrderXml, [System.Text.Encoding]::UTF8)
            
            # Should throw because XML doesn't validate against the imported schema
            { Transform-PXXml `
                    -Processing "xslt" `
                    -Processor "altova" `
                    -Pipeline "$PSScriptRoot/test_data/order-total.xsl" `
                    -InPort @{ source = $inputFile } `
                    -Options @{ NoPrompt = $true } } | Should -Throw
        }
        
        #        It "altova - Should apply PSVI default attribute values from schema" {
        #            if (-not $script:AltovaAvailable) {
        #                Set-ItResult -Skipped -Because "AltovaXML is not installed or registered"
        #                return
        #            }
        #            $inputFile = "$TestDrive/product_minimal.xml"
        #            # Create product XML WITHOUT optional attributes
        #            # Schema validation via PSVI should inject default attribute values:
        #            # - @status = "active"
        #            # - @currency = "USD"
        #            # - @taxRate = 0.10
        #            # - @warehouse = "MAIN"
        #            $productXml = @"
        #<?xml version="1.0" encoding="UTF-8"?>
        #<product>
        #    <name>Test Widget</name>
        #    <price>100.00</price>
        #    <quantity>2</quantity>
        #</product>
        #"@
        #            [System.IO.File]::WriteAllText($inputFile, $productXml, [System.Text.Encoding]::UTF8)
        #            
        #            $result = Transform-PXXml `
        #                -Processing "xslt" `
        #                -Processor "altova" `
        #                -Pipeline "$PSScriptRoot/test_data/product-invoice.xsl" `
        #                -InPort @{ source = $inputFile } `
        #                -Options @{ NoPrompt = $true }
        #            
        #            # Check if PSVI default injection is supported
        #            # AltovaXML Community Edition does not support this feature
        #            #  if ($result -like "*<status></status>*") {
        #            #      Set-ItResult -Skipped -Because "PSVI default value injection requires schema-aware XSLT processor (e.g., Saxon-EE, Altova commercial)"
        #            #      return
        #            #  }
        #            
        #            # Verify PSVI default attribute values were injected:
        #            $result | Should -BeLike "*<status>active</status>*"
        #            $result | Should -BeLike "*<currency>USD</currency>*"
        #            $result | Should -BeLike "*<warehouse>MAIN</warehouse>*"
        #            # Tax rate from default @taxRate="0.10" = 10%
        #            $result | Should -BeLike "*<tax-rate>10%</tax-rate>*"
        #            # Calculated values using PSVI default taxRate:
        #            # subtotal = 100.00 * 2 = 200.00
        #            # total = 200.00 * (1 + 0.10) = 220.00
        #            $result | Should -BeLike "*<subtotal>200.00</subtotal>*"
        #            $result | Should -BeLike "*<total>220.00</total>*"
        #        }
        
        #    It "altova - Should throw helpful error when not installed" {
        #        if ($script:AltovaAvailable) {
        #            Set-ItResult -Skipped -Because "AltovaXML is installed, cannot test missing COM error"
        #            return
        #        }
        #        if (-not $IsWindows -and $PSVersionTable.PSEdition -eq 'Core') {
        #            Set-ItResult -Skipped -Because "Test only applicable on Windows"
        #            return
        #        }
        #        $inputFile = "$TestDrive/altova_err_input.xml"
        #        [xml]$xmlInput = "<?xml version='1.0'?><root/>"
        #        $xmlInput.Save($inputFile)
        #        
        #        { Transform-PXXml `
        #                -Processing "xslt" `
        #                -Processor "altova" `
        #                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
        #                -InPort @{ source = $inputFile } `
        #                -Options @{ NoPrompt = $true } } | Should -Throw "*AltovaXML*not be installed*"
        #    }
    }
    
    Context "xsltproc processor (XSLT 1.0)" {
        BeforeAll {
            $script:XsltprocAvailable = $null -ne (Get-Command "xsltproc" -ErrorAction SilentlyContinue)
        }
        
        It "xsltproc - Should run identity transform" {
            if (-not $script:XsltprocAvailable) {
                Set-ItResult -Skipped -Because "xsltproc is not installed or not on PATH"
                return
            }
            $inputFile = "$TestDrive/xsltproc_input.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><message>Hello, xsltproc!</message></root>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "xsltproc" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile }
            
            $result | Should -BeLike "*<root>*"
            $result | Should -BeLike "*<message>Hello, xsltproc!</message>*"
        }
        
        It "xsltproc - Should output to file" {
            if (-not $script:XsltprocAvailable) {
                Set-ItResult -Skipped -Because "xsltproc is not installed or not on PATH"
                return
            }
            $inputFile = "$TestDrive/xsltproc_input2.xml"
            $outputFile = "$TestDrive/xsltproc_output.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><data>xsltproc File Test</data></root>"
            $xmlInput.Save($inputFile)
            
            Transform-PXXml `
                -Processing "xslt" `
                -Processor "xsltproc" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile } `
                -OutPort @{ result = $outputFile }
            
            Test-Path $outputFile | Should -Be $true
            $content = Get-Content $outputFile -Raw
            $content | Should -BeLike "*<data>xsltproc File Test</data>*"
        }
        
        It "xsltproc - Should pass XSLT parameters" {
            if (-not $script:XsltprocAvailable) {
                Set-ItResult -Skipped -Because "xsltproc is not installed or not on PATH"
                return
            }
            $inputFile = "$TestDrive/xsltproc_input3.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "xsltproc" `
                -Pipeline "$PSScriptRoot/test_data/hello.xsl" `
                -InPort @{ source = $inputFile } `
                -Options @{ greeting = "Hi"; name = "xsltprocUser" }
            
            $result | Should -BeLike "*Hi, xsltprocUser!*"
        }
        
        It "xsltproc - Should use default XSLT parameters when none provided" {
            if (-not $script:XsltprocAvailable) {
                Set-ItResult -Skipped -Because "xsltproc is not installed or not on PATH"
                return
            }
            $inputFile = "$TestDrive/xsltproc_input4.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "xsltproc" `
                -Pipeline "$PSScriptRoot/test_data/hello.xsl" `
                -InPort @{ source = $inputFile }
            
            $result | Should -BeLike "*Hello, World!*"
        }
        
        It "xsltproc - Should accept input XML as object" {
            if (-not $script:XsltprocAvailable) {
                Set-ItResult -Skipped -Because "xsltproc is not installed or not on PATH"
                return
            }
            [xml]$xmlInput = "<?xml version='1.0'?><root><item>Object Test</item></root>"
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "xsltproc" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $xmlInput }
            
            $result | Should -BeLike "*<item>Object Test</item>*"
        }
        
        It "xsltproc - Should accept stylesheet as raw XML string" {
            if (-not $script:XsltprocAvailable) {
                Set-ItResult -Skipped -Because "xsltproc is not installed or not on PATH"
                return
            }
            $inputFile = "$TestDrive/xsltproc_input5.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><data>String XSL Test</data></root>"
            $xmlInput.Save($inputFile)
            
            $xslString = Get-Content "$PSScriptRoot/test_data/identity.xsl" -Raw
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "xsltproc" `
                -Pipeline $xslString `
                -InPort @{ source = $inputFile }
            
            $result | Should -BeLike "*<data>String XSL Test</data>*"
        }
    }

    Context "PhoenixmlDb.Xslt processor (XSLT 3.0/4.0)" {
        BeforeEach {
            Mock Test-PXPhoenixmlPrerequisites -ModuleName powerxml { return $true }
        }

        BeforeAll {
            if ($PSVersionTable.PSEdition -ne 'Core') { return }

            # Compile a mock PhoenixmlDb.Xslt assembly into a NuGet package directory
            # structure so the assembly-loading code in Invoke-PhoenixmlXslt is
            # exercised end-to-end (TFM resolution, Add-Type -Path, type check).
            # Placed outside TestDrive because the loaded DLL is locked by the
            # runtime and Pester's cleanup would fail trying to delete it.
			$script:MockPkgDir = Join-Path ([System.IO.Path]::GetTempPath()) "pxml-mock-phoenixml-$PID"
            $mockLibDir = Join-Path $script:MockPkgDir 'lib' 'net8.0'
            New-Item -ItemType Directory -Path $mockLibDir -Force | Out-Null

            $mockDllPath = Join-Path $mockLibDir 'PhoenixmlDb.Xslt.dll'
            if (-not (Test-Path $mockDllPath)) {
                $mockCode = @"
namespace PhoenixmlDb.Xslt {
    using System;
    using System.Collections.Generic;
    using System.Threading.Tasks;
    public class XsltTransformer {
        public Task LoadStylesheetAsync(string stylesheet, Uri baseUri) {
            return Task.CompletedTask;
        }
        public void SetParameter(string name, string value) { }
        public void SetInitialTemplate(string name, string ns) { }
        public void SetSourceDocumentUri(Uri uri) { }
        public Task<string> TransformAsync(string input) {
            return Task.FromResult(input ?? "<result/>");
        }
        public Dictionary<string, string> SecondaryResultDocuments { get; } = new();
    }
}
"@
                Add-Type -TypeDefinition $mockCode -OutputAssembly $mockDllPath
            }
        }
        
        It "phoenixml - Should load assemblies from NuGet package and run transform" {
            if ($PSVersionTable.PSEdition -ne 'Core') {
                Set-ItResult -Skipped -Because "Requires PowerShell Core (.NET runtime)"
                return
            }
            Mock Copy-SoftwareComposition -ModuleName powerxml -MockWith {
                return @($script:MockPkgDir)
            }
            $inputFile = "$TestDrive/phoenixml_input.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><message>Hello, Phoenixml!</message></root>"
            $xmlInput.Save($inputFile)
            
            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "phoenixml" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile }
            
            # Mock transformer returns input content as-is
            $result | Should -BeLike "*<root>*"
            $result | Should -BeLike "*<message>Hello, Phoenixml!</message>*"
        }
        
        It "phoenixml - Should output to file" {
            if ($PSVersionTable.PSEdition -ne 'Core') {
                Set-ItResult -Skipped -Because "Requires PowerShell Core (.NET runtime)"
                return
            }
            Mock Copy-SoftwareComposition -ModuleName powerxml -MockWith {
                return @($script:MockPkgDir)
            }
            $inputFile = "$TestDrive/phoenixml_input2.xml"
            $outputFile = "$TestDrive/phoenixml_output.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><data>Phoenixml File Test</data></root>"
            $xmlInput.Save($inputFile)
            
            Transform-PXXml `
                -Processing "xslt" `
                -Processor "phoenixml" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile } `
                -OutPort @{ result = $outputFile }
            
            Test-Path $outputFile | Should -Be $true
            $content = Get-Content $outputFile -Raw
            $content | Should -BeLike "*<data>Phoenixml File Test</data>*"
        }
        
        It "phoenixml - Should accept and pass parameters without error" {
            if ($PSVersionTable.PSEdition -ne 'Core') {
                Set-ItResult -Skipped -Because "Requires PowerShell Core (.NET runtime)"
                return
            }
            Mock Copy-SoftwareComposition -ModuleName powerxml -MockWith {
                return @($script:MockPkgDir)
            }
            $inputFile = "$TestDrive/phoenixml_input3.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            # Mock transformer doesn't evaluate the stylesheet, so output won't
            # reflect parameter substitution. Verify the full code path
            # (SetParameter calls, TransformAsync) completes without error.
            { Transform-PXXml `
                    -Processing "xslt" `
                    -Processor "phoenixml" `
                    -Pipeline "$PSScriptRoot/test_data/hello.xsl" `
                    -InPort @{ source = $inputFile } `
                    -Options @{ greeting = "Greetings"; name = "PhoenixmlUser" } } | Should -Not -Throw
        }
        
        It "phoenixml - Should throw when no assemblies resolve the type" {
            if ($PSVersionTable.PSEdition -ne 'Core') {
                Set-ItResult -Skipped -Because "Requires PowerShell Core (.NET runtime)"
                return
            }
            # Once the mock DLL has been loaded by a prior test the type persists
            # in the session, so this error path can only be verified on first run.
            $typeLoaded = $false
            try { $null = [PhoenixmlDb.Xslt.XsltTransformer]; $typeLoaded = $true } catch {}
            if ($typeLoaded) {
                Set-ItResult -Skipped -Because "Type already loaded from earlier test in this session"
                return
            }
            
            # Point to an empty directory with no lib/ sub-tree
            $emptyDir = Join-Path $TestDrive 'empty-pkg'
            New-Item -ItemType Directory -Path $emptyDir -Force | Out-Null
            Mock Copy-SoftwareComposition -ModuleName powerxml -MockWith {
                return @($emptyDir)
            }
            $inputFile = "$TestDrive/phoenixml_err.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root/>"
            $xmlInput.Save($inputFile)
            
            { Transform-PXXml `
                    -Processing "xslt" `
                    -Processor "phoenixml" `
                    -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                    -InPort @{ source = $inputFile } } | Should -Throw "*PhoenixmlDb.Xslt assembly is not loaded*"
        }
        
        It "phoenixml - Should default to the bundled SBOM's phoenixml composition" {
            if ($PSVersionTable.PSEdition -ne 'Core') {
                Set-ItResult -Skipped -Because "Requires PowerShell Core (.NET runtime)"
                return
            }
            $global:CapturedCompositionParams = $null
            Mock Copy-SoftwareComposition -ModuleName powerxml -MockWith {
                $global:CapturedCompositionParams = @{
                    SbomPath          = $SbomPath
                    TargetComposition = $TargetComposition
                    RequireNuGetDependencies = [bool]$RequireNuGetDependencies
                }
                return @($script:MockPkgDir)
            }
            $inputFile = "$TestDrive/phoenixml_default.xml"
            [xml]$xmlInput = "<?xml version='1.0'?><root><message>Default SBOM</message></root>"
            $xmlInput.Save($inputFile)

            $result = Transform-PXXml `
                -Processing "xslt" `
                -Processor "phoenixml" `
                -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
                -InPort @{ source = $inputFile }

            # No -PackageResolution: the bundled sbom.xml and its phoenixml
            # composition are the defaults
            $global:CapturedCompositionParams.TargetComposition | Should -Be "phoenixml"
            $global:CapturedCompositionParams.SbomPath | Should -BeLike "*sbom.xml"
            $global:CapturedCompositionParams.SbomPath | Should -Exist
            $global:CapturedCompositionParams.RequireNuGetDependencies | Should -BeTrue
            $result | Should -BeLike "*<message>Default SBOM</message>*"
        }
    }

    Context "Error handling" {
        # It "Should throw error for unsupported processor" {
        #     $inputFile = "$TestDrive/xslt_err_input.xml"
        #     [xml]$xmlInput = "<?xml version='1.0'?><root/>"
        #     $xmlInput.Save($inputFile)
        #     
        #     { Transform-PXXml `
        #             -Processing "xslt" `
        #             -Processor "unsupported" `
        #             -Pipeline "$PSScriptRoot/test_data/identity.xsl" `
        #             -InPort @{ source = $inputFile } } | Should -Throw "*Unsupported processor*"
        # }
        
        It "Should throw error when no input XML provided" {
            { Transform-PXXml `
                    -Processing "xslt" `
                    -Processor "dotnet" `
                    -Pipeline "$PSScriptRoot/test_data/identity.xsl" } | Should -Throw "*requires input XML*"
        }
    }
}

Describe '.NET XSLT output settings' {
	BeforeAll {
		Import-Module "$PSScriptRoot/powerxml.psm1" -Force -DisableNameChecking
		$script:Wrapper = {
			param([string]$Output, [string]$Body)
			"<xsl:stylesheet version=`"1.0`" xmlns:xsl=`"http://www.w3.org/1999/XSL/Transform`">$Output<xsl:template match=`"/`">$Body</xsl:template></xsl:stylesheet>"
		}
		function script:Invoke-Dotnet {
			param([string]$Xsl, [string]$Xml = "<root><a>1</a></root>", [string]$OutFile)
			$xslFile = Join-Path $TestDrive "$([guid]::NewGuid()).xsl"
			$xmlFile = Join-Path $TestDrive "$([guid]::NewGuid()).xml"
			Set-Content -LiteralPath $xslFile -Value $Xsl -Encoding UTF8
			Set-Content -LiteralPath $xmlFile -Value $Xml -Encoding UTF8
			$params = @{
				Processing = "xslt"
				Processor = "dotnet"
				Pipeline = $xslFile
				InPort = $xmlFile
			}
			if ($OutFile) { $params.OutPort = $OutFile }
			Transform-PXXml @params
		}
	}

	It "Should return text output as a string" {
		$xsl = & $script:Wrapper '<xsl:output method="text"/>' 'plain text'
		(Invoke-Dotnet -Xsl $xsl) | Should -Be "plain text"
	}

	It "Should write text output to a file" {
		$xsl = & $script:Wrapper '<xsl:output method="text"/>' 'plain text'
		$out = Join-Path $TestDrive "text.txt"
		Invoke-Dotnet -Xsl $xsl -OutFile $out
		[System.IO.File]::ReadAllText($out) | Should -Be "plain text"
	}

	It "Should serialize HTML output" {
		$xsl = & $script:Wrapper '<xsl:output method="html"/>' '<html><body><br/></body></html>'
		$result = Invoke-Dotnet -Xsl $xsl
		$result | Should -Match "<br>"
		$result | Should -Not -Match "<br\s*/>"
	}

	It "Should keep XML output well formed with a declaration" {
		$xsl = & $script:Wrapper '<xsl:output method="xml"/>' '<out><xsl:value-of select="/root/a"/></out>'
		$result = Invoke-Dotnet -Xsl $xsl
		$result | Should -Match "^<\?xml "
		([xml]$result).out | Should -Be "1"
	}

	It "Should honor omit-xml-declaration" {
		$xsl = & $script:Wrapper '<xsl:output omit-xml-declaration="yes"/>' '<out/>'
		(Invoke-Dotnet -Xsl $xsl) | Should -Be "<out />"
	}

	It "Should honor indent" {
		$xsl = & $script:Wrapper '<xsl:output omit-xml-declaration="yes" indent="yes"/>' '<out><in/></out>'
		(Invoke-Dotnet -Xsl $xsl) | Should -Match "\r?\n\s+<in />"
	}

	It "Should not indent unless requested" {
		$xsl = & $script:Wrapper '<xsl:output omit-xml-declaration="yes"/>' '<out><in/></out>'
		(Invoke-Dotnet -Xsl $xsl) | Should -Be "<out><in /></out>"
	}

	It "Should allow multiple top-level nodes with omit-xml-declaration" {
		$xsl = & $script:Wrapper '<xsl:output omit-xml-declaration="yes"/>' '<a/><b/>'
		(Invoke-Dotnet -Xsl $xsl) | Should -Be "<a /><b />"
	}

	It "Should preserve whitespace text nodes" {
		$xsl = & $script:Wrapper '<xsl:output method="text"/>' 'a  b'
		(Invoke-Dotnet -Xsl $xsl) | Should -Be "a  b"
	}

	It "Should write BOM-free UTF-8 files by default" {
		$xsl = & $script:Wrapper '<xsl:output method="xml"/>' '<out/>'
		$out = Join-Path $TestDrive "utf8.xml"
		Invoke-Dotnet -Xsl $xsl -OutFile $out
		$bytes = [System.IO.File]::ReadAllBytes($out)
		$bytes[0] | Should -Be 0x3C
	}

	It "Should write files in the stylesheet's non-UTF-8 encoding" {
		$xsl = & $script:Wrapper '<xsl:output method="xml" encoding="ISO-8859-1"/>' "<out>$([char]0xE9)</out>"
		$out = Join-Path $TestDrive "latin1.xml"
		Invoke-Dotnet -Xsl $xsl -OutFile $out
		$bytes = [System.IO.File]::ReadAllBytes($out)
		$bytes | Should -Contain 0xE9
		[System.Text.Encoding]::ASCII.GetString($bytes) | Should -Match "ISO-8859-1"
	}
}
