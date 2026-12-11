# Launch only the installed developer app; never choose a staged runtime.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$script:AvenWindowsFlags = @(
    '--aven-desktop', '--aven-winui-island', '--aven-desktop-swift',
    '--aven-pinned-private-window', '--no-first-run', '--no-default-browser-check'
)

function Get-AvenBrowser([string]$Executable, [string]$UserData) {
    $browsers = @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" | Where-Object {
        $_.ExecutablePath -and $_.ExecutablePath -ieq $Executable -and
        $_.CommandLine -notmatch '(^|\s|")--type(?:=|\s)'
    })
    if (!$browsers.Count) { return $null }
    if ($browsers.Count -ne 1) {
        throw 'More than one installed Aven browser is running. No additional instance was started.'
    }
    $browser = $browsers[0]
    $escapedUserData = [regex]::Escape($UserData)
    $profileArgument = '(^|\s)("--user-data-dir=' + $escapedUserData + '"|--user-data-dir="' + $escapedUserData + '")(?=\s|$)'
    if (!$browser.CommandLine -or $browser.CommandLine -notmatch $profileArgument) {
        throw 'Installed Aven is running with a different or unreadable profile argument. No additional instance was started.'
    }
    # OS registration omits optional developer launch switches.
    foreach ($flag in @('--aven-desktop', '--aven-winui-island', '--aven-desktop-swift')) {
        if ($browser.CommandLine -notmatch ('(^|\s|")' + [regex]::Escape($flag) + '(?=\s|$|")')) {
            throw 'Installed Aven is running with different launch options. No additional instance was started.'
        }
    }
    return $browser
}

function Request-AvenWindow($Browser, [string]$Executable) {
    if (!('AvenWindowsRunNative' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AvenWindowsRunNative {
    [DllImport("user32.dll")] public static extern bool IsIconic(IntPtr window);
    [DllImport("user32.dll")] public static extern bool ShowWindowAsync(IntPtr window, int command);
    [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr window, out uint process);
}
'@
    }
    $process = Get-Process -Id $Browser.ProcessId -ErrorAction Stop
    try {
        $process.Refresh()
        if ($process.HasExited -or $process.Path -ine $Executable) {
            throw 'The existing Aven process changed. Retry without closing it.'
        }
        $window = $process.MainWindowHandle
        [uint32]$owner = 0
        if (!$window -or ![AvenWindowsRunNative]::GetWindowThreadProcessId($window, [ref]$owner) -or
            $owner -ne $process.Id) {
            return $false
        }
        for ($attempt = 0; $attempt -lt 20; $attempt++) {
            [uint32]$foreground = 0
            [void][AvenWindowsRunNative]::GetWindowThreadProcessId(
                [AvenWindowsRunNative]::GetForegroundWindow(), [ref]$foreground)
            if ($foreground -eq $process.Id) { return $true }
            if (!$attempt) {
                if ([AvenWindowsRunNative]::IsIconic($window)) {
                    [void][AvenWindowsRunNative]::ShowWindowAsync($window, 9)
                }
                [void][AvenWindowsRunNative]::SetForegroundWindow($window)
            }
            Start-Sleep -Milliseconds 50
        }
        return $false
    } finally {
        $process.Dispose()
    }
}

function Start-AvenInstalled([string]$Executable, [string]$Arguments) {
    $shell = New-Object -ComObject Shell.Application
    $windows = $desktop = $application = $null
    try {
        $windows = $shell.Windows()
        $desktopLocation = $desktopRootLocation = $desktopHandle = 0
        $desktop = $windows.FindWindowSW([ref]$desktopLocation, [ref]$desktopRootLocation, 8, [ref]$desktopHandle, 1)
        if (!$desktop) { throw 'The Windows desktop is unavailable. Sign in to its existing desktop and retry.' }
        $application = $desktop.Document.Application
        [void]$application.ShellExecute($Executable, $Arguments, [IO.Path]::GetDirectoryName($Executable), 'open', 1)
    } finally {
        foreach ($com in @($application, $desktop, $windows, $shell)) {
            if ($com) { [void][Runtime.InteropServices.Marshal]::FinalReleaseComObject($com) }
        }
    }
}

function Invoke-AvenWindowsRun {
    if (!$env:USERPROFILE -or !$env:LOCALAPPDATA) { throw 'The current Windows user profile is unavailable.' }
    $executable = [IO.Path]::GetFullPath((Join-Path $env:USERPROFILE 'Aven Dev\chrome.exe'))
    $userData = [IO.Path]::GetFullPath((Join-Path $env:LOCALAPPDATA 'Aven Dev\User Data'))
    if (!(Test-Path -LiteralPath $executable -PathType Leaf)) {
        throw 'Installed Aven is missing from USERPROFILE\Aven Dev\chrome.exe. No staged runtime was launched.'
    }
    $browser = Get-AvenBrowser $executable $userData
    if ($browser) {
        if (Request-AvenWindow $browser $executable) {
            'Activated installed Aven.'
        } else {
            'Aven is already running; Windows kept the current foreground window.'
        }
        return
    }
    $arguments = ($script:AvenWindowsFlags -join ' ') + ' --user-data-dir="' + $userData + '"'
    Start-AvenInstalled $executable $arguments
    'Requested launch of installed Aven.'
}

if ($MyInvocation.InvocationName -ne '.') {
    try { Invoke-AvenWindowsRun }
    catch {
        [Console]::Error.WriteLine($_.Exception.Message)
        exit 1
    }
}
