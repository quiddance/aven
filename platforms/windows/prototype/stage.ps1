param(
    [Parameter(Mandatory)][string]$CefRoot,
    [Parameter(Mandatory)][string]$BuildDir,
    [ValidateSet('ARM64', 'x64')][string]$Platform = 'ARM64',
    [string]$SwiftRuntimeDir
)

$ErrorActionPreference = 'Stop'
$winui = Join-Path $PSScriptRoot "..\WinUI\out\$Platform"
$runtimeManifest = Join-Path $winui 'obj\Manifests\WindowsAppSDK.manifest'
$bootstrap = Join-Path $CefRoot 'Release\bootstrap.exe'
$bin = Join-Path $BuildDir 'bin'
$launcher = Join-Path $bin 'AvenPrototype.exe'
$manifestTool = (Get-Command mt.exe).Source

foreach ($path in @($runtimeManifest, $bootstrap, (Join-Path $bin 'AvenPrototype.dll'))) {
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
        throw "Missing build input: $path"
    }
}

robocopy $winui $bin /E /R:2 /W:1 /NFL /NDL /NP /XD obj /XF '*.exp' '*.lib' '*.pdb' '*.ilk'
if ($LASTEXITCODE -ge 8) {
    throw "Copying the Windows App SDK failed ($LASTEXITCODE)."
}
Copy-Item -LiteralPath $bootstrap -Destination $launcher -Force
Copy-Item -LiteralPath (Join-Path $winui 'AvenWinUI.pri') -Destination (Join-Path $bin 'resources.pri') -Force
& $manifestTool -nologo "-inputresource:$launcher;#1" -manifest (Join-Path $PSScriptRoot 'app.manifest') $runtimeManifest "-outputresource:$launcher;#1"
if ($LASTEXITCODE -ne 0) {
    throw "Merging the Windows app manifest failed ($LASTEXITCODE)."
}
if ($SwiftRuntimeDir) {
    $runtime = (Resolve-Path -LiteralPath $SwiftRuntimeDir).Path
    $dumpbin = (Get-Command dumpbin.exe).Source
    $bridge = 'AvenCoreDesktopBridge.dll'
    if (!(Test-Path -LiteralPath (Join-Path $bin $bridge) -PathType Leaf)) {
        throw "The Swift runtime requires a staged $bridge."
    }
    $pending = [Collections.Generic.Queue[string]]::new()
    $visited = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    $pending.Enqueue($bridge)
    while ($pending.Count) {
        $dll = $pending.Dequeue()
        if (!$visited.Add($dll)) { continue }
        $staged = Join-Path $bin $dll
        $inputDll = Join-Path $runtime $dll
        if ($dll -ne $bridge) {
            Copy-Item -LiteralPath $inputDll -Destination $staged -Force
        }
        $imports = & $dumpbin /dependents $staged
        if ($LASTEXITCODE -ne 0) { throw "Reading imports from $dll failed." }
        foreach ($line in $imports) {
            if ($line -match '^\s+([a-z0-9_.-]+\.dll)\s*$' -and
                (Test-Path -LiteralPath (Join-Path $runtime $Matches[1]) -PathType Leaf)) {
                $pending.Enqueue($Matches[1])
            }
        }
    }
    $visited | Sort-Object | ForEach-Object { Write-Output "Staged $_" }
}
& icacls $bin /grant '*S-1-15-2-2:(OI)(CI)(RX)'
if ($LASTEXITCODE -ne 0) {
    throw "Setting Chromium sandbox read permissions failed ($LASTEXITCODE)."
}
