param(
    [Parameter(Mandatory=$true)][string]$Engine,
    [Parameter(Mandatory=$true)][string]$Control,
    [Parameter(Mandatory=$true)][string]$Result
)
$ErrorActionPreference = 'Stop'
Set-StrictMode -Version Latest

if ((Get-FileHash -LiteralPath $Engine -Algorithm SHA256).Hash -ne '36F7C26699950B85E8C3F79EAF72A5D1654FF83B4657F976139FE9D2A124F1AE' -or
    (Get-FileHash -LiteralPath $Control -Algorithm SHA256).Hash -ne 'FA5A62FE078BC84E197CE978EBCB827D2048BB1B53BE5A4CFACA75A3BD645609') {
    throw 'Only the pinned signed ARM64 stock pair is admitted for this disposable probe.'
}
foreach ($image in @($Engine, $Control)) {
    if ((Get-AuthenticodeSignature -LiteralPath $image).Status -ne 'Valid') { throw 'Provider signature is invalid.' }
}
if (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like '*cppcryptfs*' }) {
    throw 'An existing cppcryptfs process must not be touched.'
}
if (Test-Path -LiteralPath 'HKCU:\Software\cppcryptfs') {
    throw 'Existing cppcryptfs settings could contain automatic mounts; do not launch the stock provider.'
}

Add-Type -TypeDefinition @'
using System;
using System.Text;
using System.Runtime.InteropServices;
using Microsoft.Win32.SafeHandles;
public static class AvenVolumeProbe {
  [StructLayout(LayoutKind.Sequential)] public struct BasicLimits {
    public long ProcessTime, JobTime; public uint Flags;
    public UIntPtr Minimum, Maximum; public uint Count; public UIntPtr Affinity;
    public uint Priority, Scheduling;
  }
  [StructLayout(LayoutKind.Sequential)] public struct Io { public ulong A,B,C,D,E,F; }
  [StructLayout(LayoutKind.Sequential)] public struct Limits {
    public BasicLimits Basic; public Io Io; public UIntPtr A,B,C,D;
  }
  [StructLayout(LayoutKind.Sequential)] public struct FileInfo {
    public uint Attributes; public System.Runtime.InteropServices.ComTypes.FILETIME Created, Accessed, Written;
    public uint Serial, SizeHigh, SizeLow, Links, IndexHigh, IndexLow;
  }
  [DllImport("kernel32",SetLastError=true)] public static extern IntPtr CreateJobObject(IntPtr security,string name);
  [DllImport("kernel32",SetLastError=true)] public static extern bool SetInformationJobObject(IntPtr job,int kind,ref Limits limits,uint size);
  [DllImport("kernel32",SetLastError=true)] public static extern bool QueryInformationJobObject(IntPtr job,int kind,out Limits limits,uint size,out uint returned);
  [DllImport("kernel32",SetLastError=true)] public static extern bool AssignProcessToJobObject(IntPtr job,IntPtr process);
  [DllImport("kernel32",SetLastError=true)] public static extern bool CloseHandle(IntPtr handle);
  [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] public static extern SafeFileHandle CreateFile(string path,uint access,uint share,IntPtr security,uint disposition,uint flags,IntPtr template);
  [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] public static extern uint GetFinalPathNameByHandle(SafeFileHandle file,StringBuilder path,uint size,uint flags);
  [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] public static extern bool GetVolumeInformationByHandleW(SafeFileHandle file,StringBuilder label,uint labelSize,out uint serial,out uint maximum,out uint flags,StringBuilder fs,uint fsSize);
  [DllImport("kernel32",SetLastError=true)] public static extern bool GetFileInformationByHandle(SafeFileHandle file,out FileInfo info);
  [DllImport("kernel32",SetLastError=true)] static extern bool DeviceIoControl(SafeFileHandle file,uint command,byte[] input,uint inputSize,byte[] output,uint outputSize,out uint returned,IntPtr overlapped);
  [DllImport("kernel32",SetLastError=true)] static extern bool WriteFile(SafeFileHandle file,byte[] bytes,uint size,out uint written,IntPtr overlapped);
  [DllImport("kernel32",SetLastError=true)] static extern bool ReadFile(SafeFileHandle file,byte[] bytes,uint size,out uint read,IntPtr overlapped);
  [DllImport("kernel32",SetLastError=true)] static extern bool FlushFileBuffers(SafeFileHandle file);
  [DllImport("kernel32",SetLastError=true)] static extern bool SetFilePointerEx(SafeFileHandle file,long position,out long current,uint method);
  [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool MoveFileEx(string from,string to,uint flags);
  [DllImport("kernel32",CharSet=CharSet.Unicode,SetLastError=true)] static extern bool DeleteFile(string file);
  [DllImport("kernel32",SetLastError=true)] public static extern bool GetNamedPipeServerProcessId(SafePipeHandle pipe,out uint pid);
  [DllImport("user32",CharSet=CharSet.Unicode,SetLastError=true)] public static extern IntPtr FindWindow(string kind,string title);
  [DllImport("user32",SetLastError=true)] public static extern uint GetWindowThreadProcessId(IntPtr window,out uint pid);
  static void Require(bool valid,string action) {
    if (!valid) throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error(),action);
  }
  static string GlobalRoot(string nt) {
    const string prefix=@"\Device\Volume{";
    Guid id;
    if (!nt.StartsWith(prefix,StringComparison.OrdinalIgnoreCase) || nt.Length!=prefix.Length+38 ||
        !nt.EndsWith(@"}\") || !Guid.TryParseExact(nt.Substring(prefix.Length,36),"D",out id))
      throw new InvalidOperationException("Not the observed exact virtual volume root");
    return @"\\?\GLOBALROOT"+nt;
  }
  public static string GlobalRootIo(string nt) {
    string root=GlobalRoot(nt), temporary=root+"aven-atomic.tmp", final=root+"aven-atomic.txt";
    byte[] payload=Encoding.UTF8.GetBytes("Disposable GLOBALROOT atomic write"), read=new byte[payload.Length];
    using (var file=CreateFile(temporary,0xC0000000,0,IntPtr.Zero,1,0x80,IntPtr.Zero)) {
      Require(!file.IsInvalid,"GLOBALROOT CreateFile");
      uint written,count; long position;
      Require(WriteFile(file,payload,(uint)payload.Length,out written,IntPtr.Zero) && written==payload.Length,"GLOBALROOT WriteFile");
      Require(FlushFileBuffers(file),"GLOBALROOT FlushFileBuffers");
      Require(SetFilePointerEx(file,0,out position,0),"GLOBALROOT rewind");
      Require(ReadFile(file,read,(uint)read.Length,out count,IntPtr.Zero) && count==payload.Length && Encoding.UTF8.GetString(read)==Encoding.UTF8.GetString(payload),"GLOBALROOT ReadFile");
    }
    Require(MoveFileEx(temporary,final,9),"GLOBALROOT atomic MoveFileEx");
    using (var file=CreateFile(final,0x80000000,7,IntPtr.Zero,3,0,IntPtr.Zero)) {
      Require(!file.IsInvalid,"GLOBALROOT reopened atomic target"); uint count;
      Require(ReadFile(file,read,(uint)read.Length,out count,IntPtr.Zero) && count==payload.Length && Encoding.UTF8.GetString(read)==Encoding.UTF8.GetString(payload),"GLOBALROOT reopened contents");
    }
    Require(DeleteFile(final),"GLOBALROOT delete exact probe file");
    return root;
  }
  public static string RetireAlias(string path,string nt,uint serial,uint high,uint low) {
    string global=GlobalRoot(nt);
    using (var active=CreateFile(global,0x80,7,IntPtr.Zero,3,0x02000000,IntPtr.Zero)) {
      if (!active.IsInvalid) throw new InvalidOperationException("The old volume remains accessible");
      int error=Marshal.GetLastWin32Error();
      if (error!=2 && error!=3) throw new System.ComponentModel.Win32Exception(error,"Volume absence is unproven");
    }
    using (var file=CreateFile(path,0xC0000000,3,IntPtr.Zero,3,0x02200000,IntPtr.Zero)) {
      Require(!file.IsInvalid,"Open exact alias without following it"); FileInfo info;
      Require(GetFileInformationByHandle(file,out info),"Alias identity");
      if (info.Serial!=serial || info.IndexHigh!=high || info.IndexLow!=low)
        throw new InvalidOperationException("The placeholder file identity changed");
      if ((info.Attributes&0x400)==0) return "already_plain_same_placeholder";
      byte[] data=new byte[16384]; uint returned;
      Require(DeviceIoControl(file,0x900A8,null,0,data,(uint)data.Length,out returned,IntPtr.Zero),"Read exact reparse metadata");
      if (returned<16 || BitConverter.ToUInt32(data,0)!=0xA0000003) throw new InvalidOperationException("Unexpected reparse tag");
      int offset=BitConverter.ToUInt16(data,8), length=BitConverter.ToUInt16(data,10);
      if ((offset&1)!=0 || (length&1)!=0 || length==0 || 16+offset+length>returned)
        throw new InvalidOperationException("Invalid reparse target bounds");
      string target=Encoding.Unicode.GetString(data,16+offset,length);
      string expected=@"\??\"+nt.Substring(@"\Device\".Length);
      if (!String.Equals(target,expected,StringComparison.OrdinalIgnoreCase)) throw new InvalidOperationException("Foreign alias target");
      byte[] clear=new byte[8]; Array.Copy(BitConverter.GetBytes(0xA0000003u),clear,4);
      Require(DeviceIoControl(file,0x900AC,clear,8,null,0,out returned,IntPtr.Zero),"Retire exact owned stale mount tag");
      return target;
    }
  }
}
'@

$job = [AvenVolumeProbe]::CreateJobObject([IntPtr]::Zero, $null)
if ($job -eq [IntPtr]::Zero) { throw 'Cannot create the disposable provider Job.' }
$limits = New-Object AvenVolumeProbe+Limits
$basic = New-Object AvenVolumeProbe+BasicLimits
$basic.Flags = 0x2000
$limits.Basic = $basic
if (-not [AvenVolumeProbe]::SetInformationJobObject($job, 9, [ref]$limits, [Runtime.InteropServices.Marshal]::SizeOf($limits))) {
    [AvenVolumeProbe]::CloseHandle($job) | Out-Null
    throw 'Cannot make the disposable Job close its children.'
}
$observed = New-Object AvenVolumeProbe+Limits
[uint32]$returned=0
if (-not [AvenVolumeProbe]::QueryInformationJobObject($job,9,[ref]$observed,[Runtime.InteropServices.Marshal]::SizeOf($observed),[ref]$returned) -or
    ($observed.Basic.Flags -band 0x2000) -eq 0) {
    [AvenVolumeProbe]::CloseHandle($job) | Out-Null
    throw 'The real Job does not have kill-on-close; no provider was started.'
}
$root = Join-Path ([IO.Path]::GetTempPath()) ('aven-vault-volume-probe-' + [Guid]::NewGuid().ToString('N'))
$cipher = Join-Path $root 'cipher'
$mount = Join-Path $root 'profile'
$record = [ordered]@{ status='started'; fixture_root=$root; actual_Aven_or_user_profile_touched=$false; stock_settings_initially_absent=$true; job_assigned_after_empty_provider_started=$true; verified_job_flags=$observed.Basic.Flags }
$main = $null
$mounted = $false
$finished = $false
$secret = $null

function Info([string]$Path) {
    $handle = [AvenVolumeProbe]::CreateFile($Path, 0x20081, 7, [IntPtr]::Zero, 3, 0x02000000, [IntPtr]::Zero)
    if ($handle.IsInvalid) { throw "Cannot open disposable directory: $Path" }
    try {
        $answer = [ordered]@{ path=$Path; acl=(Get-Acl -LiteralPath $Path).Sddl }
        foreach ($entry in @(@('dos',0), @('guid',1), @('nt',2))) {
            $buffer = New-Object Text.StringBuilder 2048
            $count = [AvenVolumeProbe]::GetFinalPathNameByHandle($handle, $buffer, 2048, $entry[1])
            $answer[$entry[0]] = [ordered]@{ ok=($count -gt 0 -and $count -lt 2048); value=$buffer.ToString(); error=[Runtime.InteropServices.Marshal]::GetLastWin32Error() }
        }
        $label = New-Object Text.StringBuilder 256
        $fs = New-Object Text.StringBuilder 256
        [uint32]$serial=0; [uint32]$maximum=0; [uint32]$flags=0
        $ok = [AvenVolumeProbe]::GetVolumeInformationByHandleW($handle, $label, 256, [ref]$serial, [ref]$maximum, [ref]$flags, $fs, 256)
        $answer.volume = [ordered]@{ ok=$ok; error=[Runtime.InteropServices.Marshal]::GetLastWin32Error(); label=$label.ToString(); filesystem=$fs.ToString(); serial=$serial; flags=$flags }
        $file = New-Object AvenVolumeProbe+FileInfo
        $ok = [AvenVolumeProbe]::GetFileInformationByHandle($handle, [ref]$file)
        $answer.file = [ordered]@{ ok=$ok; error=[Runtime.InteropServices.Marshal]::GetLastWin32Error(); serial=$file.Serial; index_high=$file.IndexHigh; index_low=$file.IndexLow; links=$file.Links; attributes=$file.Attributes }
        return $answer
    } finally { $handle.Dispose() }
}
function Guard {
    if (-not $main -or $main.HasExited) { throw 'The exact owned provider retired.' }
    $window = [AvenVolumeProbe]::FindWindow('#32770', 'cppcryptfs')
    [uint32]$windowPid=0
    [AvenVolumeProbe]::GetWindowThreadProcessId($window, [ref]$windowPid) | Out-Null
    if ($window -eq [IntPtr]::Zero -or $windowPid -ne $main.Id) { throw 'The stock provider window is not ours.' }
}
function Command([string]$Arguments, [bool]$NeedsSecret, [bool]$MayExit=$false) {
    Guard
    $start = New-Object Diagnostics.ProcessStartInfo
    $start.FileName=$Control; $start.Arguments=$Arguments; $start.UseShellExecute=$false
    $start.CreateNoWindow=$true; $start.RedirectStandardInput=$true; $start.RedirectStandardOutput=$true; $start.RedirectStandardError=$true
    $start.StandardOutputEncoding=[Text.Encoding]::Unicode
    $start.StandardErrorEncoding=[Text.Encoding]::Unicode
    $start.EnvironmentVariables.Clear()
    foreach ($name in @('SystemRoot','WINDIR','TEMP','TMP','USERPROFILE','LOCALAPPDATA','APPDATA')) {
        $value=[Environment]::GetEnvironmentVariable($name)
        if ($value) { $start.EnvironmentVariables[$name]=$value }
    }
    $child=[Diagnostics.Process]::Start($start)
    try {
        if (-not [AvenVolumeProbe]::AssignProcessToJobObject($job,$child.Handle)) { $child.Kill(); throw 'Cannot own the controller.' }
        $stdout=$child.StandardOutput.ReadToEndAsync(); $stderr=$child.StandardError.ReadToEndAsync()
        if ($NeedsSecret) { $child.StandardInput.WriteLine($secret) }
        $child.StandardInput.Close()
        if (-not $child.WaitForExit(60000)) { $child.Kill(); throw 'Controller timeout.' }
        if ($child.ExitCode -ne 0) { throw "Controller failed: $($stderr.Result) $($stdout.Result)" }
        if (-not $MayExit) { Guard }
    } finally { $child.Dispose() }
}

try {
    New-Item -ItemType Directory -Path $root | Out-Null
    $acl=New-Object Security.AccessControl.DirectorySecurity
    $acl.SetAccessRuleProtection($true,$false)
    foreach ($sid in @([Security.Principal.WindowsIdentity]::GetCurrent().User.Value,'S-1-5-18')) {
        $rule=New-Object Security.AccessControl.FileSystemAccessRule([Security.Principal.SecurityIdentifier]::new($sid),'FullControl','ContainerInherit,ObjectInherit','None','Allow')
        $acl.AddAccessRule($rule)
    }
    Set-Acl -LiteralPath $root -AclObject $acl
    New-Item -ItemType Directory -Path $cipher,$mount | Out-Null
    $record.backing=Info $root
    $record.placeholder=Info $mount
    $main=[Diagnostics.Process]::Start($Engine,'--tray')
    if (-not [AvenVolumeProbe]::AssignProcessToJobObject($job,$main.Handle)) { $main.Kill(); throw 'Cannot own the provider.' }
    $record.provider_pid=$main.Id
    $record.provider_birth=$main.StartTime.ToUniversalTime().Ticks
    $deadline=[DateTime]::UtcNow.AddSeconds(10)
    while ([DateTime]::UtcNow -lt $deadline) {
        try { Guard; break } catch { if ($main.HasExited) { throw }; Start-Sleep -Milliseconds 50 }
    }
    Guard
    $bytes=New-Object byte[] 32
    $rng=[Security.Cryptography.RandomNumberGenerator]::Create()
    try { $rng.GetBytes($bytes) } finally { $rng.Dispose() }
    $secret=[BitConverter]::ToString($bytes).Replace('-','')
    [Array]::Clear($bytes,0,$bytes.Length)
    Command ('--init="'+$cipher+'" --volumename="Aven Private Space" --scryptn=17') $true
    Command ('--mount="'+$cipher+'" --drive="'+$mount+'" --deny-other-sessions=1 --deny-services=1') $true
    $mounted=$true
    $record.mounted=Info $mount
    $record.globalroot_atomic_io=[AvenVolumeProbe]::GlobalRootIo($record.mounted.nt.value)
    [IO.File]::WriteAllText((Join-Path $mount 'probe.txt'),'Disposable Aven encrypted storage probe')
    if ([IO.File]::ReadAllText((Join-Path $mount 'probe.txt')) -ne 'Disposable Aven encrypted storage probe') { throw 'Mounted read/write failed.' }
    Command ('--unmount="'+$mount+'"') $false
    $mounted=$false
    Command -Arguments '--exit' -NeedsSecret $false -MayExit $true
    if (-not $main.WaitForExit(10000) -or $main.ExitCode -ne 0) { throw 'The empty provider did not exit normally.' }
    $record.provider_normal_exit=$true
    $record.retired_alias=[AvenVolumeProbe]::RetireAlias($mount,$record.mounted.nt.value,$record.placeholder.file.serial,$record.placeholder.file.index_high,$record.placeholder.file.index_low)
    $record.after=Info $mount
    if (Get-ChildItem -LiteralPath $mount -Force) { throw 'The retired mountpoint is not empty.' }
    $record.status='dummy_mount_volume_observation_passed'
    $finished=$true
} catch {
    $record.status='failed'
    $record.error=$_.Exception.Message
} finally {
    if ($mounted -and $main -and -not $main.HasExited) {
        try { Command ('--unmount="'+$mount+'"') $false; $mounted=$false } catch { $record.cleanup_error=$_.Exception.Message }
    }
    if (-not $mounted -and $main -and -not $main.HasExited) {
        try { Command -Arguments '--exit' -NeedsSecret $false -MayExit $true; $main.WaitForExit(10000) | Out-Null } catch { $record.exit_error=$_.Exception.Message }
    }
    $secret=$null
    [AvenVolumeProbe]::CloseHandle($job) | Out-Null
    if ($main) { $record.provider_exited=$main.WaitForExit(10000); $main.Dispose() }
    $record.normal_exact_unmount_completed=(-not $mounted)
    $settings='HKCU:\Software\cppcryptfs'
    if (-not (Test-Path -LiteralPath $settings)) {
        $record.stock_settings_cleanup='not_created'
    } elseif (-not $main -or -not $record.provider_exited -or
              (Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.ProcessName -like '*cppcryptfs*' })) {
        $record.stock_settings_cleanup='retained_unknown_or_live_ownership'
    } else {
        $keys=@((Get-Item -LiteralPath $settings)) + @(Get-ChildItem -LiteralPath $settings -Recurse)
        $values=@($keys | ForEach-Object { $_.GetValueNames() })
        $unknown=$false
        $expectedBase='HKEY_CURRENT_USER\Software\cppcryptfs\'+[IO.Path]::GetFileNameWithoutExtension($Engine)
        foreach ($key in $keys) {
            foreach ($name in $key.GetValueNames()) {
                $kind=$key.GetValueKind($name)
                $value=$key.GetValue($name)
                $flag=($key.Name -eq ($expectedBase+'\Settings') -and $name -in @('DenyOtherSessions','DenyServices') -and $value -in @(0,1))
                $column=($key.Name -eq ($expectedBase+'\MountPoint') -and $name -eq 'MountPointColumnWidth' -and $value -ge 50 -and $value -le 350)
                if ($kind -ne [Microsoft.Win32.RegistryValueKind]::DWord -or -not ($flag -or $column)) {
                    $unknown=$true
                }
            }
        }
        if (-not $unknown) {
            Remove-Item -LiteralPath $settings -Recurse
            $record.stock_settings_cleanup='retired_fixture_created_branch_with_only_known_transient_flags'
        } else {
            $record.stock_settings_cleanup='retained_nonempty_settings_for_ownership_review'
            $record.stock_settings_value_count=$values.Count
        }
    }
    if ($finished -and $record.provider_exited -and -not $mounted) {
        Remove-Item -LiteralPath $root -Recurse -Force
        $record.owned_fixture_removed=(-not (Test-Path -LiteralPath $root))
    }
    $record | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $Result -Encoding UTF8
}
if (-not $finished) { exit 1 }
