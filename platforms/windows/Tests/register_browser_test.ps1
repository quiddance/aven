$ErrorActionPreference = 'Stop'
$base = Join-Path ([IO.Path]::GetTempPath()) ('aven-register-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $base | Out-Null
try {
    $app = Join-Path $base 'Aven App'
    New-Item -ItemType Directory -Path $app | Out-Null
    foreach ($name in @('chrome.exe', 'Aven.ico')) {
        [IO.File]::WriteAllText((Join-Path $app $name), 'Owned registration fixture; never executed.')
    }
    $helper = Join-Path $PSScriptRoot '..\register_browser.ps1'
    $data = Join-Path $base 'Browser Data'
    $plan = & $helper -AppDirectory $app -UserDataDirectory $data -PlanOnly
    if ($plan.applied -or $plan.default_changed -or $plan.hive -cne 'HKEY_CURRENT_USER') {
        throw 'Plan changed defaults or used the wrong registration hive.'
    }
    if ($plan.command -cne ('"' + (Join-Path $app 'chrome.exe') + '" --aven-desktop --aven-desktop-swift --aven-winui-island --user-data-dir="' + $data + '" "%1"')) {
        throw 'The registered cold/warm browser command does not preserve Aven mode, profile path and URL quoting.'
    }
    $protocols = @($plan.entries | Where-Object {$_.key.EndsWith('\URLAssociations')})
    if ($protocols.Count -ne 2 -or @($protocols | Where-Object {$_.name -in @('http','https') -and $_.value -ceq 'AvenURL'}).Count -ne 2) {
        throw 'Only the supported web protocols should be registered.'
    }
    if (@($plan.entries | Where-Object {$_.key -match 'UserChoice' -or $_.key -match '\\Classes\\(http|https)$'}).Count) {
        throw 'Registration tried to select a user default.'
    }
    $refused = $false
    try { & $helper -AppDirectory $app -UserDataDirectory (Join-Path $app 'Data') -PlanOnly | Out-Null }
    catch { $refused = $_.Exception.Message.Contains('outside the installed app') }
    if (!$refused) { throw 'Embedded browser user data was accepted.' }
    [ordered]@{result='passed'; registry_written=$false; executable_launched=$false}
} finally {
    Remove-Item -LiteralPath $base -Force -Recurse
}
