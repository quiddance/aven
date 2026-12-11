param(
    [Parameter(Mandatory=$true)][string]$Cache,
    [Parameter(Mandatory=$true)][string]$BuildRoot,
    [Parameter(Mandatory=$true)][string]$Python,
    [Parameter(Mandatory=$true)][string]$Perl,
    [Parameter(Mandatory=$true)][string]$Dokan,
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
    throw 'Run from the matching native/cross Visual Studio developer environment.'
}
foreach ($program in @($Python, $Perl)) {
    if (-not (Test-Path -LiteralPath $program -PathType Leaf)) { throw "Missing tool: $program" }
}
$perlOs = & $Perl -e 'print $^O'
if ($LASTEXITCODE -ne 0 -or $perlOs -ne 'MSWin32') {
    throw 'OpenSSL requires native Windows Perl, not MSYS/Cygwin Perl.'
}
foreach ($file in @(
    "$env:VCToolsInstallDir\atlmfc\include\afxwin.h",
    "$env:VCToolsInstallDir\lib\spectre\$Architecture\libcmt.lib",
    "$env:VCToolsInstallDir\atlmfc\lib\spectre\$Architecture\uafxcw.lib",
    "$Dokan\include\dokan\dokan.h"
)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Required build input is missing: $file" }
}

$repository = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..\..\..'))
$tool = Join-Path $repository 'tools\windows_vault.py'
$source = Join-Path $Cache 'source\cppcryptfs-1.4.5.2'
$opensslSource = Join-Path $Cache 'source\openssl-3.5.9'
$rapidjson = Join-Path $Cache 'source\rapidjson-1.1.0'
$prefix = Join-Path $BuildRoot 'openssl-static'
$objectRoot = Join-Path $BuildRoot 'openssl-obj'
$bin = Join-Path $BuildRoot 'bin'
New-Item -ItemType Directory -Force -Path $BuildRoot | Out-Null

if (-not (Test-Path -LiteralPath (Join-Path $source 'AvenProviderPatch.json'))) {
    Checked $Python @($tool, 'patch', $source)
}
$patchHash = Hash (Join-Path $source 'AvenProviderPatch.json')
$identityHash = Hash (Join-Path $repository 'platforms\windows\vault\AvenProviderIdentity.h')
$patch = Get-Content -LiteralPath (Join-Path $source 'AvenProviderPatch.json') -Raw | ConvertFrom-Json
if ($patch.identity_sha256 -ne $identityHash) { throw 'Provider identity source changed after preparation.' }
foreach ($entry in $patch.files.PSObject.Properties) {
    if ((Hash (Join-Path $source $entry.Name)) -ne $entry.Value.after) {
        throw "Patched source changed: $($entry.Name)"
    }
}

$opensslRecipe = Join-Path $prefix 'AvenOpenSSLBuild.json'
$opensslInputs = [ordered]@{
    source_sha256 = '603f5602e2eef00d77fbd429d34dcd5822bb301757a1bc9cdb24c670f1eb859a'
    architecture = $Architecture
    compiler = $env:VCToolsVersion
    flags = 'no-shared no-tests /Qspectre /guard:cf'
}
if (-not (Test-Path -LiteralPath $opensslRecipe)) {
    $archive = Join-Path $Cache 'downloads\openssl-3.5.9.tar.gz'
    if ((Hash $archive) -ne $opensslInputs.source_sha256) { throw 'OpenSSL source archive changed.' }
    if (-not (Test-Path -LiteralPath (Join-Path $opensslSource 'Configure'))) {
        Checked $Python @($tool, 'unpack-openssl', $Cache)
    }
    $configuration = Join-Path $opensslSource 'Configurations\10-main.conf'
    $configurationText = [IO.File]::ReadAllText($configuration)
    if (-not $configurationText.Contains("'/O2 /Qspectre /guard:cf'")) {
        if (-not $configurationText.Contains("'/O2'")) { throw 'OpenSSL optimization marker changed.' }
        [IO.File]::WriteAllText($configuration, $configurationText.Replace("'/O2'", "'/O2 /Qspectre /guard:cf'"), [Text.UTF8Encoding]::new($false))
    }
    New-Item -ItemType Directory -Force -Path $objectRoot | Out-Null
    Push-Location $objectRoot
    try {
        $target = if ($Architecture -eq 'arm64') { 'VC-WIN64-ARM' } else { 'VC-WIN64A-masm' }
        Checked $Perl @((Join-Path $opensslSource 'Configure'), $target, 'no-shared', 'no-tests', "--prefix=$prefix", "--openssldir=$prefix")
        Checked 'nmake.exe' @()
        Checked 'nmake.exe' @('install_sw')
    } finally { Pop-Location }
    $opensslInputs | ConvertTo-Json | Set-Content -LiteralPath $opensslRecipe -Encoding UTF8
} else {
    $previous = Get-Content -LiteralPath $opensslRecipe -Raw | ConvertFrom-Json
    foreach ($name in $opensslInputs.Keys) {
        if ($previous.$name -ne $opensslInputs[$name]) { throw 'Existing OpenSSL cache belongs to different build inputs.' }
    }
}

$projectsReceipt = Join-Path $source 'AvenProviderProjects.json'
$projectInputs = [ordered]@{ dokan=$Dokan; rapidjson=$rapidjson; openssl=$prefix; architecture=$Architecture; build_root=$BuildRoot }
if (-not (Test-Path -LiteralPath $projectsReceipt)) {
    Checked $Python @($tool, 'projects', $source, $Dokan, $rapidjson, $prefix)
    $projectInputs | ConvertTo-Json | Set-Content -LiteralPath $projectsReceipt -Encoding UTF8
} else {
    $previous = Get-Content -LiteralPath $projectsReceipt -Raw | ConvertFrom-Json
    foreach ($name in $projectInputs.Keys) {
        if ($previous.$name -ne $projectInputs[$name]) { throw 'Reprepare the fixed dependency source slot before changing build configuration.' }
    }
}

$version = @'
#pragma once
#define VER_FILEVERSION 1,4,5,2
#define VER_PRODUCTVERSION 1,4,5,2
#define VER_FILEVERSION_STR "1.4.5.2"
#define VER_PRODUCTVERSION_STR "1.4.5.2 (b26be49f+Aven)"
'@
[IO.File]::WriteAllText((Join-Path $source 'VersionGenerated.h'), $version + "`n", [Text.UTF8Encoding]::new($false))
$platform = if ($Architecture -eq 'arm64') { 'ARM64' } else { 'x64' }
Checked 'MSBuild.exe' @(
    (Join-Path $source 'cppcryptfs.sln'), '/m:1', '/t:Build', '/p:Configuration=Release',
    "/p:Platform=$platform", "/p:AvenVaultBuildRoot=$BuildRoot", '/p:PreBuildEventUseInBuild=false'
)
$receipt = [ordered]@{
    status = 'compile_and_link_passed_not_runtime_qualified'
    architecture = $Architecture
    patch_sha256 = $patchHash
    identity_sha256 = $identityHash
    compiler = $env:VCToolsVersion
    binaries = [ordered]@{
        'cppcryptfs.exe' = Hash (Join-Path $bin 'cppcryptfs.exe')
        'cppcryptfsctl.exe' = Hash (Join-Path $bin 'cppcryptfsctl.exe')
    }
}
$receipt | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath (Join-Path $bin 'AvenProviderBuild.json') -Encoding UTF8
& (Join-Path $PSScriptRoot 'build-dokan.ps1') -Cache $Cache -BuildRoot $BuildRoot -Python $Python -Architecture $Architecture
