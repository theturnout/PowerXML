$dependencyCases = @(
	foreach ($testResult in @("success", "failure", "cancelled", "skipped")) {
		foreach ($packageResult in @("success", "failure", "cancelled", "skipped")) {
			@{
				TestResult = $testResult
				PackageResult = $packageResult
				ShouldPass = ($testResult -eq "success" -and $packageResult -eq "success")
			}
		}
	}
)

Describe "Exported command verbs" {
	It "uses approved verbs and imports without unapproved-verb warnings" {
		$importWarnings = @()
		$importParams = @{
			Name = "$PSScriptRoot\powerxml.psd1"
			Force = $true
			PassThru = $true
			WarningVariable = "importWarnings"
		}
		$module = Import-Module @importParams
		$approvedVerbs = @(Get-Verb | Select-Object -ExpandProperty Verb)
		$unapprovedCommands = @(
			$module.ExportedCommands.Values |
				Where-Object { $_.Verb -and $_.Verb -notin $approvedVerbs }
		)

		$unapprovedCommands | Should -BeNullOrEmpty
		@($importWarnings | Where-Object { $_.Message -match "unapproved verbs" }) | Should -BeNullOrEmpty
		$module.ExportedCommands.Keys | Should -Contain "Invoke-PXXml"
		$module.ExportedCommands.Keys | Should -Contain "ConvertFrom-PXMimeMultipart"
		$module.ExportedCommands.Keys | Should -Not -Contain "Transform-PXXml"
		$module.ExportedCommands.Keys | Should -Not -Contain "Parse-PXMimeMultipart"
	}
}

Describe "CI dependency resolver installation" {
	BeforeAll {
		$workflow = Get-Content -LiteralPath "$PSScriptRoot\.github\workflows\ci.yml" -Raw
		$step = "Install pinned Phoenixml dependency resolver"
		$pattern = "(?ms)^      - name: $([regex]::Escape($step))\r?\n.*?^        run: \|\r?\n(?<Script>(?:^          [^\r\n]*(?:\r?\n|$))+)"
		if ($workflow -notmatch $pattern) {
			throw "Cannot locate the '$step' script in the CI workflow."
		}
		$script:ResolverInstall = [scriptblock]::Create($Matches.Script)
	}

	It "allows dependency command collisions while retaining the pinned resolver" {
		Mock Install-Module {}
		Mock Import-Module {}

		& $script:ResolverInstall

		Should -Invoke Install-Module -Times 1 -Exactly -ParameterFilter {
			$Name -eq "AnyPackage.NuGet" -and
			$RequiredVersion -eq "0.1.0" -and
			$Scope -eq "CurrentUser" -and
			$Repository -eq "PSGallery" -and
			$Force -and $AllowClobber -and $ErrorAction -eq "Stop"
		}
		Should -Invoke Import-Module -Times 1 -Exactly -ParameterFilter {
			$Name -eq "AnyPackage.NuGet" -and
			$RequiredVersion -eq "0.1.0" -and $ErrorAction -eq "Stop"
		}
	}
}

Describe "Required CI validation" -Skip:($PSVersionTable.PSEdition -eq "Desktop") {
	BeforeAll {
		$readParams = @{
			LiteralPath = "$PSScriptRoot\.github\workflows\ci.yml"
			Raw = $true
			ErrorAction = "Stop"
		}
		$workflow = Get-Content @readParams
		$pattern = "(?ms)^      - name: Require successful tests and package validation\r?\n.*?^        run: \|\r?\n(?<Script>(?:^          [^\r\n]*(?:\r?\n|$))+)"
		if ($workflow -notmatch $pattern) {
			throw "Cannot locate the required-validation script in the CI workflow."
		}
		$script:ValidationGate = [scriptblock]::Create($Matches.Script)
	}

	BeforeEach {
		$script:OriginalValidationResults = $env:VALIDATION_RESULTS
	}

	AfterEach {
		$env:VALIDATION_RESULTS = $script:OriginalValidationResults
	}

	It "Accepts only successful dependencies: test=<TestResult>, package=<PackageResult>" -ForEach $dependencyCases {
		$results = @{
			test = @{ result = $TestResult }
			package = @{ result = $PackageResult }
		}
		$env:VALIDATION_RESULTS = ConvertTo-Json -InputObject $results -Compress
		if ($ShouldPass) {
			{ & $script:ValidationGate | Out-Null } | Should -Not -Throw
		}
		else {
			{ & $script:ValidationGate | Out-Null } | Should -Throw "*Required validation failed*"
		}
	}

	It "Rejects missing or invalid results: <Name>" -ForEach @(
		@{ Name = "missing package"; Results = '{"test":{"result":"success"}}' }
		@{ Name = "missing test"; Results = '{"package":{"result":"success"}}' }
		@{ Name = "empty results"; Results = "{}" }
		@{ Name = "null results"; Results = "null" }
		@{ Name = "malformed JSON"; Results = "not JSON" }
	) {
		$env:VALIDATION_RESULTS = $Results
		{ & $script:ValidationGate | Out-Null } | Should -Throw
	}
}

Describe "Staged CI package smoke test" -Skip:($PSVersionTable.PSEdition -eq "Desktop") {
	BeforeAll {
		$workflow = Get-Content -LiteralPath "$PSScriptRoot\.github\workflows\ci.yml" -Raw
		$step = "Validate staged module in a fresh process"
		$pattern = "(?ms)^      - name: $([regex]::Escape($step))\r?\n.*?^        run: \|\r?\n(?<Script>(?:^          [^\r\n]*(?:\r?\n|$))+)"
		if ($workflow -notmatch $pattern) {
			throw "Cannot locate the '$step' script in the CI workflow."
		}
		$script:SmokeScript = $Matches.Script -replace "(?m)^ {10}", ""
		$script:Workflow = $workflow
		$script:StageScript = Join-Path -Path $PSScriptRoot -ChildPath ".github\scripts\New-ReleasePackage.ps1"
		$script:PowerShellExecutable = (Get-Process -Id $PID).Path
	}

	It "Stages only allowlisted files and transforms them in a fresh process" {
		$workspace = Join-Path -Path $TestDrive -ChildPath "package workspace"
		New-Item -Path $workspace -ItemType Directory | Out-Null
		$packagePath = Join-Path -Path $workspace -ChildPath "out"
		$stageArguments = @(
			"-NoProfile"
			"-NonInteractive"
			"-File"
			$script:StageScript
			"-SourceRoot"
			$PSScriptRoot
			"-DestinationPath"
			$packagePath
			"-ModuleVersion"
			"9.8.7"
		)
		$sourceManifest = Import-PowerShellDataFile -Path "$PSScriptRoot\powerxml.psd1"
		$stageOutput = & $script:PowerShellExecutable @stageArguments
		$LASTEXITCODE | Should -Be 0 -Because ($stageOutput -join "`n")

		$stagedManifest = Test-ModuleManifest -Path (Join-Path -Path $packagePath -ChildPath "powerxml.psd1")
		$stagedManifest.Version.ToString() | Should -Be "9.8.7"
		$sourceManifest.ModuleVersion | Should -Be (Import-PowerShellDataFile -Path "$PSScriptRoot\powerxml.psd1").ModuleVersion

		foreach ($relativePath in @(
			"LICENSE",
			"README.md",
			"USAGE.md",
			"PROCESSORS.md",
			"COMPATIBILITY.md",
			"sbom.xml",
			"polyglot\resources\cyclonedx\bom-1.5.xsd"
		)) {
			Test-Path -LiteralPath (Join-Path -Path $packagePath -ChildPath $relativePath) | Should -BeTrue
		}
		foreach ($excludedPath in @(
			"ci.Tests.ps1",
			"powerxml.tests.ps1",
			"test-harness.ps1",
			"test_data",
			"polyglot\polyglot.tests.ps1",
			"polyglot\test_data"
		)) {
			Test-Path -LiteralPath (Join-Path -Path $packagePath -ChildPath $excludedPath) | Should -BeFalse
		}
		$script:Workflow | Should -Match "\.github\\scripts\\New-ReleasePackage\.ps1"

		Push-Location -LiteralPath $workspace
		try {
			$scriptPath = Join-Path -Path $TestDrive -ChildPath "Validate-staged-module.ps1"
			$contentParams = @{
				LiteralPath = $scriptPath
				Value = '$ErrorActionPreference = "Stop"' + "`n" + $script:SmokeScript
				ErrorAction = "Stop"
			}
			Set-Content @contentParams
			$output = & $script:PowerShellExecutable -NoProfile -NonInteractive -File $scriptPath
			$LASTEXITCODE | Should -Be 0 -Because ($output -join "`n")
		}
		finally {
			Pop-Location
		}
	}
}

Describe "Release artifact handoff" {
	It "publishes the same validated module artifact to Gallery and GitHub" {
		$releaseWorkflow = Get-Content -LiteralPath "$PSScriptRoot\.github\workflows\release.yml" -Raw

		$releaseWorkflow | Should -Match "(?ms)name: powerxml\r?\n\s+path: out"
		$releaseWorkflow | Should -Match "target: gallery"
		$releaseWorkflow | Should -Match "target: github"
		[regex]::Matches($releaseWorkflow, "(?m)^\s+path: out\s*$").Count | Should -Be 3
	}
}
