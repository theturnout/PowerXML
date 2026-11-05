# Unit tests for pom.ps1 (Resolve-Dependencies) using a fake Maven repository

BeforeAll {
	Import-Module "$PSScriptRoot/../polyglot" -DisableNameChecking -Force

	function New-PomXml {
		param([string[]]$Dependencies)
		$entries = foreach ($dependency in $Dependencies) {
			$group, $artifact, $version = $dependency -split ":"
			"<dependency><groupId>$group</groupId><artifactId>$artifact</artifactId><version>$version</version></dependency>"
		}
		return "<project><dependencies>$($entries -join '')</dependencies></project>"
	}

	function New-RootPom {
		param([string]$Directory, [string[]]$Dependencies)
		New-Item -ItemType Directory -Path $Directory -Force | Out-Null
		$path = Join-Path $Directory "root.xml"
		Set-Content -LiteralPath $path -Value (New-PomXml -Dependencies $Dependencies) -Encoding UTF8
		return $path
	}

	Mock -ModuleName polyglot Get-MavenArtifact {
		param($groupId, $artifactId, $version, $repoUrl, $downloadPath)
		$key = "${groupId}:${artifactId}:${version}"
		$global:PXPomTest.Calls += $key
		if ($global:PXPomTest.Failing -contains $key) {
			throw "simulated download failure for $key"
		}
		$folder = Join-Path $downloadPath "$artifactId-$version"
		New-Item -ItemType Directory -Path $folder -Force | Out-Null
		$pomFile = Join-Path $folder "pom.xml"
		$deps = @($global:PXPomTest.Graph[$key])
		$entries = foreach ($dependency in $deps) {
			if (-not $dependency) { continue }
			$group, $artifact, $depVersion = $dependency -split ":"
			"<dependency><groupId>$group</groupId><artifactId>$artifact</artifactId><version>$depVersion</version></dependency>"
		}
		Set-Content -LiteralPath $pomFile -Value "<project><dependencies>$($entries -join '')</dependencies></project>" -Encoding UTF8
		return $pomFile
	}
}

AfterAll {
	Remove-Variable -Name PXPomTest -Scope Global -ErrorAction SilentlyContinue
}

Describe "Resolve-Dependencies" {
	BeforeEach {
		$global:PXPomTest = @{ Graph = @{}; Failing = @(); Calls = @() }
		$script:repo = Join-Path $TestDrive "repo-$([guid]::NewGuid().ToString('N'))"
	}

	It "Should return every sibling dependency" {
		$global:PXPomTest.Graph = @{ "g:first:1.0" = @(); "g:second:1.0" = @() }
		$rootPom = New-RootPom -Directory $repo -Dependencies @("g:first:1.0", "g:second:1.0")
		$paths = Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo
		@($paths).Count | Should -Be 2
		$paths | Should -Contain "$repo\first-1.0"
		$paths | Should -Contain "$repo\second-1.0"
	}

	It "Should include nested dependencies" {
		$global:PXPomTest.Graph = @{ "g:a:1" = @("g:b:1"); "g:b:1" = @("g:c:1"); "g:c:1" = @() }
		$rootPom = New-RootPom -Directory $repo -Dependencies @("g:a:1")
		$paths = Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo
		@($paths).Count | Should -Be 3
		$paths | Should -Contain "$repo\a-1"
		$paths | Should -Contain "$repo\b-1"
		$paths | Should -Contain "$repo\c-1"
	}

	It "Should resolve a shared dependency once" {
		$global:PXPomTest.Graph = @{ "g:a:1" = @("g:shared:1"); "g:b:1" = @("g:shared:1"); "g:shared:1" = @() }
		$rootPom = New-RootPom -Directory $repo -Dependencies @("g:a:1", "g:b:1")
		$paths = Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo
		@($paths).Count | Should -Be 3
		@($global:PXPomTest.Calls | Where-Object { $_ -eq "g:shared:1" }).Count | Should -Be 1
	}

	It "Should terminate on dependency cycles" {
		$global:PXPomTest.Graph = @{ "g:a:1" = @("g:b:1"); "g:b:1" = @("g:a:1") }
		$rootPom = New-RootPom -Directory $repo -Dependencies @("g:a:1")
		$paths = Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo
		@($paths).Count | Should -Be 2
		$paths | Should -Contain "$repo\a-1"
		$paths | Should -Contain "$repo\b-1"
	}

	It "Should return the same closure on repeated calls" {
		$global:PXPomTest.Graph = @{ "g:first:1.0" = @(); "g:second:1.0" = @() }
		$rootPom = New-RootPom -Directory $repo -Dependencies @("g:first:1.0", "g:second:1.0")
		$first = @(Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo)
		$second = @(Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo)
		($second | Sort-Object) | Should -Be ($first | Sort-Object)
		$second.Count | Should -Be 2
	}

	It "Should keep separate repositories independent" {
		$global:PXPomTest.Graph = @{ "g:a:1" = @() }
		$repoOne = Join-Path $TestDrive "repo-one"
		$repoTwo = Join-Path $TestDrive "repo-two"
		$pomOne = New-RootPom -Directory $repoOne -Dependencies @("g:a:1")
		$pomTwo = New-RootPom -Directory $repoTwo -Dependencies @("g:a:1")
		$pathsOne = @(Resolve-Dependencies -pomFile $pomOne -repoUrl "http://repo" -downloadPath $repoOne)
		$pathsTwo = @(Resolve-Dependencies -pomFile $pomTwo -repoUrl "http://repo" -downloadPath $repoTwo)
		$pathsOne | Should -Be @("$repoOne\a-1")
		$pathsTwo | Should -Be @("$repoTwo\a-1")
	}

	It "Should not mark a failed dependency as resolved and should succeed on retry" {
		$global:PXPomTest.Graph = @{ "g:a:1" = @("g:b:1"); "g:b:1" = @() }
		$global:PXPomTest.Failing = @("g:b:1")
		$rootPom = New-RootPom -Directory $repo -Dependencies @("g:a:1")
		{ Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo } | Should -Throw "*simulated download failure*"

		$global:PXPomTest.Failing = @()
		$paths = Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo
		@($paths).Count | Should -Be 2
		$paths | Should -Contain "$repo\b-1"
	}

	It "Should return the same closure whether or not artifacts are cached" {
		$global:PXPomTest.Graph = @{ "g:a:1" = @("g:b:1"); "g:b:1" = @() }
		$rootPom = New-RootPom -Directory $repo -Dependencies @("g:a:1")
		$uncached = @(Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo)
		# The fake repository now holds every artifact folder, like a warm cache
		Test-Path -LiteralPath "$repo\b-1" | Should -BeTrue
		$cached = @(Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo)
		($cached | Sort-Object) | Should -Be ($uncached | Sort-Object)
	}

	It "Should skip test, system, and optional dependencies" {
		$pom = Join-Path $repo "scopes.xml"
		New-Item -ItemType Directory -Path $repo -Force | Out-Null
		Set-Content -LiteralPath $pom -Encoding UTF8 -Value @"
<project><dependencies>
<dependency><groupId>g</groupId><artifactId>keep</artifactId><version>1</version></dependency>
<dependency><groupId>g</groupId><artifactId>t</artifactId><version>1</version><scope>test</scope></dependency>
<dependency><groupId>g</groupId><artifactId>o</artifactId><version>1</version><optional>true</optional></dependency>
</dependencies></project>
"@
		$global:PXPomTest.Graph = @{ "g:keep:1" = @() }
		$paths = @(Resolve-Dependencies -pomFile $pom -repoUrl "http://repo" -downloadPath $repo)
		$paths | Should -Be @("$repo\keep-1")
	}

	It "Should return an empty closure for a POM without dependencies" {
		$rootPom = New-RootPom -Directory $repo -Dependencies @()
		@(Resolve-Dependencies -pomFile $rootPom -repoUrl "http://repo" -downloadPath $repo).Count | Should -Be 0
	}
}
