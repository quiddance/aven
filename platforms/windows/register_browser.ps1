param(
    [Parameter(Mandatory)][string]$AppDirectory,
    [Parameter(Mandatory)][string]$UserDataDirectory,
    [switch]$PlanOnly
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Browser registration requires Windows.' }
$app = (Resolve-Path -LiteralPath $AppDirectory).Path
$executable = Join-Path $app 'Aven.exe'
$appId = 'Quiddance.Aven'
if (!(Test-Path -LiteralPath $executable -PathType Leaf)) {
    $executable = Join-Path $app 'chrome.exe'
    $appId = ''
}
$icon = Join-Path $app 'Aven.ico'
foreach ($path in @($executable, $icon)) {
    if (!(Test-Path -LiteralPath $path -PathType Leaf)) { throw "Missing installed Aven file: $path" }
}
$data = [IO.Path]::GetFullPath($UserDataDirectory).TrimEnd('\')
if ($data.Equals([IO.Path]::GetPathRoot($data).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Choose a user data directory below the drive or share root.'
}
if (!$data -or $data.Contains('"') -or $app.Contains('"') -or
    $data.Equals($app, [StringComparison]::OrdinalIgnoreCase) -or
    $data.StartsWith($app.TrimEnd('\') + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'Browser user data must be outside the installed app directory.'
}
$command = '"' + $executable + '" --aven-desktop --aven-desktop-swift --aven-winui-island --user-data-dir="' + $data + '" -- "%1"'
$capabilities = 'Software\Aven\BrowserCapabilities'
$progId = 'Software\Classes\AvenURL'
# Microsoft Default Programs registration; no UserChoice or protocol default
# values are changed. Windows remains responsible for the user's selection.
$entries = @(
    @{key=$progId; name=''; value='Aven web link'},
    @{key=$progId; name='URL Protocol'; value=''},
    @{key=($progId + '\Application'); name='ApplicationName'; value='Aven'},
    @{key=$progId; name='AppUserModelID'; value=$appId},
    @{key=($progId + '\DefaultIcon'); name=''; value=('"' + $icon + '",0')},
    @{key=($progId + '\shell\open\command'); name=''; value=$command},
    @{key=$capabilities; name='ApplicationName'; value='Aven'},
    @{key=$capabilities; name='ApplicationDescription'; value='Browse with Aven Spaces and profiles.'},
    @{key=$capabilities; name='ApplicationIcon'; value=('"' + $icon + '",0')},
    @{key=($capabilities + '\URLAssociations'); name='http'; value='AvenURL'},
    @{key=($capabilities + '\URLAssociations'); name='https'; value='AvenURL'},
    @{key='Software\RegisteredApplications'; name='Aven'; value=$capabilities}
)
if (!$PlanOnly) {
    foreach ($entry in $entries) {
        $key = [Microsoft.Win32.Registry]::CurrentUser.CreateSubKey($entry.key)
        try { $key.SetValue($entry.name, $entry.value, [Microsoft.Win32.RegistryValueKind]::String) }
        finally { $key.Dispose() }
    }
}
[ordered]@{applied=(!$PlanOnly); hive='HKEY_CURRENT_USER'; executable=$executable;
    user_data=$data; command=$command; entries=$entries; default_changed=$false}
