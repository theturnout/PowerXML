BeforeAll {
	$script:SupportedRuntime = $PSVersionTable.PSEdition -eq "Core" -and [System.Environment]::Version.Major -ge 8
	$script:RunRealEngine = $script:SupportedRuntime -and $env:POWERXML_REAL_NETWORK -eq "1"
	if (-not $script:RunRealEngine) { return }

	$script:Repository = Join-Path -Path $TestDrive -ChildPath "clean-phoenixml"
	$script:Worker = Join-Path -Path $TestDrive -ChildPath "phoenixml-worker.ps1"
	$script:OutputFile = Join-Path -Path $TestDrive -ChildPath "transformed.xml"
	$script:ResultFile = Join-Path -Path $TestDrive -ChildPath "returned.xml"
	$workerContent = @'
param(
	[string]$ModuleRoot,
	[string]$Repository,
	[string]$OutputFile,
	[string]$ResultFile
)
$ErrorActionPreference = "Stop"
$env:polyglotpm = $Repository
$env:POWERXML_NUGET_FRAMEWORK = $null
Import-Module -Name (Join-Path -Path $ModuleRoot -ChildPath "powerxml.psd1") -DisableNameChecking
$arguments = @{
	Processing = "xslt"
	Processor = "phoenixml"
	Pipeline = (Join-Path -Path $ModuleRoot -ChildPath "test_data\hello.xsl")
	InPort = (Join-Path -Path $ModuleRoot -ChildPath "test_data\order.xml")
	Options = @{ greeting = "Real engine"; name = "Phoenixml" }
	PackageResolution = @{ ValidateSbom = $true }
}
$result = Transform-PXXml @arguments
Set-Content -LiteralPath $ResultFile -Value $result -ErrorAction Stop
$arguments.OutPort = @{ result = $OutputFile }
$arguments.Options = @{ greeting = "File result"; name = "Phoenixml" }
$null = Transform-PXXml @arguments
if ([PhoenixmlDb.Xslt.XsltTransformer].Assembly.GetName().Version -ne [version]"2.9.0.0") {
	throw "The integration test did not load the pinned PhoenixmlDb.Xslt 2.9.0 engine."
}
'@
	Set-Content -LiteralPath $script:Worker -Value $workerContent -ErrorAction Stop
	$script:PowerShell = Join-Path -Path $PSHOME -ChildPath $(if ($IsWindows) { "pwsh.exe" } else { "pwsh" })
	$script:Arguments = @(
		"-NoProfile", "-File", $script:Worker,
		"-ModuleRoot", $PSScriptRoot,
		"-Repository", $script:Repository,
		"-OutputFile", $script:OutputFile,
		"-ResultFile", $script:ResultFile
	)
}

Describe "Real pinned Phoenixml engine in fresh processes" {
	It "Installs into an empty repository and performs a parameterized transformation" {
		if (-not $script:RunRealEngine) {
			Set-ItResult -Skipped -Because "Requires PowerShell on .NET 8+ and POWERXML_REAL_NETWORK=1"
			return
		}
		Test-Path -LiteralPath $script:Repository | Should -BeFalse
		$output = & $script:PowerShell @script:Arguments 2>&1
		$LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")

		$result = [xml](Get-Content -LiteralPath $script:ResultFile -Raw)
		$result.result.message | Should -Be "Real engine, Phoenixml!"
		$result.SelectSingleNode("/order") | Should -BeNullOrEmpty
	}

	It "Writes transformed file output with different parameter values" {
		if (-not $script:RunRealEngine) {
			Set-ItResult -Skipped -Because "Requires PowerShell on .NET 8+ and POWERXML_REAL_NETWORK=1"
			return
		}
		$result = [xml](Get-Content -LiteralPath $script:OutputFile -Raw)
		$result.result.message | Should -Be "File result, Phoenixml!"
	}

	It "Reuses the resolved closure in another fresh process" {
		if (-not $script:RunRealEngine) {
			Set-ItResult -Skipped -Because "Requires PowerShell on .NET 8+ and POWERXML_REAL_NETWORK=1"
			return
		}
		$markerPath = Join-Path -Path $script:Repository -ChildPath "PhoenixmlDb.Xslt-2.9.0.deps.json"
		$timestamp = (Get-Item -LiteralPath $markerPath).LastWriteTimeUtc
		$output = & $script:PowerShell @script:Arguments 2>&1
		$LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
		(Get-Item -LiteralPath $markerPath).LastWriteTimeUtc | Should -Be $timestamp
		$result = [xml](Get-Content -LiteralPath $script:ResultFile -Raw)
		$result.result.message | Should -Be "Real engine, Phoenixml!"
	}
}
