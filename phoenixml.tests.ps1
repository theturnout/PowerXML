BeforeAll {
	Import-Module -Name "$PSScriptRoot\powerxml.psd1" -DisableNameChecking -Force
	Import-Module -Name "$PSScriptRoot\polyglot" -DisableNameChecking
}

Describe "Phoenixml prerequisites" {
	BeforeEach {
		$script:OriginalFramework = $env:POWERXML_NUGET_FRAMEWORK
		$env:POWERXML_NUGET_FRAMEWORK = $null
	}
	AfterEach {
		$env:POWERXML_NUGET_FRAMEWORK = $script:OriginalFramework
	}

	It "Rejects Windows PowerShell before downloading any packages" {
		if ($PSVersionTable.PSEdition -eq "Core") {
			Set-ItResult -Skipped -Because "Windows PowerShell only"
			return
		}
		Mock Get-PackageFromPurl -ModuleName polyglot { throw "Must not download" }
		$arguments = @{
			SbomPath = "$PSScriptRoot\sbom.xml"
			TargetComposition = "phoenixml"
			LocalRepository = $TestDrive
		}
		{ Copy-SoftwareComposition @arguments } | Should -Throw "*Phoenixml requires PowerShell 7.4*"
		Should -Invoke Get-PackageFromPurl -ModuleName polyglot -Times 0
	}

	It "Reports how to install the missing resolver before downloading" {
		if ($PSVersionTable.PSEdition -ne "Core") {
			Set-ItResult -Skipped -Because "PowerShell Core only"
			return
		}
		Mock Test-PXNuGetProvider -ModuleName polyglot { return $false }
		Mock Get-PackageFromPurl -ModuleName polyglot { throw "Must not download" }
		$arguments = @{
			SbomPath = "$PSScriptRoot\sbom.xml"
			TargetComposition = "phoenixml"
			LocalRepository = $TestDrive
		}
		{ Copy-SoftwareComposition @arguments } | Should -Throw "*Install-Module -Name AnyPackage.NuGet*"
		Should -Invoke Get-PackageFromPurl -ModuleName polyglot -Times 0
	}

	It "Rejects an incompatible framework override" {
		if ($PSVersionTable.PSEdition -ne "Core") {
			Set-ItResult -Skipped -Because "PowerShell Core only"
			return
		}
		$env:POWERXML_NUGET_FRAMEWORK = "netstandard2.0"
		{ Test-PXPhoenixmlPrerequisites } | Should -Throw "*Remove POWERXML_NUGET_FRAMEWORK*"
	}

	It "Rejects an incomplete dependency resolution instead of running the engine" {
		if ($PSVersionTable.PSEdition -ne "Core") {
			Set-ItResult -Skipped -Because "PowerShell Core only"
			return
		}
		Mock Test-PXNuGetProvider -ModuleName polyglot { return $true }
		Mock Get-PackageFromPurl -ModuleName polyglot { return @() }
		$arguments = @{
			SbomPath = "$PSScriptRoot\sbom.xml"
			TargetComposition = "phoenixml"
			LocalRepository = $TestDrive
		}
		{ Copy-SoftwareComposition @arguments } | Should -Throw "*Phoenixml dependency resolution did not complete*"
	}
}

Describe "Phoenixml assembly framework selection" {
	BeforeEach {
		$script:Package = Join-Path -Path $TestDrive -ChildPath "package-$(New-Guid)"
		foreach ($framework in @("net10.0", "net9.0", "net8.0", "netstandard2.0", "netstandard2.1", "net45")) {
			$arguments = @{
				Path = (Join-Path -Path $script:Package -ChildPath "lib\$framework")
				ItemType = "Directory"
				Force = $true
				ErrorAction = "Stop"
			}
			$null = New-Item @arguments
		}
	}

	It "Selects net8.0 on .NET 8 and ignores newer runtimes" {
		InModuleScope powerxml -Parameters @{ Package = $script:Package } {
			param($Package)
			$selected = Get-PXCompatibleLibraryDirectory -PackageDirectory $Package -RuntimeVersion "8.0"
			Split-Path -Path $selected -Leaf | Should -Be "net8.0"
		}
	}

	It "Sorts framework versions numerically on .NET 10" {
		InModuleScope powerxml -Parameters @{ Package = $script:Package } {
			param($Package)
			$selected = Get-PXCompatibleLibraryDirectory -PackageDirectory $Package -RuntimeVersion "10.0"
			Split-Path -Path $selected -Leaf | Should -Be "net10.0"
		}
	}

	It "Uses netstandard2.1 rather than a .NET Framework assembly" {
		InModuleScope powerxml -Parameters @{ Package = $script:Package } {
			param($Package)
			$selected = Get-PXCompatibleLibraryDirectory -PackageDirectory $Package -RuntimeVersion "6.0"
			Split-Path -Path $selected -Leaf | Should -Be "netstandard2.1"
		}
	}

	It "Rejects a package with only incompatible targets" {
		InModuleScope powerxml -Parameters @{ Package = $script:Package } {
			param($Package)
			$arguments = @{
				PackageDirectory = $Package
				RuntimeVersion = "8.0"
			}
			$unsupported = Join-Path -Path $Package -ChildPath "unsupported"
			$directoryParams = @{
				Path = (Join-Path -Path $unsupported -ChildPath "lib\net10.0")
				ItemType = "Directory"
				Force = $true
			}
			$null = New-Item @directoryParams
			$arguments.PackageDirectory = $unsupported
			{ Get-PXCompatibleLibraryDirectory @arguments } | Should -Throw "*No compatible library framework*"
		}
	}

	It "Reports assembly-loading errors rather than skipping the dependency" {
		InModuleScope powerxml -Parameters @{ Package = $script:Package } {
			param($Package)
			$dll = Join-Path -Path $Package -ChildPath "lib\net8.0\Broken.dll"
			Set-Content -LiteralPath $dll -Value "not an assembly"
			$mockParams = @{
				CommandName = "Get-PXCompatibleLibraryDirectory"
				MockWith = { Join-Path -Path $Package -ChildPath "lib\net8.0" }
			}
			Mock @mockParams
			{ Invoke-PhoenixmlXslt -Stylesheet "<unused/>" -AssemblyPaths @($Package) } |
				Should -Throw "*Cannot load Phoenixml dependency*Broken.dll*"
		}
	}
}
