# Runtime Compatibility

PowerXML imports on Windows PowerShell 5.1 and on PowerShell 7.5 or newer.
Which processors then run depends on the host. XProc always starts an external
`java` process. The XSLT processors each have their own runtime, and several of
them never leave the PowerShell process.

Hosted-image facts below were checked against the `actions/runner-images`
readmes of 2026-11-11 and the Microsoft Learn pages current at that time.
Image contents move. Re-check `java -version` and `$PSVersionTable` when an
image label such as `ubuntu-latest` changes target.

## Processor runtimes

`Transform-PXXml` selects the engine with `-Processing` and `-Processor`.
XProc looks up `java` on `PATH` and does not consult `JAVA_HOME`.

| Processor | ID | Runtime the host must provide |
|---|---|---|
| XML Calabash 3 | `xmlcalabash` | `java` on `PATH`, JDK 17 or newer. PolyglotPM fetches the composition jars over HTTPS, or the caller passes `-ClassPath`. |
| MorganaXProc IIIse | `morganaxproc` | Same JDK 17 floor and the same classpath rules. Morgana upstream still runs on Java 8 and 11. PowerXML requires 17. |
| .NET `XslCompiledTransform` | `dotnet` | In-process. Windows PowerShell 5.1 or PowerShell 7. XSLT 1.0. |
| MSXML 6.0 | `msxml` | Windows, with the OS COM component registered. |
| AltovaXML Community | `altova` | Windows, with the AltovaXML COM installer present. |
| xsltproc (libxslt) | `xsltproc` | `xsltproc` on `PATH`. XSLT 1.0. |
| PhoenixmlDb.Xslt | `phoenixml` | PowerShell 7.4 or newer on .NET 8 or newer, plus the `AnyPackage.NuGet` 0.1.0 resolver. Absent from Windows PowerShell 5.1. See [Phoenixml setup](USAGE.md#phoenixml-setup-and-runtime-support). |

A JRE is sufficient for `java -cp`. The distributions documented here are JDKs
because that is what the hosted images install. JDK 21 and 25 satisfy the
17 floor. Java 8 and 11 are present on several hosted images and are the wrong
default for this module.

Calabash and Morgana compositions are large (a Calabash distribution is on the
order of 170 MB before Saxon). The host needs outbound HTTPS to Maven and
GitHub on the first resolution, and enough writable disk for the jar cache.
Later runs reuse the resolved composition.

## GitHub Actions

CI runs the integration suite on `ubuntu-latest`, `macos-latest`, and
`windows-latest`, under `pwsh` and, on Windows, Windows PowerShell. The
integration job pins Temurin 17 with `actions/setup-java`. See
[`.github/workflows/ci.yml`](.github/workflows/ci.yml).

### Full VM runners

These labels boot a VM from `actions/runner-images`. PowerShell 7.6 is
preinstalled. Windows images also have Windows PowerShell 5.1. Eclipse Temurin
LTS JDKs are preinstalled, and `java` is on `PATH`.

| Label family | Default `java` on the 2026-11-11 images | XProc |
|---|---|---|
| `ubuntu-latest`, `ubuntu-24.04`, `ubuntu-22.04`, and the arm64 twins | 17 (`JAVA_HOME_17_X64`). 8, 11, 21, and 25 are also installed. | Ready. Pin 17 with `actions/setup-java` so a later default change does not move the engine. |
| `windows-latest`, `windows-2025`, `windows-2022`, `windows-2025-vs2026` | 17 (`JAVA_HOME_17_X64`). Same extra LTS versions. | Ready, for both `pwsh` and `powershell`. |
| `macos-latest`, `macos-15`, `macos-26`, Intel and arm64 | 21. JDK 17 remains installed as `JAVA_HOME_17_X64` or `JAVA_HOME_17_arm64`. | Ready. Pin 17 explicitly. The image default is already newer than 17. |
| Larger GitHub-hosted runners | Same images as the matching OS label. | Ready. |

Outbound HTTPS is open, and the 14 GB disk holds the XProc compositions.
`xsltproc` is not on the Windows image. The Linux and macOS unit job installs
it. MSXML is available on the Windows images. AltovaXML is not preinstalled.
Phoenixml runs on the Core hosts once `AnyPackage.NuGet` is installed. CI
provisions that resolver for the PowerShell Core integration jobs.

### Runners that do not have a JDK

| Runner | What is present | What XProc needs added |
|---|---|---|
| `ubuntu-slim` | PowerShell 7.6, Node, Python. No JDK. Jobs end at 15 minutes. | `apt-get install` a JDK 17, then download the composition. Both steps count against the 15-minute cap. Prefer a full VM runner for integration. |
| `container:` | Only the image named in the job. `mcr.microsoft.com/powershell` and `mcr.microsoft.com/azure-powershell` contain PowerShell and no JDK. The VM's Java stays outside the container. | Install a JDK in the image, or keep the job on the VM runner. |
| Self-hosted, Actions Runner Controller | The runner application. The stock runner container has no JDK. | Bake JDK 17 into the runner image. |

## Azure

Azure has two kinds of PowerShell host. One is a machine or container whose
image you choose. The other is a sandbox Microsoft operates, which accepts
PowerShell modules and does not accept an extra runtime.

### XProc runs on the stock image

| Host | PowerShell | JVM |
|---|---|---|
| Azure Pipelines Microsoft-hosted agents | The same images as GitHub-hosted runners. `windows-latest`, `ubuntu-latest`, and `macos-latest` apply. | JDK 17 is the default on the Windows and Ubuntu images. Pin it with `JavaToolInstaller@0` and `jdkSourceOption: PreInstalled`, or let the task download Temurin 17. |
| Managed DevOps Pools using an "Azure Pipelines" image | Same software list as the matching Microsoft-hosted image. | Same JDK. |
| Azure Cloud Shell | PowerShell 7.4 on Azure Linux. Bash is the other shell. | Java is a documented preinstalled language, and Maven is installed with it. The image is rebuilt monthly and the major version is not pinned in the docs. Run `java -version` and require 17 or newer. `$HOME` persists only when a storage account is attached. |

### Bring an image that contains both

These hosts run XProc when the image has PowerShell and JDK 17 on `PATH`.
[`Dockerfile.warp`](Dockerfile.warp) is that image: Ubuntu 22.04, OpenJDK 17,
PowerShell 7.5.

- Azure Container Instances, Container Apps jobs, and AKS.
- Azure Functions custom container on Elastic Premium, Dedicated (App Service),
  or Container Apps. Start from
  `mcr.microsoft.com/azure-functions/powershell:4-powershell7.6` and install a
  JDK 17. The Linux Consumption plan has no custom-container support.
- App Service for Containers, and a Linux WebJob on that custom image.
- A VM, VMSS, or Azure Arc machine after the Custom Script extension installs
  both runtimes. Marketplace Ubuntu and Windows Server ship neither
  PowerShell 7 nor a JDK.
- An extension-based Hybrid Runbook Worker. Install JDK 17 on the worker.
  This is the Automation path for executables. Microsoft documents hybrid
  workers as the place for third-party software and subprocesses.

Bake the composition jars into long-lived images. Resolving them on every
Functions cold start repeats a large download and depends on outbound HTTPS.
A VNet that blocks Maven or GitHub still fails after `java` itself is present.

### PowerShell is available, and there is no JVM to launch

| Host | PowerShell you get | Why XProc stops |
|---|---|---|
| Azure Functions, code deploy | 7.4 on .NET 8, or 7.6 on .NET 10. 7.6 is unavailable on Linux Consumption. | The PowerShell worker and the Java worker are different function apps. `requirements.psd1` installs modules only. |
| Logic Apps Standard, Execute PowerShell Code | The Functions PowerShell worker. Scripts are capped at 10 minutes. | Same worker image. Inline code can load Gallery modules. It cannot load a JDK. |
| ARM or Bicep `deploymentScripts` of kind `AzurePowerShell` | `pwsh` plus the Az module, in `mcr.microsoft.com/azuredeploymentscripts-powershell`. Az 9 and newer use Ubuntu 22.04. | The service picks the image. `containerSettings` names the container group and does not replace the image. |
| App Service WebJobs on the stock Windows or Linux stack | Windows PowerShell on Windows App Service. | A JDK is present only when that app is already on the Java stack, or the site is a custom container. |
| Official `mcr.microsoft.com/powershell` and `mcr.microsoft.com/azure-powershell` | Current PowerShell 7, and Az on the Azure PowerShell tags. | The Dockerfiles derive from the PowerShell image and do not install a JDK. |

### Azure Automation cloud jobs cannot start `java`

Cloud runbooks (Windows PowerShell 5.1 and PowerShell 7.4) run in the Azure
sandbox. Microsoft's runbook execution article states that sandbox jobs do not
support calling executables or subprocesses. `& java` fails there even when a
JRE could be downloaded. The sandbox also allows up to 1 GB of disk and does
not allow elevation.

Use a Hybrid Runbook Worker for XProc. Keep cloud runbooks on the in-process
`dotnet` processor, or on `phoenixml` under the 7.4 runtime.

## XSLT on hosts that have no JDK

These processors stay available where XProc cannot start.

| Host | `dotnet` | `phoenixml` | `msxml` | `xsltproc` |
|---|---|---|---|---|
| GitHub-hosted and Azure Pipelines VM images | Yes | Yes on `pwsh`, after `AnyPackage.NuGet` is installed | Windows images | Linux and macOS, once installed. CI installs it for the unit job. |
| Azure Functions PowerShell 7.4 or 7.6 | Yes | Yes on 7.4 and 7.6. The host is .NET 8 or newer. Managed dependencies can supply the resolver. Flex Consumption has no managed-dependency feature, so ship the module in the app content. | No | No |
| Logic Apps Standard inline PowerShell | Yes | Yes when the resolver module is one of the modules the action can load | No | No |
| Automation cloud, runtime 5.1 | Yes | No. Windows PowerShell 5.1 is outside the Phoenixml floor. | Yes, MSXML ships with Windows. Confirm the sandbox still exposes the COM class. | No |
| Automation cloud, runtime 7.4 | Yes | Yes, with `AnyPackage.NuGet` imported into the Automation account | Same Windows COM caveat | No |
| `deploymentScripts` Azure PowerShell | Yes | Yes when the script installs the resolver and NuGet is reachable | No. The image is Ubuntu. | Only if the script installs the package |
| Cloud Shell | Yes | Yes on 7.4, with the resolver installed into the persisted `$HOME` | No | Only if installed into `$HOME` without root |
| Hybrid worker, VM, custom container | Yes | Yes on PowerShell 7.4+ / .NET 8+ | Windows workers | When the binary is installed |

AltovaXML stays limited to Windows machines where its installer has been run.
Hosted runner images and the Azure sandboxes do not include it.

## Related documents

- [Requirements](README.md#requirements) for the supported PowerShell and JDK floors.
- [Processors](PROCESSORS.md) for engine versions and the non-.NET XSLT survey.
- [Phoenixml setup and runtime support](USAGE.md#phoenixml-setup-and-runtime-support) for the NuGet resolver and target-framework rules.
