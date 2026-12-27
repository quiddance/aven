param([Parameter(Mandatory)][string]$OutputRoot)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Run the installation-access fixture on Windows.' }
$helper = Join-Path $PSScriptRoot '..\install_access.ps1'
$base = Join-Path ([IO.Path]::GetFullPath($OutputRoot)) ('install-access-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $base
$sections = [Security.AccessControl.AccessControlSections]'Access,Owner,Group'
$capabilities = @(
    'S-1-15-3-1024-3424233489-972189580-2057154623-747635277-1604371224-316187997-3786583170-1043257646',
    'S-1-15-3-1024-2302894289-466761758-1166120688-1039016420-2430351297-4240214049-4028510897-3317428798'
)

function Require([bool]$Condition, [string]$Message) { if (!$Condition) { throw $Message } }
function New-CodeFixture([string]$Name) {
    $root = Join-Path $base $Name
    $null = New-Item -ItemType Directory -Path (Join-Path $root 'locales')
    foreach ($name in @('chrome.exe', 'chrome.dll', 'icudtl.dat', 'resources.pak', 'locales\en-US.pak')) {
        [IO.File]::WriteAllText((Join-Path $root $name), 'Owned installation-access fixture; never executed.')
    }
    return $root
}
function Snapshot([string[]]$Paths) {
    $values = foreach ($path in $Paths) {
        $item = Get-Item -LiteralPath $path -Force
        $acl = Get-Acl -LiteralPath $path
        [ordered]@{path=$path; attributes=[int]$item.Attributes; sddl=$acl.GetSecurityDescriptorSddlForm($sections);
            sha256=if (!$item.PSIsContainer) {(Get-FileHash -LiteralPath $path).Hash} else {$null}}
    }
    return ($values | ConvertTo-Json -Depth 4 -Compress)
}
function Tree-Paths([string]$Root) { return @($Root) + @(Get-ChildItem -LiteralPath $Root -Force -Recurse | ForEach-Object FullName) }
function Refuses-Unchanged([string]$Root, [string[]]$Paths, [string]$Expected) {
    $before = Snapshot $Paths
    $errorText = $null
    try { & $helper -AppDirectory $Root | Out-Null } catch { $errorText = $_.Exception.Message }
    Require ($errorText -and $errorText.Contains($Expected)) "Expected refusal was not reached: $Expected ($errorText)"
    $after = Snapshot $Paths
    if ($Expected -in @('Owned setter failure', 'Owned verification failure')) {
        [ordered]@{diagnostic='install_access_rollback'; case=$Expected;
            before=($before | ConvertFrom-Json); after=($after | ConvertFrom-Json)} | ConvertTo-Json -Depth 6 -Compress
        $originalRows = ConvertFrom-Json -InputObject $before
        $restoredRows = ConvertFrom-Json -InputObject $after
        if ($originalRows.Count -eq $restoredRows.Count) {
            for ($i = 0; $i -lt $originalRows.Count; $i++) {
                $old = $originalRows[$i]; $current = $restoredRows[$i]
                if ($old.path -ceq $current.path -and
                    ($old.path -ceq $Root -or $old.path.StartsWith($Root + '\', [StringComparison]::OrdinalIgnoreCase)) -and
                    [AvenInstallAccessFiles]::RollbackDaclMatches($old.sddl, $current.sddl)) {
                    $current.sddl = $old.sddl
                }
            }
        }
        $after = $restoredRows | ConvertTo-Json -Depth 4 -Compress
    }
    Require ($after -ceq $before) "A refused fixture changed its content, attributes, ACL or owner: $Expected"
}

try {
    $valid = New-CodeFixture 'valid'
    $paths = Tree-Paths $valid
    $parentBefore = Snapshot @($base)
    $before = @{}
    foreach ($path in $paths) { $before[$path] = Get-Acl -LiteralPath $path }
    $first = & $helper -AppDirectory $valid
    Require ($first.entries -eq $paths.Count -and $first.access_mask -ceq '0x1200A9') 'The complete owned tree was not finalized.'
    foreach ($path in $paths) {
        $after = Get-Acl -LiteralPath $path
        Require ($after.Owner -ceq $before[$path].Owner -and $after.Group -ceq $before[$path].Group) 'An existing owner or group changed.'
        foreach ($old in $before[$path].GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            $kept = @($after.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | Where-Object {
                $_.IdentityReference -eq $old.IdentityReference -and $_.AccessControlType -eq $old.AccessControlType -and
                $_.FileSystemRights -eq $old.FileSystemRights -and $_.InheritanceFlags -eq $old.InheritanceFlags -and
                $_.PropagationFlags -eq $old.PropagationFlags -and $_.IsInherited -eq $old.IsInherited
            })
            Require ($kept.Count -gt 0) 'An existing access entry was removed or changed.'
        }
        foreach ($sid in $capabilities) {
            $grants = @($after.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | Where-Object {
                $_.IdentityReference.Value -ceq $sid -and $_.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow
            })
            Require ($grants.Count -gt 0) 'A named install capability is missing.'
            foreach ($grant in $grants) {
                Require ([int]$grant.FileSystemRights -eq 0x1200A9) 'Installation capability rights exceed exact read/execute.'
            }
        }
        foreach ($rule in $after.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
            if ($rule.IdentityReference.Value -in $capabilities) { continue }
            $original = @($before[$path].GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier]) | Where-Object {
                $_.IdentityReference -eq $rule.IdentityReference -and $_.FileSystemRights -eq $rule.FileSystemRights -and
                $_.AccessControlType -eq $rule.AccessControlType -and $_.IsInherited -eq $rule.IsInherited -and
                $_.InheritanceFlags -eq $rule.InheritanceFlags -and $_.PropagationFlags -eq $rule.PropagationFlags
            })
            Require ($original.Count -gt 0) 'An unrelated capability or access entry was added.'
        }
    }
    $once = Snapshot $paths
    $second = & $helper -AppDirectory $valid
    Require (!$second.changed -and (Snapshot $paths) -ceq $once) 'Finalization is not exactly idempotent.'
    Require ((Snapshot @($base)) -ceq $parentBefore) 'The parent directory changed.'

    # An outside-created File.Replace source can retain its old inherited permissions.
    # Finalization must refuse that inconsistent leaf without repairing the tree.
    $replacement = Join-Path $valid 'chrome.dll'
    $originalReplacementAcl = Get-Acl -LiteralPath $replacement
    $originalReplacementSddl = $originalReplacementAcl.GetSecurityDescriptorSddlForm($sections)
    $outsideReplacement = Join-Path $base 'outside-replacement.dll'
    $replacementBackup = Join-Path $base 'replacement-backup.dll'
    [IO.File]::WriteAllText($outsideReplacement, 'Owned outside-created replacement; never executed.')
    [IO.File]::Replace($outsideReplacement, $replacement, $replacementBackup)
    Refuses-Unchanged -Root $valid -Paths ((Tree-Paths $valid) + @($replacementBackup, $base)) -Expected 'Installation access did not propagate'

    # Delivery stages bytes inside the capability-enabled app directory and
    # preserves the prior target DACL before atomically replacing that target.
    $stagedReplacement = Join-Path $valid 'replacement.pending'
    [IO.File]::WriteAllText($stagedReplacement, 'Owned in-app replacement; never executed.')
    Set-Acl -LiteralPath $stagedReplacement -AclObject $originalReplacementAcl
    [IO.File]::Replace($stagedReplacement, $replacement, (Join-Path $base 'outside-replacement-backup.dll'))
    Require ((Get-Acl -LiteralPath $replacement).GetSecurityDescriptorSddlForm($sections) -ceq $originalReplacementSddl) 'Replacement did not preserve the original target descriptor.'
    $replacementBefore = Snapshot $paths
    $replacementResult = & $helper -AppDirectory $valid
    Require (!$replacementResult.changed -and (Snapshot $paths) -ceq $replacementBefore) 'Correctly staged replacement was not finalized without access changes.'
    Require ((Snapshot @($base)) -ceq $parentBefore) 'Replacement finalization changed the outside parent.'

    foreach ($mode in @('setter', 'verification')) {
        $policy = 'O:SYG:SYD:(A;;0x1200a9;;;BU)(A;;0x120089;;;SY)'
        Require ([AvenInstallAccessFiles]::RollbackDaclMatches($policy, $policy.Replace('D:', 'D:AI'))) 'Rollback must allow only the observed AI metadata bit.'
        Require (![AvenInstallAccessFiles]::RollbackDaclMatches($policy, $policy.Replace('D:', 'D:PAI'))) 'Rollback comparison ignored protection.'
        Require (![AvenInstallAccessFiles]::RollbackDaclMatches($policy, $policy.Replace('0x1200a9', '0x1201a9'))) 'Rollback comparison ignored an access mask.'
        Require (![AvenInstallAccessFiles]::RollbackDaclMatches($policy, 'O:SYG:SYD:(A;;0x120089;;;SY)(A;;0x1200a9;;;BU)')) 'Rollback comparison ignored ACE order.'
        Require (![AvenInstallAccessFiles]::RollbackDaclMatches($policy, $policy.Replace('O:SY', 'O:BA'))) 'Rollback comparison ignored ownership.'
        $installAccessFault = [pscustomobject]@{root=(New-CodeFixture ('rollback-' + $mode)); mode=$mode; sets=0; armed=$false}
        function Set-Acl {
            param($LiteralPath, $AclObject)
            Microsoft.PowerShell.Security\Set-Acl -LiteralPath $LiteralPath -AclObject $AclObject
            $installAccessFault.sets++
            if ($installAccessFault.sets -eq 1) {
                if ($installAccessFault.mode -ceq 'setter') { throw 'Owned setter failure after the actual DACL write.' }
                $installAccessFault.armed = $true
            }
        }
        function Get-Acl {
            param($LiteralPath)
            if ($installAccessFault.armed -and $LiteralPath -ceq $installAccessFault.root) {
                $installAccessFault.armed = $false
                throw 'Owned verification failure after the actual DACL write.'
            }
            Microsoft.PowerShell.Security\Get-Acl -LiteralPath $LiteralPath
        }
        try {
            Refuses-Unchanged -Root $installAccessFault.root -Paths ((Tree-Paths $installAccessFault.root) + @($base)) -Expected ('Owned ' + $mode + ' failure')
            Require ($installAccessFault.sets -eq 2) 'The real root setter and rollback setter were not both reached.'
        } finally {
            Remove-Item Function:\Set-Acl
            Remove-Item Function:\Get-Acl
        }
    }

    $linked = New-CodeFixture 'hardlink'
    $outside = Join-Path $base 'keeper.dll'
    [IO.File]::WriteAllText($outside, 'Owned immutable keeper witness.')
    $null = New-Item -ItemType HardLink -Path (Join-Path $linked 'locales\shared.dll') -Target $outside
    Refuses-Unchanged -Root $linked -Paths ((Tree-Paths $linked) + @($outside, $base)) -Expected 'Hardlinked installation files'

    $reparse = New-CodeFixture 'reparse'
    $target = Join-Path $base 'outside'
    $null = New-Item -ItemType Directory -Path $target
    $null = New-Item -ItemType Junction -Path (Join-Path $reparse 'redirect') -Target $target
    Refuses-Unchanged -Root $reparse -Paths (@($reparse, $target, $base) + @('chrome.exe','chrome.dll','icudtl.dat','resources.pak','locales','locales\en-US.pak' | ForEach-Object {Join-Path $reparse $_})) -Expected 'Reparse installation entry'
    # Remove only the owned junction itself, never traverse its destination during cleanup.
    [IO.Directory]::Delete((Join-Path $reparse 'redirect'))

    $data = New-CodeFixture 'userdata'
    $null = New-Item -ItemType Directory -Path (Join-Path $data 'User Data\Default')
    [IO.File]::WriteAllText((Join-Path $data 'User Data\Default\Preferences'), '{}')
    Refuses-Unchanged -Root $data -Paths ((Tree-Paths $data) + @($base)) -Expected 'Browser user data'

    $incomplete = New-CodeFixture 'incomplete'
    Remove-Item -LiteralPath (Join-Path $incomplete 'resources.pak')
    Refuses-Unchanged -Root $incomplete -Paths ((Tree-Paths $incomplete) + @($base)) -Expected 'complete Chromium app-code runtime'
    [pscustomobject]@{status='passed'; cases=@('exact_rx_preserved_aces_owner_parent','idempotent','outside_replacement_refused','in_app_replacement_idempotent','setter_failure_rollback','verification_failure_rollback','hardlink_no_mutation','reparse_no_mutation','userdata_no_mutation','incomplete_no_mutation')}
} finally {
    $junction = Join-Path $base 'reparse\redirect'
    if (Test-Path -LiteralPath $junction) { [IO.Directory]::Delete($junction) }
    Remove-Item -LiteralPath $base -Recurse -Force
}
