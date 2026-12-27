# NEW move-only hover scenario. The reviewed RAM hook stops after the first accepted Sidebar row join.
function Invoke-PinnedSplitHoverWitness($Selected, $Unselected) {
    $feature.scenario = 'regular-split-hover'
    $report.scenario = 'regular-split-hover'
    $report.original_six_join_case_executed = $false
    $hover = [ordered]@{status='setup';phase='baseline';original_six_join_case_executed=$false;
        public_entry_alias='SidebarSplitJoin';scope='regular primary; first row-join setup admission pending';
        checks=[Collections.Generic.List[string]]::new();pending=[Collections.Generic.List[string]]::new();
        history=[Collections.Generic.List[object]]::new();history_truncated=$false;
        captures=[Collections.Generic.List[object]]::new();moves=[Collections.Generic.List[object]]::new();
        unload_decisions=[Collections.Generic.List[object]]::new()}
    $feature.split_hover = $hover
    Feature-Require ($feature.Contains('sidebar_split_join') -and $Selected -and $Unselected -and
        $join.gestures.Count -eq 1 -and $join.checks.Count -eq 1 -and (RJ-Live)) 'Hover must begin after only the exact first Sidebar join.'
    $hover.setup_first_join = @{checks=@($join.checks);gestures=@($join.gestures);
        initial_target_unloaded=$join.initial_target_unloaded}
    $feature.Remove('sidebar_split_join')
    if (!$join.initial_target_unloaded) {
        $hover.status='refused_setup'
        $hover.pending.Add('The first target was already loaded; the unloaded-target route is not qualified.')
        throw 'The focused hover setup requires the observed initial_target_unloaded flag to be true.'
    }
    $hover.scope='regular primary; move-only hover after observed unloaded-target first join'
    $requests = @((RJ-State).sources)
    Feature-Require ($requests.Count -eq 2 -and @($requests.role|Sort-Object -Unique).Count -eq 2 -and
        @($requests|Where-Object {$_.role -cnotin @('primary','row-join-b')}).Count -eq 0 -and
        $pages.Count -eq 1 -and $pages.ContainsKey('a')) 'Only original A and the first joined B may be loaded.'
    $root = [Windows.Automation.AutomationElement]::FromHandle($Unselected.viewport)
    foreach ($entry in @(@('document_node','Multiwindow document state'),@('profile_node','Multiwindow profile state'),
        @('trusted_node','Feature trusted input'))) {
        $node=Find-Named $root ($entry[1]+$Unselected.suffix) $featureEdit
        Feature-Require ([bool]$node) 'The untouched joined B document lost its read-only witness.'
        $Unselected|Add-Member NoteProperty $entry[0] $node
    }
    $Unselected|Add-Member NoteProperty document ((RJ-Read $Unselected.document_node)|ConvertFrom-Json)
    $Unselected|Add-Member NoteProperty profile ((RJ-Read $Unselected.profile_node)|ConvertFrom-Json)
    Feature-Require ($Unselected.value -ceq '' -and $Unselected.document.token -ceq $Unselected.token -and
        $Unselected.document.draft -ceq '' -and (RJ-Read $Unselected.trusted_node) -ceq '' -and
        $Unselected.profile.token -ceq $Unselected.token -and $Unselected.profile.cookie -ceq 'personal' -and
        $Unselected.profile.storage -ceq 'personal') 'B must retain its initial empty document without warming or selection.'
    $pages['b']=$Unselected
    $hover.status='running'
    $timer = [Diagnostics.Stopwatch]::StartNew()
    $baseline = Saved-Workspace
    $baselineFocus = Feature-Focus
    $viewport = $Selected.viewport
    $viewportFrame = [AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$viewport)
    $primaryFrame = [AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid)
    $dpi = [AvenPinnedInput]::GetDpiForWindow($featureOwner)
    $scale = $dpi / 96.0
    $selectedFrame = ([Windows.Automation.AutomationElement]::FromHandle($Selected.renderer)).Current.BoundingRectangle
    $targetFrame = ([Windows.Automation.AutomationElement]::FromHandle($Unselected.renderer)).Current.BoundingRectangle
    Feature-Require ($baselineFocus -and $baselineFocus.front -eq $featureOwner -and
        $baselineFocus.id -ceq $Selected.id -and $baselineFocus.native -eq $Selected.renderer -and
        (RJ-Space).selectedTabID -ceq $Selected.tab -and $Selected.tab -cne $Unselected.tab -and
        $Unselected.viewport -eq $viewport -and !$selectedFrame.IsEmpty -and !$targetFrame.IsEmpty -and
        $dpi -gt 0 -and [bool]$CaptureHelper) 'The exact selected and unselected live panes are not ready.'
    $hover.setup = @{selected=$Selected.tab;unselected=$Unselected.tab;selected_edit=$Selected.id;
        unselected_edit=$Unselected.id;selected_renderer=$Selected.renderer.ToInt64();
        unselected_renderer=$Unselected.renderer.ToInt64();viewport=$viewport.ToInt64();
        focus=$baselineFocus.id;native_focus=$baselineFocus.native.ToInt64();birth=$birth;dpi=$dpi;
        stage=$report.stage_before.receipt_sha256;metadata=$report.sidebar_split_join_admission.metadata_sha256;
        setup_route='first-sidebar-join-only';primary_frame=$primaryFrame.ToString();viewport_frame=$viewportFrame.ToString();
        selected_frame=$selectedFrame.ToString();unselected_frame=$targetFrame.ToString();
        selected_document=$Selected.token;unselected_document=$Unselected.token}
    $hover.documents=@{selected=$Selected.document;unselected=$Unselected.document}
    $lastPoint = $null

    function SH-Scene {
        if (!(RJ-Identity) -or [AvenPinnedInput]::Owner($featureOwner) -ne $featurePid -or
            [AvenPinnedInput]::GetForegroundWindow() -ne $featureOwner -or
            ![AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) { return $false }
        $queue = [AvenPinnedInput]::ProbeGuiState($featureOwner)
        $focus = Feature-Focus
        if ($queue.Count -ne 7 -or $queue[4] -ne 0 -or !$focus -or
            $focus.front -ne $baselineFocus.front -or $focus.native -ne $baselineFocus.native -or
            $focus.id -cne $baselineFocus.id -or !((RJ-Live) -and (Feature-JsonEqual @((RJ-State).sources) $requests)) -or
            !(Feature-JsonEqual (Saved-Workspace) $baseline) -or
            ![AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($primaryFrame) -or
            ![AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$viewport).Equals($viewportFrame) -or
            !([Windows.Automation.AutomationElement]::FromHandle($Selected.renderer)).Current.BoundingRectangle.Equals($selectedFrame) -or
            !([Windows.Automation.AutomationElement]::FromHandle($Unselected.renderer)).Current.BoundingRectangle.Equals($targetFrame)) { return $false }
        $true
    }
    function SH-Popup {
        $found = @(foreach ($root in Feature-Roots) {
            $hwnd = [IntPtr]$root.Current.NativeWindowHandle
            if ([AvenPinnedInput]::ClassName($hwnd) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
                [AvenPinnedInput]::Owner($hwnd) -ne $featurePid -or
                [AvenPinnedInput]::ModalOwner($hwnd) -ne $featureOwner) { continue }
            $grip = Find-Named $root 'Split layout and pane actions' $featureButton
            $detach = Find-Named $root 'Unsplit Tile' $featureButton
            $close = Find-Named $root 'Close Tile' $featureButton
            if (!$grip -or !$detach -or !$close) { continue }
            $frame = [AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$hwnd)
            $thread = [AvenPinnedInput]::ProbeGuiState($hwnd)
            $ownerThread = [AvenPinnedInput]::ProbeGuiState($featureOwner)
            if ($frame.IsEmpty -or $thread.Count -ne 7 -or $ownerThread.Count -ne 7 -or
                $thread[0] -ne $ownerThread[0]) { continue }
            $buttons = @($grip,$detach,$close)
            if (@($buttons|Where-Object {$_.Current.ProcessId -ne $featurePid -or $_.Current.IsOffscreen -or
                $_.Current.BoundingRectangle.IsEmpty}).Count) { continue }
            [pscustomobject]@{hwnd=$hwnd;frame=$frame;grip=$grip;detach=$detach;close=$close;
                ids=@($buttons|ForEach-Object {$_.GetRuntimeId()-join ','})}
        })
        Feature-Require ($found.Count -le 1) 'The exact three-control Split popup is ambiguous.'
        if ($found.Count -eq 1) { $found[0] }
    }
    function SH-Observe([string]$Phase) {
        Feature-Require (SH-Scene) 'Move-only hover changed the exact focus, selection, documents, frame or capture.'
        $popup = SH-Popup
        $key = $Phase+'|'+[string][bool]$popup
        if ($popup) { $key += '|'+$popup.hwnd.ToInt64()+'|'+($popup.ids -join ';')+'|'+$popup.frame.ToString() }
        if (!$hover.Contains('last_observation') -or $hover.last_observation -cne $key) {
            if ($hover.history.Count -lt 24) {
                $hover.history.Add(@{phase=$Phase;elapsed_ms=$timer.ElapsedMilliseconds;visible=[bool]$popup;
                    popup=$(if($popup){$popup.hwnd.ToInt64()}else{0});frame=$(if($popup){$popup.frame.ToString()}else{$null})})
            } else { $hover.history_truncated=$true }
            $hover.last_observation = $key
        }
        $popup
    }
    function SH-Snapshot {
        $snapshot = [ordered]@{elapsed_ms=$timer.ElapsedMilliseconds;phase=$hover.phase;
            logical_source='first joined A/B original live documents';last_guarded_move=$lastPoint;
            cause='UNRESOLVED; external scene does not expose cached publication or native leave order'}
        if (RJ-Identity) {
            $snapshot.foreground_is_owner = [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner
            $snapshot.queue = [AvenPinnedInput]::ProbeGuiState($featureOwner)
            $focus=Feature-Focus
            $snapshot.global_focus=$(if($focus){@{id=$focus.id;native=$focus.native.ToInt64();front=$focus.front.ToInt64()}}else{$null})
            $snapshot.selected = (RJ-Space).selectedTabID
            $snapshot.documents_unchanged = (RJ-Live) -and (Feature-JsonEqual @((RJ-State).sources) $requests)
            $all = @([AvenPinnedInput]::NormalOwnedWindows($featurePid))
            $snapshot.owned_window_count = $all.Count
            $snapshot.windows_truncated = $all.Count -gt 16
            $snapshot.windows = @(foreach ($hwnd in @($all|Select-Object -First 16)) {
                @{hwnd=$hwnd.ToInt64();class=[AvenPinnedInput]::ClassName($hwnd);
                    owner=[AvenPinnedInput]::ModalOwner($hwnd).ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($hwnd)}
            })
            if ($lastPoint) {
                $hit = [AvenPinnedInput]::PhysicalHitWindow($lastPoint.x,$lastPoint.y)
                $snapshot.last_point_owned_hit = [AvenPinnedInput]::Owner($hit) -eq $featurePid
                if ($snapshot.last_point_owned_hit) {
                    $snapshot.last_point_hit = @{hwnd=$hit.ToInt64();class=[AvenPinnedInput]::ClassName($hit);
                        parent=[AvenPinnedInput]::GetParent($hit).ToInt64()}
                }
            }
            # Failure-only observation: native ownership is independent of UIA's reported HWND.
            $snapshot.popup_observation = [ordered]@{status='not_admitted';popups=@();roots=@()}
            try {
                if ([AvenPinnedInput]::IsDefaultInputDesktop() -and (SH-Scene)) {
                    $ownerQueue=[AvenPinnedInput]::ProbeGuiState($featureOwner)
                    $nativePopups=@(foreach($hwnd in $all) {
                        if ([AvenPinnedInput]::ClassName($hwnd) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
                            [AvenPinnedInput]::Owner($hwnd) -ne $featurePid -or
                            [AvenPinnedInput]::ModalOwner($hwnd) -ne $featureOwner -or
                            ![AvenPinnedInput]::IsWindowVisible($hwnd)) {continue}
                        $queue=[AvenPinnedInput]::ProbeGuiState($hwnd)
                        $frame=[AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$hwnd)
                        if ($ownerQueue.Count -eq 7 -and $queue.Count -eq 7 -and
                            $queue[0] -eq $ownerQueue[0]) {
                            [pscustomobject]@{hwnd=$hwnd;frame=$frame}
                        }
                    })
                    $observation=$snapshot.popup_observation
                    $observation.status='native_owned_observed'
                    $observation.count=$nativePopups.Count;$observation.truncated=$nativePopups.Count -gt 4
                    $observation.popups=@($nativePopups|Select-Object -First 4|ForEach-Object {
                        @{hwnd=$_.hwnd.ToInt64();frame=$_.frame.ToString();frame_authenticated=!$_.frame.IsEmpty;
                            enabled=[AvenPinnedInput]::IsWindowEnabled($_.hwnd);same_owner_thread=$true}
                    })
                    if ($nativePopups.Count -eq 1 -and !$nativePopups[0].frame.IsEmpty) {
                        $popup=$nativePopups[0].hwnd
                        $observation.probe_guards=@{valid_own_popup=$true;
                            wrong_pid_refused=[AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,($featurePid+1),$popup).IsEmpty;
                            non_popup_refused=[AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$featureOwner).IsEmpty;
                            zero_refused=[AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,[IntPtr]::Zero).IsEmpty}
                        Feature-Require ($observation.probe_guards.wrong_pid_refused -and
                            $observation.probe_guards.non_popup_refused -and $observation.probe_guards.zero_refused) 'Read-only primary popup probe accepted an invalid role.'
                    }
                    # One exact native-popup WGC only; no desktop or primary capture.
                    if ($nativePopups.Count -eq 1 -and !$nativePopups[0].frame.IsEmpty) {
                        $expected=$nativePopups[0];$hwnd=$expected.hwnd
                        $queue=[AvenPinnedInput]::ProbeGuiState($hwnd)
                        Feature-Require ((SH-Scene) -and [AvenPinnedInput]::IsDefaultInputDesktop() -and
                            [AvenPinnedInput]::Owner($hwnd) -eq $featurePid -and
                            [AvenPinnedInput]::ClassName($hwnd) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                            [AvenPinnedInput]::ModalOwner($hwnd) -eq $featureOwner -and [AvenPinnedInput]::IsWindowVisible($hwnd) -and
                            $queue.Count -eq 7 -and $queue[0] -eq $ownerQueue[0] -and
                            [AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$hwnd).Equals($expected.frame) -and
                            (Get-FileHash -LiteralPath $CaptureHelper).Hash -ieq $CaptureHelperSha256) 'Failure popup capture source changed.'
                        $bmp=Join-Path $temp 'hover-failure-owned-popup.bmp';$png=Join-Path $run 'hover-failure-owned-popup.png'
                        Feature-Require (!(Test-Path -LiteralPath $bmp) -and !(Test-Path -LiteralPath $png)) 'Failure popup capture paths already exist.'
                        $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,('{0} {1} "{2}" "{3}"' -f $hwnd.ToInt64(),$featurePid,$exe,$bmp))
                        $start.UseShellExecute=$false;$start.CreateNoWindow=$true;$capture=[Diagnostics.Process]::Start($start)
                        try {Feature-Require ($capture.WaitForExit(10000) -and $capture.ExitCode -eq 0) 'Failure owned-popup WGC capture failed.'}
                        finally {if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)};$capture.Dispose()}
                        $queue=[AvenPinnedInput]::ProbeGuiState($hwnd)
                        Feature-Require ((SH-Scene) -and [AvenPinnedInput]::IsDefaultInputDesktop() -and
                            [AvenPinnedInput]::Owner($hwnd) -eq $featurePid -and
                            [AvenPinnedInput]::ClassName($hwnd) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                            [AvenPinnedInput]::ModalOwner($hwnd) -eq $featureOwner -and
                            [AvenPinnedInput]::IsWindowVisible($hwnd) -and [AvenPinnedInput]::IsWindowEnabled($hwnd) -and
                            $queue.Count -eq 7 -and $queue[0] -eq $ownerQueue[0] -and
                            [AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$hwnd).Equals($expected.frame)) 'The exact failure popup changed during WGC.'
                        $image=[Drawing.Bitmap]::new($bmp)
                        try {$stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew);try {$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}}
                        finally {$image.Dispose()}
                        $observation.capture=@{artifact='hover-failure-owned-popup.png';sha256=(Get-FileHash -LiteralPath $png).Hash;
                            hwnd=$hwnd.ToInt64();frame=$expected.frame.ToString();primary_only=$false}
                    } else {$observation.capture_refused='requires exactly one native popup and a frame authenticated by the existing helper'}
                    $roots=[Collections.Generic.List[object]]::new()
                    foreach($entry in @(@{kind='primary';hwnd=$featureOwner})+@($nativePopups|Select-Object -First 4|ForEach-Object {@{kind='popup';hwnd=$_.hwnd}})) {
                        Feature-Require ((SH-Scene) -and [AvenPinnedInput]::IsDefaultInputDesktop()) 'Failure popup observation lost its exact scene.'
                        $record=[ordered]@{kind=$entry.kind;native_hwnd=$entry.hwnd.ToInt64();buttons=@()}
                        try {
                            $queue=[AvenPinnedInput]::ProbeGuiState($entry.hwnd)
                            Feature-Require ([AvenPinnedInput]::Owner($entry.hwnd) -eq $featurePid -and
                                [AvenPinnedInput]::IsWindowVisible($entry.hwnd) -and $queue.Count -eq 7 -and
                                $queue[0] -eq $ownerQueue[0] -and ($entry.kind -ceq 'primary' -or
                                ([AvenPinnedInput]::ClassName($entry.hwnd) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                                [AvenPinnedInput]::ModalOwner($entry.hwnd) -eq $featureOwner))) 'Failure UIA native root changed.'
                            $root=[Windows.Automation.AutomationElement]::FromHandle($entry.hwnd)
                            $current=$root.Current
                            $record.root=@{native_hwnd=$current.NativeWindowHandle;control_type=$current.ControlType.Id;offscreen=$current.IsOffscreen;
                                process_id=$current.ProcessId;runtime_id=($root.GetRuntimeId()-join ',')}
                            $record.buttons=@(foreach($name in @('Split layout and pane actions','Unsplit Tile','Close Tile')) {
                                $query=[Windows.Automation.AndCondition]::new(
                                    (Property ([Windows.Automation.AutomationElement]::NameProperty) $name),
                                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton))
                                $matchedItems=$root.FindAll([Windows.Automation.TreeScope]::Descendants,$query)
                                @{expected=$name;count=$matchedItems.Count;truncated=$matchedItems.Count -gt 4;
                                    root_self_match=($current.ControlType -eq $featureButton -and $current.Name -ceq $name);
                                    matches=@(for($i=0;$i -lt [Math]::Min(4,$matchedItems.Count);$i++) {
                                        $node=$matchedItems.Item($i);$value=$node.Current
                                        @{bounds=$value.BoundingRectangle.ToString();runtime_id=($node.GetRuntimeId()-join ',');native_hwnd=$value.NativeWindowHandle;
                                            process_id=$value.ProcessId;enabled=$value.IsEnabled;offscreen=$value.IsOffscreen}
                                    })}
                            })
                        } catch {$record.error_type=$_.Exception.GetBaseException().GetType().FullName}
                        $roots.Add($record)
                    }
                    $observation.roots=@($roots)
                    $observation.scene_still_exact=(SH-Scene) -and [AvenPinnedInput]::IsDefaultInputDesktop()
                }
            } catch {$snapshot.popup_observation.error_type=$_.Exception.GetBaseException().GetType().FullName}
        }
        $snapshot
    }
    function SH-Move([int]$X,[int]$Y,[ValidateSet('page','popup','sidebar')][string]$Surface,$Popup) {
        Feature-Require (SH-Scene) 'The exact hover scene changed before its one pointer movement.'
        $hit = [AvenPinnedInput]::PhysicalHitWindow($X,$Y)
        if ($Surface -ceq 'page') {
            Feature-Require ($targetFrame.Contains($X,$Y) -and
                [AvenPinnedInput]::PageHit($featureOwner,$featurePid,$X,$Y) -eq $viewport -and
                $hit -eq $Unselected.renderer) 'The hover point is not in the exact unselected renderer.'
        } elseif ($Surface -ceq 'popup') {
            Feature-Require ($Popup -and [AvenPinnedInput]::GetAncestor($hit,2) -eq $Popup.hwnd -and
                [AvenPinnedInput]::ModalOwner($Popup.hwnd) -eq $featureOwner) 'The strip point left its authenticated popup.'
        } else {
            Feature-Require ([AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$X,$Y) -eq $island) 'The exit point is not in the exact main Sidebar island.'
        }
        [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$X,$Y,($Surface -ceq 'popup'))
        Feature-Require (SH-Scene) 'The exact scene changed during its pointer movement.'
        $move=[pscustomobject]@{x=$X;y=$Y;surface=$Surface;elapsed_ms=$timer.ElapsedMilliseconds}
        $hover.moves.Add($move)
        $move
    }
    function SH-Hold([string]$Phase,$Expected) {
        $watch = [Diagnostics.Stopwatch]::StartNew()
        $null = Wait-For 'the same hover strip remains while the pointer is stationary' {
            $current = SH-Observe $Phase
            Feature-Require ($current -and $current.hwnd -eq $Expected.hwnd -and
                ($current.ids -join ';') -ceq ($Expected.ids -join ';')) 'The observed hover strip retired or replaced while stationary.'
            $watch.ElapsedMilliseconds -ge 250
        }
    }
    function SH-Capture([string]$Label,$Expected) {
        $current = SH-Observe ('capture-'+$Label)
        Feature-Require ($current -and $current.hwnd -eq $Expected.hwnd -and
            $current.frame.Equals($Expected.frame) -and ($current.ids -join ';') -ceq ($Expected.ids -join ';') -and
            (Get-FileHash -LiteralPath $CaptureHelper).Hash -ieq $CaptureHelperSha256) 'The exact owned popup capture tuple changed.'
        $bmp = Join-Path $temp ('hover-'+$Label+'.bmp');$png = Join-Path $run ('hover-'+$Label+'.png')
        Feature-Require (!(Test-Path -LiteralPath $bmp) -and !(Test-Path -LiteralPath $png)) 'Hover capture paths already exist.'
        $start = [Diagnostics.ProcessStartInfo]::new($CaptureHelper,('{0} {1} "{2}" "{3}"' -f $Expected.hwnd.ToInt64(),$featurePid,$exe,$bmp))
        $start.UseShellExecute=$false;$start.CreateNoWindow=$true;$capture=[Diagnostics.Process]::Start($start)
        try { Feature-Require ($capture.WaitForExit(10000) -and $capture.ExitCode -eq 0) 'Exact owned-popup WGC capture failed.' }
        finally { if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)};$capture.Dispose() }
        $after = SH-Observe ('captured-'+$Label)
        Feature-Require ($after -and $after.hwnd -eq $Expected.hwnd -and $after.frame.Equals($Expected.frame) -and
            ($after.ids -join ';') -ceq ($Expected.ids -join ';')) 'The owned popup changed during capture.'
        $image=[Drawing.Bitmap]::new($bmp)
        try {$stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew);try {$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)} finally {$stream.Dispose()}}
        finally {$image.Dispose()}
        $hover.captures.Add(@{artifact='hover-'+$Label+'.png';sha256=(Get-FileHash -LiteralPath $png).Hash;
            popup=$Expected.hwnd.ToInt64();pid=$featurePid;frame=$Expected.frame.ToString();primary_only=$false})
    }

    try {
        Feature-Require (SH-Scene) 'The initial hover scene is not exact.'
        Feature-Require (!(SH-Observe 'hidden-baseline')) 'A matching Split popup was already visible before the first hover move.'
        $hover.phase='unselected-pane-reveal'
        $fieldBox=$Unselected.field.Current.BoundingRectangle
        $x=[int]($fieldBox.Left+$fieldBox.Width/3);$y=[int]($fieldBox.Top+$fieldBox.Height/2)
        $lastPoint=SH-Move -X $x -Y $y -Surface page -Popup $null
        $popup=Wait-For 'move-only hover reveals the exact three-control Split strip' {SH-Observe 'reveal'}
        Feature-Require (!$popup.frame.IsEmpty -and
            [AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$popup.hwnd).Equals($popup.frame)) 'The visible Split popup lost its authenticated primary frame.'
        Feature-Require ([AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,($featurePid+1),$popup.hwnd).IsEmpty -and
            [AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$featureOwner).IsEmpty -and
            [AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,[IntPtr]::Zero).IsEmpty) 'The primary popup read probe accepted an invalid role.'
        $boxes=@($popup.grip,$popup.detach,$popup.close)|ForEach-Object {$_.Current.BoundingRectangle}
        $left=($boxes.Left|Measure-Object -Minimum).Minimum;$right=($boxes.Right|Measure-Object -Maximum).Maximum
        $top=($boxes.Top|Measure-Object -Minimum).Minimum;$bottom=($boxes.Bottom|Measure-Object -Maximum).Maximum
        $tolerance=[Math]::Max(1.0,$scale)
        Feature-Require ([Math]::Abs(($left+$right)/2-($targetFrame.Left+$targetFrame.Width/2)) -le $tolerance -and
            [Math]::Abs(($top+$bottom)/2-($targetFrame.Top+19*$scale)) -le $tolerance -and
            [Math]::Abs(($right-$left)-69*$scale) -le $tolerance -and
            [Math]::Abs(($bottom-$top)-21*$scale) -le $tolerance) 'The actual controls are not top-center in the unselected pane.'
        $hover.controls=@{left=$left;top=$top;right=$right;bottom=$bottom;popup=$popup.hwnd.ToInt64();ids=$popup.ids;
            enabled=@($popup.grip.Current.IsEnabled,$popup.detach.Current.IsEnabled,$popup.close.Current.IsEnabled)}
        $hover.checks.Add('move-only-unselected-pane-three-controls-top-center')
        SH-Capture revealed $popup
        $hover.phase='within-pane'
        $lastPoint=SH-Move -X ([int]($fieldBox.Left+2*$fieldBox.Width/3)) -Y $y -Surface page -Popup $null
        SH-Hold within-pane $popup
        $hover.checks.Add('within-pane-stationary-retention')
        $hover.phase='enter-strip'
        $gripBox=$popup.grip.Current.BoundingRectangle
        $lastPoint=SH-Move -X ([int]($gripBox.Left+$gripBox.Width/2)) -Y ([int]($gripBox.Top+$gripBox.Height/2)) -Surface popup -Popup $popup
        SH-Hold enter-strip $popup;SH-Capture strip $popup
        $hover.checks.Add('enter-strip-without-focus-or-selection-change')
        $hover.phase='return-to-same-pane'
        $lastPoint=SH-Move -X ([int]($fieldBox.Left+2*$fieldBox.Width/3)) -Y $y -Surface page -Popup $null
        SH-Hold return-to-same-pane $popup
        $hover.checks.Add('strip-to-same-pane-retains-controls-after-fade-duration')
        $hover.phase='leave-to-sidebar'
        $menuBox=(Feature-One 'Aven Menu' $featureButton).Current.BoundingRectangle
        $lastPoint=SH-Move -X ([int]($menuBox.Left+$menuBox.Width/2)) -Y ([int]($menuBox.Top+$menuBox.Height/2)) -Surface sidebar -Popup $null
        $null=Wait-For 'the hover strip hides after leaving to the Sidebar' {!(SH-Observe 'leave-to-sidebar')}
        $hover.checks.Add('leave-to-sidebar-hides-controls')
        Feature-Require ((SH-Scene) -and !$hover.history_truncated) 'Final hover state or bounded observation history is incomplete.'
        $hover.checks.Add('two-original-docs-drafts-history-profile-requests-and-focus-unchanged')
    } catch {
        $firstFailure=$_;$hover.status='failed';$hover.first_error=$firstFailure.Exception.Message
        try {$hover.failure_state=SH-Snapshot}catch{$hover.snapshot_error_type=$_.Exception.GetBaseException().GetType().FullName}
        throw $firstFailure
    }
    $hover.phase='normal-cleanup'
    Request-Close
    for($decision=0;$decision -lt 2;$decision++) {
        $next=Wait-For 'the next exact owned unload decision or retained browser exit' {
            $script:browser.Refresh();if($script:browser.HasExited){return 'exited'}
            $front=[AvenPinnedInput]::GetForegroundWindow()
            if($front -ne $featureOwner -and [AvenPinnedInput]::Owner($front) -eq $featurePid -and
                [AvenPinnedInput]::ModalOwner($front) -eq $featureOwner -and ![AvenPinnedInput]::IsWindowEnabled($featureOwner)){'prompt'}
        }
        if($next -ceq 'exited'){break}
        $prompt=[AvenPinnedInput]::GetForegroundWindow();Feature-UnloadDecision Leave
        $hover.unload_decisions.Add(@{index=$decision;prompt=$prompt.ToInt64();decision='Leave'})
    }
    $null=Wait-For 'the retained hover browser exits normally' {$script:browser.Refresh();$script:browser.HasExited}
    Feature-Require ($hover.unload_decisions.Count -le 2 -and $script:browser.ExitCode.GetType().FullName -ceq 'System.Int32' -and
        $script:browser.ExitCode -eq 0) 'Hover normal cleanup did not retain at most two owned decisions and typed exit 0.'
    $hover.retained_exit_code=$script:browser.ExitCode;$hover.normal_browser_exit=$true
    $hover.checks.Add('normal-owned-at-most-two-decisions-and-retained-exit0')
    $hover.status='scoped_checks_passed';$hover.phase='done'
    $feature.checks.Add('regular-split-hover-only')
}
