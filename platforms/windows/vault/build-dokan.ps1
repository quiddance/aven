param(
    [Parameter(Mandatory=$true)][string]$Cache,
    [Parameter(Mandatory=$true)][string]$BuildRoot,
    [Parameter(Mandatory=$true)][string]$Python,
    [ValidateSet('arm64','x64')][string]$Architecture = 'arm64'
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

function Checked([string]$Program, [string[]]$Arguments) {
    & $Program @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Program failed with exit $LASTEXITCODE" }
}
function Hash([string]$Path) {
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

if ($env:VSCMD_ARG_TGT_ARCH -ne $Architecture) {
    throw 'Run from the existing matching Visual Studio developer environment.'
}
if (-not (Test-Path -LiteralPath $Python -PathType Leaf) -or
    -not (Test-Path -LiteralPath "$env:VCToolsInstallDir\lib\spectre\$Architecture\libcmt.lib")) {
    throw 'Existing native Python and Spectre CRT are required.'
}
$sdkVersion = $env:WindowsSDKVersion.TrimEnd('\')
if (-not (Test-Path -LiteralPath "$env:WindowsSdkDir\Include\$sdkVersion\um\Windows.h")) {
    throw 'The existing developer environment must select its installed Windows SDK.'
}
$repository = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..'))
$tool = Join-Path $repository 'tools\windows_vault.py'
$patch = Join-Path $PSScriptRoot 'dokan-mount-attributes.patch'
$source = Join-Path $Cache 'source\dokany-2.3.1.1000'
$mount = Join-Path $source 'dokan\mount.c'
if ((Hash $mount) -eq '8cd1daf3452bfd6721bac90833139ee7c6a97257e96754cf72b74f79c61ff6c6') {
    Checked $Python @($tool, 'patch-dokan', $source)
}
$verified = (Checked $Python @($tool, 'verify-dokan', $Cache)) -join "`n" | ConvertFrom-Json
$bin = Join-Path $BuildRoot 'bin'
$objects = Join-Path $BuildRoot 'dokan-user-mode'
New-Item -ItemType Directory -Force -Path $bin, $objects | Out-Null
$properties = Join-Path $objects 'AvenDokanBuild.props'
$settings = @'
<Project xmlns="http://schemas.microsoft.com/developer/msbuild/2003">
  <ItemDefinitionGroup>
    <ClCompile><AdditionalOptions>/Qspectre /guard:cf %(AdditionalOptions)</AdditionalOptions></ClCompile>
    <Link><AdditionalOptions>/guard:cf %(AdditionalOptions)</AdditionalOptions></Link>
  </ItemDefinitionGroup>
</Project>
'@
[IO.File]::WriteAllText($properties, $settings + "`n", [Text.UTF8Encoding]::new($false))
$platform = if ($Architecture -eq 'arm64') { 'ARM64' } else { 'x64' }
# This project builds only the user-mode library; no driver or installer target.
Checked 'MSBuild.exe' @(
    (Join-Path $source 'dokan\dokan.vcxproj'), '/m:1', '/t:Build',
    '/p:Configuration=Release', "/p:Platform=$platform", '/p:PlatformToolset=v145',
    "/p:WindowsTargetPlatformVersion=$sdkVersion",
    '/p:SpectreMitigation=Spectre', '/p:BuildProjectReferences=false',
    "/p:OutDir=$bin\", "/p:IntDir=$objects\",
    "/p:ForceImportBeforeCppTargets=$properties"
)
$receipt = [ordered]@{
    status = 'user_mode_compile_and_link_passed_not_runtime_qualified'
    architecture = $Architecture
    version = '2.3.1.1000'
    upstream_commit = 'f1d5de68ff459af94e309cfdd171e4b8ca2af4dd'
    source_files = $verified
    patch_sha256 = Hash $patch
    recipe_sha256 = Hash $PSCommandPath
    tool_sha256 = Hash $tool
    compiler = $env:VCToolsVersion
    windows_sdk = $env:WindowsSDKVersion
    flags = '/Qspectre /guard:cf; static Spectre CRT'
    binary_sha256 = Hash (Join-Path $bin 'dokan2.dll')
}
$receipt | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $bin 'AvenDokanBuild.json') -Encoding UTF8
