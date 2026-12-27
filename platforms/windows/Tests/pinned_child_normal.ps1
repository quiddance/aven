# The normal route never calls the legacy accessibility-based browser launcher.
function Invoke-PinnedChildNormal {
    $report.normal_renderer_accessibility_flag = $false
    $report.renderer_ax_queries = 0
    $report.global_ax_queries = 0
    $report.winui_command_queries = 0
    $report.native = [Collections.Generic.List[object]]::new()
    $report.renderer_cancel_requested = $true
    $RendererCancel = $true
    $CaptureOwned = [bool]$CaptureHelper
    function Wait-Normal([string]$Context,[scriptblock]$Read,[int]$Seconds=15) {
        $timer=[Diagnostics.Stopwatch]::StartNew()
        do {
            if($browser -and $browser.HasExited){throw "Owned browser exited before $Context."}
            if($fixture.HasExited){throw 'Owned loopback server exited.'}
            $value=& $Read;if($value){return $value};Start-Sleep -Milliseconds 50
        } while($timer.Elapsed.TotalSeconds -lt $Seconds)
        throw "Timed out waiting for $Context."
    }
    try {
    $url=$seed.origin+'/normal-child';$data=Join-Path $temp 'browser'
    $options=@('--aven-desktop','--aven-winui-island','--aven-desktop-swift','--aven-pinned-private-window','--mute-audio','--lang=en-US',('--user-data-dir="'+$data+'"'))
    $report.launch_flags=@('--aven-desktop','--aven-winui-island','--aven-desktop-swift','--aven-pinned-private-window','--mute-audio','--lang=en-US','--user-data-dir=<owned temporary>')
    $script:browser=Start-Process -FilePath $exe -ArgumentList $options -WorkingDirectory $stage -PassThru
    $browserPid=$browser.Id;$report.pid=$browserPid;$report.phase='primary_native_ready'
    function Native-OwnerReady([IntPtr]$Owner) {
        [AvenPinnedInput]::IsWindow($Owner) -and [AvenPinnedInput]::Owner($Owner) -eq $browserPid -and
            [AvenPinnedInput]::IsWindowVisible($Owner) -and [AvenPinnedInput]::IsWindowEnabled($Owner) -and
            [AvenPinnedInput]::GetForegroundWindow() -eq $Owner -and [AvenPinnedInput]::IsDefaultInputDesktop() -and
            [AvenPinnedInput]::NormalInputIdle($Owner,$browserPid)
    }
    function Native-Snapshot([IntPtr]$Owner) {
        if(!(Native-OwnerReady $Owner)){return}
        $focus=[AvenPinnedInput]::FocusedWindow($Owner);$direct=[AvenPinnedInput]::DirectChild($Owner,$focus)
        if(!$focus -or [AvenPinnedInput]::Owner($focus) -ne $browserPid){return}
        [pscustomobject]@{owner=$Owner.ToInt64();focus=$focus.ToInt64();focus_class=[AvenPinnedInput]::ClassName($focus)
            direct=$direct.ToInt64();direct_class=[AvenPinnedInput]::ClassName($direct);foreground=$true}
    }
    function WinUI-Command([IntPtr]$Owner) {
        $native=Native-Snapshot $Owner
        if(!$native -or $native.focus_class -cne 'InputSiteWindowClass' -or
            $native.direct_class -cne 'Microsoft.UI.Content.DesktopChildSiteBridge'){return}
        $commandRoots=[Collections.Generic.List[object]]::new()
        $commandRoots.Add([pscustomobject]@{hwnd=[IntPtr]$native.focus;popup=$false})
        foreach($popup in [AvenPinnedInput]::NormalOwnedWindows($browserPid)){
            if([AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                [AvenPinnedInput]::GetAncestor($popup,3) -eq $Owner -and
                [AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::IsWindowEnabled($popup)){
                $commandRoots.Add([pscustomobject]@{hwnd=$popup;popup=$true})
            }
        }
        $commandFields=[Collections.Generic.Dictionary[string,object]]::new([StringComparer]::Ordinal)
        $condition=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Search or Enter URL')
        foreach($commandRoot in $commandRoots){
            if([AvenPinnedInput]::Owner($commandRoot.hwnd) -ne $browserPid){continue}
            if($commandRoot.popup){
                if([AvenPinnedInput]::ClassName($commandRoot.hwnd) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
                    [AvenPinnedInput]::GetAncestor($commandRoot.hwnd,3) -ne $Owner -or
                    ![AvenPinnedInput]::IsWindowVisible($commandRoot.hwnd) -or ![AvenPinnedInput]::IsWindowEnabled($commandRoot.hwnd)){continue}
            } elseif([AvenPinnedInput]::FocusedWindow($Owner) -ne $commandRoot.hwnd -or
                [AvenPinnedInput]::ClassName($commandRoot.hwnd) -cne 'InputSiteWindowClass' -or
                [AvenPinnedInput]::GetParent([IntPtr]$native.direct) -ne $Owner){continue}
            # Every UIA root is an exact owned WinUI InputSite or visible owned WinUI popup.
            $root=[Windows.Automation.AutomationElement]::FromHandle($commandRoot.hwnd)
            if(!$root -or $root.Current.ProcessId -ne $browserPid){continue}
            $report.winui_command_queries++
            $matchedItems=[Collections.Generic.List[object]]::new()
            if($root.Current.Name -ceq 'Search or Enter URL'){$matchedItems.Add($root)}
            foreach($field in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)){$matchedItems.Add($field)}
            foreach($field in $matchedItems){
                $current=$field.Current
                if($current.ProcessId -ne $browserPid -or $current.ControlType -ne [Windows.Automation.ControlType]::Edit -or
                    $current.Name -cne 'Search or Enter URL' -or $current.IsOffscreen -or !$current.IsEnabled -or !$current.HasKeyboardFocus){continue}
                $commandId=$field.GetRuntimeId()-join ','
                if($commandId -and !$commandFields.ContainsKey($commandId)){
                    $commandFields.Add($commandId,[pscustomobject]@{native=$native;field=$field;id=$commandId;root=$commandRoot})
                }
            }
        }
        if($commandFields.Count -gt 1){throw 'Multiple exact focused WinUI command fields.'}
        if($commandFields.Count -ne 1){return}
        $candidate=$null
        foreach($entry in $commandFields.Values){$candidate=$entry;break}
        $after=Native-Snapshot $Owner
        if(!$after -or $after.focus -ne $native.focus -or $after.direct -ne $native.direct -or
            $after.focus_class -cne 'InputSiteWindowClass' -or
            $after.direct_class -cne 'Microsoft.UI.Content.DesktopChildSiteBridge' -or
            [AvenPinnedInput]::GetParent([IntPtr]$after.direct) -ne $Owner){return}
        if([AvenPinnedInput]::Owner($candidate.root.hwnd) -ne $browserPid){return}
        if($candidate.root.popup -and
            ([AvenPinnedInput]::ClassName($candidate.root.hwnd) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
             [AvenPinnedInput]::GetAncestor($candidate.root.hwnd,3) -ne $Owner -or
             ![AvenPinnedInput]::IsWindowVisible($candidate.root.hwnd) -or ![AvenPinnedInput]::IsWindowEnabled($candidate.root.hwnd))){return}
        $current=$candidate.field.Current
        if($current.ProcessId -ne $browserPid -or $current.ControlType -ne [Windows.Automation.ControlType]::Edit -or
            $current.Name -cne 'Search or Enter URL' -or $current.IsOffscreen -or !$current.IsEnabled -or !$current.HasKeyboardFocus -or
            ($candidate.field.GetRuntimeId()-join ',') -cne $candidate.id){return}
        $candidate
    }
    function State {Invoke-RestMethod -UseBasicParsing -Uri ($seed.origin+'/smoke-results') -TimeoutSec 2}
    function Observe-NormalOwnedWindows {
        $foreground=[AvenPinnedInput]::GetForegroundWindow()
        $rows=@(foreach($owned in [AvenPinnedInput]::NormalOwnedWindows($browserPid)) {
            $ownedFocus=[AvenPinnedInput]::FocusedWindow($owned)
            $row=[ordered]@{hwnd=$owned.ToInt64();class=[AvenPinnedInput]::ClassName($owned)
                visible=[AvenPinnedInput]::IsWindowVisible($owned);enabled=[AvenPinnedInput]::IsWindowEnabled($owned)
                foreground=$foreground -eq $owned;focus_owned=$ownedFocus -and [AvenPinnedInput]::Owner($ownedFocus) -eq $browserPid}
            if($row.focus_owned){$row.focus=$ownedFocus.ToInt64();$row.focus_class=[AvenPinnedInput]::ClassName($ownedFocus)}
            $row
        })
        [ordered]@{foreground_owned=[AvenPinnedInput]::Owner($foreground) -eq $browserPid;windows=$rows}
    }
    function Same-Document {
        $state=State
        if(@($state.requests).Count -ne 2 -or ($state.requests -join ',') -cne '/normal-primary,/normal-child' -or
            @($state.loads.normal_primary).Count -ne 1 -or $state.loads.normal_primary[0] -cne $primaryDocument -or
            @($state.loads.normal_child).Count -ne 1 -or $state.loads.normal_child[0] -cne $document -or
            @($state.events|Where-Object {$_ -clike ('/event/normal-keys/'+$document+'/retired/*')}).Count){throw 'Original normal document/request changed.'}
        $state
    }
    function Native-Renderer {
        $native=Native-Snapshot $child
        if(!$native -or $native.focus_class -cne 'Chrome_RenderWidgetHostHWND' -or
            $native.direct_class -cne 'Chrome_WidgetWin_1' -or
            [AvenPinnedInput]::GetParent([IntPtr]$native.focus).ToInt64() -ne $native.direct){return}
        $viewports=@([AvenPinnedInput]::ChromiumChildren($child,$browserPid) | Where-Object {
            [AvenPinnedInput]::GetParent($_) -eq $child -and
                [AvenPinnedInput]::ClassName($_) -ceq 'Chrome_WidgetWin_1'
        })
        if($viewports.Count -ne 1 -or $viewports[0].ToInt64() -ne $native.direct){return}
        if($renderer -and ($native.focus -ne $renderer.focus -or $native.direct -ne $renderer.direct)){throw 'Original native renderer identity changed.'}
        $native
    }
    function Trusted-Pulse([string]$PulseKind) {
        $before=@((Same-Document).events);$focus=Native-Renderer
        if(!$focus){throw 'Exact native renderer unavailable before typed pulse.'}
        [AvenPinnedInput]::PressLowercase($child,$browserPid,[IntPtr]$focus.focus,'x')
        $prefix='/event/normal-keys/'+$document+'/'
        Wait-Normal 'trusted x and exact original value' {
            $new=@((Same-Document).events|Select-Object -Skip $before.Count)
            $new -ccontains ($prefix+'key/x//true/true') -and $new -ccontains ($prefix+'value//x/true/true')
        }|Out-Null
        [AvenPinnedInput]::PressBackspace($child,$browserPid,[IntPtr]$focus.focus)
        Wait-Normal 'trusted Backspace restores original empty value' {
            $new=@((Same-Document).events|Select-Object -Skip $before.Count)
            $keys=@($new|Where-Object {$_.StartsWith($prefix+'key/',[StringComparison]::Ordinal)})
            $values=@($new|Where-Object {$_.StartsWith($prefix+'value/',[StringComparison]::Ordinal)})
            $keys.Count -eq 2 -and $keys[0] -ceq ($prefix+'key/x//true/true') -and
                $keys[1] -ceq ($prefix+'key/Backspace/x/true/true') -and $values.Count -eq 2 -and
                $values[0] -ceq ($prefix+'value//x/true/true') -and $values[1] -ceq ($prefix+'value///true/true')
        }|Out-Null
        if(!(Native-Renderer)){throw 'Typed pulse changed the exact native renderer focus.'}
        $report[$PulseKind]=[ordered]@{trusted_x_backspace=$true;original_value_restored=$true;exact_key_value_count=$true;document=$document
            events=@((Same-Document).events|Select-Object -Skip $before.Count)}
    }
    $primary=Wait-Normal -Context 'native primary' -Read {$p=[AvenPinnedInput]::VisiblePrimary($browserPid);if($p -and (Native-OwnerReady $p)){$p}} -Seconds $PinnedCaseStartupSeconds
    $normalIdentity = Browser-Identity
    if ($normalIdentity.CommandLine -match '(?:^|\s)--force-renderer-accessibility(?:=|\s|$)') {
        throw 'Normal mode must use default renderer accessibility.'
    }
    $report.primary_visible=Observe-NormalOwnedWindows
    $readyState=Wait-Normal -Context 'restored primary document DOM ready after native owner setup' -Read {
        $state=State
        if(@($state.requests).Count -eq 1 -and $state.requests[0] -ceq '/normal-primary' -and
            @($state.loads.normal_primary).Count -eq 1 -and
            $state.events -ccontains ('/event/normal-primary/'+$state.loads.normal_primary[0]+'/ready') -and
            (Native-OwnerReady $primary)){$state}
    } -Seconds $PinnedCaseStartupSeconds
    $primaryDocument=$readyState.loads.normal_primary[0]
    $primaryFocus=Wait-Normal 'native primary input after restored document ready' {Native-Snapshot $primary}
    $report.primary_ready=[ordered]@{document=$primaryDocument;request_count=1;dom_ready=$true
        native=$primaryFocus;owned_windows=Observe-NormalOwnedWindows}
    $report.phase='regular_child_after_one_control_n'
    [AvenPinnedInput]::PressControlN($primary,$browserPid,[IntPtr]$primaryFocus.focus)
    $report.control_n_sent=$true
    $child=Wait-Normal 'one native regular child' {
        $children=@([AvenPinnedInput]::VisibleRegularChildren($browserPid))
        if($children.Count -gt 1){throw 'Multiple native children.'}
        if($children.Count -eq 1 -and (Native-OwnerReady $children[0])){$children[0]}
    }
    $report.phase='child_command';$command=Wait-Normal 'owned WinUI blank command' {WinUI-Command $child}
    $value=$command.field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
    if($value.Current.Value -cne ''){throw 'Initial child command is not blank.'};$value.SetValue($url)
    $same=WinUI-Command $child
    if(!$same -or $same.id -cne $command.id -or $same.native.focus -ne $command.native.focus -or $value.Current.Value -cne $url){throw 'Exact WinUI submit target changed.'}
    $queriesBefore=$report.winui_command_queries
    [AvenPinnedInput]::PressEnter($child,$browserPid,[IntPtr]$command.native.focus)
    $command=$same=$value=$null
    $report.phase='automatic_commit_no_ax'
    $loaded=Wait-Normal 'one normal loopback document' {$s=State;if(@($s.loads.normal_child).Count -eq 1){$s}}
    $document=$loaded.loads.normal_child[0];$renderer=$null
    $renderer=Wait-Normal 'automatic exact native renderer before page input' {Native-Renderer}
    $report.native.Add($renderer)
    $prefix='/event/normal-keys/'+$document+'/'
    Wait-Normal 'normal document loaded beacon' {
        @((Same-Document).events|Where-Object {$_ -ceq ($prefix+'loaded///false/true') -or
            $_ -ceq ($prefix+'loaded///false/false')}).Count -eq 1
    }|Out-Null
    [AvenPinnedInput]::PressTab($child,$browserPid,[IntPtr]$renderer.focus,$false)
    Wait-Normal 'one trusted Tab and real draft focus without AX query' {
        $events=(Same-Document).events
        @($events|Where-Object {$_ -clike ($prefix+'tab/Tab/*')}).Count -eq 1 -and
            $events -ccontains ($prefix+'edit-focus///true/true')
    }|Out-Null
    Trusted-Pulse 'automatic_commit'
    if($report.winui_command_queries -ne $queriesBefore){throw 'An accessibility query occurred during normal page proof.'}
    $report.automatic_commit.native_renderer_before_pointer=$true
    $report.automatic_commit.one_trusted_tab=$true
    $report.normal_proof_completed=$true
    if($RendererCancel) {
        $report.phase='renderer_command_cancel_no_ax'
        [AvenPinnedInput]::PressControlT($child,$browserPid,[IntPtr]$renderer.focus)
        $cancel=Wait-Normal 'exact WinUI blank command from renderer CtrlT' {WinUI-Command $child}
        if($cancel.field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).Current.Value -cne ''){throw 'Renderer CtrlT command is not blank.'}
        [AvenPinnedInput]::PressEscape($child,$browserPid,[IntPtr]$cancel.native.focus);$cancel=$null
        $returned=Wait-Normal 'same native renderer after exact Escape' {Native-Renderer};$report.native.Add($returned)
        Trusted-Pulse 'renderer_cancel'
    }
    if($CaptureOwned) {
        $capture=[ordered]@{status='unavailable'};$report.capture=$capture
        try {
            $helper=$CaptureHelper
            $helperHash=$CaptureHelperSha256
            $file=Get-Item -LiteralPath $helper -Force
            if($file.PSIsContainer -or $file.LinkType -or $file.Length -le 0 -or
                ($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                (Get-FileHash -LiteralPath $helper).Hash -cne $helperHash){throw 'Exact owned WGC helper differs.'}
            $beforeCapture=Native-Renderer;if(!$beforeCapture){throw 'Exact native owner unavailable for capture.'}
            $bmp=Join-Path $temp 'normal-child.bmp';$png=Join-Path $run 'normal-child.png'
            $captureArgs='{0} {1} "{2}" "{3}"' -f $child.ToInt64(),$browserPid,$exe,$bmp
            $start=[Diagnostics.ProcessStartInfo]::new($helper,$captureArgs);$start.UseShellExecute=$false;$start.CreateNoWindow=$true
            $captureProcess=[Diagnostics.Process]::Start($start)
            try {
                if(!$captureProcess.WaitForExit(10000) -or $captureProcess.ExitCode -ne 0){throw 'Owned WGC capture did not finish.'}
            } finally {if(!$captureProcess.HasExited){$captureProcess.Kill();$null=$captureProcess.WaitForExit(1000)};$captureProcess.Dispose()}
            $afterCapture=Native-Renderer
            if(!$afterCapture -or $afterCapture.focus -ne $beforeCapture.focus){throw 'Owned capture changed native focus.'}
            $image=[Drawing.Bitmap]::new($bmp)
            try {
                $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew)
                try {$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}
                $capture.status='exact_owned_window_captured';$capture.hwnd=$child.ToInt64();$capture.owner=$browserPid
                $capture.helper_sha256=$helperHash;$capture.artifact='normal-child.png'
                $capture.png_sha256=(Get-FileHash -LiteralPath $png).Hash;$capture.width=$image.Width;$capture.height=$image.Height
            } finally {$image.Dispose()}
        } catch {$capture.error_type=$_.Exception.GetBaseException().GetType().Name}
    }
    $report.fixture=Same-Document
    $saved=[IO.File]::ReadAllText((Join-Path $data 'Default\Workspace.json'))|ConvertFrom-Json
    $space=@($saved.spaces|Where-Object {$_.id -ceq $seed.space -and $_.profileID -ceq $seed.profile})
    $tabs=@($space.tabs|Where-Object {$_.url -ceq $url})
    if($saved.selectedSpaceID -cne $seed.space -or $space.Count -ne 1 -or $tabs.Count -ne 1 -or $tabs[0].id -ceq $seed.primary_tab){throw 'Child committed tab/profile custody differs.'}
    $report.swift_tab=$tabs[0].id;$report.profile=$seed.profile
    $report.phase='normal_close'
    if(!(Native-OwnerReady $child) -or ![AvenPinnedInput]::PostMessage($child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)){throw 'Exact child close refused.'}
    Wait-Normal 'normal child retired and same primary foreground' {![AvenPinnedInput]::IsWindow($child) -and (Native-OwnerReady $primary)}|Out-Null
    if(![AvenPinnedInput]::PostMessage($primary,0x10,[IntPtr]::Zero,[IntPtr]::Zero)){throw 'Exact primary close refused.'}
    if(!$browser.WaitForExit(15000) -or $browser.ExitCode -ne 0){throw 'The exact browser did not exit normally.'}
    $report.exit_code=0;$report.phase='passed'
    } catch {
        try { $report.last_owned_native = Observe-NormalOwnedWindows; $report.last_fixture = State }
        catch { $report.final_observation_error = $_.Exception.GetBaseException().GetType().Name }
        throw
    }
}
