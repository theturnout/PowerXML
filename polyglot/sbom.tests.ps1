# Schema and semantic validation of the bundled and generated SBOMs

BeforeAll {
	Import-Module "$PSScriptRoot/../polyglot" -DisableNameChecking -Force
	$script:BundledSbomPath = Join-Path $PSScriptRoot "../sbom.xml"
}

Describe "Bundled SBOM" {
	It "Passes CycloneDX schema and semantic validation" {
		$sbom = [xml](Get-Content -Path $script:BundledSbomPath -Raw)
		Test-SBOM -Sbom $sbom -ValidateSchema | Should -BeTrue
	}

	It "Loads every default composition with ValidateSbom enabled" {
		$sbom = [xml](Get-Content -Path $script:BundledSbomPath -Raw)
		$nsm = New-Object System.Xml.XmlNamespaceManager($sbom.NameTable)
		$nsm.AddNamespace("cdx", $sbom.DocumentElement.NamespaceURI)
		$names = @($sbom.SelectNodes("//cdx:composition", $nsm) | ForEach-Object { $_.GetAttribute("bom-ref") })
		$names.Count | Should -BeGreaterThan 0

		foreach ($name in $names) {
			$arguments = @{
				SbomPath = $script:BundledSbomPath
				TargetComposition = $name
				ValidateSbom = $true
				LocalRepository = $TestDrive
			}
			{ $null = Test-Composition @arguments } | Should -Not -Throw
		}
	}
}

Describe "Generated SBOMs" {
	BeforeEach {
		$path = Join-Path $TestDrive "generated-$(New-Guid).xml"
		Set-Content -Path $path -Value '<bom xmlns="http://cyclonedx.org/schema/bom/1.5" version="1"/>'
		$script:Sbom = Get-SBOM -Path $path
	}

	It "Emits schema-valid hashed components with purl and distribution references" {
		$arguments = @{
			Sbom = $script:Sbom
			BomRef = "lib-1"
			Name = "lib"
			Purl = "pkg:maven/org.example/lib@1.0"
			Hash = ("A" * 64)
			DistributionUrl = "https://example.com/lib.zip"
			DistributionHash = ("B" * 64)
		}
		$null = Add-SBOMComponent @arguments
		$null = Add-SBOMComposition -Sbom $script:Sbom -BomRef "set" -Dependencies @("lib-1")

		Test-SBOM -Sbom $script:Sbom -ValidateSchema | Should -BeTrue
	}

	It "Emits schema-valid components without optional fields" {
		$null = Add-SBOMComponent -Sbom $script:Sbom -BomRef "bare" -Name "bare"

		Test-SBOM -Sbom $script:Sbom -ValidateSchema | Should -BeTrue
	}

	It "Rejects a composition that references an unknown component" {
		$null = Add-SBOMComponent -Sbom $script:Sbom -BomRef "lib-1" -Name "lib"
		$null = Add-SBOMComposition -Sbom $script:Sbom -BomRef "set" -Dependencies @("lib-1", "ghost")

		{ Test-SBOM -Sbom $script:Sbom -ValidateSchema } | Should -Throw "*unknown component 'ghost'*"
	}

	It "Rejects duplicate component bom-refs" {
		$null = Add-SBOMComponent -Sbom $script:Sbom -BomRef "lib-1" -Name "lib"
		$duplicate = $script:Sbom.CreateElement("component", $script:Sbom.DocumentElement.NamespaceURI)
		$duplicate.SetAttribute("type", "library")
		$duplicate.SetAttribute("bom-ref", "lib-1")
		$name = $script:Sbom.CreateElement("name", $script:Sbom.DocumentElement.NamespaceURI)
		$name.InnerText = "lib"
		$null = $duplicate.AppendChild($name)
		$null = $script:Sbom.DocumentElement.SelectSingleNode("*[local-name()='components']").AppendChild($duplicate)

		{ Test-SBOM -Sbom $script:Sbom -ValidateSchema } | Should -Throw "*duplicate key sequence 'lib-1'*"
	}

	It "Rejects a component without a type" {
		$null = Add-SBOMComponent -Sbom $script:Sbom -BomRef "lib-1" -Name "lib"
		$component = $script:Sbom.DocumentElement.SelectSingleNode("*[local-name()='components']/*[local-name()='component']")
		$component.RemoveAttribute("type")

		{ Test-SBOM -Sbom $script:Sbom -ValidateSchema } | Should -Throw "*type*"
	}
}
