function Get-MavenArtifact {
    param (
        [string]$groupId,
        [string]$artifactId,
        [string]$version,
        [string]$repoUrl,
        [string]$downloadPath
    )

    $groupPath = $groupId -replace '\.', '/'
    $artifactBaseUrl = "$repoUrl/$groupPath/$artifactId/$version"
    
    $jarUrl = "$artifactBaseUrl/$artifactId-$version.jar"
    $pomUrl = "$artifactBaseUrl/$artifactId-$version.pom"

    $artifactFolder = "$downloadPath\$artifactId-$version"
    if (!(Test-Path $artifactFolder)) {
        New-Item -ItemType Directory -Path $artifactFolder -Force | Out-Null
    }

    $jarFile = "$artifactFolder\$artifactId-$version.jar"
    $pomFile = "$artifactFolder\pom.xml"

    if (!(Test-Path $jarFile)) {
        Write-Host "Downloading JAR: $jarUrl"
        Invoke-WebRequest -Uri $jarUrl -OutFile $jarFile
    }
    else {
        Write-Verbose "JAR already exists: $jarFile"
    }

    if (!(Test-Path $pomFile)) {
        Write-Host "Downloading POM: $pomUrl"
        Invoke-WebRequest -Uri $pomUrl -OutFile $pomFile
    }
    else {
        Write-Verbose "POM already exists: $pomFile"
    }

    return $pomFile
}

<#
.SYNOPSIS
Resolves the runtime dependency closure of a POM and returns the artifact folders.
.DESCRIPTION
Each call walks the POM graph with its own traversal state, so repeated calls
and separate repositories return complete, independent, deduplicated closures.
Only direct <dependencies> with explicit versions are followed. Unsupported
Maven features: parent POM inheritance, dependencyManagement version lookup,
property interpolation, version ranges, exclusions, and scope mediation
(test/system/optional dependencies are skipped; everything else is treated as
runtime). This is not a full Maven resolver.
#>
function Resolve-Dependencies {
    param (
        [string]$pomFile,
        [string]$repoUrl,
        [string]$downloadPath
    )

    $state = @{
        Visited = [System.Collections.Generic.HashSet[string]]::new()
        Paths   = [System.Collections.Generic.List[string]]::new()
    }
    Resolve-DependenciesCore -pomFile $pomFile -repoUrl $repoUrl -downloadPath $downloadPath -State $state
    return $state.Paths.ToArray()
}

function Resolve-DependenciesCore {
    param (
        [string]$pomFile,
        [string]$repoUrl,
        [string]$downloadPath,
        [hashtable]$State
    )

    [xml]$pomXml = Get-Content -Path $pomFile
    $dependencies = $pomXml.project.dependencies.dependency
    
    #Found doesn't work
    $versionMap = @{}
    foreach ($dep in $pomXml.project.dependencyManagement.dependencies.dependency) {
        $key = "$($dep.groupId):$($dep.artifactId)"
        $versionMap[$key] = $dep.version
        Write-Host "Found managed dependency: $key with version $($dep.version)"
    }

    if($pomXML.project.parent){
        Write-Warning "Parent POM detected. Resolving parent dependencies is not currently supported."
    }

    foreach ($dep in $dependencies) {
        $depGroupId = $dep.groupId
        $depArtifactId = $dep.artifactId
        $depVersion = $dep.version
        $depScope = $dep.scope


        # If no scope is specified, it defaults to "compile"
        if (-not $depScope) {
            $depScope = "compile"
        }

        # Skip dependencies that are not needed at runtime
        if ($depScope -eq "test" -or $depScope -eq "system" -or ($dep.optional -eq "true")) {
            Write-Verbose "Skipping non-runtime or optional dependency: ${depGroupId}:${depArtifactId}:${depVersion} (scope: $depScope)"
            continue
        }

        if (-not $depVersion) {
            Write-Warning "Skipping dependency without version: ${depGroupId}:${depArtifactId}. Dependency Management is not currently supported"
            continue
        }
        
        $depKey = "${depGroupId}:${depArtifactId}:${depVersion}"

        # Visited is scoped to this resolution; it also breaks cycles
        if (-not $State.Visited.Add($depKey)) {
            Write-Verbose "Skipping already resolved dependency: $depKey"
            continue
        }

        Write-Verbose "Resolving Dependency: ${depGroupId}:${depArtifactId}:${depVersion}"
        try {
            $depPomFile = Get-MavenArtifact -groupId $depGroupId -artifactId $depArtifactId -version $depVersion -repoUrl $repoUrl -downloadPath $downloadPath
            $State.Paths.Add("$downloadPath\$depArtifactId-$depVersion")

            if ($depPomFile) {
                Resolve-DependenciesCore -pomFile $depPomFile -repoUrl $repoUrl -downloadPath $downloadPath -State $State
            }
        }
        catch {
            # A failed dependency must not stay marked as resolved
            [void]$State.Visited.Remove($depKey)
            throw
        }
    }
}

# function Resolve-Package-Version
