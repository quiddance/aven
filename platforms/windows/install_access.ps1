param([Parameter(Mandatory)][string]$AppDirectory)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Installation access can only be finalized on Windows.' }

# Own Aven stage/fixture APIs; official Chromium install policy inspected 21 November 2026:
# Chromium 158.0.8127.18, 6449d9f9a6a906edff724b7b220199b3fde4615c,
# chrome/installer/setup/configure_app_container_sandbox.cc (4CAD623E...) and .h (A9E65D76...).
# https://chromium.googlesource.com/chromium/src/+/6449d9f9a6a906edff724b7b220199b3fde4615c/chrome/installer/setup/configure_app_container_sandbox.cc
# Only app-code access is added; browser profiles and shared build keepers are not installation targets.
if (!('AvenInstallAccessFiles' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Security.AccessControl;
using Microsoft.Win32.SafeHandles;
public static class AvenInstallAccessFiles {
    [StructLayout(LayoutKind.Sequential)]
    private struct FileInfo {
        public uint Attributes, CreationLow, CreationHigh, AccessLow, AccessHigh, WriteLow, WriteHigh;
        public uint Volume, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
    }
    [DllImport("kernel32.dll", EntryPoint = "CreateFileW", ExactSpelling = true, CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle Open(string path, uint access, uint share, IntPtr security,
        uint disposition, uint flags, IntPtr template);
    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetFileInformationByHandle(SafeFileHandle file, out FileInfo info);
    public static bool RollbackDaclMatches(string before, string after) {
        var expected = new RawSecurityDescriptor(before);
        var actual = new RawSecurityDescriptor(after);
        // Windows may retain only SE_DACL_AUTO_INHERITED (0x0400) after inherited grants are rolled back.
        expected.SetFlags(expected.ControlFlags & ~ControlFlags.DiscretionaryAclAutoInherited);
        actual.SetFlags(actual.ControlFlags & ~ControlFlags.DiscretionaryAclAutoInherited);
        var left = new byte[expected.BinaryLength];
        var right = new byte[actual.BinaryLength];
        expected.GetBinaryForm(left, 0); actual.GetBinaryForm(right, 0);
        if (left.Length != right.Length) return false;
        for (int i = 0; i < left.Length; i++) if (left[i] != right[i]) return false;
        return true;
    }
    public static void Verify(SafeFileHandle handle, bool directory) {
        FileInfo info;
        if (!GetFileInformationByHandle(handle, out info)) throw new Win32Exception(Marshal.GetLastWin32Error());
        if ((info.Attributes & 0x400) != 0 || ((info.Attributes & 0x10) != 0) != directory)
            throw new InvalidOperationException("Installation entries must be plain files and directories.");
        if (!directory && info.Links != 1)
            throw new InvalidOperationException("Hardlinked installation files are refused; make independent copies first.");
    }
    public static SafeFileHandle Hold(string path, bool directory) {
        // READ_CONTROL | WRITE_DAC | FILE_READ_ATTRIBUTES; no delete sharing pins this identity.
        var handle = Open(path, 0x60080, 3, IntPtr.Zero, 3, 0x02200000, IntPtr.Zero);
        if (handle.IsInvalid) {
            int error = Marshal.GetLastWin32Error(); handle.Dispose(); throw new Win32Exception(error);
        }
        try { Verify(handle, directory); return handle; }
        catch { handle.Dispose(); throw; }
    }
}
'@
}

$capabilities = @(
    'S-1-15-3-1024-3424233489-972189580-2057154623-747635277-1604371224-316187997-3786583170-1043257646',
    'S-1-15-3-1024-2302894289-466761758-1166120688-1039016420-2430351297-4240214049-4028510897-3317428798'
)
$rights = [Security.AccessControl.FileSystemRights]0x1200A9 # FILE_GENERIC_READ | FILE_GENERIC_EXECUTE
$inheritance = [Security.AccessControl.InheritanceFlags]'ContainerInherit,ObjectInherit'

function Test-InstallGrant($Acl, [string]$Sid, [bool]$Directory) {
    foreach ($rule in $Acl.GetAccessRules($true, $true, [Security.Principal.SecurityIdentifier])) {
        if ($rule.IdentityReference.Value -ceq $Sid -and
            $rule.AccessControlType -eq [Security.AccessControl.AccessControlType]::Allow -and
            ($rule.FileSystemRights -band $rights) -eq $rights -and
            $rule.PropagationFlags -eq [Security.AccessControl.PropagationFlags]::None -and
            (!$Directory -or ($rule.InheritanceFlags -band $inheritance) -eq $inheritance)) { return $true }
    }
    return $false
}

function Assert-AppCodeName([string]$Name) {
    if ($Name -imatch '^(User Data|Default|Profile .+|Guest Profile|System Profile|Local State|Preferences|Secure Preferences|Workspace\.json|History(?:-journal)?|Cookies(?:-journal)?|Login Data(?:-journal)?|Web Data(?:-journal)?|AvenDownloads\.sqlite(?:-.+)?|Session Storage|Local Storage|IndexedDB|Service Worker|Sessions|Code Cache|Cache|Crashpad|BrowserMetrics)$') {
        throw "Browser user data is not an app-code installation target: $Name"
    }
}

if ($AppDirectory -notmatch '^[A-Za-z]:[\\/]' -or $AppDirectory -match '[*?]') {
    throw 'Pass an explicit absolute local app-code directory.'
}
$root = [IO.Path]::GetFullPath($AppDirectory).TrimEnd('\')
if ($root -eq [IO.Path]::GetPathRoot($root).TrimEnd('\')) { throw 'A drive root is not an app-code directory.' }
$ancestor = [IO.DirectoryInfo]::new($root)
while ($ancestor) {
    Assert-AppCodeName $ancestor.Name
    if (!$ancestor.Exists -or ($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw 'The app-code directory and its ancestors must be plain existing directories.'
    }
    $ancestor = $ancestor.Parent
}
$handles = [Collections.Generic.List[IDisposable]]::new()
$entries = [Collections.Generic.List[object]]::new()
$pending = [Collections.Generic.Queue[string]]::new()
$pending.Enqueue($root)
try {
    while ($pending.Count) {
        $path = $pending.Dequeue()
        $item = Get-Item -LiteralPath $path -Force
        Assert-AppCodeName $item.Name
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw "Reparse installation entry refused: $path" }
        $directory = [bool]$item.PSIsContainer
        $handle = [AvenInstallAccessFiles]::Hold($path, $directory)
        $handles.Add($handle)
        $acl = Get-Acl -LiteralPath $path
        if ($path -ine $root -and $acl.AreAccessRulesProtected) {
            foreach ($sid in $capabilities) {
                if (!(Test-InstallGrant -Acl $acl -Sid $sid -Directory $directory)) {
                    throw "Protected child ACL cannot inherit installation access: $path"
                }
            }
        }
        $entries.Add([pscustomobject]@{path=$path; directory=$directory; handle=$handle; acl=$acl})
        if ($directory) {
            foreach ($child in @(Get-ChildItem -LiteralPath $path -Force)) { $pending.Enqueue($child.FullName) }
        }
    }
    $launcher = @('chrome.exe', 'Aven.exe', 'AvenPrototype.exe') | Where-Object { Test-Path -LiteralPath (Join-Path $root $_) -PathType Leaf }
    $engine = @('chrome.dll', 'libcef.dll') | Where-Object { Test-Path -LiteralPath (Join-Path $root $_) -PathType Leaf }
    if (!$launcher -or !$engine -or
        !(Test-Path -LiteralPath (Join-Path $root 'icudtl.dat') -PathType Leaf) -or
        !(Test-Path -LiteralPath (Join-Path $root 'resources.pak') -PathType Leaf) -or
        !(Test-Path -LiteralPath (Join-Path $root 'locales') -PathType Container)) {
        throw 'Finalize a complete Chromium app-code runtime, after copying its launcher, engine and resources.'
    }
    # Finish every refusal check before inheritance can change any descendant ACL.
    foreach ($entry in $entries) { [AvenInstallAccessFiles]::Verify($entry.handle, $entry.directory) }
    $acl = $entries[0].acl
    $access = [Security.AccessControl.AccessControlSections]::Access
    $originalAccess = $acl.GetSecurityDescriptorSddlForm($access)
    $changed = $false
    foreach ($sid in $capabilities) {
        if (!(Test-InstallGrant -Acl $acl -Sid $sid -Directory $true)) {
            $acl.AddAccessRule([Security.AccessControl.FileSystemAccessRule]::new(
                [Security.Principal.SecurityIdentifier]::new($sid), $rights, $inheritance,
                [Security.AccessControl.PropagationFlags]::None, [Security.AccessControl.AccessControlType]::Allow))
            $changed = $true
        }
    }
    $mutationAttempted = $false
    try {
        if ($changed) {
            $mutationAttempted = $true
            Set-Acl -LiteralPath $root -AclObject $acl
        }
        foreach ($entry in $entries) {
            [AvenInstallAccessFiles]::Verify($entry.handle, $entry.directory)
            $after = Get-Acl -LiteralPath $entry.path
            if ($after.Owner -cne $entry.acl.Owner -or $after.Group -cne $entry.acl.Group) { throw 'Installation ownership changed.' }
            if ($after.AreAccessRulesProtected -ne $entry.acl.AreAccessRulesProtected) { throw 'Installation ACL protection changed.' }
            foreach ($sid in $capabilities) {
                if (!(Test-InstallGrant -Acl $after -Sid $sid -Directory $entry.directory)) { throw "Installation access did not propagate: $($entry.path)" }
            }
        }
    } catch {
        $failure = $_
        if ($mutationAttempted) {
            try {
                $restore = [Security.AccessControl.DirectorySecurity]::new()
                $restore.SetSecurityDescriptorSddlForm($originalAccess, $access)
                Set-Acl -LiteralPath $root -AclObject $restore
                $restoredAccess = (Get-Acl -LiteralPath $root).GetSecurityDescriptorSddlForm($access)
                if (![AvenInstallAccessFiles]::RollbackDaclMatches($originalAccess, $restoredAccess)) {
                    throw 'The original installation DACL was not restored (only the OS auto-inherited metadata bit may differ).'
                }
            } catch {
                Write-Error -Message ("Installation-access rollback failed: " + $_.Exception.Message) -ErrorAction Continue
            }
        }
        throw $failure
    }
    [pscustomobject]@{app_directory=$root; entries=$entries.Count; changed=$changed; capabilities=$capabilities; access_mask='0x1200A9'}
} finally {
    foreach ($handle in $handles) { $handle.Dispose() }
}
