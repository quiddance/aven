# Invoked only by the existing public feature case. No process or stage writer.
function Invoke-PinnedSettingsGeneralWitness {
    $featureOwner = $featurePrimary
    $sg = [ordered]@{ phase='setup'; expected_capability=$SettingsCapability
        primary=$featurePrimary; child=[IntPtr]::Zero; windows=@{}; pages=@{}; frames=@{};
        addresses=@{primary=($script:seed.origin+'/feature-page?settings=primary#full');
                    child=($script:seed.origin+'/feature-page?settings=child#full')};
        opens=[Collections.Generic.List[object]]::new(); activations=[Collections.Generic.List[object]]::new(); closes=[Collections.Generic.List[object]]::new() }
    $feature.settings = $sg
    $sgFullName = 'Show full URL in the address bar'
    $sgToggle = [Windows.Automation.TogglePattern]::Pattern
    $sgText = [Windows.Automation.ControlType]::Text
    $sgError = 'Could not save this setting.'

    function SG-Window([IntPtr]$Owner) {
        $matchedItems = @(foreach ($candidate in [AvenPinnedInput]::NormalOwnedWindows($featurePid)) {
            if ($candidate -ne $Owner -and [AvenPinnedInput]::ModalOwner($candidate) -eq $Owner -and
                [AvenPinnedInput]::Owner($candidate) -eq $featurePid -and
                [AvenPinnedInput]::IsWindowVisible($candidate) -and [AvenPinnedInput]::IsWindowEnabled($candidate) -and
                [AvenPinnedInput]::WindowTitle($candidate) -ceq 'Aven Settings') {
                $root = [Windows.Automation.AutomationElement]::FromHandle($candidate)
                if ($root.Current.ProcessId -eq $featurePid -and !$root.Current.IsOffscreen) { $candidate }
            }
        })
        Feature-Require ($matchedItems.Count -le 1) 'More than one Settings window belongs to the same exact browser owner.'
        if ($matchedItems.Count -eq 1) { $matchedItems[0] }
    }
    function SG-Control([IntPtr]$SettingsHandle, [string]$Name, $Type) {
        Feature-Require ([AvenPinnedInput]::Owner($SettingsHandle) -eq $featurePid -and
            [AvenPinnedInput]::IsWindowVisible($SettingsHandle)) 'The exact Settings provider retired before a control read.'
        $root = [Windows.Automation.AutomationElement]::FromHandle($SettingsHandle)
        $query = Property ([Windows.Automation.AutomationElement]::NameProperty) $Name
        $items = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query) | Where-Object {
            $_.Current.ProcessId -eq $featurePid -and !$_.Current.IsOffscreen -and
            (!$Type -or $_.Current.ControlType -eq $Type)
        })
        Feature-Require ($items.Count -le 1) ('Ambiguous exact Settings control: '+$Name)
        if ($items.Count -eq 1) { $items[0] }
    }
    function SG-SettingFocus([IntPtr]$Owner,[IntPtr]$SettingsHandle) {
        if ((SG-Window $Owner) -ne $SettingsHandle -or [AvenPinnedInput]::GetForegroundWindow() -ne $SettingsHandle) { return }
        $native = [AvenPinnedInput]::FocusedWindow($SettingsHandle)
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        if ($native -and [AvenPinnedInput]::Owner($native) -eq $featurePid -and
            [AvenPinnedInput]::GetAncestor($native,2) -eq $SettingsHandle -and $focused -and
            $focused.Current.ProcessId -eq $featurePid -and $focused.Current.HasKeyboardFocus -and !$focused.Current.IsOffscreen) {
            $local = SG-Control -SettingsHandle $SettingsHandle -Name $focused.Current.Name -Type $focused.Current.ControlType
            if ($local -and ($local.GetRuntimeId() -join ',') -ceq ($focused.GetRuntimeId() -join ',')) {
                [pscustomobject]@{native=$native;id=($local.GetRuntimeId() -join ',');item=$local}
            }
        }
    }
    function SG-BrowserFrame([IntPtr]$Owner) {
        if ($Owner -eq $sg.primary) { [AvenPinnedInput]::PrimaryFrame($Owner,$featurePid) }
        else { [AvenPinnedInput]::ProbeChildFrame($Owner,$featurePid) }
    }
    function SG-EmptyGap([IntPtr]$Owner,[Drawing.Rectangle]$Frame,[Drawing.Rectangle]$Gap,[int]$X,[int]$Y) {
        if (!(SG-BrowserFrame $Owner).Equals($Frame) -or !$Gap.Contains($X,$Y)) {
            $captionProbe.gap.frame_or_point++
            return $false
        }
        $root = [Windows.Automation.AutomationElement]::FromHandle($Owner)
        $logo = Find-Named $root 'Aven Menu' $featureButton
        if (!$logo -or $logo.Current.ProcessId -ne $featurePid -or $logo.Current.IsOffscreen -or
            $logo.Current.BoundingRectangle.IsEmpty -or $Y -lt $logo.Current.BoundingRectangle.Top -or
            $Y -ge $logo.Current.BoundingRectangle.Bottom) {
            $captionProbe.gap.logo_or_row++
            return $false
        }
        foreach ($control in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {
            if ($control.Current.ProcessId -ne $featurePid -or $control.Current.IsOffscreen) { continue }
            if ($control.Current.ControlType -in @($featureButton,$featureEdit,$featureMenuItem,
                [Windows.Automation.ControlType]::RadioButton,[Windows.Automation.ControlType]::CheckBox,
                [Windows.Automation.ControlType]::ComboBox,[Windows.Automation.ControlType]::ListItem)) {
                $bounds = $control.Current.BoundingRectangle
                if (!$bounds.IsEmpty -and $bounds.Contains([Windows.Point]::new($X,$Y))) {
                    $captionProbe.gap.interactive_control++
                    return $false
                }
            }
        }
        $point = [Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($X,$Y))
        $allowed=$point -and $point.Current.ProcessId -eq $featurePid -and !$point.Current.IsOffscreen -and
            $point.Current.ControlType -in @([Windows.Automation.ControlType]::Pane,
                [Windows.Automation.ControlType]::Window,[Windows.Automation.ControlType]::TitleBar)
        if (!$allowed) { $captionProbe.gap.point_owner_or_role++ }
        $allowed
    }
    function SG-Activate([IntPtr]$Owner) {
        if ([AvenPinnedInput]::GetForegroundWindow() -eq $Owner) { return }
        $front = [AvenPinnedInput]::GetForegroundWindow()
        $frontOwner = if ($front -eq $sg.primary -or $front -eq $sg.child) { $front }
                      else { [AvenPinnedInput]::ModalOwner($front) }
        Feature-Require ($frontOwner -eq $sg.primary -or $frontOwner -eq $sg.child) 'Activation source is outside these exact regular owners.'
        $frame = SG-BrowserFrame $Owner
        $root = [Windows.Automation.AutomationElement]::FromHandle($Owner)
        $logo = Find-Named $root 'Aven Menu' $featureButton
        Feature-Require ($logo -and !$logo.Current.BoundingRectangle.IsEmpty -and !$frame.IsEmpty) 'The browser title row has no positive actual bounds.'
        $row = $logo.Current.BoundingRectangle
        $y = [int][Math]::Floor($row.Top+$row.Height/2)
        $admitted = $null
        $captionProbe=[ordered]@{owner=$Owner.ToInt64();pid=$featurePid;primary=$sg.primary.ToInt64();foreground=$front.ToInt64();
            foreground_owner=$frontOwner.ToInt64();frame=$frame;logo_bounds=@($row.Left,$row.Top,$row.Width,$row.Height);
            scan_points=0;native_calls=0;native_zero=0;first_point=$null;last_point=$null;reasons=[ordered]@{};reason_overflow=0;
            gap=[ordered]@{frame_or_point=0;logo_or_row=0;interactive_control=0;point_owner_or_role=0}}
        $observed=[Action[string,object[]]]{param($reason,$values)
            if(!$captionProbe.reasons.Contains($reason)){
                if($captionProbe.reasons.Count -ge 16){$captionProbe.reason_overflow++;return}
                $captionProbe.reasons[$reason]=[ordered]@{observations=0;first=$null;last=$null}
            }
            $bucket=$captionProbe.reasons[$reason];$bucket.observations++
            $record=@{point=@($x,$y);native=$values}
            if(!$bucket.first){$bucket.first=$record};$bucket.last=$record
        }
        # Bounded read-only point qualification. The first admitted point receives one click.
        for ($x=$frame.Left+4; $x -lt $frame.Right-4; $x+=8) {
            $gap = [Drawing.Rectangle]::new($x-1,$y-1,3,3)
            $captionProbe.scan_points++
            if (!$captionProbe.first_point) { $captionProbe.first_point=@($x,$y) }
            $captionProbe.last_point=@($x,$y)
            $guard = [Func[bool]]{ SG-EmptyGap -Owner $Owner -Frame $frame -Gap $gap -X $x -Y $y }
            if ($guard.Invoke()) {
                $captionProbe.native_calls++
                $hit = [AvenPinnedInput]::ObserveOwnedBrowserCaptionHit($Owner,$featurePid,$front,$frontOwner,$frame,$gap,$x,$y,$guard,$observed)
                if ($hit -ne [IntPtr]::Zero) { $admitted=[pscustomobject]@{x=$x;y=$y;gap=$gap;guard=$guard;hit=$hit}; break }
                $captionProbe.native_zero++
            }
        }
        try{Feature-Require ([bool]$admitted) 'No exposed exact empty caption gap qualified; no activation click was sent.'}catch{
            if($_.Exception.Message -cne 'No exposed exact empty caption gap qualified; no activation click was sent.'){throw}
            $qualificationFailure=$_;$sg.caption_qualification_failure=$captionProbe
            try{
                $captionProbe.after_native=@{pid=[AvenPinnedInput]::Owner($Owner);class=[AvenPinnedInput]::ClassName($Owner);
                    foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();gui=[AvenPinnedInput]::ProbeGuiState($Owner);frame=(SG-BrowserFrame $Owner)}
                if([AvenPinnedInput]::Owner($Owner) -eq $captionProbe.pid -and [AvenPinnedInput]::GetAncestor($Owner,2) -eq $Owner -and
                    [AvenPinnedInput]::ClassName($Owner) -cin @('AvenPrimaryIslandWindow','AvenRegularChildIslandWindow')){
                    $root=[Windows.Automation.AutomationElement]::FromHandle($Owner)
                    $logo=Find-Named $root 'Aven Menu' $featureButton
                    if($logo -and $logo.Current.ProcessId -eq $captionProbe.pid){$bounds=$logo.Current.BoundingRectangle;
                        $captionProbe.after_logo=@{id=($logo.GetRuntimeId()-join ',');offscreen=$logo.Current.IsOffscreen;bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)}}
                    $captionProbe.after_controls=@();$captionProbe.control_limit_reached=$false
                    foreach($item in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)){
                        if($item.Current.ProcessId -ne $captionProbe.pid -or $item.Current.IsOffscreen -or
                            $item.Current.ControlType -notin @($featureButton,$featureEdit,$featureMenuItem,[Windows.Automation.ControlType]::RadioButton,
                                [Windows.Automation.ControlType]::CheckBox,[Windows.Automation.ControlType]::ComboBox,[Windows.Automation.ControlType]::ListItem)){continue}
                        $bounds=$item.Current.BoundingRectangle
                        if($bounds.IsEmpty -or $y -lt $bounds.Top -or $y -ge $bounds.Bottom){continue}
                        if($captionProbe.after_controls.Count -ge 16){$captionProbe.control_limit_reached=$true;break}
                        $captionProbe.after_controls+=@{id=($item.GetRuntimeId()-join ',');name=$item.Current.Name;type=$item.Current.ControlType.ProgrammaticName;
                            enabled=$item.Current.IsEnabled;bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)}
                    }
                    $captionProbe.after_points=@()
                    foreach($point in @($captionProbe.first_point,$captionProbe.last_point)){
                        if(!$point){continue};$item=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($point[0],$point[1]))
                        $entry=@{point=$point}
                        if($item -and $item.Current.ProcessId -eq $captionProbe.pid){$entry.id=$item.GetRuntimeId()-join ',';$entry.type=$item.Current.ControlType.ProgrammaticName;$entry.offscreen=$item.Current.IsOffscreen}
                        $captionProbe.after_points+=,$entry
                    }
                }
            }catch{$captionProbe.observation_error=$_.Exception.GetBaseException().GetType().Name}
            try{$image=Feature-OwnedFailureCapture $Owner $captionProbe.pid 'settings-caption-failure';if($image){$captionProbe.failure_capture=$image}}
            catch{$captionProbe.capture_error=$_.Exception.GetBaseException().GetType().Name}
            throw $qualificationFailure
        }
        try {
            [AvenPinnedInput]::ClickOwnedBrowserCaption($Owner,$featurePid,$front,$frontOwner,$frame,$admitted.gap,
                $admitted.x,$admitted.y,$admitted.guard)
        } catch {
            $failure = $_
            try {
                $exception = $failure.Exception
                while ($exception.InnerException) { $exception = $exception.InnerException }
                $data = @{}
                foreach ($key in $exception.Data.Keys) {
                    if ([string]$key -like 'aven_caption_*') { $data[[string]$key] = $exception.Data[$key] }
                }
                $sg.activation_failure = [ordered]@{ target=$Owner.ToInt64(); foreground=$front.ToInt64();
                    foreground_owner=$frontOwner.ToInt64(); frame=$frame; gap=$admitted.gap;
                    x=$admitted.x; y=$admitted.y; admitted_hit=$admitted.hit.ToInt64(); measured=$data }
                try {
                    $sg.activation_failure.after_failure = [ordered]@{
                        foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();
                        gui=@([AvenPinnedInput]::ProbeGuiState([IntPtr]::Zero)); frame=(SG-BrowserFrame $Owner) }
                } catch {
                    $sg.activation_failure.after_failure = @{ observation_error=$_.Exception.GetType().FullName }
                }
            } catch {
                $sg.activation_failure = @{ observation_error=$_.Exception.GetType().FullName }
            }
            throw
        }
        $sg.activations.Add(@{target=$Owner.ToInt64();foreground=$front.ToInt64();x=$admitted.x;y=$admitted.y;
            gap=$admitted.gap;native_hit='HTCAPTION';trusted_clicks=1})
        Wait-For 'the one clicked browser owns foreground' { [AvenPinnedInput]::GetForegroundWindow() -eq $Owner } | Out-Null
    }
    function SG-Open([IntPtr]$Owner,[switch]$FromMenu) {
        SG-Activate $Owner
        $old = SG-Window $Owner
        if($FromMenu) {
            $featureOwner=$Owner
            Feature-Button 'Aven Menu'
            $item=Wait-For 'the exact owned Settings menu action' {Feature-One ('Settings'+[char]0x2026) $featureMenuItem}
            Feature-Click $item
        } else {
            $native=[AvenPinnedInput]::FocusedWindow($Owner)
            Feature-Require ($native -and [AvenPinnedInput]::Owner($native) -eq $featurePid) 'Ctrl+, requires exact browser native focus.'
            [AvenPinnedInput]::PressControlComma($Owner,$featurePid,$native)
        }
        $handle = Wait-For 'the exact browser-owned foreground Settings' {
            $candidate=SG-Window $Owner
            if ($candidate -and [AvenPinnedInput]::GetForegroundWindow() -eq $candidate) { $candidate }
        }
        Feature-Require (!$old -or $old -eq $handle) 'Reactivation replaced the pre-existing Settings HWND.'
        $focus = Wait-For 'owned Settings native and local focus' { SG-SettingFocus $Owner $handle }
        if (!$old) { Feature-Require ($focus.item.Current.Name -ceq 'General') 'General did not receive initial Settings focus.' }
        $sg.opens.Add(@{owner=$Owner.ToInt64();hwnd=$handle.ToInt64();reused=[bool]$old;route=$(if($FromMenu){'AvenMenu'}else{'ControlComma'})})
        $handle
    }
    function SG-ObserveMissingTogglePoint([IntPtr]$Owner,[IntPtr]$SettingsHandle,$Control,$Pattern,[string]$Id,$Bounds) {
        $record=[ordered]@{owner=$Owner.ToInt64();settings=$SettingsHandle.ToInt64();pid=$featurePid;id=$Id;
            bounds=@($Bounds.Left,$Bounds.Top,$Bounds.Width,$Bounds.Height);nodes=@();truncated=$false}
        $sg.toggle_point_failure=$record
        try {
            $nativePid=0;$ownerPid=0
            $thread=[AvenPinnedInput]::GetWindowThreadProcessId($SettingsHandle,[ref]$nativePid)
            $ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($Owner,[ref]$ownerPid)
            $gui=@([AvenPinnedInput]::ProbeGuiState($SettingsHandle))
            $record.native=@{settings_class=[AvenPinnedInput]::ClassName($SettingsHandle);settings_pid=$nativePid;settings_thread=$thread;
                owner_class=[AvenPinnedInput]::ClassName($Owner);owner_pid=$ownerPid;owner_thread=$ownerThread;
                actual_owner=[AvenPinnedInput]::ModalOwner($SettingsHandle).ToInt64();foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();
                focus=[AvenPinnedInput]::FocusedWindow($SettingsHandle).ToInt64();capture=$(if($gui.Count -eq 7){$gui[4]}else{$null});gui=$gui}
        } catch {$record.native_error=$_.Exception.GetBaseException().GetType().FullName}
        try {$record.toggle_state=$Pattern.Current.ToggleState.ToString()}
        catch {$record.toggle_error=$_.Exception.GetBaseException().GetType().FullName}
        $rawPoint=$null
        try {
            $raw=$Control.GetCurrentPropertyValue([Windows.Automation.AutomationElement]::ClickablePointProperty,$true)
            $supported=![object]::ReferenceEquals($raw,[Windows.Automation.AutomationElement]::NotSupported)
            $record.clickable_property=@{supported=$supported;type=$(if($null -ne $raw){$raw.GetType().FullName}else{$null});
                value=$(if($raw -is [Windows.Point]){@($raw.X,$raw.Y)}elseif($supported){[string]$raw}else{$null})}
            if($raw -is [Windows.Point]){$rawPoint=[Windows.Point]::new($raw.X,$raw.Y)}
        } catch {$record.property_error=$_.Exception.GetBaseException().GetType().FullName}
        try {
            $assembly=[Windows.Automation.AutomationElement].Assembly
            $record.client=@{assembly=$assembly.FullName;location=$assembly.Location;runtime=$assembly.ImageRuntimeVersion;
                module=$assembly.ManifestModule.ModuleVersionId.ToString();clr=[string]$PSVersionTable.CLRVersion;
                caller_thread_dpi='unavailable_existing_helpers'}
        } catch {$record.client_error=$_.Exception.GetBaseException().GetType().FullName}
        try {
            $pointHit=[ordered]@{ancestors=@();cap=8;matched=$false;truncated=$false;cycle=$false}
            $record.point_hit=$pointHit
            if($null -eq $rawPoint -or [double]::IsNaN($rawPoint.X) -or [double]::IsInfinity($rawPoint.X) -or
                [double]::IsNaN($rawPoint.Y) -or [double]::IsInfinity($rawPoint.Y) -or
                $rawPoint.X -lt [int]::MinValue -or $rawPoint.X -gt [int]::MaxValue -or
                $rawPoint.Y -lt [int]::MinValue -or $rawPoint.Y -gt [int]::MaxValue -or !$Bounds.Contains($rawPoint)) {
                $pointHit.stopped='raw_point_unavailable'
            } elseif(![AvenPinnedInput]::IsWindow($Owner) -or ![AvenPinnedInput]::IsWindow($SettingsHandle) -or
                [AvenPinnedInput]::Owner($Owner) -ne $featurePid -or [AvenPinnedInput]::Owner($SettingsHandle) -ne $featurePid -or
                [AvenPinnedInput]::GetAncestor($Owner,2) -ne $Owner -or [AvenPinnedInput]::GetAncestor($SettingsHandle,2) -ne $SettingsHandle -or
                [AvenPinnedInput]::ClassName($Owner) -cnotin @('AvenPrimaryIslandWindow','AvenRegularChildIslandWindow') -or
                [AvenPinnedInput]::ClassName($SettingsHandle) -cne 'WinUIDesktopWin32WindowClass' -or
                [AvenPinnedInput]::ModalOwner($SettingsHandle) -ne $Owner -or $Control.Current.ProcessId -ne $featurePid -or
                ($Control.GetRuntimeId() -join ',') -cne $Id -or !$Control.Current.BoundingRectangle.Equals($Bounds)) {
                $pointHit.stopped='owned_target_changed'
            } else {
                $pointX=[int][Math]::Floor($rawPoint.X);$pointY=[int][Math]::Floor($rawPoint.Y)
                $pointHit.point=@($rawPoint.X,$rawPoint.Y);$pointHit.pixel=@($pointX,$pointY)
                if(!$Bounds.Contains([Windows.Point]::new($pointX,$pointY))) {
                    $pointHit.stopped='pixel_outside_bounds'
                } else {
                    try {
                        $physical=[AvenPinnedInput]::PhysicalHitWindow($pointX,$pointY)
                        $physicalProcess=[AvenPinnedInput]::Owner($physical)
                        $pointHit.physical=@{hwnd=$physical.ToInt64();pid=$physicalProcess;
                            root=[AvenPinnedInput]::GetAncestor($physical,2).ToInt64();owner=[AvenPinnedInput]::GetWindow($physical,4).ToInt64();
                            class=$(if($physicalProcess -eq $featurePid){[AvenPinnedInput]::ClassName($physical)}else{$null})}
                    } catch {$pointHit.physical_error=$_.Exception.GetBaseException().GetType().FullName}
                    try {
                        $pointHit.dpi=@{owner=[AvenPinnedInput]::GetDpiForWindow($Owner);settings=[AvenPinnedInput]::GetDpiForWindow($SettingsHandle);
                            owner_per_monitor_v2=[AvenPinnedInput]::PrimaryIsPerMonitorV2($Owner);
                            settings_per_monitor_v2=[AvenPinnedInput]::PrimaryIsPerMonitorV2($SettingsHandle)}
                    } catch {$pointHit.dpi_error=$_.Exception.GetBaseException().GetType().FullName}
                    try {
                        $pointNode=[Windows.Automation.AutomationElement]::FromPoint($rawPoint)
                        $pointWalker=[Windows.Automation.TreeWalker]::RawViewWalker
                        $pointSeen=[Collections.Generic.HashSet[string]]::new()
                        $pointAncestors=[Collections.Generic.List[object]]::new()
                        while($pointNode -and $pointAncestors.Count -lt $pointHit.cap) {
                            $pointProcess=$pointNode.Current.ProcessId
                            if($pointProcess -ne $featurePid){$pointHit.foreign_pid=$pointProcess;$pointHit.stopped='foreign_process';break}
                            $pointId=$pointNode.GetRuntimeId() -join ','
                            if(!$pointSeen.Add($pointId)){$pointHit.cycle=$true;$pointHit.stopped='cycle';break}
                            $pointAncestors.Add(@{pid=$pointProcess;id=$pointId;type=$pointNode.Current.ControlType.ProgrammaticName})
                            $pointHit.ancestors=$pointAncestors.ToArray()
                            if($pointId -ceq $Id){$pointHit.matched=$true;$pointHit.stopped='target';break}
                            $pointNode=$pointWalker.GetParent($pointNode)
                        }
                        if(!$pointHit.stopped) {
                            $pointHit.truncated=[bool]$pointNode
                            $pointHit.stopped=if($pointNode){'cap'}else{'end'}
                        }
                    } catch {$pointHit.uia_error=$_.Exception.GetBaseException().GetType().FullName}
                }
            }
        } catch {$record.point_error=$_.Exception.GetBaseException().GetType().FullName}
        try {
            if($Control.Current.ProcessId -ne $featurePid -or ($Control.GetRuntimeId() -join ',') -cne $Id) {
                $record.tree_refused='The cached toggle identity changed.';return
            }
            $walker=[Windows.Automation.TreeWalker]::RawViewWalker
            $pending=[Collections.Generic.Stack[object]]::new()
            $first=$walker.GetFirstChild($Control)
            if($first){$pending.Push([pscustomobject]@{item=$first;depth=1})}
            $nodes=[Collections.Generic.List[object]]::new()
            while($pending.Count -gt 0 -and $nodes.Count -lt 16) {
                $entry=$pending.Pop();$node=$entry.item;$current=$node.Current
                if($current.ProcessId -ne $featurePid){$record.truncated=$true;$record.tree_refused='A raw descendant has another process.';break}
                $rect=$current.BoundingRectangle
                $nodes.Add(@{depth=$entry.depth;id=($node.GetRuntimeId() -join ',');name=$current.Name;type=$current.ControlType.ProgrammaticName;
                    enabled=$current.IsEnabled;offscreen=$current.IsOffscreen;bounds=@($rect.Left,$rect.Top,$rect.Width,$rect.Height)})
                $record.nodes=$nodes.ToArray()
                $sibling=$walker.GetNextSibling($node)
                if($sibling){$pending.Push([pscustomobject]@{item=$sibling;depth=$entry.depth})}
                if($entry.depth -lt 3) {
                    $child=$walker.GetFirstChild($node)
                    if($child){$pending.Push([pscustomobject]@{item=$child;depth=($entry.depth+1)})}
                } else {$record.truncated=$true}
            }
            if($pending.Count -gt 0){$record.truncated=$true}
        } catch {$record.truncated=$true;$record.tree_error=$_.Exception.GetBaseException().GetType().FullName}
    }
    function SG-Click([IntPtr]$Owner,[IntPtr]$SettingsHandle,$Control) {
        $id = $Control.GetRuntimeId() -join ','
        $bounds = $Control.Current.BoundingRectangle
        Feature-Require ($Control.Current.IsEnabled -and !$Control.Current.IsOffscreen -and !$bounds.IsEmpty) 'The exact Settings control is unavailable.'
        $togglePattern=$null;$isToggle=$Control.TryGetCurrentPattern($sgToggle,[ref]$togglePattern)
        $point=[Windows.Point]::new(0,0)
        if($isToggle) {
            $pointAvailable=$Control.TryGetClickablePoint([ref]$point)
            try {$sg.initial_toggle_point=@{available=$pointAvailable;point=@($point.X,$point.Y);
                bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height);id=$id;
                owner=$Owner.ToInt64();settings=$SettingsHandle.ToInt64();pid=$featurePid}}
            catch { Write-Warning 'Could not record the initial toggle point.' -WarningAction Continue }
            if(!$pointAvailable) {
                try {SG-ObserveMissingTogglePoint -Owner $Owner -SettingsHandle $SettingsHandle -Control $Control -Pattern $togglePattern -Id $id -Bounds $bounds}
                catch { Write-Warning 'Could not inspect the missing toggle point.' -WarningAction Continue }
            }
            Feature-Require ($pointAvailable -and $bounds.Width -gt 0 -and $bounds.Height -gt 0 -and
                ![double]::IsNaN($point.X) -and ![double]::IsInfinity($point.X) -and
                ![double]::IsNaN($point.Y) -and ![double]::IsInfinity($point.Y) -and
                $point.X -ge [int]::MinValue -and $point.X -le [int]::MaxValue -and
                $point.Y -ge [int]::MinValue -and $point.Y -le [int]::MaxValue -and $bounds.Contains($point)) 'The exact Settings toggle has no valid owned clickable point.'
            $x=[int][Math]::Floor($point.X);$y=[int][Math]::Floor($point.Y)
            Feature-Require ($bounds.Contains([Windows.Point]::new($x,$y))) 'The exact toggle clickable pixel lies outside its bounds.'
        } else {
            $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
        }
        $hit=[AvenPinnedInput]::SettingsHit($Owner,$SettingsHandle,$featurePid,$x,$y)
        $again=SG-Control -SettingsHandle $SettingsHandle -Name $Control.Current.Name -Type $Control.Current.ControlType
        Feature-Require ($hit -and $again -and ($again.GetRuntimeId() -join ',') -ceq $id -and
            $again.Current.BoundingRectangle.Equals($bounds)) 'The exact owned Settings click target changed.'
        if($isToggle) {
            $nextPoint=[Windows.Point]::new(0,0)
            Feature-Require ($again.TryGetClickablePoint([ref]$nextPoint) -and $nextPoint.Equals($point)) 'The exact owned Settings toggle clickable point changed.'
        }
        try {$sg.last_settings_click=@{owner=$Owner.ToInt64();settings=$SettingsHandle.ToInt64();id=$id;
            bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height);x=$x;y=$y;hit=$hit.ToInt64();
            point_method=$(if($isToggle){'UIA clickable point'}else{'peer center'});clickable_point=$(if($isToggle){@($point.X,$point.Y)}else{$null})}}
        catch { Write-Warning 'Could not record the Settings click.' -WarningAction Continue }
        [AvenPinnedInput]::ClickSettings($Owner,$SettingsHandle,$featurePid,$hit,$x,$y)
    }
    function SG-Toggle([IntPtr]$SettingsHandle) {
        $control = SG-Control -SettingsHandle $SettingsHandle -Name $sgFullName -Type $featureButton
        Feature-Require ($control -and $control.Current.IsEnabled) 'The supported full-URL toggle is missing.'
        $pattern=$null
        Feature-Require ($control.TryGetCurrentPattern($sgToggle,[ref]$pattern)) 'The full-URL control has no native Toggle pattern.'
        [pscustomobject]@{item=$control;on=($pattern.Current.ToggleState -eq [Windows.Automation.ToggleState]::On)}
    }
    function SG-PrimaryDock {
        $picker=SG-Control -SettingsHandle $sg.windows.primary -Name 'Sidebar position' -Type ([Windows.Automation.ControlType]::ComboBox)
        if(!$picker -or !$picker.Current.IsEnabled){return $false}
        $selected=$picker.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection()
        $selected.Count -eq 1 -and $selected[0].Current.Name -ceq $(if($Dock -ceq 'right'){'Right'}else{'Left'})
    }
    function SG-Selections {
        $saved=Saved-Workspace
        [ordered]@{selected=$saved.selectedSpaceID;side=$saved.sidebarPosition;visible=$saved.sidebarVisible;
            profiles=@($saved.profiles | ForEach-Object {$_.id});spaces=@($saved.spaces | ForEach-Object {
                [ordered]@{id=$_.id;profile=$_.profileID;selected=$_.selectedTabID;tabs=@($_.tabs | ForEach-Object {
                    [ordered]@{id=$_.id;profile=$_.profileID;url=$_.url}
                })}
            })} | ConvertTo-Json -Depth 12 -Compress
    }
    function SG-Page([IntPtr]$Owner) {
        # Passive document identity reads remain scoped to each live viewport while Settings owns input.
        $pages=@(foreach($viewport in [AvenPinnedInput]::ChromiumChildren($Owner,$featurePid)) {
            if([AvenPinnedInput]::GetParent($viewport) -ne $Owner -or
                [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1') {continue}
            $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
            $field=Find-Named $root 'Feature draft' $featureEdit
            if(!$field -or $field.Current.ProcessId -ne $featurePid -or !$field.Current.IsEnabled -or
                $field.Current.IsOffscreen -or $field.Current.BoundingRectangle.IsEmpty) {continue}
            foreach($token in @((Fixture-State).loads.'/feature-page')) {
                if(Find-Named $root ('Feature document '+$token) $sgText) {
                    [pscustomobject]@{viewport=$viewport;field=$field;id=($field.GetRuntimeId() -join ',');token=$token;value=(Field-Value $field)}
                }
            }
        })
        Feature-Require ($pages.Count -le 1) 'An owner exposed ambiguous current feature documents.'
        if($pages.Count -eq 1){$pages[0]}
    }
    function SG-Renderer([string]$Key) {
        $owner=$sg[$Key];$before=$sg.pages[$Key]
        if([AvenPinnedInput]::GetForegroundWindow() -ne $owner){return}
        $native=[AvenPinnedInput]::FocusedWindow($owner)
        $field=[Windows.Automation.AutomationElement]::FocusedElement
        if($native -eq $before.native_focus -and [AvenPinnedInput]::Owner($native) -eq $featurePid -and
            [AvenPinnedInput]::ClassName($native) -ceq 'Chrome_RenderWidgetHostHWND' -and
            [AvenPinnedInput]::GetParent($native) -eq $before.viewport -and
            [AvenPinnedInput]::GetParent($before.viewport) -eq $owner -and $field -and
            $field.Current.ProcessId -eq $featurePid -and $field.Current.HasKeyboardFocus -and
            !$field.Current.IsOffscreen -and ($field.GetRuntimeId() -join ',') -ceq $before.id){$native}
    }
    function SG-AddressFocusSnapshot([string]$Key) {
        $sample=[ordered]@{}
        try {
            $owner=$sg[$Key];$expected=$sg.pages[$Key]
            $sample.expected=@{owner=$owner.ToInt64();native=$expected.native_focus.ToInt64();
                viewport=$expected.viewport.ToInt64();id=$expected.id;token=$expected.token}
            $front=[AvenPinnedInput]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($owner)
            $sample.foreground=@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);
                class=[AvenPinnedInput]::ClassName($front);parent=[AvenPinnedInput]::GetParent($front).ToInt64();
                root=[AvenPinnedInput]::GetAncestor($front,2).ToInt64()}
            $sample.native=@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);
                class=[AvenPinnedInput]::ClassName($native);parent=[AvenPinnedInput]::GetParent($native).ToInt64();
                root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64()}
            $sample.gui=[AvenPinnedInput]::ProbeGuiState($owner)
            $global=[Windows.Automation.AutomationElement]::FocusedElement
            if($global -and $global.Current.ProcessId -eq $featurePid) {
                $sample.global=@{id=($global.GetRuntimeId()-join ',');type=$global.Current.ControlType.ProgrammaticName;
                    focused=$global.Current.HasKeyboardFocus;offscreen=$global.Current.IsOffscreen}
            }
            $viewport=$expected.viewport
            $sample.viewport=@{pid=[AvenPinnedInput]::Owner($viewport);parent=[AvenPinnedInput]::GetParent($viewport).ToInt64();
                visible=[AvenPinnedInput]::IsWindowVisible($viewport);enabled=[AvenPinnedInput]::IsWindowEnabled($viewport)}
            if([AvenPinnedInput]::Owner($owner) -eq $featurePid -and
                [AvenPinnedInput]::Owner($viewport) -eq $featurePid -and [AvenPinnedInput]::GetParent($viewport) -eq $owner -and
                [AvenPinnedInput]::ClassName($viewport) -ceq 'Chrome_WidgetWin_1') {
                $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
                $marker=Find-Named $root ('Feature document '+$expected.token) $sgText
                $sample.document_matches=[bool]($marker -and $marker.Current.ProcessId -eq $featurePid)
                if($sample.document_matches) {
                    $field=Find-Named $root 'Feature draft' $featureEdit
                    if($field -and $field.Current.ProcessId -eq $featurePid) {
                        $sample.local=@{id=($field.GetRuntimeId()-join ',');focused=$field.Current.HasKeyboardFocus;
                            offscreen=$field.Current.IsOffscreen;enabled=$field.Current.IsEnabled;value=(Field-Value $field)}
                    }
                }
            }
            $command=Feature-One 'Search or Enter URL' $featureEdit
            $sample.command_present=[bool]$command
            if($command -and $command.Current.ProcessId -eq $featurePid) {
                $sample.command=@{id=($command.GetRuntimeId()-join ',');focused=$command.Current.HasKeyboardFocus}
            }
        } catch {$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
        $sample
    }
    function SG-EditAddress([string]$Key) {
        SG-Activate $sg[$Key]
        $featureOwner=$sg[$Key]
        try {$sg.address_cancel=[ordered]@{owner=$Key};$sg.address_cancel.before=SG-AddressFocusSnapshot $Key}
        catch {
            try { $sg.address_cancel_observation_error = $_.Exception.GetBaseException().GetType().Name }
            catch { Write-Warning 'Could not record the address focus observation failure.' -WarningAction Continue }
        }
        Feature-Key ControlL
        $command=Feature-Command
        Feature-Require ((Field-Value $command) -ceq $sg.addresses[$Key]) 'Ctrl+L did not retain the complete current URL.'
        Feature-Key Escape
        try {
            $null=Wait-For 'address cancellation returned to the original exact renderer Edit' {SG-Renderer $Key}
        } catch {
            if($_.Exception.Message -cne 'Timed out waiting for address cancellation returned to the original exact renderer Edit.') {throw}
            $addressCancelFailure=$_
            try {$sg.address_cancel.timeout=SG-AddressFocusSnapshot $Key}
            catch {
                try { $sg.address_cancel_observation_error = $_.Exception.GetBaseException().GetType().Name }
                catch { Write-Warning 'Could not record the address cancellation observation failure.' -WarningAction Continue }
            }
            throw $addressCancelFailure
        }
        SG-AssertRetained
    }
    function SG-CaptureSettings([string]$Key,[string]$Label) {
        if(!$CaptureHelper){return}
        $handle=$sg.windows[$Key];$before=SG-SettingFocus $sg[$Key] $handle
        Feature-Require ([bool]$before) 'The exact owned Settings capture lost its input identity.'
        $featureOwner=$handle
        Feature-Capture ('settings-'+$Key+'-'+$Label)
        $after=SG-SettingFocus $sg[$Key] $handle
        Feature-Require ($after -and $after.native -eq $before.native -and $after.id -ceq $before.id) 'Settings capture changed the owned focus.'
    }
    function SG-Address([IntPtr]$Owner,[string]$Address) {
        $root=[Windows.Automation.AutomationElement]::FromHandle($Owner)
        $name='Not secure, '+$Address
        $matchedItems=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) $name)) | Where-Object {
            $_.Current.ProcessId -eq $featurePid -and $_.Current.ControlType -eq $featureButton -and !$_.Current.IsOffscreen
        })
        Feature-Require ($matchedItems.Count -le 1) 'The exact address projection is ambiguous.'
        if ($matchedItems.Count -eq 1 -and $matchedItems[0].Current.HelpText -ceq 'Connection is not secure') { $matchedItems[0] }
    }
    function SG-AssertRetained {
        Feature-Require ((SG-Selections) -ceq $sg.selection) 'Settings changed saved Space/profile/tab or sidebar selection.'
        foreach ($key in @('primary','child')) {
            if (!$sg.pages.ContainsKey($key)) { continue }
            Feature-Require ((SG-BrowserFrame $sg[$key]).Equals($sg.frames[$key])) 'Settings moved or resized a browser owner after setup.'
            $tree=[Windows.Automation.AutomationElement]::FromHandle($sg[$key])
            $spaceName=if($key -ceq 'primary'){'Personal Draft'}else{'Work Draft'}
            $spaceButton=Find-Named $tree ('Space '+$spaceName) $featureButton
            Feature-Require ($spaceButton -and $spaceButton.Current.ProcessId -eq $featurePid -and
                !$spaceButton.Current.IsOffscreen -and $spaceButton.Current.ItemStatus -ceq 'Selected') 'Settings changed the exact owner-selected Space.'
            $current=SG-Page $sg[$key];$old=$sg.pages[$key]
            Feature-Require ($current -and $current.id -ceq $old.id -and $current.token -ceq $old.token -and
                $current.viewport -eq $old.viewport -and $current.value -ceq $old.value) 'Settings changed the exact live document, viewport or draft.'
        }
        $state=Fixture-State
        Feature-Require (($state.requests -join '|') -ceq $sg.requests -and
            ($state.loads.'/feature-page' -join '|') -ceq $sg.documents) 'Settings caused navigation or replaced a document.'
    }
    function SG-PreferenceSnapshot([bool]$Enabled,[IntPtr]$ForegroundSettings) {
        $sample=[ordered]@{requested=$Enabled;foreground_settings=$ForegroundSettings.ToInt64();
            last_change_attempt=$sg.preference_attempt;last_settings_click=$sg.last_settings_click;owners=@{}}
        try {$saved=Saved-Workspace;$sample.saved=@{present=($null -ne $saved.preferences -and [bool]$saved.preferences.PSObject.Properties['showFullURL']);
            value=$saved.preferences.showFullURL}} catch {$sample.saved_error=$_.Exception.GetBaseException().GetType().Name}
        try {$sample.workspace_sha256=Saved-Workspace -Digest} catch {$sample.digest_error=$_.Exception.GetBaseException().GetType().Name}
        try {$sample.foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64()}
        catch {$sample.foreground_error=$_.Exception.GetBaseException().GetType().Name}
        foreach($key in @('primary','child')) {
            $entry=[ordered]@{errors=@{}};$sample.owners[$key]=$entry
            try {
                $owner=$sg[$key];$handle=$sg.windows[$key]
                $entry.owner=$owner.ToInt64();$entry.settings=$handle.ToInt64()
                $entry.owner_pid=[AvenPinnedInput]::Owner($owner);$entry.owner_root=[AvenPinnedInput]::GetAncestor($owner,2).ToInt64()
                $entry.owner_class=[AvenPinnedInput]::ClassName($owner)
                $entry.owner_valid=$entry.owner_pid -eq $featurePid -and $entry.owner_root -eq $owner.ToInt64() -and
                    $entry.owner_class -ceq $(if($key -ceq 'primary'){'AvenPrimaryIslandWindow'}else{'AvenRegularChildIslandWindow'})
                $entry.settings_pid=[AvenPinnedInput]::Owner($handle);$entry.settings_owner=[AvenPinnedInput]::ModalOwner($handle).ToInt64()
                $entry.settings_visible=[AvenPinnedInput]::IsWindowVisible($handle)
                $entry.settings_valid=$entry.owner_valid -and $entry.settings_pid -eq $featurePid -and
                    $entry.settings_owner -eq $owner.ToInt64() -and $entry.settings_visible -and
                    [AvenPinnedInput]::WindowTitle($handle) -ceq 'Aven Settings'
            } catch {$entry.errors.identity=$_.Exception.GetBaseException().GetType().Name;continue}
            if(!$entry.owner_valid){continue}
            try {$entry.address_full_match=[bool](SG-Address $owner $sg.addresses[$key]);
                $entry.address_host_match=[bool](SG-Address $owner '127.0.0.1')}
            catch {$entry.errors.address=$_.Exception.GetBaseException().GetType().Name}
            if(!$entry.settings_valid){continue}
            try {
                $toggle=SG-Toggle $handle;$item=$toggle.item;$bounds=$item.Current.BoundingRectangle
                $entry.toggle=@{on=$toggle.on;id=($item.GetRuntimeId()-join ',');name=$item.Current.Name;
                    role=$item.Current.ControlType.ProgrammaticName;enabled=$item.Current.IsEnabled;offscreen=$item.Current.IsOffscreen;
                    bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)}
            } catch {$entry.errors.toggle=$_.Exception.GetBaseException().GetType().Name}
            try {$entry.inline_error=[bool](SG-Control -SettingsHandle $handle -Name $sgError -Type $sgText)}
            catch {$entry.errors.inline_error=$_.Exception.GetBaseException().GetType().Name}
            if($key -ceq 'primary') {
                try {$entry.selected_dock=[bool](SG-PrimaryDock)}
                catch {$entry.errors.dock=$_.Exception.GetBaseException().GetType().Name}
            }
        }
        $sample
    }
    function SG-Observe([bool]$Enabled,[IntPtr]$ForegroundSettings) {
        try {
        Wait-For 'both regular labels and all open Settings projections match one saved preference' {
            $saved=Saved-Workspace
            if ([bool]$saved.preferences.showFullURL -ne $Enabled -or
                [AvenPinnedInput]::GetForegroundWindow() -ne $ForegroundSettings) { return }
            if($sg.windows.ContainsKey('primary') -and !(SG-PrimaryDock)){return}
            foreach ($key in @('primary','child')) {
                if (!$sg.pages.ContainsKey($key)) { continue }
                $label=if($Enabled){$sg.addresses[$key]}else{'127.0.0.1'}
                if (!(SG-Address $sg[$key] $label)) { return }
                if ($sg.windows.ContainsKey($key) -and (SG-Toggle $sg.windows[$key]).on -ne $Enabled) { return }
            }
            $true
        } | Out-Null
        } catch {
            if($_.Exception.Message -cne 'Timed out waiting for both regular labels and all open Settings projections match one saved preference.'){throw}
            $preferenceFailure=$_
            try {$sg.preference_timeout=SG-PreferenceSnapshot $Enabled $ForegroundSettings}
            catch {
                try { $sg.preference_observation_error = $_.Exception.GetBaseException().GetType().Name }
                catch { Write-Warning 'Could not record the preference observation failure.' -WarningAction Continue }
            }
            throw $preferenceFailure
        }
        SG-AssertRetained
    }
    function SG-Change([string]$Key,[bool]$Enabled,[switch]$Keyboard) {
        $owner=$sg[$Key];$settingsHandle=SG-Open $owner
        Feature-Require ($settingsHandle -eq $sg.windows[$Key]) 'The Settings identity changed before a toggle.'
        $current=SG-Toggle $settingsHandle
        Feature-Require ($current.on -ne $Enabled) 'The requested real toggle would not change state.'
        try {$sg.preference_attempt=@{owner=$Key;settings=$settingsHandle.ToInt64();before_on=$current.on;
            requested=$Enabled;keyboard=[bool]$Keyboard}}
        catch { Write-Warning 'Could not record the preference change attempt.' -WarningAction Continue }
        if($Keyboard) {
            $focus=SG-SettingFocus $owner $settingsHandle
            Feature-Require ($focus -and $focus.id -ceq ($current.item.GetRuntimeId() -join ',')) 'The exact toggle must already own focus for one Space activation.'
            [AvenPinnedInput]::PressSpace($settingsHandle,$featurePid,$focus.native)
        } else {SG-Click -Owner $owner -SettingsHandle $settingsHandle -Control $current.item}
        SG-Observe $Enabled $settingsHandle
        $focus=SG-SettingFocus $owner $settingsHandle
        Feature-Require ($focus -and $focus.item.Current.Name -ceq $sgFullName) 'A cross-owner refresh moved the initiating toggle focus.'
    }
    function SG-Close([string]$Key,[ValidateSet('Escape','ControlW','Caption')][string]$Kind) {
        $owner=$sg[$Key];$handle=$sg.windows[$Key]
        $focus=SG-SettingFocus $owner $handle
        if(!$focus) {
            $handle=SG-Open $owner
            $focus=Wait-For 'owned native Settings close source' {SG-SettingFocus $owner $handle}
        }
        switch($Kind) {
            Escape { [AvenPinnedInput]::PressEscape($handle,$featurePid,$focus.native) }
            ControlW { [AvenPinnedInput]::PressControlW($handle,$featurePid,$focus.native) }
            Caption { $null=[AvenPinnedInput]::ClickSettingsCaptionClose($owner,$handle,$featurePid,$focus.native) }
        }
        $returned=Wait-For 'Settings retired and the same real renderer Edit owns native focus' {
            if(![AvenPinnedInput]::IsWindow($handle)){SG-Renderer $Key}
        }
        $sg.windows.Remove($Key)
        $featureOwner=$owner
        $current=SG-Page $owner
        Feature-Require ((Feature-DomWitness $current).trusted_input -ceq $current.value) 'The original draft needs its synchronous trusted input witness.'
        Feature-Require ((SG-Renderer $Key) -eq $returned -and $current.id -ceq $sg.pages[$Key].id -and
            $current.token -ceq $sg.pages[$Key].token -and $current.viewport -eq $sg.pages[$Key].viewport) 'The exact original renderer and document changed before the one-character typing pulse.'
        $null=[AvenPinnedInput]::TypeOwnedText($owner,$featurePid,$returned,'x',[Func[bool]]{
            $typingFocus=Feature-Focus
            $typingFocus -and $typingFocus.id -ceq $current.id -and $typingFocus.native -eq $returned -and
                $typingFocus.item.Current.ControlType -eq $featureEdit
        })
        Wait-For 'a fresh trusted DOM input confirmed the native typing pulse' {
            (Field-Value $current.field) -ceq ($current.value+'x') -and
                (Feature-DomWitness $current).trusted_input -ceq ($current.value+'x')
        } | Out-Null
        Feature-Key Backspace $current.id
        Wait-For 'trusted Backspace restored the exact draft' {
            (Field-Value $current.field) -ceq $sg.pages[$Key].value -and
                (Feature-DomWitness $current).trusted_input -ceq $sg.pages[$Key].value
        } | Out-Null
        SG-AssertRetained
        if($Kind -ceq 'Escape'){Feature-Capture ('settings-return-'+$Key)}
        $sg.closes.Add(@{owner=$Key;kind=$Kind;settings_hwnd=$handle.ToInt64();renderer=$returned.ToInt64();trusted_input=$true})
    }

    if ($SettingsCapability -cin @('NativeSearch','NativeSearchFallback')) {
        . (Join-Path $PSScriptRoot 'pinned_settings_native_search.ps1')
    }

    # Explicit disposable test arrangement, not a product layout requirement.
    $ready=Wait-For 'the real laid-out primary feature document' { Feature-Page }
    $initialShare=[IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    $initialStream=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,$initialShare)
    $initialMemory=[IO.MemoryStream]::new()
    try {$initialStream.CopyTo($initialMemory);$initialBytes=$initialMemory.ToArray()}
    finally {$initialStream.Dispose();$initialMemory.Dispose()}
    $initialCopy=Join-Path $run 'settings-initial-workspace.json'
    Feature-Require (!(Test-Path -LiteralPath $initialCopy)) 'The initial owned Workspace evidence already exists.'
    [IO.File]::WriteAllBytes($initialCopy,$initialBytes)
    $sg.initial_workspace_sha256=(Get-FileHash -LiteralPath $initialCopy).Hash
    $work=[AvenPinnedInput]::WorkArea($sg.primary)
    $dpi=[AvenPinnedInput]::GetDpiForWindow($sg.primary)
    $half=[int][Math]::Floor($work.Width/2)
    Feature-Require ($half -ge [Math]::Ceiling(560*$dpi/96) -and $work.Height -ge [Math]::Ceiling(520*$dpi/96)) 'The actual work area cannot hold both owned minimum-size browser windows.'
    $primaryFrame=[Drawing.Rectangle]::new($work.Left,$work.Top,$half,$work.Height)
    Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($sg.primary,$featurePid,$primaryFrame)) 'Could not arrange the exact foreground primary.'
    $primaryPage=Wait-For 'the same primary document after arrangement' { Feature-Page }
    Feature-Require ($primaryPage.token -ceq $ready.token -and $primaryPage.viewport -eq $ready.viewport -and $primaryPage.id -ceq $ready.id) 'Arrangement replaced the original primary document.'
    Feature-Click $primaryPage.field $primaryPage.viewport
    Feature-Type $primaryPage.field 'settings primary draft' -Replace
    $primaryNative=[AvenPinnedInput]::FocusedWindow($sg.primary)
    Feature-Key ControlN
    $sg.child=Wait-For 'one real regular child' { $children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));if($children.Count -eq 1){$children[0]} }
    $featureOwner=$sg.child;$null=Feature-Command
    $childFrame=[Drawing.Rectangle]::new($work.Left+$half,$work.Top,$work.Width-$half,$work.Height)
    Feature-Require ([AvenPinnedInput]::PlaceProbeChild($sg.primary,$sg.child,$featurePid,$childFrame)) 'Could not arrange the exact owned child without overlap.'
    Feature-Key Escape
    if ($SettingsCapability -ceq 'NativeSearch') {
        Invoke-PinnedNativeSearchPreparation $primaryNative
    }
    Feature-Space 'Work Draft'
    Feature-Navigate $sg.addresses.child
    $childPage=Wait-For 'the child real feature document' { Feature-Page }
    Feature-Click $childPage.field $childPage.viewport
    Feature-Type $childPage.field 'settings child draft'
    $sg.pages.child=SG-Page $sg.child
    $sg.pages.child | Add-Member -NotePropertyName native_focus -NotePropertyValue ([AvenPinnedInput]::FocusedWindow($sg.child))
    $sg.pages.primary=SG-Page $sg.primary
    # The exact primary RWH was captured while its draft had real native focus.
    $sg.pages.primary | Add-Member -NotePropertyName native_focus -NotePropertyValue $primaryNative
    Feature-Require ($sg.pages.child.token -cne $sg.pages.primary.token) 'The independent regular owners exposed the same document.'
    $sg.frames.primary=SG-BrowserFrame $sg.primary;$sg.frames.child=SG-BrowserFrame $sg.child
    $sg.selection=SG-Selections;$state=Fixture-State;$sg.requests=$state.requests -join '|';$sg.documents=$state.loads.'/feature-page' -join '|'
    Feature-Require (@($state.loads.'/feature-page').Count -eq 2 -and ![bool](Saved-Workspace).preferences.showFullURL) 'The Settings case did not begin with default false and two real regular documents.'
    SG-EditAddress child
    SG-EditAddress primary
    $sg.windows.primary=SG-Open $sg.primary
    Feature-Require ([bool](SG-Control -SettingsHandle $sg.windows.primary -Name 'Sidebar position' -Type ([Windows.Automation.ControlType]::Group)) -and (SG-PrimaryDock)) 'The primary lost its working selected dock control.'
    foreach($unsupported in @('Links','Shift-click opens Quick View')) {
        Feature-Require (!(SG-Control -SettingsHandle $sg.windows.primary -Name $unsupported -Type $null)) 'Unsupported pinned settings were exposed.'
    }
    if ($SettingsCapability -ceq 'NativeSearch') {
        Invoke-PinnedSettingsNativeSearchWitness
        return
    }
    if ($SettingsCapability -ceq 'NativeSearchFallback') {
        Invoke-PinnedSettingsNativeSearchFallback
        return
    }
    if ($SettingsCapability -ceq 'Providers') {
        . (Join-Path $PSScriptRoot 'pinned_settings_providers.ps1')
        Invoke-PinnedSettingsProvidersWitness
        return
    }
    if ($SettingsCapability -ceq 'Legacy') {
        Feature-Require (!(SG-Control -SettingsHandle $sg.windows.primary -Name $sgFullName -Type $null)) 'The legacy62-absent control exposed a nonfunctional full-URL switch.'
        SG-Close primary Escape
        SG-Activate $sg.child;$featureOwner=$sg.child
        Feature-Button 'Aven Menu'
        $null=Wait-For 'the real child Aven Menu is open' { Feature-One 'New Tab' $featureMenuItem }
        Feature-Require (!(Feature-One ('Settings'+[char]0x2026) $featureMenuItem)) 'Legacy pairing exposed child Settings.'
        Feature-Key Escape
        $sg.phase='legacy_verified'
    } else {
        Feature-Require (!(SG-Toggle $sg.windows.primary).on) 'The default full-URL switch was on.'
        $sg.windows.child=SG-Open $sg.child -FromMenu
        Feature-Require (!(SG-Control -SettingsHandle $sg.windows.child -Name 'Sidebar position' -Type $null) -and !(SG-Toggle $sg.windows.child).on) 'Child General exposed unsupported dock or lost default false.'
        SG-Observe $false $sg.windows.child
        SG-CaptureSettings child default
        SG-Change child $true
        SG-Change primary $false
        $digest=Saved-Workspace -Digest
        $denial=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        try {
            $toggle=SG-Toggle $sg.windows.primary
            SG-Click -Owner $sg.primary -SettingsHandle $sg.windows.primary -Control $toggle.item
            Wait-For 'refused full-URL replacement restores both controls with a polite inline error' {
                $errorText=SG-Control -SettingsHandle $sg.windows.primary -Name $sgError -Type $sgText
                $errorText -and [int]($errorText.GetCurrentPropertyValue([Windows.Automation.AutomationElementIdentifiers]::LiveSettingProperty)) -eq 1 -and
                    !(SG-Toggle $sg.windows.primary).on -and !(SG-Toggle $sg.windows.child).on
            } | Out-Null
            Feature-Require ((Saved-Workspace -Digest) -ceq $digest) 'Refused full-URL save changed Workspace bytes.'
            SG-Observe $false $sg.windows.primary
            SG-CaptureSettings primary refused
        } finally { $denial.Dispose() }
        SG-Change primary $true -Keyboard
        SG-CaptureSettings primary enabled
        Feature-Require (!(SG-Control -SettingsHandle $sg.windows.primary -Name $sgError -Type $sgText)) 'Successful retry did not clear the inline error.'
        SG-Close child Escape
        $sg.windows.child=SG-Open $sg.child;SG-Close child ControlW
        $sg.windows.child=SG-Open $sg.child;SG-Close child Caption
        SG-Close primary Escape
        $sg.windows.primary=SG-Open $sg.primary;SG-Close primary ControlW
        $sg.windows.primary=SG-Open $sg.primary;SG-Close primary Caption
        SG-EditAddress child
        SG-EditAddress primary
        $sg.phase='general_verified'
    }
    SG-Activate $sg.child
    Feature-Require ([AvenPinnedInput]::Owner($sg.child) -eq $featurePid -and [AvenPinnedInput]::PostMessage($sg.child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request exact child close after Settings.'
    Wait-For 'the exact child retired and the primary remains' { ![AvenPinnedInput]::IsWindow($sg.child) -and [AvenPinnedInput]::IsWindowVisible($sg.primary) } | Out-Null
    $featureOwner=$sg.primary
    Feature-Exit
    $again=Feature-Relaunch;$featurePid=$again.pid;$featureOwner=$again.owner;$featurePrimary=$featureOwner
    $sg.primary=$featureOwner;$sg.child=[IntPtr]::Zero;$sg.windows=@{};$sg.pages=@{}
    $null=Wait-For 'the real primary document after persisted relaunch' { Feature-Page }
    $enabled=$SettingsCapability -cne 'Legacy'
    Wait-For 'the persisted full-URL address label after a new process' {
        ([bool](Saved-Workspace).preferences.showFullURL -eq $enabled) -and
            [bool](SG-Address $sg.primary $(if($enabled){$sg.addresses.primary}else{'127.0.0.1'}))
    } | Out-Null
    Feature-Require ((SG-Selections) -ceq $sg.selection) 'Relaunch changed saved selections or rows.'
    $sg.persisted_relaunch=$true
    Feature-Exit
    $feature.checks.Add('settings-default-both-owners-refresh-rollback-selections-drafts-focus-relaunch-'+$SettingsCapability)
    $sg.phase='passed'
}
