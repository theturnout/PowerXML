# Remove and re-import PowerXML module
Remove-Module powerxml -ErrorAction SilentlyContinue
Import-Module "$PSScriptRoot/powerxml.psm1" -Force
Describe 'Transform-Xml XProc Processing' {
    BeforeAll {
        Import-Module "$PSScriptRoot/powerxml.psm1" -Force -DisableNameChecking
    }
    
    Context "XmlCalabash standard out" {
		It "Preserves separator-like lines inside an XML document" {
			$stdout = @(
				"=== result :: 1 :: file:/long/temporary/path/first.xml ==="
				"<root>"
				"==="
				"========================================================================"
				"</root>"
				("=" * 82)
				""
			) -join "`n"
			$result = @($stdout | Get-PXMultiXmlDocuments)
			$result.Count | Should -Be 1
			$result[0] | Should -BeOfType [xml]
			$result[0].root | Should -BeExactly "`n===`n========================================================================`n"
		}

		It "Parses a short header separator and variable-width trailers (<LineEnding>, <Width>)" -ForEach @(
			@{ LineEnding = "LF"; Newline = "`n"; Width = 82 }
			@{ LineEnding = "CRLF"; Newline = "`r`n"; Width = 90 }
			@{ LineEnding = "LF"; Newline = "`n"; Width = 60 }
		) {
			$trailer = "=" * $Width
			$stdout = @(
				"=== result :: 1 :: file:/long/temporary/path/first.xml ==="
				"<root><message>Doc1</message></root>"
				$trailer
				"=== result :: 2 :: file:/long/temporary/path/second.xml ==="
				"<root><message>Doc2</message></root>"
				$trailer
			) -join $Newline
			$result = @($stdout | Get-PXMultiXmlDocuments)
			$result.Count | Should -Be 2
			$result[0] | Should -BeOfType [xml]
			$result[1] | Should -BeOfType [xml]
			$result[0].root.message | Should -BeExactly "Doc1"
			$result[1].root.message | Should -BeExactly "Doc2"
		}
        
        It "Should parse into multiple documents" {
            $thing = @"
=== result :: 1 :: file:/d:/LocalTemp/tmpd3l3sd.xml ====================
<?xml version="1.0" encoding="windows-1252"?>
<root>
   <message>Doc1</message>
</root>
========================================================================
=== result :: 2 :: file:/d:/LocalTemp/tmpvfvtoj.xml ====================
<?xml version="1.0" encoding="windows-1252"?>
<root>
   <message>Doc2</message>
</root>
========================================================================
"@
            $result = $thing | Get-PXMultiXmlDocuments
            $result[0] | Should -BeOfType [xml]
            $result[1] | Should -BeOfType [xml]
        }
    }

    Context "Multipart MIME output" {

        It "Should parse MIME multipart into multiple XML documents" {
            $mime = @"
--boundary123
Content-Type: application/xml; charset=UTF-8

<?xml version="1.0" encoding="UTF-8"?>
<root><message>MimeDoc1</message></root>
--boundary123
Content-Type: application/xml; charset=UTF-8

<?xml version="1.0" encoding="UTF-8"?>
<root><message>MimeDoc2</message></root>
--boundary123--
"@
            $result = $mime | Get-PXMultiXmlDocuments
            $result[0] | Should -BeOfType [xml]
            $result[1] | Should -BeOfType [xml]
            $result[0].root.message | Should -Be 'MimeDoc1'
            $result[1].root.message | Should -Be 'MimeDoc2'
        }

        It "Should parse MIME multipart with mixed content types" {
            $mime = @"
--mixedBoundary
Content-Type: application/xml

<root><item>XmlPart</item></root>
--mixedBoundary
Content-Type: text/plain

Hello plain text
--mixedBoundary--
"@
            $result = $mime | Get-PXMultiXmlDocuments
            $result[0] | Should -BeOfType [xml]
            $result[1] | Should -BeOfType [string]
        }
    }

    Context "Format detection heuristic" {

        It "Should detect XmlCalabash format when input starts with '=== result'" {
            $calabash = @"
=== result :: 1 :: file:/tmp/test.xml ====================
<root/>
========================================================================
"@
            $result = $calabash | Get-PXMultiXmlDocuments
            $result | Should -BeOfType [xml]
        }

        It "Should detect MIME format when input starts with '--'" {
            $mime = @"
--someBoundary
Content-Type: application/xml

<root/>
--someBoundary--
"@
            $result = $mime | Get-PXMultiXmlDocuments
            $result | Should -BeOfType [xml]
        }

        It "Should return single document when input matches neither format" {
            $plain = '<root><child>solo</child></root>'
            $result = $plain | Get-PXMultiXmlDocuments
            $result | Should -Be $plain
        }
    }

	Context "Dependency classpaths" {
		It "Uses absolute paths for JARs outside the working directory" {
			$dependencyDirectory = Join-Path -Path $TestDrive -ChildPath "dependency directory"
			New-Item -Path $dependencyDirectory -ItemType Directory | Out-Null
			$jarPath = Join-Path -Path $dependencyDirectory -ChildPath "dependency.jar"
			Set-Content -LiteralPath $jarPath -Value "fixture"
			$classPath = Get-PXClassPath -Paths @($dependencyDirectory)
			$entries = @($classPath -split [regex]::Escape([string][System.IO.Path]::PathSeparator) | Where-Object { $_ })
			$entries.Count | Should -Be 1
			$entries[0] | Should -BeExactly (Get-Item -LiteralPath $jarPath).FullName
		}
	}

	Describe "XProc option normalization" {
		BeforeAll {
			$importParams = @{
				Name = "$PSScriptRoot\powerxml.psd1"
				Force = $true
				ErrorAction = "Stop"
			}
			Import-Module @importParams
		}

		It "Converts <Name> to an explicit XPath literal" -ForEach @(
			@{ Name = "empty string"; Value = ""; Expected = "''" }
			@{ Name = "ordinary string"; Value = "John"; Expected = "'John'" }
			@{ Name = "apostrophe"; Value = "O'Brien"; Expected = "'O''Brien'" }
			@{ Name = "double quote"; Value = "say `"hello`""; Expected = "'say `"hello`"'" }
			@{ Name = "expression-looking string"; Value = "?5 + 3"; Expected = "'?5 + 3'" }
			@{ Name = "already quoted string"; Value = "'John'"; Expected = "'''John'''" }
			@{ Name = "Unicode"; Value = ("caf" + [char]0x00E9 + " " + [char]::ConvertFromUtf32(0x1F642)); Expected = "codepoints-to-string((99,97,102,233,32,128578))" }
			@{ Name = "true"; Value = $true; Expected = "true()" }
			@{ Name = "false"; Value = $false; Expected = "false()" }
			@{ Name = "integer"; Value = 42; Expected = "42" }
			@{ Name = "decimal"; Value = [decimal]25; Expected = "Q{http://www.w3.org/2001/XMLSchema}decimal('25')" }
			@{ Name = "float"; Value = [single]1.5; Expected = "Q{http://www.w3.org/2001/XMLSchema}float('1.5')" }
			@{ Name = "double"; Value = [double]1.5; Expected = "Q{http://www.w3.org/2001/XMLSchema}double('1.5')" }
			@{ Name = "NaN"; Value = [double]::NaN; Expected = "Q{http://www.w3.org/2001/XMLSchema}double('NaN')" }
		) {
			$scopeParams = @{
				ModuleName = "powerxml"
				Parameters = @{ Value = $Value; Expected = $Expected }
				ScriptBlock = {
					param($Value, $Expected)
					ConvertTo-PXXPathLiteral -Value $Value | Should -BeExactly $Expected
				}
			}
			InModuleScope @scopeParams
		}

		It "Writes generated <Kind> as UTF-8 without a BOM" -ForEach @(
			@{ Kind = "configuration" }
			@{ Kind = "step shell" }
			@{ Kind = "XML input" }
		) {
			$scopeParams = @{
				ModuleName = "powerxml"
				Parameters = @{ Kind = $Kind }
				ScriptBlock = {
					param($Kind)
					$path = if ($Kind -eq "configuration") {
						$configParams = @{
							Config = @{ setting = "value" }
							Root = "config"
							Namespace = "urn:powerxml:test"
						}
						ConvertTo-PXXmlConfig @configParams
					}
					elseif ($Kind -eq "step shell") {
						New-PXStepShell -Step "p:identity"
					}
					else {
						Resolve-PXXmlInput -InputObject "<root/>"
					}
					try {
						$bytes = [System.IO.File]::ReadAllBytes($path)
						($bytes[0..2] -join ",") | Should -Not -Be "239,187,191"
						[xml]$document = [System.Text.Encoding]::UTF8.GetString($bytes)
						$document.DocumentElement | Should -Not -BeNullOrEmpty
					}
					finally {
						$cleanupParams = @{
							LiteralPath = $path
							ErrorAction = "Stop"
						}
						Remove-Item @cleanupParams
					}
				}
			}
			InModuleScope @scopeParams
		}

		It "Rejects unsupported literal <Name>" -ForEach @(
			@{ Name = "null"; Value = $null }
			@{ Name = "array"; Value = @(1, 2) }
			@{ Name = "map"; Value = @{ label = "value" } }
			@{ Name = "object"; Value = [pscustomobject]@{ label = "value" } }
		) {
			$scopeParams = @{
				ModuleName = "powerxml"
				Parameters = @{ Value = $Value }
				ScriptBlock = {
					param($Value)
					{ ConvertTo-PXXPathLiteral -Value $Value } | Should -Throw "*Unsupported literal XProc option type*"
				}
			}
			InModuleScope @scopeParams
		}

		It "Rejects duplicate expanded option names before resolving input" {
			Mock Resolve-PXXmlInput -ModuleName powerxml { throw "Unexpected input resolution" }
			$transformParams = @{
				Pipeline = "missing.xpl"
				Namespace = @{ opt = "urn:powerxml:options" }
				Options = @{ "opt:label" = "literal" }
				OptionExpressions = @{ "Q{urn:powerxml:options}label" = "'expression'" }
			}
			{ Invoke-PXXml @transformParams } | Should -Throw "*specified more than once*"
			$invokeParams = @{
				Invoke = $true
				CommandName = "Resolve-PXXmlInput"
				ModuleName = "powerxml"
				Times = 0
			}
			Should @invokeParams
		}

		It "Does not probe inline XML as a MIME file under Stop error preference" {
			$ErrorActionPreference = "Stop"
			Mock Resolve-PXXmlInput -ModuleName powerxml { $InputObject }
			Mock Invoke-XmlCalabash -ModuleName powerxml { "<result/>" }
			$transformParams = @{
				Processor = "xmlcalabash"
				ClassPath = "caller-owned-classpath"
				Step = "p:identity"
				InPort = @{ source = '<root label="inline"/>' }
			}
			Invoke-PXXml @transformParams | Should -BeExactly "<result/>"
			$invokeParams = @{
				Invoke = $true
				CommandName = "Invoke-XmlCalabash"
				ModuleName = "powerxml"
				Times = 1
				Exactly = $true
			}
			Should @invokeParams
		}

		It "Rejects non-string or empty expressions before resolving input" -ForEach @(
			@{ Expression = $null }
			@{ Expression = "" }
			@{ Expression = "   " }
			@{ Expression = 42 }
		) {
			Mock Resolve-PXXmlInput -ModuleName powerxml { throw "Unexpected input resolution" }
			$transformParams = @{
				Pipeline = "missing.xpl"
				OptionExpressions = @{ value = $Expression }
			}
			{ Invoke-PXXml @transformParams } | Should -Throw "*must be a nonempty string*"
			$invokeParams = @{
				Invoke = $true
				CommandName = "Resolve-PXXmlInput"
				ModuleName = "powerxml"
				Times = 0
			}
			Should @invokeParams
		}

		It "Rejects expression options for XSLT without changing literal XSLT parameters" {
			$transformParams = @{
				Processing = "xslt"
				Processor = "dotnet"
				Pipeline = "missing.xsl"
				OptionExpressions = @{ value = "5 + 3" }
			}
			{ Invoke-PXXml @transformParams } | Should -Throw "*only supported for*XProc processors*"
		}

		It "Rejects unbound option prefixes before resolving input" {
			$transformParams = @{
				Pipeline = "missing.xpl"
				Options = @{ "unbound:label" = "value" }
			}
			{ Invoke-PXXml @transformParams } | Should -Throw "*Option namespace prefix*not bound*"
		}
	}
}

Describe "Invocation-owned temporary files" {
	BeforeAll {
		Import-Module -Name "$PSScriptRoot\powerxml.psd1" -Force -DisableNameChecking
	}

	BeforeEach {
		$script:PreviousTemp = @{ TEMP = $env:TEMP; TMP = $env:TMP; TMPDIR = $env:TMPDIR }
		$script:TemporaryDirectory = Join-Path -Path $TestDrive -ChildPath "owned-$(New-Guid)"
		$directoryParams = @{
			Path = $script:TemporaryDirectory
			ItemType = "Directory"
			ErrorAction = "Stop"
		}
		$null = New-Item @directoryParams
		$env:TEMP = $script:TemporaryDirectory
		$env:TMP = $script:TemporaryDirectory
		$env:TMPDIR = $script:TemporaryDirectory
		[System.IO.Path]::GetTempPath().TrimEnd("\", "/") | Should -Be $script:TemporaryDirectory
		Mock java -ModuleName powerxml {
			$global:LASTEXITCODE = 0
			"<result/>"
		}
	}

	AfterEach {
		$env:TEMP = $script:PreviousTemp.TEMP
		$env:TMP = $script:PreviousTemp.TMP
		$env:TMPDIR = $script:PreviousTemp.TMPDIR
	}

	It "Leaves no generated inputs or stylesheets after repeated real .NET transforms" {
		$arguments = @{
			Processing = "xslt"
			Processor = "dotnet"
			Pipeline = (Get-Content -LiteralPath "$PSScriptRoot\test_data\identity.xsl" -Raw)
			InPort = [xml]"<root><value>content</value></root>"
		}
		foreach ($iteration in 1..3) {
			([xml](Invoke-PXXml @arguments)).root.value | Should -Be "content"
			@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
		}
	}

	It "Cleans each piped record before starting the next one" {
		$arguments = @{
			Processing = "xslt"
			Processor = "dotnet"
			Pipeline = (Get-Content -LiteralPath "$PSScriptRoot\test_data\identity.xsl" -Raw)
		}
		$results = @("<one/>", "<two/>") | Invoke-PXXml @arguments
		@($results).Count | Should -Be 2
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Cleans generated inputs and stylesheets after a real .NET processor error" {
		$arguments = @{
			Processing = "xslt"
			Processor = "dotnet"
			Pipeline = "<not-a-stylesheet/>"
			InPort = "<root/>"
		}
		{ Invoke-PXXml @arguments } | Should -Throw
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Cleans earlier array inputs when a later input cannot be resolved" {
		$arguments = @{
			Processing = "xslt"
			Processor = "dotnet"
			Pipeline = (Get-Content -LiteralPath "$PSScriptRoot\test_data\identity.xsl" -Raw)
			InPort = @("<root/>", (Join-Path -Path $TestDrive -ChildPath "missing.xml"))
		}
		{ Invoke-PXXml @arguments } | Should -Throw "*does not match an existing file*"
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Preserves caller-owned input, stylesheet, output and config files" {
		$inputFile = Join-Path -Path $TestDrive -ChildPath "caller.xml"
		$stylesheet = Join-Path -Path $TestDrive -ChildPath "caller.xsl"
		$outputFile = Join-Path -Path $TestDrive -ChildPath "output.xml"
		Set-Content -LiteralPath $inputFile -Value "<root/>"
		Copy-Item -LiteralPath "$PSScriptRoot\test_data\identity.xsl" -Destination $stylesheet
		$arguments = @{
			Processing = "xslt"
			Processor = "dotnet"
			Pipeline = $stylesheet
			InPort = $inputFile
			OutPort = $outputFile
		}
		$null = Invoke-PXXml @arguments
		foreach ($file in @($inputFile, $stylesheet, $outputFile)) {
			Test-Path -LiteralPath $file -PathType Leaf | Should -BeTrue
		}
		$config = Join-Path -Path $TestDrive -ChildPath "caller-config.xml"
		Set-Content -LiteralPath $config -Value "<config/>"
		$arguments = @{
			Processor = "xmlcalabash"
			Step = "p:identity"
			ClassPath = "fixture"
			Configuration = $config
		}
		$null = Invoke-PXXml @arguments
		(Get-Content -LiteralPath $config -Raw).Trim() | Should -Be "<config/>"
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Cleans generated shells, inputs and stdin for <Processor> (failure: <Fails>)" -ForEach @(
		@{ Processor = "xmlcalabash"; Fails = $false }
		@{ Processor = "xmlcalabash"; Fails = $true }
		@{ Processor = "morganaxproc"; Fails = $false }
		@{ Processor = "morganaxproc"; Fails = $true }
	) {
		if ($Fails) {
			Mock java -ModuleName powerxml {
				$global:LASTEXITCODE = 1
				"processor failure"
			}
		}
		$arguments = @{
			Processor = $Processor
			Step = "p:identity"
			ClassPath = "fixture"
			Configuration = @{}
			InPort = @("<first/>", "<second/>")
			InputObject = "<stdin/>"
		}
		if ($Fails) {
			{ Invoke-PXXml @arguments } | Should -Throw "*failed with exit code 1*"
		}
		else {
			Invoke-PXXml @arguments | Should -Be "<result/>"
		}
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Cleans MIME part files on success and on a decoding failure" {
		$mimePath = Join-Path -Path $TestDrive -ChildPath "caller.mime"
		$mime = "--boundary`r`nContent-Type: application/xml`r`n`r`n<first/>`r`n--boundary--`r`n"
		Set-Content -LiteralPath $mimePath -Value $mime
		$arguments = @{
			Processor = "xmlcalabash"
			Step = "p:identity"
			ClassPath = "fixture"
			InPort = $mimePath
		}
		Invoke-PXXml @arguments | Should -Be "<result/>"
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
		$mime = $mime.Replace("--boundary--", "--boundary`r`nContent-Type: application/xml`r`nContent-Transfer-Encoding: base64`r`n`r`nINVALID!`r`n--boundary--")
		Set-Content -LiteralPath $mimePath -Value $mime
		{ Invoke-PXXml @arguments } | Should -Throw
		Test-Path -LiteralPath $mimePath | Should -BeTrue
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Transfers standalone helper paths to the caller without creating .tmp orphans" {
		InModuleScope powerxml {
			$inputPath = Resolve-PXXmlInput -InputObject "<root/>"
			$configParams = @{
				Config = @{}
				Root = "config"
				Namespace = "urn:test"
			}
			$configPath = ConvertTo-PXXmlConfig @configParams
			$shellPath = New-PXStepShell -Step "p:identity"
			try {
				@(Get-ChildItem -LiteralPath $env:TEMP -File -Force).Count | Should -Be 3
				@(Get-ChildItem -LiteralPath $env:TEMP -Filter "*.tmp").Count | Should -Be 0
				foreach ($path in @($inputPath, $configPath, $shellPath)) {
					Test-Path -LiteralPath $path -PathType Leaf | Should -BeTrue
				}
			}
			finally {
				Remove-PXTemporaryFiles -Paths @($inputPath, $configPath, $shellPath)
			}
		}
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Cleans a standalone resolver's partial result on failure" {
		InModuleScope powerxml {
			{ Resolve-PXXmlInput -InputObject @("<first/>", "missing.xml") } | Should -Throw
		}
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Cleans managed Morgana configs and stdin (failure: <Fails>)" -ForEach @(
		@{ Fails = $false }
		@{ Fails = $true }
	) {
		$scopeParams = @{
			ModuleName = "powerxml"
			Parameters = @{ Root = $TestDrive; Fails = $Fails }
			ScriptBlock = {
				param($Root, $Fails)
				$processorPath = Join-Path -Path $Root -ChildPath "MorganaXProc-IIIse"
				$directoryParams = @{
					Path = (Join-Path -Path $processorPath -ChildPath "MorganaXProc-IIIse_lib")
					ItemType = "Directory"
					Force = $true
				}
				$null = New-Item @directoryParams
				Set-Content -LiteralPath (Join-Path -Path $processorPath -ChildPath "MorganaXProc-IIIse.jar") -Value "fixture"
				Mock Get-PXClassPath { "" }
				if ($Fails) {
					Mock java { throw "Cannot start Java" }
				}
				else {
					Mock java {
						$files = @(Get-ChildItem -LiteralPath $env:TEMP -File)
						$files.Count | Should -Be 2
						foreach ($file in $files) {
							[xml]$document = Get-Content -LiteralPath $file.FullName -Raw
							$document.DocumentElement | Should -Not -BeNullOrEmpty
						}
						$global:LASTEXITCODE = 0
						"<result/>"
					}
				}
				$arguments = @{
					Paths = @($processorPath)
					Pipeline = "caller-owned.xpl"
					InputObject = "<stdin/>"
				}
				if ($Fails) {
					{ Invoke-MorganaXProc @arguments } | Should -Throw "*Cannot start Java*"
				}
				else {
					Invoke-MorganaXProc @arguments | Should -Be "<result/>"
				}
			}
		}
		InModuleScope @scopeParams
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Cleans a generated config if argument validation fails before starting Java" {
		InModuleScope powerxml {
			$arguments = @{
				ClassPath = "fixture"
				Configuration = @{}
			}
			{ Invoke-XmlCalabash @arguments } | Should -Throw "*requires either -Pipeline or -Step*"
		}
		@(Get-ChildItem -LiteralPath $script:TemporaryDirectory -Force).Count | Should -Be 0
	}

	It "Reports a cleanup failure explicitly" {
		$path = InModuleScope powerxml {
			$path = New-PXTemporaryFile
			Mock Remove-Item { throw "file is locked" }
			$cleanupParams = @{
				Paths = @($path)
				ErrorVariable = "cleanupErrors"
				ErrorAction = "SilentlyContinue"
			}
			Remove-PXTemporaryFiles @cleanupParams 2>$null
			($cleanupErrors | Out-String) | Should -Match "Could not remove invocation-owned temporary file"
			return $path
		}
		Remove-Item -LiteralPath $path -ErrorAction Stop
	}
}