# Full private storage, transfer, chooser and close workflow from the owned V5 case.
function Invoke-PinnedPrivateWitness {
    # Match NativeMediaFixtureRoot on both launches. Never scan the guest's
    # folders or observe the shared clipboard during this disposable case.
    $mediaRoot = $data
    $fixtureProfileRoot = Join-Path $mediaRoot 'profile'
    foreach ($part in @('profile','Pictures','Videos','Music')) {
        New-Item -ItemType Directory -Path (Join-Path $mediaRoot $part) | Out-Null
    }
    [IO.File]::WriteAllText((Join-Path $mediaRoot '.aven-media-fixture'),"aven-owned-media-fixture`n",[Text.Encoding]::ASCII)
    $StartupSeconds = $PinnedCaseStartupSeconds
    $report.status = 'failed'
    $report.architecture = $Architecture
    $report.started_utc = [DateTime]::UtcNow.ToString('o')
    $report.keyboard_activation = [Collections.Generic.List[string]]::new()
    $report.hashes = [ordered]@{}
    $main = [IntPtr]::Zero
    $process = $fixture = $null
    $regularCloseLog = Join-Path $fixtureProfileRoot 'regular-close-browser.log'
    $privateDownloadLog = Join-Path $fixtureProfileRoot 'private-download-initial.log'
    $privateRelaunchLog = Join-Path $fixtureProfileRoot 'private-download-relaunch.log'
    function Read-PrivateDownloadLog([string]$Path, [string]$Phase, [switch]$FailureContext) {
        $record=[ordered]@{phase=$Phase;status='missing';messages=@();content_retained=$false}
        if(![IO.File]::Exists($Path)){return $record}
        try{
            $file=Get-Item -LiteralPath $Path -Force
            if($file -isnot [IO.FileInfo] -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                $file.DirectoryName -ine [IO.Path]::GetFullPath($fixtureProfileRoot) -or
                $file.Name -cnotin @('private-download-initial.log','private-download-relaunch.log')){throw 'Owned diagnostic log identity differs.'}
            $stream=[IO.File]::Open($Path,[IO.FileMode]::Open,[IO.FileAccess]::Read,
                ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try{
                $size=$stream.Length;$count=[int][Math]::Min($size,131072)
                $null=$stream.Seek($size-$count,[IO.SeekOrigin]::Begin)
                $buffer=[byte[]]::new($count);$length=$stream.Read($buffer,0,$count)
                $body=[Text.Encoding]::UTF8.GetString($buffer,0,$length)
            }finally{$stream.Dispose()}
            $boolean='(?:0|1|true|false)'
            $payload='^Aven private (?:chooser result=-?[0-9]{1,5} path_empty='+$boolean+' guard_checked='+$boolean+' guard_refused='+$boolean+
                '|downloads manager_ready='+$boolean+' raw_empty='+$boolean+'|download null_item=1|download state=-?[0-9]{1,5} interrupt=-?[0-9]{1,5} transient='+$boolean+
                ' temporary='+$boolean+' save_package='+$boolean+' dangerous='+$boolean+' insecure='+$boolean+' valid_guid='+$boolean+')$'
            $lifecyclePattern='^\[(?<pid>[0-9]{1,10}):(?<thread>[0-9]{1,10}):(?<clock>[0-9]{4}/[0-9]{6}\.[0-9]{3}):VERBOSE1:[^\]\r\n]{0,512}window\.cc:(?<line>[0-9]{1,6})\] (?<payload>Aven private lifecycle (?:(?:request_close|owner_closed|private_closed before_clear|private_closed after_clear) private_key='+$boolean+'|preserve_owner preserved='+$boolean+'))$'
            $lifecycle=[Collections.Generic.List[object]]::new();$lifecycleMatched=0;$lifecycleUnparsed=0
            $messages=[Collections.Generic.List[string]]::new();$matched=0
            foreach($line in ($body -split "`n")){
                $at=$line.IndexOf('Aven private ',[StringComparison]::Ordinal)
                if($at -lt 0){continue}
                $text=$line.Substring($at).TrimEnd("`r")
                if($text -cmatch $payload){$matched++;if($messages.Count -lt 128){$messages.Add($text)}}
                if($text.StartsWith('Aven private lifecycle ',[StringComparison]::Ordinal)){
                    $entry=[regex]::Match($line.TrimEnd("`r"),$lifecyclePattern)
                    if(!$entry.Success){$lifecycleUnparsed++;continue}
                    $lifecycleMatched++
                    if($lifecycle.Count -lt 32){$lifecycle.Add([ordered]@{pid=[long]$entry.Groups['pid'].Value
                        thread=[long]$entry.Groups['thread'].Value;clock_raw=$entry.Groups['clock'].Value
                        source_line=[int]$entry.Groups['line'].Value;payload=$entry.Groups['payload'].Value})}
                }
            }
            if($FailureContext){
                $record.content_retained=$true
                $lines=@($body -split "`n" | Where-Object {$_ -cmatch '\b(?:ERROR|FATAL):'})
                $record.error_fatal_lines=@($lines | Select-Object -Last 16 | ForEach-Object {
                    $text=$_.TrimEnd("`r");$text.Substring(0,[Math]::Min($text.Length,1024))
                })
                $record.error_fatal_matched=$lines.Count
                $record.error_fatal_truncated=($lines.Count -gt 16 -or $size -gt $length -or
                    @($lines | Where-Object {$_.Length -gt 1024}).Count -gt 0)
                $record.missing_unload_ack=([regex]::Matches($body,'Missing unload ACK for ').Count)
            }
            $record.status=$(if($FailureContext){'sampled_owned_failure_log'}else{'sampled_content_free_messages'});$record.bytes=$size;$record.tail_bytes=$length
            $record.messages=@($messages.ToArray());$record.matched_messages=$matched;$record.truncated=($matched -gt 128 -or $size -gt $length)
            $record.lifecycle=@($lifecycle.ToArray());$record.lifecycle_matched=$lifecycleMatched
            $record.lifecycle_unparsed=$lifecycleUnparsed;$record.lifecycle_truncated=($lifecycleMatched -gt 32 -or $size -gt $length)
        }catch{$record.status='unreadable';$record.failure_type=$_.Exception.GetType().Name}
        return $record
    }
    try {
        $nativeSource = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot 'pinned_private_native.cs')).ProviderPath
        Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($nativeSource))
        [PrivateNative]::SetProcessDpiAwarenessContext([IntPtr](-4)) | Out-Null
    function Read-FixtureIslandHit([IntPtr]$Target,[int]$X,[int]$Y) {
        if ($Target -eq $main) {
            [AvenPinnedInput]::IslandHit($Target,$process.Id,$X,$Y)
        } else {
            [AvenPinnedInput]::PrivateIslandHit($Target,$main,$process.Id,$X,$Y)
        }
    }
    function Click-FixtureIsland([IntPtr]$Target,[IntPtr]$Site,[int]$X,[int]$Y) {
        if ($Target -eq $main) {
            [AvenPinnedInput]::ClickIsland($Target,$process.Id,$Site,$X,$Y)
        } else {
            [AvenPinnedInput]::ClickPrivateIsland($Target,$main,$process.Id,$Site,$X,$Y)
        }
    }
    $mediaFixture = Join-Path $PSScriptRoot 'pinned_library_fixture.py'
    $mediaCode = "import base64,json,runpy,sys;m=runpy.run_path(sys.argv[1]);print(json.dumps({k:base64.b64encode(m['media_payload'](k)).decode('ascii') for k in ('png','wav')}))"
    $mediaJson = & $Python -I -B -c $mediaCode $mediaFixture
    if ($LASTEXITCODE -ne 0) { throw 'The existing owned Library media generator failed.' }
    $mediaPayload = $mediaJson | ConvertFrom-Json
    $fixture = [PrivateFixture]::new([Convert]::FromBase64String($mediaPayload.png),[Convert]::FromBase64String($mediaPayload.wav))
    $url = 'http://127.0.0.1:{0}/regular-fixture' -f $fixture.Port
    $workspace = Join-Path $fixtureProfileRoot 'Default\Workspace.json'
    $profileId = [Guid]::NewGuid().ToString('D').ToUpperInvariant()
    $spaceId = [Guid]::NewGuid().ToString('D').ToUpperInvariant()
    $tabId = [Guid]::NewGuid().ToString('D').ToUpperInvariant()
    $seed = [ordered]@{
        version = 1
        profiles = @([ordered]@{ id = $profileId; name = 'Personal' })
        spaces = @([ordered]@{
            id = $spaceId
            name = 'Personal'
            symbol = 'house.fill'
            profileID = $profileId
            tabs = @([ordered]@{ id = $tabId; url = $url; title = 'Regular fixture'; pinned = $false })
            selectedTabID = $tabId
        })
        selectedSpaceID = $spaceId
        sidebarVisible = $true
        sidebarPosition = $Dock
        websiteProfiles = @{}
    }
    $studioId = [Guid]::NewGuid().ToString('D').ToUpperInvariant()
    $seed.spaces += [ordered]@{ id=$studioId; name='Studio'; symbol='briefcase'; profileID=$profileId; tabs=@() }
    New-Item -ItemType Directory -Path (Split-Path -Parent $workspace) | Out-Null
    $seedBytes = [Text.Encoding]::UTF8.GetBytes(($seed | ConvertTo-Json -Depth 8 -Compress))
    $seedFile = [IO.FileStream]::new($workspace, [IO.FileMode]::CreateNew)
    try { $seedFile.Write($seedBytes, 0, $seedBytes.Length) }
    finally { $seedFile.Dispose() }
    $report.workspace_seed = (Get-FileHash -LiteralPath $workspace).Hash
    $downloadDirectory = Join-Path $fixtureProfileRoot 'Downloads'
    New-Item -ItemType Directory -Path $downloadDirectory | Out-Null
    $preferences = [ordered]@{ download=[ordered]@{ default_directory=$downloadDirectory
        directory_upgrade=$true; prompt_for_download=$false }
        savefile=[ordered]@{ default_directory=$downloadDirectory } }
    # Workspace.json stays in Default. The live page uses its exact registered Chromium profile.
    $workspaceProfile = Join-Path $fixtureProfileRoot ('Profile ' + $profileId)
    New-Item -ItemType Directory -Path $workspaceProfile | Out-Null
    $preferencesPath = Join-Path $workspaceProfile 'Preferences'
    [IO.File]::WriteAllText($preferencesPath,
        ($preferences | ConvertTo-Json -Depth 4 -Compress),[Text.UTF8Encoding]::new($false))
    $report.preferences_seed = (Get-FileHash -LiteralPath $preferencesPath).Hash
    $report.preferences_profile_id = $profileId
    if ($SelfTest) {
        foreach ($route in @('/regular-fixture','/private-a','/private-fresh')) {
            $page = Invoke-WebRequest -UseBasicParsing -Uri ('http://127.0.0.1:' + $fixture.Port + $route) -TimeoutSec 2
            if (!$page.Content.Contains('isTrusted') -or !$page.Content.Contains('draft') -or
                $fixture.Count($route) -ne 1) { throw 'The private loopback fixture lost its document/input witness.' }
        }
        if ($fixture.Count('/attachment-private') -or $fixture.Count('/attachment-private-slow') -or
            $fixture.SlowBytes -or $fixture.PrivateSlowBytes) { throw 'Private setup started a transfer.' }
        $client = [Net.WebClient]::new()
        try {
            foreach ($kind in @('png','wav')) {
                $bytes = $client.DownloadData('http://127.0.0.1:' + $fixture.Port + '/attachment-private-' + $kind)
                if ([Convert]::ToBase64String($bytes) -cne $mediaPayload.$kind -or $fixture.Count('/attachment-private-'+$kind) -ne 1) {
                    throw 'The private media route differs from the existing Library fixture bytes.'
                }
            }
        } finally { $client.Dispose() }
        $report.status = 'passed'
        Write-Output 'Pinned Private fixture setup passed without launching Chromium.'
        return
    }
    foreach ($file in @('chrome.exe','chrome.dll','AvenWinUI.dll','AvenCoreDesktopBridge.dll',
        'ui_shell_dialogs.dll','content.dll','components_headless_select_file_dialog.dll')) {
        $report.hashes[$file] = (Get-FileHash -LiteralPath (Join-Path (Split-Path $exe) $file)).Hash
    }
    $process = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) `
        -ArgumentList @('--aven-desktop','--aven-winui-island','--aven-desktop-swift',
            '--lang=en-US','--mute-audio','--enable-logging','--log-level=0',
            '--vmodule=download_file_picker=1,pinned_downloads=1,window=1',('--log-file="'+$privateDownloadLog+'"'),
            ('--aven-media-fixture-root="' + $mediaRoot + '"'),
            ('--user-data-dir="' + $fixtureProfileRoot + '"')) -PassThru
    $script:browser = $process
    $report.pid = $process.Id
    function Wait-Result([string]$Name, [scriptblock]$Read, [int]$Seconds = 15) {
        $clock = [Diagnostics.Stopwatch]::StartNew()
        do {
            if ($process.HasExited) { throw "The exact Aven fixture exited before $Name ($($process.ExitCode))." }
            try { $value = & $Read }
            catch [Windows.Automation.ElementNotAvailableException] { $value = $null }
            if ($value) { return $value }
            Start-Sleep -Milliseconds 100
        } while ($clock.Elapsed.TotalSeconds -lt $Seconds)
        throw "Timed out waiting for $Name."
    }
    function OwnsProcess([IntPtr]$Target) {
        $record = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$($process.Id)"
        $owned = $record -and $record.ExecutablePath -ieq $exe -and $record.CommandLine.Contains($fixtureProfileRoot) -and
            [PrivateNative]::Owned($Target,$process.Id)
        if ($owned) {
            if ($record.CommandLine -match '(?:^|\s)"?--aven-pinned-private-window"?(?:=|\s|$)') {
                throw 'The public Private fixture must use default entry without the private opt-in switch.'
            }
            $report.private_default_launch = [ordered]@{ pid=$process.Id; executable=$record.ExecutablePath;
                observed_private_opt_in_switch_absent=$true }
        }
        $owned
    }
    function Element([IntPtr]$Target, [string]$Name, [switch]$TextInput, [switch]$Invokable) {
        if (![PrivateNative]::Owned($Target,$process.Id)) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
        $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Name)
        $roots = @($root)
        foreach ($popup in [PrivateNative]::OwnedWindows($process.Id)) {
            if ($popup -ne $Target -and [PrivateNative]::GetWindow($popup,4) -eq $Target) {
                $roots += [Windows.Automation.AutomationElement]::FromHandle($popup)
            }
        }
        foreach ($scope in $roots) {
            $items = $scope.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)
            foreach ($item in $items) {
                $pattern = $null
                if (!$item.Current.IsOffscreen -and
                    (!$TextInput -or $item.Current.ControlType -eq [Windows.Automation.ControlType]::Edit) -and
                    (!$Invokable -or $item.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$pattern))) {
                    return $item
                }
            }
        }
    }
    function PrivateClose([IntPtr]$Target) {
        if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
            [PrivateNative]::GetForegroundWindow() -ne $Target -or
            ![AvenPinnedInput]::IsDefaultInputDesktop() -or
            ![PrivateNative]::PostMessage($Target,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) { throw 'Owned close request failed.' }
    }
    function RegularClose {
        if(!$report.Contains('regular_close_posts')){$report.regular_close_posts=[Collections.Generic.List[object]]::new()}
        $post=[ordered]@{pid=$process.Id;before_original_guard_utc=[DateTime]::UtcNow.ToString('o')
            before_original_guard_local=[DateTime]::Now.ToString('o');post_returned=$false}
        $report.regular_close_posts.Add($post)
        if (!(OwnsProcess $main) -or ![PrivateNative]::PostMessage($main,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) {
            throw 'Exact ordinary close request failed.'
        }
        $post.post_returned=$true;$post.post_returned_utc=[DateTime]::UtcNow.ToString('o')
    }
    function WindowState([IntPtr]$Target) {
        $style = [PrivateNative]::GetWindowLongPtr($Target,-20).ToInt64()
        @{ hwnd=$Target.ToInt64(); visible=[PrivateNative]::IsWindowVisible($Target);
            dpi=[PrivateNative]::GetDpiForWindow($Target);
            minimized=[PrivateNative]::IsIconic($Target);
            owner=[PrivateNative]::GetWindow($Target,4).ToInt64();
            toolwindow=($style -band 0x80) -ne 0; appwindow=($style -band 0x40000) -ne 0;
            foreground=([PrivateNative]::GetForegroundWindow() -eq $Target);
            focus=[PrivateNative]::Focus($Target).ToInt64() }
    }
    function Invoke-Owned([IntPtr]$Target,[string]$Label) {
        if (!(OwnsProcess $Target)) { throw 'Automation target ownership changed.' }
        $button = Wait-Result $Label { Element $Target $Label -Invokable }
        $button.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    }
    function Read-RegularCloseState([string]$Phase, [IntPtr]$Dialog = [IntPtr]::Zero) {
        $alive = !$process.HasExited
        $foreground = [PrivateNative]::GetForegroundWindow()
        $owner = if ($alive -and $foreground -eq $main) { 'regular' }
                 elseif ($alive -and $Dialog -and $foreground -eq $Dialog -and
                     [PrivateNative]::Owned($foreground,$process.Id)) { 'unload' }
                 elseif ($alive -and [PrivateNative]::Owned($foreground,$process.Id)) { 'other_owned' }
                 elseif ($foreground) { 'external' } else { 'none' }
        $owned = $alive -and [PrivateNative]::Owned($main,$process.Id)
        $viewport = $alive -and [PrivateNative]::Owned($regularChild,$process.Id)
        $rendererCount = if ($viewport) {
            @([PrivateNative]::Children($regularChild) | Where-Object {
                [PrivateNative]::Owned($_,$process.Id) -and [PrivateNative]::IsWindowVisible($_) -and
                [PrivateNative]::ClassName($_) -ceq 'Chrome_RenderWidgetHostHWND'
            }).Count
        } else { 0 }
        [ordered]@{ phase=$Phase; elapsed_ms=$regularCloseTimer.ElapsedMilliseconds; foreground=$owner;
            process_alive=$alive; main_exists=$owned; main_visible=($owned -and [PrivateNative]::IsWindowVisible($main));
            main_enabled=($owned -and [PrivateNative]::IsWindowEnabled($main));
            main_focus_class=$(if ($owned) {
                $focused = [PrivateNative]::Focus($main)
                if ([PrivateNative]::Owned($focused,$process.Id)) { [PrivateNative]::ClassName($focused) }
            }); original_viewport_exists=$viewport;
            original_viewport_visible=($viewport -and [PrivateNative]::IsWindowVisible($regularChild));
            visible_renderer_children=$rendererCount;
            foreground_modal_owner_is_regular=($alive -and $foreground -ne $main -and
                [PrivateNative]::Owned($foreground,$process.Id) -and [AvenPinnedInput]::ModalOwner($foreground) -eq $main);
            modal_visible=($alive -and $Dialog -and [PrivateNative]::Owned($Dialog,$process.Id) -and
                [PrivateNative]::IsWindowVisible($Dialog)); unload_entries=$fixture.Count('/state/regular-unload-entry');
            document_requests=$fixture.Count('/regular-fixture') }
    }
    function Read-RegularCloseLog {
        if (![IO.File]::Exists($regularCloseLog)) { return @{ status='missing' } }
        try {
            $stream = [IO.File]::Open($regularCloseLog,[IO.FileMode]::Open,[IO.FileAccess]::Read,
                ([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            try {
                $size = $stream.Length
                $count = [int][Math]::Min($size,131072)
                $stream.Seek($size-$count,[IO.SeekOrigin]::Begin) | Out-Null
                $buffer = [byte[]]::new($count)
                $length = $stream.Read($buffer,0,$count)
                $body = [Text.Encoding]::UTF8.GetString($buffer,0,$length)
                return @{ status='sampled'; bytes=$size; tail_bytes=$length;
                    missing_unload_ack=([regex]::Matches($body,'Missing unload ACK for ').Count) }
            } finally { $stream.Dispose() }
        } catch { return @{ status='unreadable' } }
    }
    function Read-PrivateWindow {
        $targets = [PrivateNative]::OwnedWindows($process.Id)
        $report.owned_windows = @($targets | ForEach-Object {
            @{ state=(WindowState $_); title=[PrivateNative]::Title($_); class=[PrivateNative]::ClassName($_) }
        })
        foreach ($target in $targets) {
            if ([PrivateNative]::IsWindowVisible($target) -and
                [PrivateNative]::Title($target) -like 'Aven*Private Browsing') {
                if ([PrivateNative]::GetWindow($target,4) -ne $main) {
                    throw 'The native Private Browsing window has the wrong owner.'
                }
                return $target
            }
        }
    }
    function OwnsForeground([IntPtr]$Target) {
        if (!(OwnsProcess $Target)) { return $false }
        $foreground = [PrivateNative]::GetForegroundWindow()
        $foreground -eq $Target -or
            ([PrivateNative]::Owned($foreground,$process.Id) -and
             [PrivateNative]::GetWindow($foreground,4) -eq $Target)
    }
    function CommandField([IntPtr]$Target) {
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        if ($focused -and $focused.Current.ProcessId -eq $process.Id -and
            $focused.Current.ControlType -eq [Windows.Automation.ControlType]::Edit -and
            $focused.Current.Name -eq 'Search or Enter URL' -and (OwnsForeground $Target)) {
            return $focused
        }
        Element $Target 'Search or Enter URL' -TextInput
    }
    function Send-OwnedKeys([IntPtr]$Target,[string]$Keys) {
        if (!(OwnsForeground $Target)) { throw 'Aven does not own the foreground for this input.' }
        [Windows.Forms.SendKeys]::SendWait($Keys)
        $report.keyboard_activation.Add($Keys)
    }
    function BrowserChild([IntPtr]$Target) {
        foreach ($child in [PrivateNative]::Children($Target)) {
            if ([PrivateNative]::Owned($child,$process.Id) -and
                [PrivateNative]::GetParent($child) -eq $Target -and
                [PrivateNative]::ClassName($child) -eq 'Chrome_WidgetWin_1') {
                return $child
            }
        }
    }
    function Is-OwnedTitleMenuPopup([IntPtr]$Target,[IntPtr]$Popup) {
        $Popup -ne [IntPtr]::Zero -and $Popup -ne $Target -and
            [PrivateNative]::Owned($Popup,$process.Id) -and
            [PrivateNative]::IsWindowVisible($Popup) -and
            [PrivateNative]::IsWindowEnabled($Popup) -and
            [PrivateNative]::GetAncestor($Popup,3) -eq $Target -and
            [PrivateNative]::ClassName($Popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'
    }
    function TitleMenuRoots([IntPtr]$Target) {
        $Target
        $foreground = [PrivateNative]::GetForegroundWindow()
        if (Is-OwnedTitleMenuPopup $Target $foreground) { $foreground }
        foreach ($popup in [PrivateNative]::OwnedWindows($process.Id)) {
            if ($popup -ne $foreground -and (Is-OwnedTitleMenuPopup $Target $popup)) { $popup }
        }
    }
    function TitleMenuForeground([IntPtr]$Target) {
        $foreground = [PrivateNative]::GetForegroundWindow()
        [PrivateNative]::IsWindowVisible($Target) -and [PrivateNative]::IsWindowEnabled($Target) -and
            ($foreground -eq $Target -or (Is-OwnedTitleMenuPopup $Target $foreground))
    }
    function TitleMenuElementState($Item) {
        $state = $Item.Current
        if ($state.ProcessId -ne $process.Id) { return }
        $invoke = $null
        $canInvoke = $Item.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)
        [ordered]@{ name=[string]$state.Name; control=[string]$state.ControlType.ProgrammaticName
            runtime_id=($Item.GetRuntimeId() -join ','); hwnd=[long]$state.NativeWindowHandle
            offscreen=[bool]$state.IsOffscreen; enabled=[bool]$state.IsEnabled
            focused=[bool]$state.HasKeyboardFocus; invoke=[bool]$canInvoke }
    }
    function Read-AvenMenuButton([IntPtr]$Target) {
        $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
        if (!$root -or $root.Current.ProcessId -ne $process.Id) { return }
        $condition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Aven Menu'),
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button))
        $items = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition) | Where-Object {
            $_.Current.ProcessId -eq $process.Id -and $_.Current.IsEnabled -and !$_.Current.IsOffscreen
        })
        if ($items.Count -ne 1) { return }
        [pscustomobject]@{ runtime_id=($items[0].GetRuntimeId() -join ','); bounds=$items[0].Current.BoundingRectangle }
    }
    function Click-OwnedAvenMenu([IntPtr]$Target) {
        if (!(OwnsProcess $Target) -or [PrivateNative]::GetForegroundWindow() -ne $Target -or
            [AvenPinnedInput]::VisiblePrimary($process.Id) -ne $Target -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'The exact primary does not own the physical Aven Menu click.'
        }
        $logo = Read-AvenMenuButton $Target
        $frame = [AvenPinnedInput]::PrimaryFrame($Target,$process.Id)
        $dpi = [PrivateNative]::GetDpiForWindow($Target)
        if (!$logo -or !$logo.runtime_id -or !$dpi -or $frame.IsEmpty -or $logo.bounds.IsEmpty -or
            $logo.bounds.Width -lt 8 -or $logo.bounds.Height -lt 8 -or $logo.bounds.Left -lt $frame.Left -or
            $logo.bounds.Right -ge ($frame.Left + $frame.Width / 3) -or $logo.bounds.Top -lt $frame.Top -or
            $logo.bounds.Bottom -gt ($frame.Top + [Math]::Ceiling(56 * $dpi / 96))) {
            throw 'The exact Aven Menu Button has no positive left-title geometry.'
        }
        $x = [int][Math]::Floor($logo.bounds.Left + $logo.bounds.Width / 2)
        $y = [int][Math]::Floor($logo.bounds.Top + $logo.bounds.Height / 2)
        $site = [AvenPinnedInput]::IslandHit($Target,$process.Id,$x,$y)
        $report.title_menu_click = [ordered]@{ primary=$Target.ToInt64(); process_id=$process.Id; dpi=$dpi
            runtime_id=$logo.runtime_id; bounds=$logo.bounds; x=$x; y=$y; site=$site.ToInt64(); sent=$false }
        $current = Read-AvenMenuButton $Target
        if (!$site -or [PrivateNative]::GetParent($site) -ne $Target -or !$current -or
            $current.runtime_id -cne $logo.runtime_id -or !$current.bounds.Equals($logo.bounds) -or
            [PrivateNative]::GetForegroundWindow() -ne $Target -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
            [AvenPinnedInput]::IslandHit($Target,$process.Id,$x,$y) -ne $site) {
            throw 'The Aven Menu point lost the exact foreground WinUI SiteBridge.'
        }
        [AvenPinnedInput]::ClickIsland($Target,$process.Id,$site,$x,$y)
        $report.title_menu_click.sent = $true
    }
    function TitleMenuSnapshot([IntPtr]$Target,[string]$Phase) {
        if (!(OwnsProcess $Target)) { return }
        $focus = $null
        try {
            $item = [Windows.Automation.AutomationElement]::FocusedElement
            if ($item) { $focus = TitleMenuElementState $item }
        } catch [Windows.Automation.ElementNotAvailableException] {
            # The focused element can disappear while the menu is opening.
            $focus = $null
        }
        $scope = [Windows.Automation.TreeScope]::Descendants
        $filters = [Windows.Automation.Condition[]]@(
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::MenuItem)
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Menu)
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Aven Menu')
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'New Private Window')
        )
        $visibleLabels = [Windows.Automation.OrCondition]::new($filters)
        $roots = @(foreach ($handle in TitleMenuRoots $Target) {
            $row = [ordered]@{ hwnd=$handle.ToInt64(); class=[PrivateNative]::ClassName($handle)
                root_owner=[PrivateNative]::GetAncestor($handle,3).ToInt64(); items=@() }
            try {
                $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
                if ($root -and $root.Current.ProcessId -eq $process.Id) {
                    $items = $root.FindAll($scope,$visibleLabels)
                    $row.matched_count = $items.Count
                    $row.items = @(for ($index = 0; $index -lt [Math]::Min($items.Count,40); $index++) {
                        TitleMenuElementState $items[$index]
                    })
                }
            } catch [Windows.Automation.ElementNotAvailableException] { $row.stale = $true }
            $row
        })
        $foreground = [PrivateNative]::GetForegroundWindow()
        $report.title_menu.Add([ordered]@{
            phase=$Phase; utc=[DateTime]::UtcNow.ToString('o')
            foreground=$foreground.ToInt64(); foreground_class=[PrivateNative]::ClassName($foreground)
            foreground_same_pid=[PrivateNative]::Owned($foreground,$process.Id)
            foreground_root=[PrivateNative]::GetAncestor($foreground,2).ToInt64()
            foreground_root_owner=[PrivateNative]::GetAncestor($foreground,3).ToInt64()
            foreground_qualified=[bool](TitleMenuForeground $Target)
            native_focus=[PrivateNative]::Focus($Target).ToInt64()
            uia_focus=$focus; roots=$roots
        })
    }
    function Find-OwnedTitleMenuItem([IntPtr]$Target,[string]$Label) {
        if (!(TitleMenuForeground $Target)) { return }
        $scope = [Windows.Automation.TreeScope]::Descendants
        $named = [Windows.Automation.PropertyCondition]::new(
            [Windows.Automation.AutomationElement]::NameProperty,$Label)
        foreach ($handle in TitleMenuRoots $Target) {
            $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
            if (!$root -or $root.Current.ProcessId -ne $process.Id) { continue }
            foreach ($item in $root.FindAll($scope,$named)) {
                $state = TitleMenuElementState $item
                if ($state -and $state.name -ceq $Label -and
                    $state.control -ceq 'ControlType.MenuItem' -and $state.runtime_id -and
                    !$state.offscreen -and $state.enabled -and $state.invoke) {
                    return [pscustomobject]@{ surface=$handle; item=$item; runtime_id=$state.runtime_id }
                }
            }
        }
    }
    function Invoke-PrivateTitleMenu([IntPtr]$Target) {
        $report.title_menu = [Collections.Generic.List[object]]::new()
        if (!(OwnsProcess $Target) -or !(TitleMenuForeground $Target)) {
            throw 'Private title-menu requires the exact foreground primary.'
        }
        TitleMenuSnapshot $Target 'before_aven_menu_click'
        try {
            if (Find-OwnedTitleMenuItem $Target 'New Tab') { throw 'The native Aven Menu was already open.' }
            Click-OwnedAvenMenu $Target
            TitleMenuSnapshot $Target 'after_aven_menu_click'
            $ordinary = Wait-Result 'owned ordinary Aven Menu items after the physical click' {
                $newTab = Find-OwnedTitleMenuItem $Target 'New Tab'
                $close = Find-OwnedTitleMenuItem $Target 'Close Window'
                if ($newTab -and $close) { [ordered]@{ new_tab=$newTab.runtime_id; close_window=$close.runtime_id } }
            }
            $report.title_menu_ordinary_positive = $ordinary
            $elapsed = [Diagnostics.Stopwatch]::StartNew()
            $periodic = [Collections.Generic.Queue[int]]::new()
            $periodic.Enqueue(300)
            $periodic.Enqueue(1200)
            $candidate = Wait-Result 'owned visible invokable New Private Window item' {
                if ($periodic.Count -and $elapsed.ElapsedMilliseconds -ge $periodic.Peek()) {
                    TitleMenuSnapshot $Target ("waiting_" + $periodic.Dequeue() + "ms")
                }
                Find-OwnedTitleMenuItem $Target 'New Private Window'
            }
            TitleMenuSnapshot $Target 'before_private_item_invoke'
            if (!(OwnsProcess $Target)) { throw 'The primary process identity changed before menu invocation.' }
            $current = Find-OwnedTitleMenuItem $Target 'New Private Window'
            if (!$current -or $current.surface -ne $candidate.surface -or $current.runtime_id -cne $candidate.runtime_id) {
                throw 'The exact owned New Private Window item changed before invocation.'
            }
            $report.title_menu_selected = [ordered]@{
                hwnd=$current.surface.ToInt64(); runtime_id=$current.runtime_id; exact_action='New Private Window'
            }
            $current.item.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            TitleMenuSnapshot $Target 'after_private_item_invoke'
        } catch {
            TitleMenuSnapshot $Target 'menu_failure_or_timeout'
            throw
        }
    }

    function Open-Private([bool]$Shortcut) {
        if ($Shortcut) {
            Send-OwnedKeys $main '^+n'
        } else {
            Invoke-PrivateTitleMenu $main
        }
        Wait-Result 'exact owned Private Browsing window' { Read-PrivateWindow }
    }
    function PrivateSubmitSnapshot([IntPtr]$Target,$Rows,[string]$Phase,[string]$PageRoute) {
        if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main) { return }
        try {
            $fieldControl = CommandField $Target
            $inputState = $null
            if ($fieldControl) {
                $inputState = TitleMenuElementState $fieldControl
                $value = $null
                if ($inputState -and $fieldControl.TryGetCurrentPattern($vp,[ref]$value)) {
                    $inputState.value = [string]$value.Current.Value
                }
            }
            $focused = [Windows.Automation.AutomationElement]::FocusedElement
            $focusState = if ($focused) { TitleMenuElementState $focused }
            $labels = [ordered]@{}
            foreach ($label in @('Search or enter a URL','Open URL','Cannot Open Address',
                                  'Could not open this private page.','New Tab','Downloads',
                                  'Back to Browser','Search Downloads','Close Downloads')) {
                $element = Element $Target $label
                if ($element) {
                    $labels[$label] = TitleMenuElementState $element
                    $bounds=$element.Current.BoundingRectangle
                    $labels[$label].bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height)
                }
            }
            $children = @(foreach ($child in [PrivateNative]::Children($Target)) {
                if (![PrivateNative]::Owned($child,$process.Id) -or [PrivateNative]::GetParent($child) -ne $Target) { continue }
                [ordered]@{ hwnd=$child.ToInt64(); class=[PrivateNative]::ClassName($child)
                    parent=$Target.ToInt64(); visible=[PrivateNative]::IsWindowVisible($child)
                    enabled=[PrivateNative]::IsWindowEnabled($child) }
            })
            $ownedPopups = @(foreach ($popup in [PrivateNative]::OwnedWindows($process.Id)) {
                if ($popup -eq $Target -or [PrivateNative]::GetWindow($popup,4) -ne $Target) { continue }
                [ordered]@{ hwnd=$popup.ToInt64(); class=[PrivateNative]::ClassName($popup)
                    root_owner=[PrivateNative]::GetAncestor($popup,3).ToInt64()
                    visible=[PrivateNative]::IsWindowVisible($popup); enabled=[PrivateNative]::IsWindowEnabled($popup) }
            })
            $Rows.Add([ordered]@{
                phase=$Phase; utc=[DateTime]::UtcNow.ToString('o')
                target=(WindowState $Target); foreground_qualified=[bool](OwnsForeground $Target)
                target_parent=[PrivateNative]::GetParent($Target).ToInt64()
                target_root=[PrivateNative]::GetAncestor($Target,2).ToInt64()
                target_root_owner=[PrivateNative]::GetAncestor($Target,3).ToInt64()
                focused=$focusState; edit=$inputState; labels=$labels
                children=$children; owned_popups=$ownedPopups
                private_requests=$fixture.Count($PageRoute)
                regular_requests=$fixture.Count('/regular-fixture')
            })
        } catch [Windows.Automation.ElementNotAvailableException] {
            $Rows.Add([ordered]@{ phase=$Phase; stale_uia=$true
                private_requests=$fixture.Count($PageRoute); regular_requests=$fixture.Count('/regular-fixture') })
        }
    }
    function Save-PrivateSubmitFailureCapture([IntPtr]$Target) {
        if (!$CaptureHelper) { return }
        $binary=Get-Item -LiteralPath $CaptureHelper -Force
        if ($binary.PSIsContainer -or $binary.LinkType -or
            ($binary.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-FileHash -LiteralPath $CaptureHelper).Hash -ine $CaptureHelperSha256 -or
            !(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
            [PrivateNative]::ClassName($Target) -cne 'WinUIDesktopWin32WindowClass') {
            throw 'Private submit capture lost its exact helper or private owner.'
        }
        $frame=TitleFooter-Frame $Target
        $focus=[PrivateNative]::Focus($Target)
        $stem='private-submit-failure-'+$report.private_submit.Count
        $bmp=Join-Path $fixtureProfileRoot ($stem+'.bmp');$png=Join-Path $run ($stem+'.png')
        if ((Test-Path -LiteralPath $bmp) -or (Test-Path -LiteralPath $png)) { throw 'Fresh private submit capture paths required.' }
        $arguments='{0} {1} "{2}" "{3}"' -f $Target.ToInt64(),$process.Id,$exe,$bmp
        $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,$arguments)
        $start.UseShellExecute=$false;$start.CreateNoWindow=$true
        $capture=[Diagnostics.Process]::Start($start)
        try {
            $capture.WaitForExit()
            if ($capture.ExitCode -ne 0 -or !(OwnsProcess $Target) -or
                !(TitleFooter-Frame $Target).Equals($frame) -or [PrivateNative]::Focus($Target) -ne $focus -or
                (Get-FileHash -LiteralPath $CaptureHelper).Hash -ine $CaptureHelperSha256) {
                throw 'Private submit WGC capture lost its exact owner, frame or focus.'
            }
        } finally { $capture.Dispose() }
        $visual=Get-Item -LiteralPath $bmp -Force
        if ($visual.PSIsContainer -or $visual.LinkType -or
            ($visual.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected private submit capture file.' }
        $image=[Drawing.Bitmap]::new($bmp)
        try {
            $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew)
            try { $image.Save($stream,[Drawing.Imaging.ImageFormat]::Png) } finally { $stream.Dispose() }
            @{artifact=($stem+'.png');sha256=(Get-FileHash -LiteralPath $png).Hash;hwnd=$Target.ToInt64();pid=$process.Id;
                width=$image.Width;height=$image.Height;helper_sha256=$CaptureHelperSha256;input_injected=$false}
        } finally { $image.Dispose() }
    }
    function Load-Private([IntPtr]$Target,[string]$PageRoute) {
        if (!$report.private_submit) { $report.private_submit = [Collections.Generic.List[object]]::new() }
        $samples = [Collections.Generic.List[object]]::new()
        $trace = [ordered]@{ hwnd=$Target.ToInt64(); path=$PageRoute; first_private_requests=$fixture.Count($PageRoute)
            observations=$samples; enter_sent=$false }
        $report.private_submit.Add($trace)
        try {
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'before_new_tab_click' -PageRoute $PageRoute
            Click-PrivateSidebar $Target 'New Tab'
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'after_new_tab_click' -PageRoute $PageRoute
            Wait-Result 'owned private New Tab command' {
                $field = CommandField $Target
                $field -and $field.Current.HasKeyboardFocus -and $field.Current.ProcessId -eq $process.Id -and (OwnsForeground $Target)
            } | Out-Null
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'native_new_tab_opened' -PageRoute $PageRoute
            $fieldControl = Wait-Result 'exact owned focused private command Edit' {
                $field = CommandField $Target
                if ($field -and $field.Current.HasKeyboardFocus -and $field.Current.IsEnabled -and
                    $field.Current.ProcessId -eq $process.Id -and (OwnsForeground $Target)) { $field }
            }
            $editId = $fieldControl.GetRuntimeId() -join ','
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'focused_before_value' -PageRoute $PageRoute
            $address = "http://127.0.0.1:$($fixture.Port)$PageRoute"
            $fieldControl.GetCurrentPattern($vp).SetValue($address)
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'after_set_value' -PageRoute $PageRoute
            $resolved = Wait-Result 'same focused Edit value and enabled private Open URL action' {
                $field = CommandField $Target
                if (!$field -or !$field.Current.HasKeyboardFocus -or
                    ($field.GetRuntimeId() -join ',') -cne $editId -or
                    $field.GetCurrentPattern($vp).Current.Value -cne $address -or !(OwnsForeground $Target)) { return }
                $button = Element $Target 'Open URL' -Invokable
                if ($button -and $button.Current.ProcessId -eq $process.Id -and
                    $button.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and
                    $button.Current.IsEnabled) { $button }
            }
            if ($fixture.Count($PageRoute) -ne $trace.first_private_requests) {
                throw 'The private URL was requested before the guarded Enter.'
            }
            $trace.command_edit_runtime_id = $editId
            $trace.enabled_result_runtime_id = $resolved.GetRuntimeId() -join ','
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'ready_before_enter' -PageRoute $PageRoute
            Send-OwnedKeys $Target '{ENTER}'
            $trace.enter_sent = $true
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'after_enter' -PageRoute $PageRoute
            $elapsed = [Diagnostics.Stopwatch]::StartNew()
            $markers = [Collections.Generic.Queue[int]]::new()
            $markers.Enqueue(400)
            $markers.Enqueue(2000)
            $child = Wait-Result 'live private Chromium child HWND' {
                if ($markers.Count -and $elapsed.ElapsedMilliseconds -ge $markers.Peek()) {
                    PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase ("waiting_child_" + $markers.Dequeue() + "ms") -PageRoute $PageRoute
                }
                BrowserChild $Target
            }
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'live_native_child' -PageRoute $PageRoute
            return $child
        } catch {
            $submitFailure=$_
            PrivateSubmitSnapshot -Target $Target -Rows $samples -Phase 'submit_failure_or_timeout' -PageRoute $PageRoute
            try { $trace.failure_capture=Save-PrivateSubmitFailureCapture $Target }
            catch { $trace.capture_error=$_.Exception.GetBaseException().GetType().Name }
            throw $submitFailure
        }
    }
    function Read-PrivateSidebarButton([IntPtr]$Target,[string]$ButtonLabel) {
        if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
            [PrivateNative]::ClassName($Target) -cne 'WinUIDesktopWin32WindowClass') { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
        if (!$root -or $root.Current.ProcessId -ne $process.Id) { return }
        $condition = [Windows.Automation.AndCondition]::new(
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$ButtonLabel),
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button))
        $matchedItems = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition) | Where-Object {
            $_.Current.ProcessId -eq $process.Id -and $_.Current.IsEnabled -and !$_.Current.IsOffscreen
        })
        if ($matchedItems.Count -ne 1) { return }
        $item = $matchedItems[0]
        $id = $item.GetRuntimeId() -join ','
        if ($id -and !$item.Current.BoundingRectangle.IsEmpty) {
            [pscustomobject]@{ item=$item; id=$id; bounds=$item.Current.BoundingRectangle; status=$item.Current.ItemStatus }
        }
    }
    function Test-SidebarPoint([IntPtr]$Target,[string]$ButtonLabel,$Button,[int]$X,[int]$Y,[IntPtr]$Site) {
        $at = [Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($X,$Y))
        if (!$at -or $at.Current.ProcessId -ne $process.Id) { return }
        $raw = [Windows.Automation.TreeWalker]::RawViewWalker
        for ($i = 0; $i -lt 8 -and $at -and $at.Current.ProcessId -eq $process.Id; $i++) {
            if (($at.GetRuntimeId() -join ',') -ceq $Button.id) { return 'exact_uia' }
            if ($at.Current.ControlType -eq [Windows.Automation.ControlType]::Button) { return }
            if ($i -eq 0 -and $at.Current.ControlType -eq [Windows.Automation.ControlType]::Pane -and
                [IntPtr]$at.Current.NativeWindowHandle -eq $Site) {
                $parent = $raw.GetParent($at)
                $owner = [Windows.Automation.AutomationElement]::FromHandle($Target)
                if (!$parent -or !$owner -or $parent.Current.ProcessId -ne $process.Id -or
                    ($parent.GetRuntimeId() -join ',') -cne ($owner.GetRuntimeId() -join ',')) { return }
                $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
                $buttons = [Windows.Automation.PropertyCondition]::new(
                    [Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button)
                $atPoint = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,$buttons) | Where-Object {
                    $_.Current.ProcessId -eq $process.Id -and !$_.Current.IsOffscreen -and
                        $_.Current.BoundingRectangle.Contains([double]$X,[double]$Y)
                })
                if ($atPoint.Count -eq 1 -and $atPoint[0].Current.Name -ceq $ButtonLabel -and
                    ($atPoint[0].GetRuntimeId() -join ',') -ceq $Button.id) { return 'exact_site_and_unique_button' }
                return
            }
            $at = $raw.GetParent($at)
        }
    }
    function Read-SidebarHitWindow([IntPtr]$Handle) {
        [ordered]@{
            hwnd=$Handle.ToInt64(); class=[PrivateNative]::ClassName($Handle)
            parent=[PrivateNative]::GetParent($Handle).ToInt64()
            root=[PrivateNative]::GetAncestor($Handle,2).ToInt64()
            root_owner=[PrivateNative]::GetAncestor($Handle,3).ToInt64()
            same_pid=[PrivateNative]::Owned($Handle,$process.Id)
            visible=[PrivateNative]::IsWindowVisible($Handle); enabled=[PrivateNative]::IsWindowEnabled($Handle)
        }
    }
    function Read-SidebarHitPoint([IntPtr]$Target,$Button,[int]$X,[int]$Y,[IntPtr]$Site,[IntPtr]$PageHit) {
        $proof = [ordered]@{
            physical_hit=(Read-SidebarHitWindow ([PrivateNative]::PhysicalHit($X,$Y)))
            site=(Read-SidebarHitWindow $Site); page_hit=(Read-SidebarHitWindow $PageHit)
            page_hit_as_powershell_boolean=[bool]$PageHit
            foreground=(Read-SidebarHitWindow ([PrivateNative]::GetForegroundWindow()))
            native_focus=(Read-SidebarHitWindow ([PrivateNative]::Focus($Target)))
            default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
        }
        try {
            $proof.button = TitleMenuElementState $Button.item
            $proof.button.bounds = [ordered]@{ x=$Button.bounds.X; y=$Button.bounds.Y
                width=$Button.bounds.Width; height=$Button.bounds.Height }
            $focused = [Windows.Automation.AutomationElement]::FocusedElement
            if ($focused) { $proof.uia_focus = TitleMenuElementState $focused }
            $point = [Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($X,$Y))
            $proof.uia_point_present = [bool]$point
            $proof.uia_point_same_pid = [bool]($point -and $point.Current.ProcessId -eq $process.Id)
            $raw = [Windows.Automation.TreeWalker]::RawViewWalker
            $proof.point_uia = @(for ($index = 0; $index -lt 5 -and $point; $index++) {
                if ($point.Current.ProcessId -ne $process.Id) { break }
                TitleMenuElementState $point
                $point = $raw.GetParent($point)
            })
        } catch [Windows.Automation.ElementNotAvailableException] {
            $proof.stale_uia = $true
        }
        $proof
    }
    function Click-PrivateSidebar([IntPtr]$Target,[string]$ButtonLabel) {
        $button = Wait-Result 'exact visible private sidebar Button' { Read-PrivateSidebarButton $Target $ButtonLabel }
        $settling = [ordered]@{ previous=$null }
        $laidOut = Wait-Result -Name 'same private sidebar Button at two consistent owned hit points' -Read {
            if ([PrivateNative]::GetForegroundWindow() -ne $Target -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
                throw "The private sidebar lost foreground while waiting for layout: $ButtonLabel"
            }
            $sample = Read-PrivateSidebarButton $Target $ButtonLabel
            if (!$sample -or $sample.id -cne $button.id -or $sample.bounds.Width -lt 16 -or $sample.bounds.Height -lt 10) {
                $settling.previous=$null
                return
            }
            $sampleX = [int][Math]::Floor($sample.bounds.Left + $sample.bounds.Width / 4)
            $sampleY = [int][Math]::Floor($sample.bounds.Top + $sample.bounds.Height / 2)
            $sampleSite = Read-FixtureIslandHit -Target $Target -X $sampleX -Y $sampleY
            $samplePage = [AvenPinnedInput]::PageHit($Target,$process.Id,$sampleX,$sampleY)
            $sampleProof = if ($sampleSite -ne [IntPtr]::Zero -and [PrivateNative]::GetParent($sampleSite) -eq $Target -and
                $samplePage -eq [IntPtr]::Zero) { Test-SidebarPoint -Target $Target -ButtonLabel $ButtonLabel -Button $sample -X $sampleX -Y $sampleY -Site $sampleSite }
            if (!$sampleProof) { $settling.previous=$null; return }
            $previous=$settling.previous
            $settling.previous=[pscustomobject]@{button=$sample;site=$sampleSite;proof=$sampleProof}
            if ($previous -and $previous.button.id -ceq $sample.id -and $previous.button.bounds.Equals($sample.bounds) -and
                $previous.site -eq $sampleSite -and $previous.proof -ceq $sampleProof) { $settling.previous }
        } -Seconds 2
        $button=$laidOut.button
        if ([PrivateNative]::GetForegroundWindow() -ne $Target -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
            $button.bounds.Width -lt 16 -or $button.bounds.Height -lt 10) {
            throw "The exact private sidebar Button has no safe foreground point: $ButtonLabel"
        }
        $x = [int][Math]::Floor($button.bounds.Left + $button.bounds.Width / 4)
        $y = [int][Math]::Floor($button.bounds.Top + $button.bounds.Height / 2)
        $site = (Read-FixtureIslandHit -Target $Target -X $x -Y $y)
        $pageHit = [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y)
        $witness = [ordered]@{ label=$ButtonLabel; hwnd=$Target.ToInt64(); site=$site.ToInt64()
            x=$x; y=$y; runtime_id=$button.id; sent=$false }
        $report.multi_tab.pointer.Add($witness)
        $witness.point_readback = Read-SidebarHitPoint -Target $Target -Button $button -X $x -Y $y -Site $site -PageHit $pageHit
        if ($site -eq [IntPtr]::Zero -or [PrivateNative]::GetParent($site) -ne $Target -or
            $pageHit -ne [IntPtr]::Zero) {
            throw "The private sidebar point did not hit its exact WinUI SiteBridge: $ButtonLabel"
        }
        $witness.proof = Test-SidebarPoint -Target $Target -ButtonLabel $ButtonLabel -Button $button -X $x -Y $y -Site $site
        if (!$witness.proof) { throw "UIA did not establish the exact private sidebar hit: $ButtonLabel" }
        if ($ButtonLabel -ceq 'New Tab') {
            $hoverRetirement = [ordered]@{ route='same-point preposition and hover retirement experiment'
                move_calls=0; attempts=0; stable_since_ms=$null; stable_ms=0 }
            $witness.hover_retirement = $hoverRetirement
            [AvenPinnedInput]::MoveOwnedPointer($Target,$process.Id,$x,$y,$false)
            $hoverRetirement.move_calls=1
            $hoverClock = [Diagnostics.Stopwatch]::StartNew()
            Wait-Result -Name 'same New Tab point and no owned Downloads peek for 300 ms' -Read {
                $stableSince=$hoverRetirement.stable_since_ms
                $hoverRetirement.stable_since_ms=$null
                $hoverRetirement.attempts++
                $sample=Read-PrivateSidebarButton $Target $ButtonLabel
                $sampleSite=Read-FixtureIslandHit -Target $Target -X $x -Y $y
                $samplePage=[AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y)
                $cursor=[PrivateNative]::PhysicalCursor()
                if (!$sample -or $sample.id -cne $button.id -or !$sample.bounds.Equals($button.bounds) -or
                    [PrivateNative]::GetForegroundWindow() -ne $Target -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    $sampleSite -ne $site -or [PrivateNative]::GetParent($sampleSite) -ne $Target -or
                    $samplePage.ToInt64() -ne 0 -or !$cursor -or $cursor[0] -ne $x -or $cursor[1] -ne $y -or
                    !(Test-SidebarPoint -Target $Target -ButtonLabel $ButtonLabel -Button $sample -X $x -Y $y -Site $site)) {
                    throw 'The same private New Tab point changed during the preposition experiment.'
                }
                $popups=@([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
                    [PrivateNative]::GetWindow($_,4) -eq $Target -and [PrivateNative]::IsWindowVisible($_) -and
                        [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'
                })
                $peek=Read-PrivateDownloadControl $Target 'Open Downloads Library' -WaitForNativeProvider -RequireCompletedQuery
                $hoverRetirement.last=[ordered]@{ runtime_id=$sample.id
                    bounds=@($sample.bounds.X,$sample.bounds.Y,$sample.bounds.Width,$sample.bounds.Height)
                    site=$sampleSite.ToInt64(); page_hit=$samplePage.ToInt64(); cursor=@($cursor[0],$cursor[1])
                    foreground_private=$true; default_input_desktop=$true; owned_popup_count=$popups.Count
                    peek_query_completed=[bool]($peek -and $peek.completed); peek_marker_count=$(if ($peek) { $peek.control_count }) }
                if ($popups.Count -or !$peek -or !$peek.completed -or $peek.control_count -ne 0) {
                    $hoverRetirement.stable_ms=0
                    return
                }
                if ($null -eq $stableSince) { $stableSince=$hoverClock.Elapsed.TotalMilliseconds }
                $hoverRetirement.stable_since_ms=$stableSince
                $hoverRetirement.stable_ms=$hoverClock.Elapsed.TotalMilliseconds-$stableSince
                if ($hoverRetirement.stable_ms -ge 300) { $true }
            } -Seconds 2 | Out-Null
        }
        $current = Read-PrivateSidebarButton $Target $ButtonLabel
        $finalGuard = [ordered]@{ sample_timing='original_final_guard_before_input'; first_failed_clause=$null
            expected_id=$button.id; expected_bounds=@($button.bounds.X,$button.bounds.Y,$button.bounds.Width,$button.bounds.Height)
            expected_site=$site.ToInt64(); current_present='UNOBSERVED'; current_id='UNOBSERVED'; current_bounds='UNOBSERVED'
            default_input_desktop='UNOBSERVED'; site='UNOBSERVED'; page_hit='UNOBSERVED'; proof='UNOBSERVED' }
        $witness.final_guard = $finalGuard
        do {
            $finalGuard.current_present = [bool]$current
            if (!$finalGuard.current_present) { $finalGuard.first_failed_clause='current_missing'; break }
            $finalGuard.current_id = $current.id
            if ($finalGuard.current_id -cne $button.id) { $finalGuard.first_failed_clause='id_changed'; break }
            $finalBounds = $current.bounds
            $finalGuard.current_bounds = @($finalBounds.X,$finalBounds.Y,$finalBounds.Width,$finalBounds.Height)
            if (!$finalBounds.Equals($button.bounds)) { $finalGuard.first_failed_clause='bounds_changed'; break }
            $finalGuard.default_input_desktop = [AvenPinnedInput]::IsDefaultInputDesktop()
            if (!$finalGuard.default_input_desktop) { $finalGuard.first_failed_clause='default_input_desktop'; break }
            $finalSite = Read-FixtureIslandHit -Target $Target -X $x -Y $y
            $finalGuard.site = $finalSite.ToInt64()
            if ($finalSite -ne $site) { $finalGuard.first_failed_clause='site_changed'; break }
            $finalPage = [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y)
            $finalGuard.page_hit = $finalPage.ToInt64()
            if ($finalPage -ne [IntPtr]::Zero) { $finalGuard.first_failed_clause='page_hit'; break }
            $finalGuard.proof = Test-SidebarPoint -Target $Target -ButtonLabel $ButtonLabel -Button $current -X $x -Y $y -Site $site
            if (!$finalGuard.proof) { $finalGuard.first_failed_clause='point_proof'; break }
        } while ($false)
        if ($finalGuard.first_failed_clause) {
            try {
                $guard=[ordered]@{sample_timing='after_original_guard_refused_before_input';current_present=[bool]$current;
                    expected_id=$button.id;expected_bounds=@($button.bounds.X,$button.bounds.Y,$button.bounds.Width,$button.bounds.Height)}
                $witness.second_guard=$guard
                $guard.id_matches=[bool]($current -and $current.id -ceq $button.id)
                $guard.bounds_match=[bool]($current -and $current.bounds.Equals($button.bounds))
                if($current){$guard.current_id=$current.id;$guard.current_bounds=@($current.bounds.X,$current.bounds.Y,$current.bounds.Width,$current.bounds.Height)}
                $guard.default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                $actualSite=Read-FixtureIslandHit -Target $Target -X $x -Y $y
                $actualPage=[AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y)
                $guard.site_matches=($actualSite -eq $site);$guard.site=Read-SidebarHitWindow $actualSite
                $guard.page_hit_clear=($actualPage -eq [IntPtr]::Zero);$guard.page_hit=Read-SidebarHitWindow $actualPage
                $guard.proof=if($current){Test-SidebarPoint -Target $Target -ButtonLabel $ButtonLabel -Button $current -X $x -Y $y -Site $site}else{$null}
                $guard.proof_present=[bool]$guard.proof
                $guard.foreground=Read-SidebarHitWindow ([PrivateNative]::GetForegroundWindow())
                $guard.native_focus=Read-SidebarHitWindow ([PrivateNative]::Focus($Target))
            } catch {$witness.second_guard_observation_error=$_.Exception.GetBaseException().GetType().Name}
            throw "The private sidebar Button changed before physical input: $ButtonLabel"
        }
        Click-FixtureIsland -Target $Target -Site $site -X $x -Y $y
        $witness.sent = $true
    }
    function Read-PrivateDocument([IntPtr]$Target,$Route) {
        if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
            [PrivateNative]::GetForegroundWindow() -ne $Target) { return }
        $viewport = BrowserChild $Target
        if ($null -eq $viewport -or ![PrivateNative]::IsWindowVisible($viewport)) { return }
        $document = $fixture.Data("/state/$($Route.key)-document")
        if ($document -notmatch '^[a-f0-9]{32}$' -or $fixture.Count($Route.path) -ne 1 -or
            !(Element $viewport ("Private document " + $document))) { return }
        $edit = Element $viewport $Route.edit -TextInput
        if (!$edit -or !$edit.Current.IsEnabled) { return }
        $focus = [PrivateNative]::Focus($Target)
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        $globalEdit = $focused -and $focused.Current.ProcessId -eq $process.Id -and
            $focused.Current.HasKeyboardFocus -and ($focused.GetRuntimeId() -join ',') -ceq ($edit.GetRuntimeId() -join ',')
        [pscustomobject]@{ edit=$edit; id=($edit.GetRuntimeId() -join ','); token=$document
            viewport=$viewport; focus=$focus; global_edit=[bool]$globalEdit
            renderer_focus=([PrivateNative]::ClassName($focus) -ceq 'Chrome_RenderWidgetHostHWND' -and
                [AvenPinnedInput]::Owner($focus) -eq $process.Id -and
                [AvenPinnedInput]::DirectChild($Target,$focus) -eq $viewport)
            value=[string]$edit.GetCurrentPattern($vp).Current.Value }
    }
    function Add-PrivatePageFocusSample([IntPtr]$Target,$Expected,$Route,$Witness,[string]$Phase,[long]$Elapsed) {
        $probe = [ordered]@{}
        foreach ($kind in @('pointerdown','pointerup','click','focusin','focusout')) {
            $path = "/state/$($Route.key)-focus-probe-$kind"
            $probe[$kind] = [ordered]@{ count=$fixture.Count($path); last=$fixture.Data($path) }
        }
        $focus = [PrivateNative]::Focus($Target)
        $child = [AvenPinnedInput]::DirectChild($Target,$focus)
        $sample = [ordered]@{
            phase=$Phase; elapsed_ms=$Elapsed; utc=[DateTime]::UtcNow.ToString('o')
            foreground=(Read-SidebarHitWindow ([PrivateNative]::GetForegroundWindow()))
            native_focus=(Read-SidebarHitWindow $focus)
            native_focus_direct_child=(Read-SidebarHitWindow $child)
            expected_viewport=(Read-SidebarHitWindow $Expected.viewport)
            document_token=$fixture.Data("/state/$($Route.key)-document")
            document_requests=$fixture.Count($Route.path); regular_requests=$fixture.Count('/regular-fixture')
            dom_events=$probe
        }
        try {
            if ([PrivateNative]::Owned($Target,$process.Id) -and
                [PrivateNative]::GetWindow($Target,4) -eq $main) {
                $viewport = BrowserChild $Target
                if ($null -ne $viewport) { $sample.current_viewport = Read-SidebarHitWindow $viewport }
                $global = [Windows.Automation.AutomationElement]::FocusedElement
                if ($global) {
                    $sample.global_uia_same_pid = $global.Current.ProcessId -eq $process.Id
                    $sample.global_uia = TitleMenuElementState $global
                }
                $edit = Element $Expected.viewport $Route.edit -TextInput
                if ($edit) {
                    $sample.local_edit = TitleMenuElementState $edit
                    $sample.local_edit_value = [string]$edit.GetCurrentPattern($vp).Current.Value
                }
                if ($Phase -ceq 'before_click') {
                    $bounds = $Expected.edit.Current.BoundingRectangle
                    $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
                    $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
                    $sample.click_point = [ordered]@{ x=$x; y=$y
                        physical_hit=(Read-SidebarHitWindow ([PrivateNative]::PhysicalHit($x,$y)))
                        page_hit=(Read-SidebarHitWindow ([AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y))) }
                }
            }
        } catch {
            $sample.read_error = $_.Exception.GetType().Name
        }
        $Witness.samples.Add($sample)
    }
    function Wait-PrivateSubmitKeyboardHandoff([IntPtr]$Target,$Route,$Expected) {
        $witness = [ordered]@{ title=$Route.title; hwnd=$Target.ToInt64(); token=$Expected.token
            expected_edit_id=$Expected.id; expected_edit_value=$Expected.value
            native_handoff=$false; tab_sent=$false; trusted_edit_focus=$false
            samples=[Collections.Generic.List[object]]::new() }
        $report.multi_tab.submit_keyboard_handoffs.Add($witness)
        $clock = [Diagnostics.Stopwatch]::StartNew()
        Add-PrivatePageFocusSample -Target $Target -Expected $Expected -Route $Route -Witness $witness -Phase 'before_private_page_input' -Elapsed 0
        try {
            $handoff = Wait-Result 'automatic focus on the committed selected private renderer' {
                $current = Read-PrivateDocument $Target $Route
                if (!$current -or !$current.renderer_focus -or $current.viewport -ne $Expected.viewport -or
                    $current.token -cne $Expected.token -or $current.id -cne $Expected.id -or
                    $current.value -cne $Expected.value -or !(Verify-PrivateRow -Target $Target -Route $Route -Selected $true) -or
                    [PrivateNative]::GetParent($current.focus) -ne $Expected.viewport -or
                    ![PrivateNative]::IsWindowVisible($current.focus) -or ![PrivateNative]::IsWindowEnabled($current.focus)) { return }
                $openPopup = @([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
                    $_ -ne $Target -and [PrivateNative]::GetWindow($_,4) -eq $Target -and [PrivateNative]::IsWindowVisible($_)
                })
                if (!$openPopup.Count) { $current }
            }
            foreach ($eventKind in 'pointerdown','pointerup','click') {
                if ($fixture.Count("/state/$($Route.key)-focus-probe-$eventKind")) {
                    throw 'The private renderer received pointer input before the measured keyboard handoff.'
                }
            }
            Add-PrivatePageFocusSample -Target $Target -Expected $Expected -Route $Route -Witness $witness -Phase 'automatic_renderer_before_any_page_input' -Elapsed $clock.ElapsedMilliseconds
            $witness.native_handoff = $true
            $witness.renderer_hwnd = $handoff.focus.ToInt64()
            $witness.row_runtime_id = $Route.row_id
            if (![AvenPinnedInput]::IsDefaultInputDesktop() -or [PrivateNative]::GetForegroundWindow() -ne $Target -or
                [PrivateNative]::Focus($Target) -ne $handoff.focus -or
                [PrivateNative]::GetParent($handoff.focus) -ne $Expected.viewport) {
                throw 'The exact selected renderer changed before the single guarded Tab.'
            }
            [AvenPinnedInput]::PressTab($Target,$process.Id,$handoff.focus,$false)
            $witness.tab_sent = $true
            $field = Wait-Result 'the first trusted Tab focuses the original private Edit' {
                $current = Read-PrivateDocument $Target $Route
                if ($current -and $current.viewport -eq $Expected.viewport -and
                    $current.token -ceq $Expected.token -and $current.id -ceq $Expected.id -and
                    $current.value -ceq $Expected.value -and $current.focus -eq $handoff.focus -and
                    $current.renderer_focus -and $current.global_edit -and (Verify-PrivateRow -Target $Target -Route $Route -Selected $true) -and
                    $fixture.Data("/state/$($Route.key)-focus-probe-focusin") -ceq "$($Expected.token)|true|true|true|true") { $current }
            }
            $witness.trusted_edit_focus = $true
            Add-PrivatePageFocusSample -Target $Target -Expected $Expected -Route $Route -Witness $witness -Phase 'after_trusted_first_tab' -Elapsed $clock.ElapsedMilliseconds
            return $field
        } catch {
            Add-PrivatePageFocusSample -Target $Target -Expected $Expected -Route $Route -Witness $witness -Phase 'submit_keyboard_handoff_failed' -Elapsed $clock.ElapsedMilliseconds
            throw
        }
    }
    function Verify-PrivateRow([IntPtr]$Target,$Route,[bool]$Selected) {
        $label = $Route.title
        if ($Selected) { $label += ', selected' }
        $row = Read-PrivateSidebarButton $Target $label
        if ($row -and $row.id -ceq $Route.row_id -and
            (($Selected -and $row.status -ceq 'Selected') -or (!$Selected -and !$row.status))) { $row }
    }
    function Read-RetainedPrivateDraft([IntPtr]$Target,$Route) {
        $row = Verify-PrivateRow -Target $Target -Route $Route -Selected $true
        $page = Read-PrivateDocument $Target $Route
        if ($row -and $page -and $page.token -ceq $Route.token -and $page.value -ceq $Route.letter) { $page }
    }
    function Confirm-FirstPrivatePageClick([IntPtr]$Target,$Route,$Native) {
        $events = @('pointerdown','pointerup','click')
        $proof = [ordered]@{ title=$Route.title; token=$Route.token; row_runtime_id=$Route.row_id
            edit_runtime_id=$Native.id; viewport=$Native.viewport.ToInt64(); renderer=$Native.focus.ToInt64()
            clicks=$false; events=[ordered]@{}; verified=$false }
        $report.multi_tab.first_page_clicks.Add($proof)
        $sameDraft = {
            $page = Read-RetainedPrivateDraft $Target $Route
            if ($page -and $page.viewport -eq $Native.viewport -and $page.focus -eq $Native.focus -and
                $page.id -ceq $Native.id -and $page.renderer_focus -and $page.global_edit -and
                $fixture.Count('/regular-fixture') -eq 1) { $page }
        }
        $page = & $sameDraft
        if (!$page -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'The same private document, draft and renderer must own the first physical page point.'
        }
        $bounds = $page.edit.Current.BoundingRectangle
        if ($bounds.IsEmpty -or $bounds.Width -lt 12 -or $bounds.Height -lt 8) {
            throw 'The original private Edit has no safe physical point.'
        }
        $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
        $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
        $hit = [PrivateNative]::PhysicalHit($x,$y)
        $pageHit = [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y)
        $proof.point = [ordered]@{ x=$x; y=$y; physical_hit=$hit.ToInt64(); page_hit=$pageHit.ToInt64() }
        [uint32]$ownerPid = 0
        [uint32]$thread = 0
        $gui = New-Object -TypeName 'PrivateNative+Gui'
        if (![PrivateNative]::ReadGui($Target,[ref]$thread,[ref]$ownerPid,[ref]$gui) -or $ownerPid -ne $process.Id -or
            $gui.active -ne $Target -or $gui.focus -ne $page.focus -or
            $gui.capture -ne [IntPtr]::Zero -or $gui.menu -ne [IntPtr]::Zero -or $gui.move -ne [IntPtr]::Zero -or
            $hit -ne $page.focus -or $pageHit -ne $page.viewport) {
            throw 'The exact Edit point does not belong to the focused private renderer.'
        }
        foreach ($eventKind in $events) {
            $path = "/state/$($Route.key)-focus-probe-$eventKind"
            $proof.events[$eventKind] = [ordered]@{ before=$fixture.Count($path); after=$null; last=$null }
            if ($proof.events[$eventKind].before -ne 0) {
                throw 'The selected document already received a page pointer event.'
            }
        }
        $current = & $sameDraft
        if (!$current -or !$current.edit.Current.BoundingRectangle.Equals($bounds) -or
            ![AvenPinnedInput]::IsDefaultInputDesktop() -or [PrivateNative]::PhysicalHit($x,$y) -ne $Native.focus -or
            [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y) -ne $Native.viewport) {
            throw 'The original Edit point changed before dispatch.'
        }
        [AvenPinnedInput]::ClickPage($Target,$process.Id,$Native.viewport,$x,$y)
        $proof.clicks = $true
        $null = Wait-Result 'the original private Edit receives one trusted physical click' {
            foreach ($eventKind in $events) {
                $path = "/state/$($Route.key)-focus-probe-$eventKind"
                $proof.events[$eventKind].after = $fixture.Count($path)
                $proof.events[$eventKind].last = $fixture.Data($path)
            }
            if (!(& $sameDraft)) { return }
            foreach ($eventKind in $events) {
                if ($proof.events[$eventKind].after -ne 1 -or
                    $proof.events[$eventKind].last -cne "$($Route.token)|true|true|true|true") { return }
            }
            $true
        }
        $proof.verified = $true
    }
    function Add-PrivateRowObservation([IntPtr]$Target,$Witness,[string]$Phase,[long]$Elapsed) {
        $sample = [ordered]@{ phase=$Phase; elapsed_ms=$Elapsed; foreground=([PrivateNative]::GetForegroundWindow() -eq $Target)
            regular_requests=$fixture.Count('/regular-fixture'); rows=@(); native=$null; global_uia=$null }
        try {
            if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or !$sample.foreground) { return }
            $viewport = BrowserChild $Target
            if (!$viewport) { $viewport = [IntPtr]::Zero }
            $sample.viewport = Read-SidebarHitWindow $viewport
            $focus = [PrivateNative]::Focus($Target)
            if ([PrivateNative]::Owned($focus,$process.Id)) {
                $sample.native = Read-SidebarHitWindow $focus
                $sample.native_direct_child = [AvenPinnedInput]::DirectChild($Target,$focus).ToInt64()
            }
            $focused = [Windows.Automation.AutomationElement]::FocusedElement
            if ($focused -and $focused.Current.ProcessId -eq $process.Id) { $sample.global_uia = TitleMenuElementState $focused }
            $sample.rows = @(foreach ($candidate in $routes) {
                $token = $fixture.Data("/state/$($candidate.key)-document")
                $row = [ordered]@{ title=$candidate.title; original_row_id=$candidate.row_id; original_token=$candidate.token
                    requests=$fixture.Count($candidate.path); served_token=$token
                    input_beacon=$fixture.Data("/state/$($candidate.key)-input"); original_marker_visible=$false
                    selected=$null; unselected=$null; visible_edit=$null }
                $selected = Read-PrivateSidebarButton $Target ($candidate.title + ', selected')
                $ordinary = Read-PrivateSidebarButton $Target $candidate.title
                if ($selected) {
                    $row.selected = [ordered]@{ id=$selected.id; status=$selected.status; has_focus=$selected.item.Current.HasKeyboardFocus }
                }
                if ($ordinary) {
                    $row.unselected = [ordered]@{ id=$ordinary.id; status=$ordinary.status; has_focus=$ordinary.item.Current.HasKeyboardFocus }
                }
                if ($viewport -ne [IntPtr]::Zero -and [PrivateNative]::IsWindowVisible($viewport)) {
                    $row.original_marker_visible = [bool](Element $viewport ("Private document " + $candidate.token))
                    $visible = Element $viewport $candidate.edit -TextInput
                    if ($visible -and $visible.Current.ProcessId -eq $process.Id) {
                        $row.visible_edit = TitleMenuElementState $visible
                        $row.visible_edit.value = [string]$visible.GetCurrentPattern($vp).Current.Value
                    }
                }
                $row
            })
        } catch {
            $sample.error = $_.Exception.GetType().Name
        } finally {
            $Witness.samples.Add($sample)
        }
    }

    function Select-PrivateTab([IntPtr]$Target,$Route) {
        if (!(Verify-PrivateRow -Target $Target -Route $Route -Selected $false)) { throw "The exact unselected private row is absent: $($Route.title)" }
        $rowWitness = [ordered]@{ requested=$Route.title; expected_row_id=$Route.row_id; expected_token=$Route.token
            expected_draft=$Route.letter; pointer_index=$report.multi_tab.pointer.Count
            prior_new_tab_clicks=@($report.multi_tab.pointer | Where-Object { $_.label -ceq 'New Tab' -and $_.sent }).Count
            samples=[Collections.Generic.List[object]]::new() }
        $report.multi_tab.row_selection_observations.Add($rowWitness)
        $rowClock = [Diagnostics.Stopwatch]::StartNew()
        Add-PrivateRowObservation -Target $Target -Witness $rowWitness -Phase 'before_click' -Elapsed $rowClock.ElapsedMilliseconds
        Click-PrivateSidebar $Target $Route.title
        Add-PrivateRowObservation -Target $Target -Witness $rowWitness -Phase 'after_click' -Elapsed $rowClock.ElapsedMilliseconds
        try {
            $page = Wait-Result 'same private document and native renderer focus after physical row selection' {
                $found = Read-RetainedPrivateDraft $Target $Route
                if ($found -and $found.renderer_focus) { $found }
            }
        } catch {
            Add-PrivateRowObservation -Target $Target -Witness $rowWitness -Phase 'strict_gate_failed' -Elapsed $rowClock.ElapsedMilliseconds
            throw
        }
        Add-PrivateRowObservation -Target $Target -Witness $rowWitness -Phase 'strict_gate_passed' -Elapsed $rowClock.ElapsedMilliseconds
        $report.multi_tab.selections.Add([ordered]@{ title=$Route.title; row_runtime_id=$Route.row_id
            token=$page.token; draft=$page.value; request_count=$fixture.Count($Route.path)
            viewport=$page.viewport.ToInt64(); renderer_focus=$page.focus.ToInt64()
            edit_runtime_id=$page.id; global_edit=$page.global_edit })
        return $page
    }
    function Read-MultiPrivatePrompt([IntPtr]$Target,[IntPtr]$Viewport) {
        if (!(OwnsForeground $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
            (BrowserChild $Target) -ne $Viewport -or [PrivateNative]::IsWindowVisible($Viewport)) { return }
        $stay = Element $Target 'Stay on Page' -Invokable
        $leave = Element $Target 'Leave Page' -Invokable
        if (!$stay -or !$leave -or !$stay.Current.IsEnabled -or !$leave.Current.IsEnabled -or
            $stay.Current.ProcessId -ne $process.Id -or $leave.Current.ProcessId -ne $process.Id -or
            $stay.Current.ControlType -ne [Windows.Automation.ControlType]::Button -or
            $leave.Current.ControlType -ne [Windows.Automation.ControlType]::Button -or
            !$stay.Current.HasKeyboardFocus) { return }
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        $stayId = $stay.GetRuntimeId() -join ','
        $leaveId = $leave.GetRuntimeId() -join ','
        $foreground = [PrivateNative]::GetForegroundWindow()
        $native = [AvenPinnedInput]::FocusedWindow($foreground)
        if (!$stayId -or !$leaveId -or !$focused -or $focused.Current.ProcessId -ne $process.Id -or
            !$focused.Current.HasKeyboardFocus -or ($focused.GetRuntimeId() -join ',') -cne $stayId -or
            ![PrivateNative]::Owned($native,$process.Id) -or
            ($native -ne $foreground -and [PrivateNative]::GetAncestor($native,2) -ne $foreground)) { return }
        [pscustomobject]@{ stay_id=$stayId; leave_id=$leaveId; leave=$leave; foreground=$foreground; native=$native }
    }
    function End-PrivatePrompt([IntPtr]$Target,[IntPtr]$Viewport,$SourceRoute,[string]$Action,[int]$ExpectedPrevious) {
        $tag = "/state/$($SourceRoute.key)-unload"
        $dialog = Wait-Result 'exact owned private prompt and original document unload entry' {
            $candidatePrompt = Read-MultiPrivatePrompt $Target $Viewport
            if ($candidatePrompt -and $fixture.Count($tag) -gt $ExpectedPrevious -and
                $fixture.Data($tag) -ceq $SourceRoute.token) { $candidatePrompt }
        }
        $current = Read-MultiPrivatePrompt $Target $Viewport
        if (!$current -or $current.stay_id -cne $dialog.stay_id -or $current.leave_id -cne $dialog.leave_id -or
            $current.foreground -ne $dialog.foreground -or $current.native -ne $dialog.native -or
            $fixture.Data($tag) -cne $SourceRoute.token -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'The exact private unload decision changed before action.'
        }
        $report.multi_tab.prompts.Add([ordered]@{ action=$Action; source=$SourceRoute.title; source_token=$SourceRoute.token
            hwnd=$Target.ToInt64(); foreground=$current.foreground.ToInt64(); focus=$current.native.ToInt64()
            stay_runtime_id=$current.stay_id; leave_runtime_id=$current.leave_id; source_unload_count=$fixture.Count($tag) })
        if ($Action -ceq 'escape') {
            [AvenPinnedInput]::PressEscape($current.foreground,$process.Id,$current.native)
        } elseif ($Action -ceq 'leave') {
            $current.leave.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
        } else { throw 'Unknown private unload fixture decision.' }
    }
    . (Join-Path $PSScriptRoot 'pinned_private_controls.ps1')
    $report.title_footer = [ordered]@{ input=[Collections.Generic.List[object]]::new() }
    $report.multi_tab = [ordered]@{ pointer=[Collections.Generic.List[object]]::new() }
    $report.downloads = [ordered]@{ phase='startup'; actions=[Collections.Generic.List[object]]::new() }
    $downloads = $report.downloads
    $downloads.panel_observations = [Collections.Generic.List[object]]::new()
    $vp = [Windows.Automation.ValuePattern]::Pattern

    function Read-DownloadPanelDiagnostic([string]$Step) {
        $snapshot = [ordered]@{ step=$Step; phase=$downloads.phase; utc=[DateTime]::UtcNow.ToString('o')
            ticks=[Diagnostics.Stopwatch]::GetTimestamp(); controls=@(); windows=@(); rows=@(); truncated=$false }
        $windows = [Collections.Generic.List[object]]::new()
        $controls = [Collections.Generic.List[object]]::new()
        $rows = [Collections.Generic.List[object]]::new()
        $closeIds = @{}
        try {
            if (!(OwnsProcess $main)) { $snapshot.status='owner_not_live'; return $snapshot }
            $foreground = [PrivateNative]::GetForegroundWindow()
            $snapshot.foreground_is_main = $foreground -eq $main
            $snapshot.foreground_is_owned_popup = Is-OwnedTitleMenuPopup $main $foreground
            $snapshot.foreground_owned = [PrivateNative]::Owned($foreground,$process.Id)
            $snapshot.foreground_hwnd = if ($snapshot.foreground_owned) { $foreground.ToInt64() }
            $snapshot.main_visible = [PrivateNative]::IsWindowVisible($main)
            $snapshot.main_enabled = [PrivateNative]::IsWindowEnabled($main)
            $snapshot.title_menu_foreground = [bool](TitleMenuForeground $main)
            $snapshot.default_input_desktop = [AvenPinnedInput]::IsDefaultInputDesktop()
            $focus = [PrivateNative]::Focus($main)
            $snapshot.native_focus_owned = [PrivateNative]::Owned($focus,$process.Id)
            if ($snapshot.native_focus_owned) {
                $snapshot.native_focus = $focus.ToInt64()
                $snapshot.native_focus_class = [PrivateNative]::ClassName($focus)
                $snapshot.native_focus_root_is_main = [PrivateNative]::GetAncestor($focus,2) -eq $main
            }
            $popups = @([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
                [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'
            })
            $snapshot.owned_popup_count = $popups.Count
            if ($popups.Count -gt 8) { $snapshot.truncated=$true; $popups=@($popups | Select-Object -First 8) }
            $labels = @('Downloads','Downloads, 1 in progress','Close Downloads','No recent downloads',
                'aven-complete.txt','Completed','Open Downloads Library')
            if ($Step -ceq 'pause_callback_or_resume_control_wait_failed') {
                $labels += @('Back to Browser','Search Downloads','Pause aven-slow.bin','Resume aven-slow.bin',
                    'Loading downloads…','Could not read downloads. Try searching again.',
                    'This download is unavailable. Try again after its profile finishes loading.')
            }
            foreach ($handle in (@($main) + $popups)) {
                $windows.Add([ordered]@{ hwnd=$handle.ToInt64(); is_main=($handle -eq $main)
                    visible=[PrivateNative]::IsWindowVisible($handle); enabled=[PrivateNative]::IsWindowEnabled($handle)
                    direct_owner_is_main=([PrivateNative]::GetWindow($handle,4) -eq $main)
                    root_owner_is_main=([PrivateNative]::GetAncestor($handle,3) -eq $main)
                    accepted_title_popup=[bool](Is-OwnedTitleMenuPopup $main $handle) })
                $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
                if ($Step -ceq 'pause_callback_or_resume_control_wait_failed') {
                    $rowCondition = [Windows.Automation.PropertyCondition]::new(
                        [Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button)
                    foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$rowCondition)) {
                        $state = $node.Current
                        if ($state.ProcessId -ne $process.Id -or
                            !($state.Name.StartsWith('aven-slow.bin, ',[StringComparison]::Ordinal) -or
                              $state.Name.StartsWith('aven-complete.txt, ',[StringComparison]::Ordinal))) { continue }
                        if ($rows.Count -ge 8) { $snapshot.truncated=$true; break }
                        $invoke = $null
                        $hasInvoke = $node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)
                        $rows.Add([ordered]@{ root=$handle.ToInt64(); name=$state.Name; id=($node.GetRuntimeId() -join ',')
                            process=$state.ProcessId; enabled=$state.IsEnabled; offscreen=$state.IsOffscreen
                            has_keyboard_focus=$state.HasKeyboardFocus; bounds_empty=$state.BoundingRectangle.IsEmpty
                            item_status=$state.ItemStatus; invoke=$hasInvoke })
                    }
                }
                foreach ($label in $labels) {
                    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$label)
                    foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)) {
                        if ($controls.Count -ge 64) { $snapshot.truncated=$true; break }
                        $state = $node.Current
                        if ($state.ProcessId -ne $process.Id) { continue }
                        $invoke = $null
                        $hasInvoke = $node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke)
                        $id = $node.GetRuntimeId() -join ','
                        $acceptedRoot = $handle -eq $main -or (Is-OwnedTitleMenuPopup $main $handle)
                        $eligibleClose = $snapshot.title_menu_foreground -and $snapshot.default_input_desktop -and
                            $acceptedRoot -and $state.Name -ceq 'Close Downloads' -and
                            $state.ControlType -eq [Windows.Automation.ControlType]::Button -and $state.IsEnabled -and
                            !$state.IsOffscreen -and $hasInvoke -and [bool]$id
                        if ($eligibleClose) { $closeIds[$id]=$true }
                        $controls.Add([ordered]@{ root=$handle.ToInt64(); queried_label=$label
                            name=$(if ($state.Name -cin $labels) { $state.Name } else { '<changed static label>' })
                            label_unchanged=($state.Name -ceq $label); id=$id; accepted_root=$acceptedRoot
                            process=$state.ProcessId; control_type=$state.ControlType.ProgrammaticName
                            enabled=$state.IsEnabled; offscreen=$state.IsOffscreen; bounds_empty=$state.BoundingRectangle.IsEmpty
                            has_keyboard_focus=$state.HasKeyboardFocus
                            invoke=$hasInvoke; eligible_close_control=$eligibleClose })
                    }
                }
            }
            $snapshot.windows = @($windows.ToArray())
            $snapshot.controls = @($controls.ToArray())
            $snapshot.rows = @($rows.ToArray())
            $snapshot.unique_eligible_close_ids = $closeIds.Count
            $snapshot.foreground_unchanged_after = [PrivateNative]::GetForegroundWindow() -eq $foreground
            $snapshot.status='owned_read_only_snapshot'
        } catch {
            $snapshot.status='snapshot_failed'; $snapshot.failure_type=$_.Exception.GetType().Name
            $snapshot.windows=@($windows.ToArray()); $snapshot.controls=@($controls.ToArray()); $snapshot.rows=@($rows.ToArray())
            $snapshot.unique_eligible_close_ids=$closeIds.Count
        }
        return $snapshot
    }

    function Read-DownloadControl([IntPtr]$Target,[string]$Label,[switch]$Button,[switch]$Row) {
        if (!(TitleMenuForeground $Target) -or ![AvenPinnedInput]::IsDefaultInputDesktop()) { return }
        $matchedItems = @{}
        $condition = if ($Row) {
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,
                [Windows.Automation.ControlType]::Button)
        } else { [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,$Label) }
        foreach ($handle in TitleMenuRoots $Target) {
            $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
            foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)) {
                $state = $node.Current
                if ($state.ProcessId -ne $process.Id -or !$state.IsEnabled -or $state.IsOffscreen) { continue }
                if ($Row) {
                    if (!$state.Name.StartsWith($Label+', ',[StringComparison]::Ordinal) -or
                        $state.Name.Length -le ($Label.Length+2)) { continue }
                } elseif ($state.Name -cne $Label) { continue }
                $invoke = $null
                if (($Button -or $Row) -and ($state.ControlType -ne [Windows.Automation.ControlType]::Button -or
                    !$node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invoke))) { continue }
                $id = $node.GetRuntimeId() -join ','
                if ($id) { $matchedItems[$id] = [pscustomobject]@{ id=$id; invoke=$invoke; owner=$handle; item=$node
                    name=$state.Name; detail=$(if ($Row) { $state.Name.Substring($Label.Length+2) }) } }
            }
        }
        if ($matchedItems.Count -eq 1) { $matchedItems.Values | Select-Object -First 1 }
    }

    function Invoke-DownloadControl([string]$Label) {
        if ($Label -clike 'Cancel *') {
            $filename = $Label.Substring(7)
            $row = Wait-Result 'exact running regular Library row' {
                $current = Read-DownloadControl $main $filename -Row
                if ($current -and $current.detail -cnotlike ('Paused '+[char]0x00B7+' *') -and
                    (Read-DownloadControl $main ('Pause '+$filename) -Button)) { $current }
            }
            $row.item.SetFocus()
            [AvenPinnedInput]::PressContextMenu($main,$process.Id,[PrivateNative]::Focus($main))
            $menu = Wait-Result 'Cancel Download menu item' { Element $main 'Cancel Download' -Invokable }
            $menu.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            return
        }
        $button = Wait-Result "the exact enabled native Downloads control $Label" { Read-DownloadControl $main $Label -Button }
        $fresh = Read-DownloadControl $main $Label -Button
        if (!(OwnsProcess $main) -or !$fresh -or $fresh.id -cne $button.id -or $fresh.owner -ne $button.owner -or
            !(TitleMenuForeground $main) -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw "The exact owned Downloads control changed before activation: $Label"
        }
        $action = [ordered]@{ label=$Label; id=$fresh.id; owner=$fresh.owner.ToInt64(); observed_name=$fresh.name
            utc=[DateTime]::UtcNow.ToString('o'); ticks=[Diagnostics.Stopwatch]::GetTimestamp(); uia_invoke_returned=$false }
        $downloads.actions.Add($action)
        $fresh.invoke.Invoke()
        $action.uia_invoke_returned=$true
    }

    function Open-DownloadPanel([string]$Label) {
        $downloads.panel_observations.Add((Read-DownloadPanelDiagnostic 'before_footer_click'))
        TitleFooter-Click $main $Label { param($bounds) $bounds.Width -gt 8 -and $bounds.Height -gt 8 }
        try {
            $openedClose = Wait-Result 'native Downloads drawer Back control' { Read-DownloadControl $main 'Back to Browser' -Button }
            $downloads.panel_observations.Add([ordered]@{ step='open_close_control_admitted'; phase=$downloads.phase
                utc=[DateTime]::UtcNow.ToString('o'); ticks=[Diagnostics.Stopwatch]::GetTimestamp()
                close_id=$openedClose.id; root=$openedClose.owner.ToInt64() })
        } catch {
            $downloads.panel_observations.Add((Read-DownloadPanelDiagnostic 'open_wait_timeout'))
            throw
        }
    }

    function Close-DownloadPanel {
        try { Invoke-DownloadControl 'Back to Browser' }
        catch {
            $cause = $_.Exception.Message
            $snapshot = Read-DownloadPanelDiagnostic 'close_control_lookup_or_admission_failure'
            $snapshot.failure_category = if ($cause -ceq 'Timed out waiting for the exact enabled native Downloads control Back to Browser.') {
                'strict_close_lookup_timeout'
            } elseif ($cause -ceq 'The exact owned Downloads control changed before activation: Back to Browser') {
                'strict_close_admission_changed'
            } else { 'other_close_activation_failure' }
            $downloads.panel_observations.Add($snapshot)
            throw
        }
        $downloads.panel_observations.Add([ordered]@{ step='close_invoked'; phase=$downloads.phase
            utc=[DateTime]::UtcNow.ToString('o'); ticks=[Diagnostics.Stopwatch]::GetTimestamp() })
        try {
            Wait-Result 'owned drawer dismissed and primary returned' {
                [PrivateNative]::GetForegroundWindow() -eq $main -and !(Read-DownloadControl $main 'Back to Browser' -Button)
            } | Out-Null
            $downloads.panel_observations.Add([ordered]@{ step='close_retirement_admitted'; phase=$downloads.phase
                utc=[DateTime]::UtcNow.ToString('o'); ticks=[Diagnostics.Stopwatch]::GetTimestamp() })
        } catch {
            $downloads.panel_observations.Add((Read-DownloadPanelDiagnostic 'close_retirement_wait_failure'))
            throw
        }
    }

    function Read-DownloadLink([IntPtr]$Target,[IntPtr]$Viewport,[string]$Label) {
        if ([PrivateNative]::GetForegroundWindow() -ne $Target -or (BrowserChild $Target) -ne $Viewport -or
            ![PrivateNative]::IsWindowVisible($Viewport) -or ![PrivateNative]::IsWindowEnabled($Viewport)) { return }
        $item = Element $Viewport $Label
        if ($item -and $item.Current.ProcessId -eq $process.Id -and $item.Current.IsEnabled -and
            !$item.Current.IsOffscreen -and $item.Current.ControlType -eq [Windows.Automation.ControlType]::Hyperlink) {
            [pscustomobject]@{ id=($item.GetRuntimeId() -join ','); bounds=$item.Current.BoundingRectangle }
        }
    }

    function Click-DownloadLink([IntPtr]$Target,[IntPtr]$Viewport,[string]$Label) {
        $link = Wait-Result "live Chromium fixture hyperlink $Label" { Read-DownloadLink -Target $Target -Viewport $Viewport -Label $Label }
        $x = [int][Math]::Floor($link.bounds.Left+$link.bounds.Width/2)
        $y = [int][Math]::Floor($link.bounds.Top+$link.bounds.Height/2)
        $privatePoint=$null
        if ($Label -cin @('Private download fixture','Private slow download fixture','Private image download fixture','Private audio download fixture') -and
            $Target -eq $session.target -and $Viewport -eq $session.viewport) {
            $role=@{'Private download fixture'='attachment';'Private slow download fixture'='attachmentSlow';
                'Private image download fixture'='attachmentPng';'Private audio download fixture'='attachmentAudio'}[$Label]
            $privatePoint=Wait-Result 'one exact visible private anchor fragment point' {
                Read-PrivateDownloadClickablePoint $session $link $role
            }
            $x=$privatePoint.x; $y=$privatePoint.y
        }
        $observePrivateLink=$downloads.phase -ceq 'private_completed' -and $Label -ceq 'Private download fixture' -and
            $Target -eq $session.target -and $Viewport -eq $session.viewport
        if ($observePrivateLink) { Start-PrivateLinkPointerObservation $session $link $x $y }
        $hit = [PrivateNative]::PhysicalHit($x,$y)
        $fresh = Read-DownloadLink -Target $Target -Viewport $Viewport -Label $Label
        if (!(OwnsProcess $Target) -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or !$fresh -or !$link.id -or
            $link.bounds.IsEmpty -or $fresh.id -cne $link.id -or !$link.bounds.Equals($fresh.bounds) -or
            [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y) -ne $Viewport -or
            [PrivateNative]::GetParent($hit) -ne $Viewport -or
            ![PrivateNative]::Owned($hit,$process.Id) -or [PrivateNative]::ClassName($hit) -cne 'Chrome_RenderWidgetHostHWND') {
            throw "Exact input ownership or physical renderer hit changed before $Label."
        }
        if ($privatePoint) {
            $latestPoint=Read-PrivateDownloadClickablePoint $session $fresh $role
            if (!$latestPoint -or $latestPoint.x -ne $x -or $latestPoint.y -ne $y -or
                $latestPoint.geometry -cne $privatePoint.geometry) { throw 'The exact private anchor fragment changed before input.' }
        }
        $proof = [ordered]@{ label=$Label; id=$link.id; viewport=$Viewport.ToInt64(); leaf=$hit.ToInt64(); sent=$false }
        if ($privatePoint) { $proof.clickable_point=$privatePoint }
        if ($privatePoint) {
            $proof.pointer_events_before = [ordered]@{}
            foreach ($eventKind in @('pointerdown','pointerup','click')) {
                $proof.pointer_events_before[$eventKind] = $fixture.Count('/state'+$session.route+'-pointer-'+$eventKind)
            }
            $downloads.private_pointer_action = $proof
        }
        $downloads.actions.Add($proof)
        [AvenPinnedInput]::ClickPage($Target,$process.Id,$Viewport,$x,$y)
        $proof.sent = $true
        if ($observePrivateLink) { Add-PrivateLinkPointerSample $session 'immediately_after_original_click' }
    }

    function Read-DownloadFiles {
        $root = Get-Item -LiteralPath $downloadDirectory -Force
        if ($root.Attributes -band [IO.FileAttributes]::ReparsePoint) { throw 'Disposable Downloads root became a reparse point.' }
        foreach ($file in Get-ChildItem -LiteralPath $downloadDirectory -Force) {
            if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                throw 'Expected only directly owned files under the disposable Downloads root.'
            }
            $file
        }
    }

    $main = Wait-Result -Name 'original owned ordinary Aven HWND' -Read {
        foreach ($handle in [PrivateNative]::OwnedWindows($process.Id)) {
            if ([PrivateNative]::GetWindow($handle,4) -eq [IntPtr]::Zero -and [PrivateNative]::IsWindowVisible($handle) -and
                [PrivateNative]::Title($handle) -ceq 'Aven' -and (OwnsProcess $handle)) { return $handle }
        }
    } -Seconds $StartupSeconds
    Wait-Result 'exact primary foreground' { [PrivateNative]::GetForegroundWindow() -eq $main } | Out-Null
    $regularChild = Wait-Result 'live primary Chromium viewport' { BrowserChild $main }
    $ordinary = Wait-Result 'exact live regular fixture Edit' { Element $regularChild 'Regular fixture draft' -TextInput }
    $ordinaryId = $ordinary.GetRuntimeId() -join ','
    Wait-Result 'fresh isolated regular cookie, storage, and one document' {
        $fixture.Count('/regular-fixture') -eq 1 -and $fixture.Data('/state/regular') -ceq 'none|none' -and
            $fixture.Data('/state/regular-current') -ceq 'regular|regular'
    } | Out-Null
    $downloads.profile_id = $profileId
    $downloads.primary_viewport_hwnd = $regularChild.ToInt64()
    $downloads.regular_edit_id = $ordinaryId

    $downloads.phase = 'empty'
    Open-DownloadPanel 'Downloads'
    Wait-Result 'empty native session Downloads list' { Read-DownloadControl $main 'No Downloads Yet' } | Out-Null
    Close-DownloadPanel

    $downloads.phase = 'completed'
    Click-DownloadLink -Target $main -Viewport $regularChild -Label 'Download complete fixture'
    $file = Wait-Result 'genuine completed loopback file' {
        if ($fixture.Count('/attachment-complete') -eq 1 -and $fixture.Data('/state/download-complete') -ceq 'true') {
            Read-DownloadFiles | Where-Object Name -ceq 'aven-complete.txt'
        }
    }
    $expected = [Text.Encoding]::ASCII.GetBytes("Aven local download witness`n")
    $actual = [IO.File]::ReadAllBytes($file.FullName)
    if ([Convert]::ToBase64String($actual) -cne [Convert]::ToBase64String($expected)) { throw 'Transfer bytes differ from the exact test payload.' }
    $downloads.completed = [ordered]@{ filename=$file.Name; size=$file.Length; sha256=(Get-FileHash -LiteralPath $file.FullName).Hash
        request_count=$fixture.Count('/attachment-complete'); trusted=$true }
    Open-DownloadPanel 'Downloads'
    Wait-Result 'native completed filename and state' {
        $row = Read-DownloadControl $main 'aven-complete.txt' -Row
        if ($row -and (Read-DownloadControl $main 'Show aven-complete.txt in File Explorer' -Button)) { $row }
    } | Out-Null
    $downloads.regular_library=[ordered]@{expected='Library';owner=$main.ToInt64()}
    $regularLibrary = Wait-Result 'owned regular Downloads Library capability' {
        Read-DownloadControl $main 'Back to Browser' -Button
    }
    $downloads.regular_library.popup=$regularLibrary.owner.ToInt64()
    $downloads.regular_library.runtime_id=$regularLibrary.id
    Close-DownloadPanel

    $downloads.chooser_observations = [Collections.Generic.List[object]]::new()

    $downloads.native_user32_path = [AvenPrivateDownloadApis]::ModulePath()
    if ($downloads.native_user32_path -ine (Join-Path $env:SystemRoot 'System32\user32.dll')) {
        throw 'The public USER32 API witness is not the native System32 module.'
    }
    $downloads.public_user32 = [ordered]@{}
    foreach ($name in @('GetForegroundWindow','GetParent','IsWindowEnabled','IsWindowVisible')) {
        $downloads.public_user32[$name] = [AvenPrivateDownloadApis]::Available($name)
        if (!$downloads.public_user32[$name]) { throw "The exact public USER32 entry is unavailable: $name" }
    }

    function Invoke-PrivateDownloadControl([IntPtr]$Target,[string]$Label) {
        if ($Label -clike 'Cancel *') {
            $filename = $Label.Substring(7)
            $row = Wait-Result 'exact running private Library row' { Read-PrivateDownloadControl $Target ($filename+', Downloading') -Button }
            $row.item.SetFocus()
            [AvenPinnedInput]::PressContextMenu($Target,$process.Id,[PrivateNative]::Focus($Target))
            $menu = Wait-Result 'private Cancel Download menu item' { Read-PrivateDownloadControl $Target 'Cancel Download' -Invokable }
            $menu.invoke.Invoke()
            return
        }
        $first = Wait-Result "exact private Downloads action $Label" { Read-PrivateDownloadControl $Target $Label -Button }
        $current = Read-PrivateDownloadControl $Target $Label -Button
        if (!$current -or $current.id -cne $first.id -or $current.owner -ne $first.owner) {
            throw 'The exact private Downloads action changed.'
        }
        $downloads.actions.Add([ordered]@{ action=$Label; owner=$Target.ToInt64(); popup=$current.owner.ToInt64()
            runtime_id=$current.id; method='owned UIA InvokePattern' })
        $current.invoke.Invoke()
    }

    function Assert-PrivateBrowserChromeHidden([IntPtr]$Target) {
        if (!(OwnsProcess $Target) -or [PrivateNative]::GetForegroundWindow() -ne $Target -or
            !(Read-PrivateDownloadControl $Target 'Back to Browser' -Button)) {
            throw 'The exact private drawer owner is unavailable for the hidden-browser check.'
        }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
        $painted = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,
            [Windows.Automation.Condition]::TrueCondition) | Where-Object {
            $state = $_.Current
            $state.ProcessId -eq $process.Id -and !$state.IsOffscreen -and
                !$state.BoundingRectangle.IsEmpty -and
                ($state.Name -cin @('Private tabs','Private tab','New Tab',
                    'Cookies and browsing activity are cleared when this window closes.') -or
                 $state.Name -clike 'Private *, selected')
        })
        if ($painted.Count) {
            throw 'Private sidebar or empty-browser content remained exposed beneath the Library.'
        }
    }

    function Open-PrivateDownloadPanel([IntPtr]$Target,[string]$Label='Downloads') {
        Click-PrivateSidebar $Target $Label
        Wait-Result 'exact private Downloads drawer, search and Media rail' {
            $back=Read-PrivateDownloadControl $Target 'Back to Browser' -Button -WaitForNativeProvider
            if (!$back) { return }
            $search=Read-PrivateDownloadControl $Target 'Search Downloads' -WaitForNativeProvider
            $media=Read-PrivateDownloadControl $Target 'Media' -Button -WaitForNativeProvider
            if ($search -and $media) { $back }
        } | Out-Null
        Assert-PrivateBrowserChromeHidden $Target
    }

    function Close-PrivateDownloadPanel([IntPtr]$Target) {
        Invoke-PrivateDownloadControl $Target 'Back to Browser'
        Wait-Result 'same private foreground after drawer dismissal' {
            [PrivateNative]::GetForegroundWindow() -eq $Target -and
                !(Read-PrivateDownloadControl $Target 'Back to Browser' -Button)
        } | Out-Null
    }

    function Assert-RegularDownloadIsolation {
        $changed = (Get-FileHash -LiteralPath $workspace).Hash -cne $workspaceBefore -or
            (BrowserChild $main) -ne $regularChild -or $fixture.Count('/regular-fixture') -ne 1 -or
            @(Read-DownloadFiles | Where-Object Name -ne 'aven-complete.txt').Count -ne 0
        $editRead=$false; $isolationEdit=$null
        if (!$changed) {
            $editRead=$true; $isolationEdit=Element $regularChild 'Regular fixture draft' -TextInput
            $changed = !$isolationEdit -or ($isolationEdit.GetRuntimeId() -join ',') -cne $ordinaryId
        }
        if ($changed) {
            $snapshot=[ordered]@{phase='after_original_regular_isolation_refusal'; expected_viewport=$regularChild.ToInt64()
                expected_edit_id=$ordinaryId; original_edit_read=$editRead
                original_edit_present=$(if($editRead){[bool]$isolationEdit}else{'UNOBSERVED'})
                windows=@(); controls=@(); popups=@(); truncated=$false}
            $downloads.regular_isolation_refusal=$snapshot
            $snapshot.process=[ordered]@{pid=$process.Id;observed_utc=[DateTime]::UtcNow.ToString('o')}
            try {
                $process.Refresh();$snapshot.process.has_exited=$process.HasExited
                if($snapshot.process.has_exited){
                    $snapshot.process.exit_code=$process.ExitCode
                    $snapshot.process.exit_code_hex=([BitConverter]::ToUInt32([BitConverter]::GetBytes([int]$process.ExitCode),0)).ToString('X8')
                    $snapshot.process.exit_utc=$process.ExitTime.ToUniversalTime().ToString('o')
                }
            }catch{$snapshot.process.observation_error=$_.Exception.GetBaseException().GetType().Name}
            $snapshot.chromium_log=Read-PrivateDownloadLog $privateDownloadLog 'regular_isolation_refusal' -FailureContext
            try {
                $snapshot.foreground=Read-PrivatePointerWindow ([PrivateNative]::GetForegroundWindow())
                $snapshot.native_focus=Read-PrivatePointerWindow ([PrivateNative]::Focus($main))
                $snapshot.default_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                $snapshot.workspace_hash_after_refusal=(Get-FileHash -LiteralPath $workspace).Hash
                $snapshot.regular_requests_after_refusal=$fixture.Count('/regular-fixture')
                $handles=@($main,$regularChild)+@([PrivateNative]::Children($regularChild) | Where-Object {
                    [PrivateNative]::Owned($_,$process.Id) -and [PrivateNative]::ClassName($_) -ceq 'Chrome_RenderWidgetHostHWND'
                } | Select-Object -First 4)
                foreach($handle in $handles){
                    $row=Read-PrivatePointerWindow $handle
                    if($row.same_pid){$row.bounds=[PrivateNative]::PhysicalFrame($handle)}
                    $snapshot.windows+=$row
                }
                $snapshot.popups=@([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
                    $_ -ne $main -and [PrivateNative]::GetWindow($_,4) -eq $main -and [PrivateNative]::IsWindowVisible($_)
                } | Select-Object -First 8 | ForEach-Object {Read-PrivatePointerWindow $_})
                $condition=[Windows.Automation.OrCondition]::new(
                    [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Edit),
                    [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Document))
                $ids=[Collections.Generic.HashSet[string]]::new([StringComparer]::Ordinal)
                foreach($handle in $handles){
                    if(![PrivateNative]::Owned($handle,$process.Id)){continue}
                    $root=[Windows.Automation.AutomationElement]::FromHandle($handle)
                    foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)){
                        $state=$node.Current;$id=$node.GetRuntimeId() -join ','
                        if($state.ProcessId -ne $process.Id -or !$id -or !$ids.Add($id)){continue}
                        if($snapshot.controls.Count -ge 12){$snapshot.truncated=$true;break}
                        $snapshot.controls+=[ordered]@{name=$state.Name;type=$state.ControlType.ProgrammaticName;id=$id
                            offscreen=$state.IsOffscreen;enabled=$state.IsEnabled;bounds=$state.BoundingRectangle}
                    }
                }
            }catch{$snapshot.observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {TitleFooter-Capture $main $regularChild 'regular';$snapshot.capture=$report.title_footer.regular_screenshot}
            catch{$snapshot.capture_error=$_.Exception.GetBaseException().GetType().Name}
            throw 'Private Downloads changed the ordinary Workspace, document, renderer or destination.'
        }
    }

    function Open-PrivateDownloadSession([string]$Route,[string]$Label) {
        $target = Open-Private $true
        Open-PrivateDownloadPanel $target
        Assert-PrivateBrowserChromeHidden $target
        Close-PrivateDownloadPanel $target
        Wait-Result 'same empty private browser returns after Library' {
            Element $target 'Search or enter a URL' -Invokable
        } | Out-Null
        $viewport = Load-Private $target $Route
        $token = Wait-Result 'fresh same-generation private document and isolated storage' {
            $seen = $fixture.Data('/state' + $Route + '-document')
            if ($seen -cmatch '^[a-f0-9]{32}$' -and $fixture.Count($Route) -eq 1 -and
                $fixture.Data('/state' + $Route) -ceq 'none|none' -and
                $fixture.Data('/state' + $Route + '-current') -ceq 'private|private' -and
                $fixture.Data('/state/regular-current') -ceq 'regular|regular') { $seen }
        }
        $edit = Element $viewport $Label -TextInput
        $initialEditValue = $null
        if ($edit) { $initialEditValue = $edit.GetCurrentPattern($vp).Current.Value }
        if (!$edit -or $initialEditValue -cne '') {
            try {
                $downloads.initial_edit_guard_failure = [ordered]@{
                    route=$Route; label=$Label; target=$target.ToInt64(); viewport=$viewport.ToInt64(); token=$token
                    edit_present=[bool]$edit; value=$initialEditValue
                }
                if ((OwnsProcess $target) -and [PrivateNative]::Owned($viewport,$process.Id) -and
                    [PrivateNative]::GetWindow($target,4) -eq $main -and (BrowserChild $target) -eq $viewport) {
                    $downloads.initial_edit_guard_failure.native_after_guard = [ordered]@{
                        target=(WindowState $target); viewport=(WindowState $viewport)
                    }
                    TitleFooter-Capture $target $viewport 'private'
                }
            } catch {
                try { $downloads.initial_edit_guard_observation_error = $_.Exception.GetType().FullName }
                catch { Write-Warning 'Could not record the initial edit observation failure.' -WarningAction Continue }
            }
            throw 'The exact initial private Edit changed before Downloads.'
        }
        $state = [pscustomobject]@{ target=$target; viewport=$viewport; token=$token; route=$Route; label=$Label
            edit_id=($edit.GetRuntimeId() -join ',') }
        if ($Route -ceq '/private-a') {
            # The private sidebar wraps its footer. Mounting the hover panel on the
            # inner grid used to disable both Library sections before any transfer.
            Wait-Result 'private sidebar ready before shortcut' {
                [PrivateNative]::GetForegroundWindow() -eq $target -and
                    (Element $target 'Downloads' -Invokable)
            } | Out-Null
            Send-OwnedKeys $target '^+j'
            Wait-Result 'empty private Downloads opens from the keyboard' {
                (Read-PrivateDownloadControl $target 'Search Downloads' -WaitForNativeProvider) -and
                    (Read-PrivateDownloadControl $target 'No Downloads Yet')
            } | Out-Null
            Assert-PrivateBrowserChromeHidden $target
            Invoke-PrivateDownloadControl $target 'Media'
            Wait-Result 'private Media keeps clipboard history unavailable' {
                (Read-PrivateDownloadControl $target 'Search Media & Clipboard') -and
                    (Read-PrivateDownloadControl $target 'Clipboard history is unavailable in private windows.')
            } | Out-Null
            Close-PrivateDownloadPanel $target
            Wait-Result 'private footer returns after keyboard entry' {
                $footer = Element $target 'Downloads' -Invokable
                $footer -and $footer.Current.IsEnabled -and (Element $viewport $Label -TextInput)
            } | Out-Null
            Assert-PrivateDownloadDocument $state
            $report.checks.Add('private_library_before_first_transfer')
        }
        Open-PrivateDownloadPanel $target
        Wait-Result 'new private session has no previous download rows' {
            Read-PrivateDownloadControl $target 'No Downloads Yet'
        } | Out-Null
        Close-PrivateDownloadPanel $target
        return $state
    }

    function Assert-PrivateDownloadDocument($Session) {
        $edit = Element $Session.viewport $Session.label -TextInput
        if (!(OwnsProcess $Session.target) -or (BrowserChild $Session.target) -ne $Session.viewport -or
            [PrivateNative]::GetWindow($Session.target,4) -ne $main -or !$edit -or
            ($edit.GetRuntimeId() -join ',') -cne $Session.edit_id -or $edit.GetCurrentPattern($vp).Current.Value -cne '' -or
            $fixture.Data('/state' + $Session.route + '-document') -cne $Session.token -or
            $fixture.Count($Session.route) -ne 1) {
            throw 'Private Downloads lost the original generation, document, native renderer or Edit.'
        }
    }

    function Close-PrivateDownloadSession($Session) {
        Assert-PrivateDownloadDocument $Session
        PrivateClose $Session.target
        Wait-Result 'private generation and viewport retire to the original ordinary window' {
            ![PrivateNative]::IsWindow($Session.target) -and ![PrivateNative]::IsWindow($Session.viewport) -and
                [PrivateNative]::GetForegroundWindow() -eq $main
        } | Out-Null
        Assert-RegularDownloadIsolation
    }

    function Read-PrivateSaveOwnedFiles([string]$CompleteDirectory, [string]$ExpectedFile) {
        $snapshot = [ordered]@{ status='scope_not_admitted'; utc=[DateTime]::UtcNow.ToString('o'); directories=@() }
        try {
            $profileInfo = Get-Item -LiteralPath $fixtureProfileRoot -Force
            $tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
            if (!$profileInfo.PSIsContainer -or ($profileInfo.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                $profileInfo.Name -cne 'profile' -or $profileInfo.Parent.FullName -ine $mediaRoot -or
                ($profileInfo.Parent.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                $profileInfo.Parent.Parent.FullName.TrimEnd('\') -ine $tempRoot -or
                $profileInfo.Parent.Name -cnotmatch '^aven-private-fixture-[a-f0-9]{32}$' -or
                $CompleteDirectory -ine (Join-Path (Join-Path $fixtureProfileRoot 'Private Save') 'complete') -or
                $ExpectedFile -ine (Join-Path $CompleteDirectory 'aven-private.txt') -or
                $downloadDirectory -ine (Join-Path $fixtureProfileRoot 'Downloads')) { return $snapshot }
            $privateSave = Get-Item -LiteralPath (Join-Path $fixtureProfileRoot 'Private Save') -Force
            if (!$privateSave.PSIsContainer -or ($privateSave.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $snapshot }
            $directories = [Collections.Generic.List[object]]::new()
            foreach ($directory in @($CompleteDirectory,$downloadDirectory)) {
                $info = Get-Item -LiteralPath $directory -Force
                if (!$info.PSIsContainer -or ($info.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $snapshot }
                $files = @(Get-ChildItem -LiteralPath $directory -Force | Select-Object -First 17)
                $rows = [Collections.Generic.List[object]]::new()
                foreach ($entry in ($files | Select-Object -First 16)) {
                    $plainFile = !$entry.PSIsContainer -and !($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)
                    $rows.Add([ordered]@{ name=$entry.Name; directory=$entry.PSIsContainer
                        reparse=[bool]($entry.Attributes -band [IO.FileAttributes]::ReparsePoint)
                        bytes=$(if ($plainFile) { $entry.Length })
                        expected_leaf=($directory -ieq $CompleteDirectory -and $entry.Name -ceq 'aven-private.txt')
                        last_write_utc=$(if ($plainFile) { $entry.LastWriteTimeUtc.ToString('o') }) })
                }
                $directories.Add([ordered]@{ role=$(if ($directory -ieq $CompleteDirectory) { 'private_complete' } else { 'regular_fixture_downloads' })
                    path=$info.FullName; entries=@($rows.ToArray()); truncated=($files.Count -gt 16) })
            }
            $snapshot.expected_path = $ExpectedFile
            $snapshot.expected_exists = [IO.File]::Exists($ExpectedFile)
            if ($snapshot.expected_exists) {
                $expectedInfo = Get-Item -LiteralPath $ExpectedFile -Force
                $snapshot.expected_plain_file = !$expectedInfo.PSIsContainer -and
                    !($expectedInfo.Attributes -band [IO.FileAttributes]::ReparsePoint)
                if ($snapshot.expected_plain_file) { $snapshot.expected_bytes=$expectedInfo.Length }
            }
            $snapshot.directories = @($directories.ToArray())
            $snapshot.status='exact_disposable_directories_only'
        } catch { $snapshot.status='owned_file_snapshot_failed'; $snapshot.failure_type=$_.Exception.GetType().Name }
        return $snapshot
    }

    function Read-PrivateSaveTimeoutDiagnostic($Session, [string]$CompleteDirectory, [string]$ExpectedFile) {
        $diagnostic = [ordered]@{ post_failure_probe_only=$true; preserves_original_failure=$true
            status='read_only'; interrupt_reason_exposed_by_current_ui=$false
            files_before=(Read-PrivateSaveOwnedFiles $CompleteDirectory $ExpectedFile)
            rows=@(); input_dispatch_intent=$false; input_sent_after_guard=$false }
        $diagnostic.source_before = [ordered]@{ attachment_requests=$fixture.Count('/attachment-private')
            document_requests=$fixture.Count($Session.route)
            document_token_matches=($fixture.Data('/state'+$Session.route+'-document') -ceq $Session.token) }
        try {
            if ($diagnostic.files_before.status -cne 'exact_disposable_directories_only') { return $diagnostic }
            Assert-PrivateDownloadDocument $Session
            $diagnostic.private_state = Read-PrivateSaveAsDiagnostic $Session.target $Session.viewport
            $back = Read-PrivateDownloadControl $Session.target 'Back to Browser' -Button
            if (!$back) {
                if (![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    [PrivateNative]::GetForegroundWindow() -ne $Session.target -or
                    ![PrivateNative]::IsWindowVisible($Session.target) -or ![PrivateNative]::IsWindowEnabled($Session.target)) {
                    $diagnostic.status='post_failure_owner_not_available'; return $diagnostic
                }
                $buttons = @(foreach ($label in @('Downloads','Downloads, 1 in progress')) {
                    $button = Read-PrivateSidebarButton $Session.target $label
                    if ($button -and $button.id) { [pscustomobject]@{ label=$label; id=$button.id } }
                })
                $diagnostic.download_button_count = $buttons.Count
                if ($buttons.Count -ne 1) { $diagnostic.status='post_failure_footer_unavailable_or_ambiguous'; return $diagnostic }
                $diagnostic.input_dispatch_intent=$true
                $diagnostic.open_label=$buttons[0].label
                Click-PrivateSidebar $Session.target $buttons[0].label
                $diagnostic.input_sent_after_guard=$true
                $back = Wait-Result -Name 'post-failure exact private Downloads Library for observation only' -Read {
                    $currentBack = Read-PrivateDownloadControl $Session.target 'Back to Browser' -Button -WaitForNativeProvider
                    $currentSearch = Read-PrivateDownloadControl $Session.target 'Search Downloads' -WaitForNativeProvider
                    if ($currentBack -and $currentSearch -and $currentBack.owner -eq $Session.target -and
                        $currentSearch.owner -eq $Session.target) { $currentBack }
                } -Seconds 5
            }
            $search = Read-PrivateDownloadControl $Session.target 'Search Downloads' -WaitForNativeProvider
            if (!$back -or !$search -or $back.owner -ne $Session.target -or $search.owner -ne $Session.target -or
                !(OwnsProcess $Session.target) -or [PrivateNative]::GetWindow($Session.target,4) -ne $main -or
                [PrivateNative]::ClassName($Session.target) -cne 'WinUIDesktopWin32WindowClass' -or
                [PrivateNative]::GetForegroundWindow() -ne $Session.target -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                ![PrivateNative]::IsWindowVisible($Session.target) -or ![PrivateNative]::IsWindowEnabled($Session.target)) {
                $diagnostic.status='post_failure_library_not_admitted'; return $diagnostic
            }
            $diagnostic.library=$Session.target.ToInt64()
            $diagnostic.back_runtime_id=$back.id
            $diagnostic.search_runtime_id=$search.id
            $root = [Windows.Automation.AutomationElement]::FromHandle($Session.target)
            $types = [Windows.Automation.OrCondition]::new([Windows.Automation.Condition[]]@(
                [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Text),
                [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button)))
            $rows = [Collections.Generic.List[object]]::new()
            $nodes = $root.FindAll([Windows.Automation.TreeScope]::Descendants,$types)
            $diagnostic.truncated=$false
            foreach ($node in $nodes) {
                if ($rows.Count -ge 40) { $diagnostic.truncated=$true; break }
                $state=$node.Current
                if ($state.ProcessId -ne $process.Id -or $state.IsOffscreen -or $state.BoundingRectangle.IsEmpty) { continue }
                $safeName = $state.Name.Length -le 160 -and $state.Name -notmatch '[\\/:]'
                $rows.Add([ordered]@{ name=$(if ($safeName) { $state.Name } else { '<redacted path-like label>' })
                    name_redacted=(!$safeName); id=($node.GetRuntimeId() -join ','); type=$state.ControlType.ProgrammaticName
                    process=$state.ProcessId; enabled=$state.IsEnabled; has_keyboard_focus=$state.HasKeyboardFocus })
            }
            $currentBack = Read-PrivateDownloadControl $Session.target 'Back to Browser' -Button
            $currentSearch = Read-PrivateDownloadControl $Session.target 'Search Downloads' -WaitForNativeProvider
            if (!$currentBack -or !$currentSearch -or $currentBack.owner -ne $Session.target -or
                $currentSearch.owner -ne $Session.target -or $currentBack.id -cne $back.id -or $currentSearch.id -cne $search.id -or
                !(OwnsProcess $Session.target) -or [PrivateNative]::GetWindow($Session.target,4) -ne $main -or
                ![PrivateNative]::Owned($Session.viewport,$process.Id) -or (BrowserChild $Session.target) -ne $Session.viewport -or
                [PrivateNative]::GetParent($Session.viewport) -ne $Session.target -or [PrivateNative]::IsWindowVisible($Session.viewport) -or
                [PrivateNative]::GetForegroundWindow() -ne $Session.target -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                $fixture.Data('/state'+$Session.route+'-document') -cne $Session.token -or $fixture.Count($Session.route) -ne 1) {
                $diagnostic.status='post_failure_library_or_document_changed'; return $diagnostic
            }
            $diagnostic.rows=@($rows.ToArray())
            $diagnostic.viewport_retained_hidden=$true
            $diagnostic.status='owned_private_download_rows_observed_after_failure'
        } catch { $diagnostic.status='post_failure_probe_unavailable'; $diagnostic.failure_type=$_.Exception.GetType().Name }
        finally {
            $diagnostic.files_after=Read-PrivateSaveOwnedFiles $CompleteDirectory $ExpectedFile
            $diagnostic.source_after=[ordered]@{ attachment_requests=$fixture.Count('/attachment-private')
                document_requests=$fixture.Count($Session.route)
                document_token_matches=($fixture.Data('/state'+$Session.route+'-document') -ceq $Session.token) }
        }
        return $diagnostic
    }




    function Read-PrivateMediaPopup($Session, [string]$Kind) {
        $close = Read-PrivateDownloadControl $Session.target 'Close Media Preview' -Button
        if (!$close -or [PrivateNative]::GetWindow($close.owner,4) -ne $Session.target -or
            [PrivateNative]::ClassName($close.owner) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
            (BrowserChild $Session.target) -ne $Session.viewport -or
            $fixture.Data('/state'+$Session.route+'-document') -cne $Session.token) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($close.owner)
        $visible = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,
            [Windows.Automation.Condition]::TrueCondition) | Where-Object {
            $_.Current.ProcessId -eq $process.Id -and !$_.Current.IsOffscreen
        })
        $buttons = @($visible | Where-Object {
            $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and $_.Current.IsEnabled
        } | ForEach-Object { $_.Current.Name })
        if ($buttons -cnotcontains 'Open in Default App' -or
            @($visible | Where-Object { $_.Current.Name -ceq ('aven-private.'+$Kind) }).Count -ne 1) { return }
        if ($Kind -ceq 'png') {
            if (@($visible | Where-Object {
                $_.Current.Name -ceq 'Media Preview' -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Image
            }).Count -ne 1) { return }
        } else {
            if ($buttons -ccontains 'Pause') { throw 'Private media unexpectedly started playback.' }
            if ($buttons -cnotcontains 'Play') { return }
        }
        $close.owner
    }

    function Save-PrivateMediaCapture($Session, [IntPtr]$Popup) {
        if (!$CaptureHelper) { return }
        $binary=Get-Item -LiteralPath $CaptureHelper -Force
        if ($binary.PSIsContainer -or $binary.LinkType -or
            ($binary.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-FileHash -LiteralPath $CaptureHelper).Hash -ine $CaptureHelperSha256) {
            throw 'The exact verified private Media capture helper changed.'
        }
        $frame=TitleFooter-Frame $Session.target
        $focus=[PrivateNative]::Focus($Session.target)
        if ([PrivateNative]::ClassName($Session.target) -cne 'WinUIDesktopWin32WindowClass' -or
            [PrivateNative]::GetWindow($Session.target,4) -ne $main -or
            (BrowserChild $Session.target) -ne $Session.viewport -or
            (Read-PrivateMediaPopup $Session 'png') -ne $Popup) {
            throw 'The exact decoded private Media drawer is unavailable before capture.'
        }
        $bmp=Join-Path $fixtureProfileRoot 'private-media-drawer.bmp'
        $png=Join-Path $run 'aven-private-media-drawer.png'
        if ((Test-Path -LiteralPath $bmp) -or (Test-Path -LiteralPath $png)) { throw 'Expected fresh private Media capture paths.' }
        $arguments='{0} {1} "{2}" "{3}"' -f $Session.target.ToInt64(),$process.Id,$exe,$bmp
        $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,$arguments)
        $start.UseShellExecute=$false; $start.CreateNoWindow=$true
        $capture=[Diagnostics.Process]::Start($start)
        try {
            if (!$capture.WaitForExit(10000) -or $capture.ExitCode -ne 0 -or
                !(TitleFooter-Frame $Session.target).Equals($frame) -or
                [PrivateNative]::Focus($Session.target) -ne $focus -or
                (BrowserChild $Session.target) -ne $Session.viewport -or
                (Read-PrivateMediaPopup $Session 'png') -ne $Popup) {
                throw 'Private Media capture lost its exact owner, retained source or decoded preview.'
            }
        } finally { if (!$capture.HasExited) { $capture.Kill(); $null=$capture.WaitForExit(1000) }; $capture.Dispose() }
        $visual=Get-Item -LiteralPath $bmp -Force
        if ($visual.PSIsContainer -or $visual.LinkType -or
            ($visual.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected private Media capture file.' }
        $image=[Drawing.Bitmap]::new($bmp)
        try {
            $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew)
            try { $image.Save($stream,[Drawing.Imaging.ImageFormat]::Png) } finally { $stream.Dispose() }
            $downloads.private_media_capture=@{artifact=(Split-Path -Leaf $png);sha256=(Get-FileHash -LiteralPath $png).Hash;
                hwnd=$Session.target.ToInt64();pid=$process.Id;width=$image.Width;height=$image.Height;
                helper_sha256=$CaptureHelperSha256;viewport=$Session.viewport.ToInt64();verified_popup=$Popup.ToInt64();input_injected=$false}
        } finally { $image.Dispose() }
    }

    function Assert-PrivateMediaDrawer($Session) {
        function Read-RegularRepositorySnapshot {
            $rows = [ordered]@{}
            foreach ($suffix in @('', '-wal', '-shm')) {
                $path = Join-Path $fixtureProfileRoot ('Default\AvenDownloads.sqlite' + $suffix)
                if (!(Test-Path -LiteralPath $path)) {
                    if (!$suffix) { throw 'The isolated regular repository must exist before private Media.' }
                    $rows[$suffix] = $null
                    continue
                }
                $file = Get-Item -LiteralPath $path -Force
                if ($file.PSIsContainer -or ($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) {
                    throw 'The isolated regular repository file is not plain.'
                }
                $share = [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
                $stream = [IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,$share)
                try { $rows[$suffix] = [ordered]@{bytes=[long]$stream.Length;sha256=(Get-FileHash -InputStream $stream).Hash} }
                finally { $stream.Dispose() }
            }
            $rows
        }
        $repositoryBefore = Read-RegularRepositorySnapshot
        Assert-PrivateBrowserChromeHidden $Session.target
        if ([PrivateNative]::IsWindowVisible($Session.viewport) -or
            !(Read-PrivateDownloadControl $Session.target 'Search Downloads') -or
            !(Read-PrivateDownloadControl $Session.target 'Back to Browser' -Button)) {
            throw 'Private Library did not hide the same mounted browser and expose Downloads search.'
        }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Session.target)
        $visible = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition) |
            Where-Object { $_.Current.ProcessId -eq $process.Id -and !$_.Current.IsOffscreen -and
                $_.Current.IsEnabled -and !$_.Current.BoundingRectangle.IsEmpty })
        if (@($visible | Where-Object { $_.Current.Name -cmatch '^(Archived Tabs|Essentials|Pins|Profile|Profiles|New Profile|Set Profile|Spaces|Switch Space|Space )' }).Count) {
            throw 'The private drawer exposed regular workspace controls.'
        }
        Invoke-PrivateDownloadControl $Session.target 'Filter Downloads'
        try {
            Wait-Result 'private filter menu uses Status and File Type' {
                (Read-PrivateDownloadControl $Session.target 'Status' -MenuItem) -and
                    (Read-PrivateDownloadControl $Session.target 'File Type' -MenuItem)
            } | Out-Null
        } catch {
            $filterFailure=$_
            if ($filterFailure.Exception.Message -cne 'Timed out waiting for private filter menu uses Status and File Type.') { throw }
            $snapshot=[ordered]@{ status='unavailable'; phase='after_original_filter_heading_failure'
                utc=[DateTime]::UtcNow.ToString('o'); controls=@(); popups=@(); truncated=$false }
            $downloads.private_filter_timeout=$snapshot
            try {
                $snapshot.default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                $snapshot.private_owner=Read-PrivatePointerWindow $Session.target
                $snapshot.retained_viewport=Read-PrivatePointerWindow $Session.viewport
                if (!(OwnsProcess $Session.target) -or [PrivateNative]::GetWindow($Session.target,4) -ne $main -or
                    [PrivateNative]::ClassName($Session.target) -cne 'WinUIDesktopWin32WindowClass' -or
                    ![PrivateNative]::IsWindowVisible($Session.target) -or ![PrivateNative]::IsWindowEnabled($Session.target) -or
                    !$snapshot.default_input_desktop -or (BrowserChild $Session.target) -ne $Session.viewport -or
                    [PrivateNative]::GetParent($Session.viewport) -ne $Session.target -or [PrivateNative]::IsWindowVisible($Session.viewport) -or
                    $fixture.Data('/state'+$Session.route+'-document') -cne $Session.token -or $fixture.Count($Session.route) -ne 1) {
                    throw 'The original private Library owner or retained document is unavailable.'
                }
                $front=[PrivateNative]::GetForegroundWindow()
                $popups=@([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
                    [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                        [PrivateNative]::IsWindowVisible($_) -and [PrivateNative]::IsWindowEnabled($_)
                })
                $snapshot.popup_count=$popups.Count
                if ($popups.Count -gt 8) { $snapshot.truncated=$true; $popups=@($popups | Select-Object -First 8) }
                $privatePopups=@($popups | Where-Object { [PrivateNative]::GetWindow($_,4) -eq $Session.target })
                if ($front -ne $Session.target -and $front -notin $privatePopups) {
                    throw 'The private Library or an exact owned popup does not own foreground.'
                }
                $snapshot.foreground=Read-PrivatePointerWindow $front
                $snapshot.native_focus=Read-PrivatePointerWindow ([PrivateNative]::Focus($front))
                $focused=[Windows.Automation.AutomationElement]::FocusedElement
                if ($focused) { $snapshot.uia_focus=TitleMenuElementState $focused }
                $snapshot.popups=@(foreach ($popup in $popups) {
                    $state=Read-PrivatePointerWindow $popup
                    $state.direct_owner=[PrivateNative]::GetWindow($popup,4).ToInt64()
                    $state.private_scope=($popup -in $privatePopups)
                    $state
                })
                $controls=[Collections.Generic.List[object]]::new()
                foreach ($handle in ($privatePopups+@($Session.target))) {
                    $root=[Windows.Automation.AutomationElement]::FromHandle($handle)
                    foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Subtree,[Windows.Automation.Condition]::TrueCondition)) {
                        if ($controls.Count -ge 64) { $snapshot.truncated=$true; break }
                        if ($node.Current.ProcessId -ne $process.Id) { continue }
                        $state=TitleMenuElementState $node
                        $state.item_status=$node.Current.ItemStatus
                        if ($state.name.Length -gt 160 -or $state.name -match '[\/:]') { $state.name='<redacted path-like label>' }
                        $bounds=$node.Current.BoundingRectangle
                        $state.root=$handle.ToInt64(); $state.bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height)
                        $controls.Add($state)
                    }
                    if ($snapshot.truncated) { break }
                }
                if (!(OwnsProcess $Session.target) -or [PrivateNative]::GetWindow($Session.target,4) -ne $main -or
                    [PrivateNative]::GetForegroundWindow() -ne $front -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    (BrowserChild $Session.target) -ne $Session.viewport -or
                    [PrivateNative]::GetParent($Session.viewport) -ne $Session.target -or [PrivateNative]::IsWindowVisible($Session.viewport) -or
                    $fixture.Data('/state'+$Session.route+'-document') -cne $Session.token -or $fixture.Count($Session.route) -ne 1) {
                    throw 'The original private Library observation changed.'
                }
                foreach ($popup in $privatePopups) {
                    if (![PrivateNative]::Owned($popup,$process.Id) -or [PrivateNative]::GetWindow($popup,4) -ne $Session.target -or
                        ![PrivateNative]::IsWindowVisible($popup) -or ![PrivateNative]::IsWindowEnabled($popup) -or
                        [PrivateNative]::ClassName($popup) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge') {
                        throw 'The exact private popup observation retired or changed.'
                    }
                }
                $snapshot.controls=@($controls.ToArray())
                $snapshot.viewport_retained_hidden=$true
                $snapshot.document_requests=$fixture.Count($Session.route)
                $snapshot.document_token_matches=($fixture.Data('/state'+$Session.route+'-document') -ceq $Session.token)
                $snapshot.status='owned_private_filter_controls_observed_after_failure'
                try { $snapshot.owner_only_capture=Save-PrivateSubmitFailureCapture $Session.target }
                catch { $snapshot.capture_error=$_.Exception.GetBaseException().GetType().Name }
            } catch { $snapshot.observation_error=$_.Exception.GetBaseException().GetType().Name }
            throw $filterFailure
        }
        if (Read-PrivateDownloadControl $Session.target 'Profile') {
            throw 'The private download filter exposed regular profiles.'
        }
        Send-OwnedKeys $Session.target '{ESC}'
        Wait-Result 'Escape returns from filters to the same private drawer' {
            Read-PrivateDownloadControl $Session.target 'Search Downloads'
        } | Out-Null
        Invoke-PrivateDownloadControl $Session.target 'aven-private.txt, Completed'
        Wait-Result 'verified private text preview from its held file stream' {
            $previewRoot = [Windows.Automation.AutomationElement]::FromHandle($Session.target)
            @($previewRoot.FindAll([Windows.Automation.TreeScope]::Descendants,
                [Windows.Automation.Condition]::TrueCondition) | Where-Object {
                $_.Current.ProcessId -eq $process.Id -and !$_.Current.IsOffscreen -and
                    $_.Current.Name.TrimEnd() -ceq 'Aven private download witness'
            }).Count -eq 1
        } | Out-Null
        Invoke-PrivateDownloadControl $Session.target 'Media'
        Wait-Result 'private Media has its own search and excludes the text file' {
            (Read-PrivateDownloadControl $Session.target 'Search Media & Clipboard') -and
                (Read-PrivateDownloadControl $Session.target 'No recent media') -and
                !(Read-PrivateDownloadControl $Session.target 'Preview aven-private.txt' -Button)
        } | Out-Null
        Invoke-PrivateDownloadControl $Session.target 'Downloads'
        Wait-Result 'private Downloads returns to its own completed record' {
            Read-PrivateDownloadControl $Session.target 'aven-private.txt, Completed' -Button
        } | Out-Null
        Close-PrivateDownloadPanel $Session.target
        $mediaRows = @()
        foreach ($kind in @('png','wav')) {
            $directory = Join-Path (Join-Path $fixtureProfileRoot 'Private Save') $kind
            New-Item -ItemType Directory -Path $directory | Out-Null
            $label = if ($kind -ceq 'png') { 'Private image download fixture' } else { 'Private audio download fixture' }
            Click-DownloadLink -Target $Session.target -Viewport $Session.viewport -Label $label
            Wait-Result 'one trusted media attachment from the same private document' {
                $fixture.Data('/state'+$Session.route+'-'+$kind+'-download') -ceq ($Session.token+'|true') -and
                    $fixture.Count('/attachment-private-'+$kind) -eq 1 -and
                    (Test-PrivateDownloadPointerTarget $Session $(if ($kind -ceq 'png') { 'attachmentPng' } else { 'attachmentAudio' }))
            } | Out-Null
            Use-PrivateSaveAs $Session.target $Session.viewport 'Save' $directory $kind
            $path = Join-Path $directory ('aven-private.'+$kind)
            Wait-Result 'the private media download has the exact existing Library fixture bytes' {
                if (Test-Path -LiteralPath $path -PathType Leaf) {
                    [Convert]::ToBase64String([IO.File]::ReadAllBytes($path)) -ceq $mediaPayload.$kind
                }
            } | Out-Null
            Open-PrivateDownloadPanel $Session.target
            Invoke-PrivateDownloadControl $Session.target 'Media'
            Wait-Result 'the private Media grid exposes the actual image or audio row' {
                (Read-PrivateDownloadControl $Session.target 'Search Media & Clipboard') -and
                    (Read-PrivateDownloadControl $Session.target ('Preview aven-private.'+$kind) -Button)
            } | Out-Null
            Invoke-PrivateDownloadControl $Session.target ('Preview aven-private.'+$kind)
            $popup = Wait-Result 'owned private Media popup with decoded image or idle transport' {
                Read-PrivateMediaPopup $Session $kind
            }
            if ($kind -ceq 'png') { Save-PrivateMediaCapture $Session $popup }
            $previewRoot = [Windows.Automation.AutomationElement]::FromHandle($popup)
            $speech = @($previewRoot.FindAll([Windows.Automation.TreeScope]::Descendants,
                [Windows.Automation.Condition]::TrueCondition) | Where-Object {
                $_.Current.ProcessId -eq $process.Id -and !$_.Current.IsOffscreen -and
                    $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and
                    $_.Current.Name -match '^(Read Aloud|Read aloud|Speak|Start Reading|Text.to.Speech)(?:\b|$)'
            })
            if ($speech.Count) { throw 'The private media drawer exposed text-to-speech controls.' }
            $mediaRows += @{kind=$kind;sha256=(Get-FileHash -LiteralPath $path).Hash;requests=$fixture.Count('/attachment-private-'+$kind);
                preview=$true;popup=$popup.ToInt64();pause_control_absent=($kind -ceq 'wav');speech_controls_absent=$true}
            Invoke-PrivateDownloadControl $Session.target 'Close Media Preview'
            Wait-Result 'preview dismissed back to the same Media panel' {
                ![PrivateNative]::IsWindowVisible($popup) -and
                    (Read-PrivateDownloadControl $Session.target 'Search Media & Clipboard') -and
                    (Read-PrivateDownloadControl $Session.target ('Preview aven-private.'+$kind) -Button)
            } | Out-Null
            Close-PrivateDownloadPanel $Session.target
            Assert-PrivateDownloadDocument $Session
        }
        $repositoryAfter = Read-RegularRepositorySnapshot
        if (($repositoryBefore | ConvertTo-Json -Depth 4 -Compress) -cne ($repositoryAfter | ConvertTo-Json -Depth 4 -Compress)) {
            throw 'Private Downloads/Media changed the isolated regular repository bytes.'
        }
        $downloads.private_media = @{rows=$mediaRows;regular_repository_before=$repositoryBefore;regular_repository_after=$repositoryAfter;
            regular_repository_unchanged=$true;basis='owned decoded PNG plus initial audio transport without Pause; no playback request'}
        Open-PrivateDownloadPanel $Session.target
        RegularClose
        Wait-Result 'private owner is preserved after the parent-close request' {
            [PrivateNative]::IsWindow($main) -and (OwnsProcess $Session.target) -and
                [PrivateNative]::GetForegroundWindow() -eq $Session.target -and
                (Read-PrivateDownloadControl $Session.target 'Back to Browser' -Button)
        } | Out-Null
        Invoke-PrivateDownloadControl $Session.target 'Media'
        Wait-Result 'private drawer callbacks still work after parent-close request' {
            Read-PrivateDownloadControl $Session.target 'Search Media & Clipboard'
        } | Out-Null
        Invoke-PrivateDownloadControl $Session.target 'Downloads'
        Close-PrivateDownloadPanel $Session.target
        Assert-PrivateDownloadDocument $Session
        $field = Element $Session.viewport $Session.label -TextInput
        $hoverFocus = [ordered]@{ expected_edit_id=$Session.edit_id; samples=0
            before_native=(Read-PrivatePointerWindow ([PrivateNative]::Focus($Session.target)))
            before_uia=(Read-PrivatePointerElement ([Windows.Automation.AutomationElement]::FocusedElement)) }
        $downloads.private_hover_focus = $hoverFocus
        $field.SetFocus()
        try {
            Wait-Result -Name 'the same original private Edit and native renderer focus before hover' -Read {
                ++$hoverFocus.samples
                $current = Element $Session.viewport $Session.label -TextInput
                $focused = [Windows.Automation.AutomationElement]::FocusedElement
                $native = [PrivateNative]::Focus($Session.target)
                $hoverFocus.last = [ordered]@{
                    foreground=(Read-PrivatePointerWindow ([PrivateNative]::GetForegroundWindow()))
                    native=(Read-PrivatePointerWindow $native); uia=(Read-PrivatePointerElement $focused)
                    edit=(Read-PrivatePointerElement $current); default_desktop=[AvenPinnedInput]::IsDefaultInputDesktop() }
                if ((OwnsProcess $Session.target) -and [PrivateNative]::GetWindow($Session.target,4) -eq $main -and
                    [PrivateNative]::GetForegroundWindow() -eq $Session.target -and $hoverFocus.last.default_desktop -and
                    (BrowserChild $Session.target) -eq $Session.viewport -and [PrivateNative]::IsWindowVisible($Session.viewport) -and
                    $current -and ($current.GetRuntimeId() -join ',') -ceq $Session.edit_id -and
                    $focused -and $focused.Current.ProcessId -eq $process.Id -and $focused.Current.HasKeyboardFocus -and
                    !$focused.Current.IsOffscreen -and ($focused.GetRuntimeId() -join ',') -ceq $Session.edit_id -and
                    [PrivateNative]::Owned($native,$process.Id) -and [PrivateNative]::GetParent($native) -eq $Session.viewport -and
                    [PrivateNative]::ClassName($native) -ceq 'Chrome_RenderWidgetHostHWND') { $true }
            } -Seconds 2 | Out-Null
        } catch {
            if ($_.Exception.Message -cne 'Timed out waiting for the same original private Edit and native renderer focus before hover.') { throw }
            throw 'The original private draft did not retain keyboard focus before hover.'
        }
        Assert-PrivateDownloadDocument $Session
        $button = Read-PrivateSidebarButton $Session.target 'Downloads'
        if (!$button) { throw 'The private Downloads footer disappeared before hover.' }
        $x = [int][Math]::Floor($button.bounds.Left + $button.bounds.Width/2)
        $y = [int][Math]::Floor($button.bounds.Top + $button.bounds.Height/2)
        if (!$button -or [AvenPinnedInput]::PrivateIslandHit($Session.target,$main,$process.Id,$x,$y) -eq [IntPtr]::Zero) {
            throw 'The exact private footer is not the owned hover target.'
        }
        $hoverEntry=[ordered]@{page_move_returned=$false;footer_move_returned=$false;stable_since_ms=$null;stable_ms=0}
        $downloads.private_hover_entry=$hoverEntry
        try {
            $bounds=$field.Current.BoundingRectangle
            $px=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$py=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
            if($bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4 -or $button.bounds.Contains($px,$py) -or
                ($field.GetRuntimeId() -join ',') -cne $Session.edit_id -or !$field.Current.HasKeyboardFocus -or
                [PrivateNative]::GetForegroundWindow() -ne $Session.target -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                [AvenPinnedInput]::PageHit($Session.target,$process.Id,$px,$py) -ne $Session.viewport){
                throw 'The original focused private Edit has no authenticated page hover exit point.'
            }
            $hoverEntry.before_cursor=[PrivateNative]::PhysicalCursor()
            if($hoverEntry.before_cursor){$hoverEntry.before_hit=Read-PrivatePointerWindow ([PrivateNative]::PhysicalHit($hoverEntry.before_cursor[0],$hoverEntry.before_cursor[1]))}
            $hoverEntry.before_peek=Read-PrivateDownloadControl $Session.target 'Open Downloads Library' -WaitForNativeProvider -RequireCompletedQuery
            $hoverEntry.before_popups=@([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
                [PrivateNative]::GetWindow($_,4) -eq $Session.target -and [PrivateNative]::IsWindowVisible($_) -and
                    [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'
            } | Select-Object -First 8 | ForEach-Object {Read-PrivatePointerWindow $_})
            [AvenPinnedInput]::MoveOwnedPointer($Session.target,$process.Id,$px,$py,$false)
            $hoverEntry.page_move_returned=$true;$hoverClock=[Diagnostics.Stopwatch]::StartNew()
            Wait-Result -Name 'the same page point outside Downloads and no owned peek for 300 ms' -Read {
                $cursor=[PrivateNative]::PhysicalCursor()
                $current=Element $Session.viewport $Session.label -TextInput
                if(!(OwnsProcess $Session.target) -or (BrowserChild $Session.target) -ne $Session.viewport -or
                    [PrivateNative]::GetForegroundWindow() -ne $Session.target -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
                    !$current -or ($current.GetRuntimeId() -join ',') -cne $Session.edit_id -or !$current.Current.HasKeyboardFocus -or
                    !$current.Current.BoundingRectangle.Equals($bounds) -or !$cursor -or $cursor[0] -ne $px -or $cursor[1] -ne $py -or
                    [AvenPinnedInput]::PageHit($Session.target,$process.Id,$px,$py) -ne $Session.viewport){
                    throw 'The original private page hover exit point changed before entry.'
                }
                $popups=@([PrivateNative]::OwnedWindows($process.Id) | Where-Object {[PrivateNative]::GetWindow($_,4) -eq $Session.target -and [PrivateNative]::IsWindowVisible($_) -and
                    [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'})
                $peek=Read-PrivateDownloadControl $Session.target 'Open Downloads Library' -WaitForNativeProvider -RequireCompletedQuery
                $hoverEntry.last=[ordered]@{cursor=$cursor;owned_popup_count=$popups.Count
                    peek_query_completed=[bool]($peek -and $peek.completed);peek_marker_count=$(if($peek){$peek.control_count})}
                if($popups.Count -or !$peek -or !$peek.completed -or $peek.control_count -ne 0){
                    $hoverEntry.stable_since_ms=$null;$hoverEntry.stable_ms=0;return
                }
                if($null -eq $hoverEntry.stable_since_ms){$hoverEntry.stable_since_ms=$hoverClock.ElapsedMilliseconds}
                $hoverEntry.stable_ms=$hoverClock.ElapsedMilliseconds-$hoverEntry.stable_since_ms
                if($hoverEntry.stable_ms -ge 300){$true}
            } -Seconds 2 | Out-Null
            $currentButton=Read-PrivateSidebarButton $Session.target 'Downloads'
            if(!$currentButton -or $currentButton.id -cne $button.id -or !$currentButton.bounds.Equals($button.bounds)){
                throw 'The original private Downloads hover entry target changed.'
            }
            [AvenPinnedInput]::MoveOwnedPointer($Session.target,$process.Id,$x,$y,$false)
            $hoverEntry.footer_move_returned=$true
            Wait-Result 'hover opens only recent private downloads' {
                Read-PrivateDownloadControl $Session.target 'Close Downloads' -Button -WaitForNativeProvider
            } | Out-Null
        } catch {
            $hoverFailure=$_
            try {
                $hoverEntry.after_refusal_cursor=[PrivateNative]::PhysicalCursor()
                $hoverEntry.after_refusal_foreground=Read-PrivatePointerWindow ([PrivateNative]::GetForegroundWindow())
                $hoverEntry.after_refusal_native=Read-PrivatePointerWindow ([PrivateNative]::Focus($Session.target))
                $hoverEntry.after_refusal_uia=Read-PrivatePointerElement ([Windows.Automation.AutomationElement]::FocusedElement)
                $hoverEntry.after_refusal_peek=Read-PrivateDownloadControl $Session.target 'Open Downloads Library' -WaitForNativeProvider -RequireCompletedQuery
                $hoverEntry.after_refusal_popups=@([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
                    [PrivateNative]::GetWindow($_,4) -eq $Session.target -and [PrivateNative]::IsWindowVisible($_) -and
                        [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'
                } | Select-Object -First 8 | ForEach-Object {Read-PrivatePointerWindow $_})
            }catch{$hoverEntry.observation_error=$_.Exception.GetBaseException().GetType().Name}
            throw $hoverFailure
        }
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        $bounds = $field.Current.BoundingRectangle
        $px = [int][Math]::Floor($bounds.Left+$bounds.Width/2)
        $py = [int][Math]::Floor($bounds.Top+$bounds.Height/2)
        if (!$focused -or ($focused.GetRuntimeId() -join ',') -cne $Session.edit_id -or
            ![PrivateNative]::IsWindowVisible($Session.viewport) -or
            [AvenPinnedInput]::BrowserScrimHit($Session.target,$process.Id,$px,$py) -ne [IntPtr]::Zero -or
            [AvenPinnedInput]::PageHit($Session.target,$process.Id,$px,$py) -ne $Session.viewport -or
            (Read-PrivateDownloadControl $Session.target 'Search Downloads')) {
            throw 'Hover claimed private page focus/input or opened the full drawer.'
        }
        [AvenPinnedInput]::MoveOwnedPointer($Session.target,$process.Id,$px,$py,$false)
        Wait-Result 'private recent popup closes after pointer leaves' {
            !(Read-PrivateDownloadControl $Session.target 'Close Downloads' -Button)
        } | Out-Null
        Assert-PrivateDownloadDocument $Session
        Assert-RegularDownloadIsolation
        Open-PrivateDownloadPanel $Session.target
        $downloads.private_drawer = [ordered]@{ same_library=$true; forbidden_controls_absent=$true;
            verified_text_preview=$true; media_filter=$true; same_document=$true; hover_nonmodal=$true; parent_preserved_after_close_request=$true; underlying_browser_hidden=$true }
    }

    $downloads.phase = 'private_completed'
    $workspaceBefore = (Get-FileHash -LiteralPath $workspace).Hash
    $privateRoot = Join-Path $fixtureProfileRoot 'Private Save'
    $completeDirectory = Join-Path $privateRoot 'complete'
    $slowDirectory = Join-Path $privateRoot 'slow'
    New-Item -ItemType Directory -Path $completeDirectory,$slowDirectory | Out-Null
    $session = Open-PrivateDownloadSession '/private-a' 'Private Alpha draft'
    $report.title_footer.layout_poll=@{private_a_ready=[ordered]@{attempts=0;frame_admission_misses=0}}
    $report.title_footer.private_a_ready=Wait-Result 'full owned private title and footer after the first private page is ready' {
        TitleFooter-PrivateLayout $session.target $true 'private_a_ready'
    }
    Click-DownloadLink -Target $session.target -Viewport $session.viewport -Label 'Private download fixture'
    try {
        Wait-Result 'trusted private completed attachment source' {
            Observe-PrivateLinkPointerWait $session
            $fixture.Data('/state/private-a-download') -ceq ($session.token+'|true') -and
                $fixture.Count('/attachment-private') -eq 1 -and (Test-PrivateDownloadPointerTarget $session 'attachment')
        } | Out-Null
    } catch {
        Add-PrivateLinkPointerSample $session 'original_attachment_wait_failed'
        Save-PrivateLinkPointerCapture $session 'failure'
        throw
    }
    Use-PrivateSaveAs $session.target $session.viewport 'Save' $completeDirectory
    $completedFile = Join-Path $completeDirectory 'aven-private.txt'
    try {
        Wait-Result 'actual private saved file' { Test-Path -LiteralPath $completedFile } | Out-Null
    } catch {
        $downloads.private_save_timeout = Read-PrivateSaveTimeoutDiagnostic -Session $session -CompleteDirectory $completeDirectory -ExpectedFile $completedFile
        throw
    }
    $privateBytes = [Text.Encoding]::ASCII.GetBytes(('Aven private download witness'+[char]10))
    if ([Convert]::ToBase64String([IO.File]::ReadAllBytes($completedFile)) -cne [Convert]::ToBase64String($privateBytes)) {
        throw 'The real private saved payload differs.'
    }
    Open-PrivateDownloadPanel $session.target
    Wait-Result 'same private completed row' {
        (Read-PrivateDownloadControl $session.target 'aven-private.txt') -and
            (Read-PrivateDownloadControl $session.target 'Completed')
    } | Out-Null
    Assert-PrivateMediaDrawer $session
    Close-PrivateDownloadPanel $session.target
    Save-PrivateCompletedCapture $session
    if ($downloads.private_completed_capture.status -cne 'exact_owned_private_window_captured' -or
        !$downloads.private_completed_capture.image.paint_verified) { throw 'The owned private capture did not pass.' }
    $downloads.private_completed = [ordered]@{ token=$session.token; owner=$session.target.ToInt64()
        viewport=$session.viewport.ToInt64(); edit_id=$session.edit_id; sha256=(Get-FileHash $completedFile).Hash
        request_count=$fixture.Count('/attachment-private'); trusted=$true }
    Close-PrivateDownloadSession $session
    $downloads.direct_private_downloads_media = [ordered]@{status='verified';completed_file_sha256=$downloads.private_completed.sha256;regular_repository_unchanged=$true;session_retired=$true}

    # All original regular transfer controls remain required after the scoped private Media proof.
    $downloads.phase = 'pending_pause_resume_cancel'
    Click-DownloadLink -Target $main -Viewport $regularChild -Label 'Download slow fixture'
    Wait-Result 'one trusted slow attachment request' {
        $fixture.Count('/attachment-slow') -eq 1 -and $fixture.Data('/state/download-slow') -ceq 'true' -and $fixture.SlowBytes -gt 0
    } | Out-Null
    Open-DownloadPanel 'Downloads, 1 in progress'
    Wait-Result 'same native pending transfer' {
        $row = Read-DownloadControl $main 'aven-slow.bin' -Row
        $row -and $row.detail -cnotlike ('Paused '+[char]0x00B7+' *') -and
            (Read-DownloadControl $main 'Pause aven-slow.bin' -Button)
    } | Out-Null
    $downloads.pending = [ordered]@{ bytes_sent=$fixture.SlowBytes; request_count=$fixture.Count('/attachment-slow'); trusted=$true }
    Invoke-DownloadControl 'Pause aven-slow.bin'
    try {
        Wait-Result 'real Chromium Paused callback and native Resume control' {
            $row = Read-DownloadControl $main 'aven-slow.bin' -Row
            $row -and $row.detail -clike ('Paused '+[char]0x00B7+' *') -and (Read-DownloadControl $main 'Resume aven-slow.bin' -Button)
        } | Out-Null
    } catch {
        $pauseFailure = $_
        try {
            $snapshot = Read-DownloadPanelDiagnostic 'pause_callback_or_resume_control_wait_failed'
            $snapshot.slow_bytes_sent=$fixture.SlowBytes; $snapshot.slow_requests=$fixture.Count('/attachment-slow')
            $downloads.panel_observations.Add($snapshot)
        } catch { $downloads.pause_observation_error=$_.Exception.GetBaseException().GetType().Name }
        throw $pauseFailure
    }
    Start-Sleep -Milliseconds 900
    $pausedRow = Read-DownloadControl $main 'aven-slow.bin' -Row
    if (!$pausedRow -or $pausedRow.detail -cnotlike ('Paused '+[char]0x00B7+' *') -or
        !(Read-DownloadControl $main 'Resume aven-slow.bin' -Button)) {
        throw 'The exact native Paused state did not persist before resume.'
    }
    $downloads.paused = [ordered]@{ status='Paused'; bytes_sent=$fixture.SlowBytes }
    Invoke-DownloadControl 'Resume aven-slow.bin'
    Wait-Result 'real resumed callback and continued body transmission' {
        $row = Read-DownloadControl $main 'aven-slow.bin' -Row
        $row -and $row.detail -cnotlike ('Paused '+[char]0x00B7+' *') -and (Read-DownloadControl $main 'Pause aven-slow.bin' -Button) -and
            $fixture.SlowBytes -gt $downloads.paused.bytes_sent
    } | Out-Null
    $downloads.resumed = [ordered]@{ status='Downloading'; bytes_sent=$fixture.SlowBytes }
    Invoke-DownloadControl 'Cancel aven-slow.bin'
    Wait-Result 'real Cancelled callback, idle footer and no committed slow file' {
        $row = Read-DownloadControl $main 'aven-slow.bin' -Row
        $row -and $row.detail -ceq 'Cancelled' -and (Read-DownloadControl $main 'Downloads' -Button) -and
            !(Read-DownloadControl $main 'Cancel aven-slow.bin' -Button) -and
            @(Read-DownloadFiles | Where-Object { $_.Name -ne 'aven-complete.txt' }).Count -eq 0
    } | Out-Null
    $downloads.cancelled = [ordered]@{ status='Cancelled'; occurred_before_full_body=($fixture.SlowBytes -lt 33554432)
        request_count=$fixture.Count('/attachment-slow'); bytes_sent=$fixture.SlowBytes }
    if (!$downloads.cancelled.occurred_before_full_body) { throw 'The complete slow body was already sent before cancellation.' }
    Close-DownloadPanel

    Invoke-PrivateLoadingControls

    $downloads.phase = 'private_pause_resume_cancel'
    $session = Open-PrivateDownloadSession '/private-b' 'Private Bravo draft'
    Click-DownloadLink -Target $session.target -Viewport $session.viewport -Label 'Private slow download fixture'
    Wait-Result 'trusted slow private source' {
        $fixture.Data('/state/private-b-slow-download') -ceq ($session.token+'|true') -and
            $fixture.Count('/attachment-private-slow') -eq 1 -and (Test-PrivateDownloadPointerTarget $session 'attachmentSlow')
    } | Out-Null
    Use-PrivateSaveAs $session.target $session.viewport 'Save' $slowDirectory 'slow'
    Open-PrivateDownloadPanel $session.target 'Downloads, 1 in progress'
    Wait-Result 'private real in-progress transfer' {
        (Read-PrivateDownloadControl $session.target 'aven-private-slow.bin') -and
            (Read-PrivateDownloadControl $session.target 'Downloading') -and
            (Read-PrivateDownloadControl $session.target 'Pause aven-private-slow.bin' -Button)
    } | Out-Null
    Invoke-PrivateDownloadControl $session.target 'Pause aven-private-slow.bin'
    Wait-Result 'private actual Paused update' {
        (Read-PrivateDownloadControl $session.target 'Paused') -and
            (Read-PrivateDownloadControl $session.target 'Resume aven-private-slow.bin' -Button)
    } | Out-Null
    $pausedBytes = $fixture.PrivateSlowBytes
    Start-Sleep -Milliseconds 900
    if (!(Read-PrivateDownloadControl $session.target 'Paused')) { throw 'Private Paused did not persist.' }
    Invoke-PrivateDownloadControl $session.target 'Resume aven-private-slow.bin'
    Wait-Result 'private actual resume and body progress' {
        (Read-PrivateDownloadControl $session.target 'Downloading') -and $fixture.PrivateSlowBytes -gt $pausedBytes
    } | Out-Null
    Invoke-PrivateDownloadControl $session.target 'Cancel aven-private-slow.bin'
    Wait-Result 'private actual Cancelled update' { Read-PrivateDownloadControl $session.target 'Cancelled' } | Out-Null
    if ($fixture.PrivateSlowBytes -ge 33554432) { throw 'Private slow transfer completed before cancellation.' }
    Wait-Result 'private canceled temporary files retire' { @(Get-ChildItem -LiteralPath $slowDirectory -Force).Count -eq 0 } | Out-Null
    Close-PrivateDownloadPanel $session.target
    $downloads.private_pending = [ordered]@{ paused_bytes=$pausedBytes; final_bytes=$fixture.PrivateSlowBytes
        request_count=$fixture.Count('/attachment-private-slow'); token=$session.token; cancelled_before_complete=$true }
    Close-PrivateDownloadSession $session

    $downloads.phase = 'private_chooser_cancel_and_close'
    $downloads.private_cancel_controls = [Collections.Generic.List[object]]::new()
    foreach ($case in @(
        @{ route='/private-c'; label='Private Charlie draft'; action='Cancel' },
        @{ route='/private-fresh'; label='Private Fresh draft'; action='Close' }
    )) {
        $session = Open-PrivateDownloadSession $case.route $case.label
        $requestsBefore = $fixture.Count('/attachment-private')
        Click-DownloadLink -Target $session.target -Viewport $session.viewport -Label 'Private download fixture'
        Wait-Result 'trusted private chooser cancellation source' {
            $fixture.Data('/state' + $case.route + '-download') -ceq ($session.token+'|true') -and
                $fixture.Count('/attachment-private') -eq ($requestsBefore+1) -and (Test-PrivateDownloadPointerTarget $session 'attachment')
        } | Out-Null
        Use-PrivateSaveAs $session.target $session.viewport $case.action $completeDirectory
        if (@(Get-ChildItem -LiteralPath $completeDirectory -Force).Count -ne 1 -or
            (Get-FileHash -LiteralPath $completedFile).Hash -cne $downloads.private_completed.sha256) {
            throw 'Chooser cancellation changed the original saved private file.'
        }
        $downloads.private_cancel_controls.Add([ordered]@{ action=$case.action; token=$session.token
            fresh_empty_panel=$true; owner_reenabled=$true; saved_file_unchanged=$true })
        Close-PrivateDownloadSession $session
    }

    $downloads.phase = 'ordinary_isolation_after_private'
    Open-DownloadPanel 'Downloads'
    $completedRow = Read-DownloadControl $main 'aven-complete.txt' -Row
    $cancelledRow = Read-DownloadControl $main 'aven-slow.bin' -Row
    if ((Read-DownloadControl $main 'aven-private.txt' -Row) -or (Read-DownloadControl $main 'aven-private-slow.bin' -Row) -or
        (Read-DownloadControl $main 'aven-private.png' -Row) -or (Read-DownloadControl $main 'aven-private.wav' -Row) -or
        !$completedRow -or !(Read-DownloadControl $main 'Show aven-complete.txt in File Explorer' -Button) -or
        !$cancelledRow -or $cancelledRow.detail -cne 'Cancelled') {
        throw 'Private transfers entered or displaced the ordinary Downloads list.'
    }
    Close-DownloadPanel
    Assert-RegularDownloadIsolation
    $downloads.private = [ordered]@{ no_regular_row=$true }
    $downloads.phase = 'normal_exit'
    RegularClose
    if (!$process.WaitForExit(15000) -or $process.ExitCode -ne 0) { throw 'The browser did not retire normally.' }
    $downloads.exit_code = $process.ExitCode
    $childrenClock = [Diagnostics.Stopwatch]::StartNew()
    do {
        $knownUtility = @($downloads.actions | Where-Object { $_.utility_process } | ForEach-Object utility_process)
        $owned = @(Get-CimInstance Win32_Process -Filter "Name='chrome.exe'" | Where-Object {
            $_.ExecutablePath -ieq $exe -and
                (($_.CommandLine -and $_.CommandLine.Contains($fixtureProfileRoot)) -or $_.ProcessId -in $knownUtility)
        })
        if (!$owned.Count) { break }
        Start-Sleep -Milliseconds 100
    } while ($childrenClock.Elapsed.TotalSeconds -lt 20)
    if ($owned.Count) { throw 'Exact owned browser children remained before the offline History read.' }
    $historyHelper = Join-Path $PSScriptRoot 'pinned_private_history.py'
    $python = (Get-Command $Python -CommandType Application | Select-Object -First 1).Source
    $historyJson = & $python -I -B $historyHelper --profile-root $fixtureProfileRoot --profile-id $profileId
    if ($LASTEXITCODE -ne 0) { throw 'The exact private download-history audit failed.' }
    $downloads.history = $historyJson | ConvertFrom-Json
    if ($downloads.history.status -cne 'passed') { throw 'The private History reader did not pass.' }
    $downloads.phase = 'private_drawer_after_relaunch'
    $firstPid = $process.Id
    $process = Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) `
        -ArgumentList @('--aven-desktop','--aven-winui-island','--aven-desktop-swift',
            '--lang=en-US','--mute-audio','--enable-logging','--log-level=0',
            '--vmodule=download_file_picker=1,pinned_downloads=1,window=1',('--log-file="'+$privateRelaunchLog+'"'),
            ('--aven-media-fixture-root="' + $mediaRoot + '"'),
            ('--user-data-dir="' + $fixtureProfileRoot + '"')) -PassThru
    $script:browser = $process
    $main = Wait-Result -Name 'fresh owned Aven process after private drawer session ends' -Read {
        foreach ($handle in [PrivateNative]::OwnedWindows($process.Id)) {
            if ([PrivateNative]::GetWindow($handle,4) -eq [IntPtr]::Zero -and
                [PrivateNative]::IsWindowVisible($handle) -and [PrivateNative]::Title($handle) -ceq 'Aven' -and
                (OwnsProcess $handle)) { return $handle }
        }
    } -Seconds $StartupSeconds
    Wait-Result 'relaunch primary foreground' { [PrivateNative]::GetForegroundWindow() -eq $main } | Out-Null
    $regularChild = Wait-Result 'relaunch regular Chromium viewport' { BrowserChild $main }
    Open-DownloadPanel 'Downloads'
    Wait-Result 'regular repository completion survives relaunch' {
        $row = Read-DownloadControl $main 'aven-complete.txt' -Row
        if ($row -and (Read-DownloadControl $main 'Show aven-complete.txt in File Explorer' -Button)) { $row }
    } | Out-Null
    if ((Read-DownloadControl $main 'aven-private.txt' -Row) -or
        (Read-DownloadControl $main 'aven-private-slow.bin' -Row) -or
        (Read-DownloadControl $main 'aven-private.png' -Row) -or (Read-DownloadControl $main 'aven-private.wav' -Row)) {
        throw 'Private drawer rows survived in regular downloads after relaunch.'
    }
    Close-DownloadPanel
    $freshPrivate = Open-Private $true
    $freshViewport = Load-Private $freshPrivate '/private-relaunch'
    Open-PrivateDownloadPanel $freshPrivate
    Wait-Result 'new process private drawer has no previous session metadata' {
        Read-PrivateDownloadControl $freshPrivate 'No Downloads Yet'
    } | Out-Null
    if ((Read-PrivateDownloadControl $freshPrivate 'aven-private.txt') -or
        (Read-PrivateDownloadControl $freshPrivate 'aven-private-slow.bin') -or
        (Read-PrivateDownloadControl $freshPrivate 'aven-private.png') -or (Read-PrivateDownloadControl $freshPrivate 'aven-private.wav')) {
        throw 'Private records survived the original browser process.'
    }
    Close-PrivateDownloadPanel $freshPrivate
    if ((BrowserChild $freshPrivate) -ne $freshViewport) {
        throw 'The fresh private drawer changed its original live page.'
    }
    PrivateClose $freshPrivate
    Wait-Result 'fresh private session exits before regular shutdown' {
        ![PrivateNative]::IsWindow($freshPrivate)
    } | Out-Null
    RegularClose
    if (!$process.WaitForExit(15000) -or $process.ExitCode -ne 0) {
        throw 'The relaunched exact browser did not retire normally.'
    }
    if (!(Test-Path -LiteralPath $completedFile) -or
        (Get-FileHash -LiteralPath $completedFile).Hash -cne $downloads.private_completed.sha256) {
        throw 'Closing private sessions removed or changed the user download file.'
    }
    $downloads.private_relaunch = [ordered]@{ first_pid=$firstPid; second_pid=$process.Id;
        regular_history_clean=$true; private_session_empty=$true; user_file_retained=$true; exit_code=$process.ExitCode }
    $report.checks.Add('private_drawer_preview_hover_preserved_parent_and_clean_relaunch')
    $downloads.reader_processes = @(Get-Process -Name @('nvda','Narrator') -ErrorAction SilentlyContinue).Count
    if ($downloads.reader_processes) { throw 'A speech reader became active.' }
    $report.checks.Add('real_private_Save_As_and_session_rows')
    $report.checks.Add('private_Pause_Resume_Cancel_and_fresh_session_empty')
    $report.checks.Add('owned_chooser_Cancel_Close_and_ordinary_history_isolation')
    $downloads.phase = 'passed'
    $report.status = 'passed'
} catch {
    $report.error = $_.Exception.Message
    $report.location = $_.ScriptStackTrace
    if ($fixture) {
        $report.download_fixture_on_error = [ordered]@{
            regular_documents=$fixture.Count('/regular-fixture'); private_documents=$fixture.Count('/private-a')
            completed_requests=$fixture.Count('/attachment-complete'); slow_requests=$fixture.Count('/attachment-slow')
            private_attachment_requests=$fixture.Count('/attachment-private'); slow_bytes_sent=$fixture.SlowBytes
            completed_click_trusted=$fixture.Data('/state/download-complete')
            slow_click_trusted=$fixture.Data('/state/download-slow')
        }
    }
    if (!$main -and $process -and !$process.HasExited) {
        $report.own_startup_windows = @([PrivateNative]::OwnedWindows($process.Id) | ForEach-Object {
            @{ state=(WindowState $_); title=[PrivateNative]::Title($_); class=[PrivateNative]::ClassName($_) }
        })
    }
    if ($main -and $process -and !$process.HasExited -and (OwnsProcess $main)) {
        $report.regular_on_error = WindowState $main
        foreach ($label in @('Could not start a private browsing session.',
                             'Could not start private browsing.',
                             'Private browsing is available from the default profile only.',
                             'Private browsing is unavailable with the current browser flags.')) {
            if (Element $main $label) { $report.visible_status = $label; break }
        }
    }
} finally {
    if ($report.Contains('regular_close')) {
        try {
            $observedDialog = if ($prompt) { $prompt.hwnd } else { [IntPtr]::Zero }
            $report.regular_close.samples.Add((Read-RegularCloseState 'before_fixture_cleanup' $observedDialog))
        } catch { $report.regular_close.terminal_sample_error = $_.Exception.GetType().Name }
        $report.regular_close.chromium_unload_log = Read-RegularCloseLog
    }
    if ($process -and !$process.HasExited) {
        $record = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$($process.Id)"
        if ($record -and $record.ExecutablePath -ieq $exe -and $record.CommandLine.Contains($fixtureProfileRoot)) {
            $process.Kill()
            $process.WaitForExit(4000) | Out-Null
        }
    }
    $report.private_download_diagnostics=@((Read-PrivateDownloadLog $privateDownloadLog 'initial'),
        (Read-PrivateDownloadLog $privateRelaunchLog 'relaunch'))
    if ($fixture) { $fixture.ReleaseLoading(); $fixture.Dispose() }
    $report.private_fixture_disposed = $true
    $report.finished_utc = [DateTime]::UtcNow.ToString('o')
}
if ($report.status -cne 'passed') { throw $report.error }

}
