# Pure launcher decisions: no browser, process query, COM or native activation.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot '..\run.ps1')

function Check([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}
function Test-Path { param($LiteralPath, $PathType) return $script:appPresent }
function Get-CimInstance { param($ClassName, $Filter) $script:lookups++; return $script:processes }
function Request-AvenWindow {
    param($Browser, $Executable)
    $script:activations++
    return $script:activationAllowed
}
function Start-AvenInstalled {
    param($Executable, $Arguments)
    $script:launches++
    $script:launchedExecutable = $Executable
    $script:launchedArguments = $Arguments
}
function Reset-Case {
    $script:appPresent = $true
    $script:activationAllowed = $true
    $script:processes = @()
    $script:lookups = $script:activations = $script:launches = 0
    $script:launchedExecutable = $script:launchedArguments = ''
}
function Expect-Failure([string]$Message) {
    $caught = $false
    try { Invoke-AvenWindowsRun | Out-Null }
    catch {
        $caught = $true
        Check ($_.Exception.Message -match $Message) 'Unexpected launcher refusal.'
    }
    Check $caught 'Launcher accepted an invalid case.'
    Check ($script:launches -eq 0) 'A refusal launched another browser.'
}

$savedUserProfile = $env:USERPROFILE
$savedLocalAppData = $env:LOCALAPPDATA
try {
    $env:USERPROFILE = 'C:\AvenLauncherFixture'
    $env:LOCALAPPDATA = 'C:\AvenLauncherFixture\AppData\Local'
    $executable = Join-Path $env:USERPROFILE 'Aven Dev\chrome.exe'
    $userData = Join-Path $env:LOCALAPPDATA 'Aven Dev\User Data'
    $arguments = ($script:AvenWindowsFlags -join ' ') + ' --user-data-dir="' + $userData + '"'
    $normal = [pscustomobject]@{ ExecutablePath = $executable; CommandLine = '"' + $executable + '" ' + $arguments; ProcessId = 41 }

    Reset-Case
    $script:appPresent = $false
    Expect-Failure 'Installed Aven is missing'
    Check ($script:lookups -eq 0) 'Missing app queried processes.'

    Reset-Case
    Check ((Invoke-AvenWindowsRun) -eq 'Requested launch of installed Aven.') 'Launch request status differs.'
    Check ($script:launches -eq 1 -and $script:activations -eq 0 -and
        $script:launchedExecutable -ceq $executable -and $script:launchedArguments -ceq $arguments) 'Installed launch arguments changed.'

    Reset-Case
    $script:processes = @($normal)
    Check ((Invoke-AvenWindowsRun) -eq 'Activated installed Aven.') 'Existing app was not reused.'
    Check ($script:activations -eq 1 -and $script:launches -eq 0) 'Existing app caused a duplicate launch.'

    Reset-Case
    $registered = $normal.CommandLine.Replace(' --aven-pinned-private-window', '').Replace(' --no-first-run', '').Replace(' --no-default-browser-check', '') + ' "https://example.test/"'
    $script:processes = @([pscustomobject]@{ ExecutablePath = $executable; CommandLine = $registered; ProcessId = 41 })
    Invoke-AvenWindowsRun | Out-Null
    Check ($script:activations -eq 1 -and $script:launches -eq 0) 'OS-registered launch was not reused.'

    Reset-Case
    $script:processes = @($normal)
    $script:activationAllowed = $false
    Check ((Invoke-AvenWindowsRun) -eq 'Aven is already running; Windows kept the current foreground window.') 'Foreground refusal was not reported truthfully.'
    Check ($script:launches -eq 0 -and $script:activations -eq 1) 'Foreground refusal launched another instance.'

    Reset-Case
    $script:processes = @([pscustomobject]@{ ExecutablePath = $executable; CommandLine = $normal.CommandLine.Replace('--user-data-dir="' + $userData + '"', '"--user-data-dir=' + $userData + '"'); ProcessId = 41 })
    Invoke-AvenWindowsRun | Out-Null
    Check ($script:activations -eq 1 -and $script:launches -eq 0) 'Quoted profile argument prevented reuse.'

    Reset-Case
    $script:processes = @([pscustomobject]@{ ExecutablePath = $executable; CommandLine = $normal.CommandLine.Replace(' --aven-winui-island', ''); ProcessId = 41 })
    Expect-Failure 'different launch options'

    Reset-Case
    $script:processes = @([pscustomobject]@{ ExecutablePath = $executable; CommandLine = '"' + $executable + '" --aven-desktop --user-data-dir="C:\Other Profile"'; ProcessId = 41 })
    Expect-Failure 'profile argument'

    Reset-Case
    $script:processes = @($normal, $normal)
    Expect-Failure 'More than one installed'

    Reset-Case
    $script:processes = @([pscustomobject]@{ ExecutablePath = $executable; CommandLine = $normal.CommandLine + ' --type=renderer'; ProcessId = 42 })
    Invoke-AvenWindowsRun | Out-Null
    Check ($script:launches -eq 1 -and $script:activations -eq 0) 'A renderer was treated as the main browser.'

    'Windows launch decision checks passed (mocked; no app launched).'
} finally {
    $env:USERPROFILE = $savedUserProfile
    $env:LOCALAPPDATA = $savedLocalAppData
}
