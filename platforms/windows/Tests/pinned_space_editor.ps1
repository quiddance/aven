# Dedicated physical-input Space editor witness; existing case helpers own process/stage/cleanup.
function Invoke-PinnedSpaceEditorWitness($Original) {
    $se=[ordered]@{phase='primary_editor';dock=$Dock;generation=1;required_capability='AvenGetPinnedRegularSpaceEditor2 @146';
        capability_observed=$false;required_core_shortcut='aven_core_workspace_resolve_navigation_shortcut_in_window';
        keyboard_requests=[Collections.Generic.List[object]]::new();keyboard_delivery_before_fault=$false;
        keyboard_flush_paired=$false;owners=@{primary=$featurePrimary};checks=[Collections.Generic.List[string]]::new();
        pending=[Collections.Generic.List[string]]::new();activations=[Collections.Generic.List[object]]::new();
        captures=[Collections.Generic.List[object]]::new();close_requests=[Collections.Generic.List[object]]::new();phases=[ordered]@{};requested_coverage_complete=$false}
    $feature.space_editor=$se
    foreach($name in @('primary_editor','three_owners','identity','theme_opacity','escape_return','outside_dismiss',
        'deactivation','footer_positive','keyboard_positive','write_refusal','failed_flush_requests','retry','keyboard_recovery','close_and_cleanup')){$se.phases[$name]='not_run'}
    $pages=@{primary=$Original};$savedOwners=@{};$tabIds=@{};$lease=$null;$caseError=$null
    $personalSpace=$script:seed.spaces.personal;$workSpace=$script:seed.spaces.work;$spareSpace=$script:seed.spaces.spare
    Feature-Require ($spareSpace -and $workSpace.theme.grain -eq 0.31) 'SpaceEditor requires its explicit empty spare and preserved-grain seed.'
    Feature-Require ((Browser-Identity).CommandLine -notmatch '(?:^|\s)--force-renderer-accessibility(?:=|\s|$)') 'SpaceEditor requires default renderer accessibility.'

    function SE-Phase([string]$Name) {$se.phase=$Name;$feature.phase='space-editor-'+$Name;$se.phases[$Name]='running'}
    function SE-Done([string]$Name) {$se.phases[$Name]='observed';$se.checks.Add($Name)}
    function SE-Unreached([string]$Reason) {
        $se.pending.Add($Reason)
        foreach($name in @($se.phases.Keys)){if($se.phases[$name] -ceq 'running'){$se.phases[$name]='inconclusive'}}
    }
    function SE-Owner([IntPtr]$Owner) {
        if(!($Owner -in $se.owners.Values) -or $script:browser.HasExited -or
            ![AvenPinnedInput]::IsWindow($Owner) -or [AvenPinnedInput]::Owner($Owner) -ne $featurePid -or
            [AvenPinnedInput]::GetAncestor($Owner,2) -ne $Owner -or
            ![AvenPinnedInput]::IsWindowVisible($Owner) -or ![AvenPinnedInput]::IsWindowEnabled($Owner)){return $false}
        $expected=if($Owner -eq $featurePrimary){'AvenPrimaryIslandWindow'}else{'AvenRegularChildIslandWindow'}
        $ownerProcess=0;$primaryProcess=0
        $thread=[AvenPinnedInput]::GetWindowThreadProcessId($Owner,[ref]$ownerProcess)
        $primaryThread=[AvenPinnedInput]::GetWindowThreadProcessId($featurePrimary,[ref]$primaryProcess)
        $thread -ne 0 -and $thread -eq $primaryThread -and $ownerProcess -eq $featurePid -and
            $primaryProcess -eq $featurePid -and [AvenPinnedInput]::ClassName($Owner) -ceq $expected
    }

    function SE-Frame([IntPtr]$Owner) {
        if(!(SE-Owner $Owner)){return [Drawing.Rectangle]::Empty}
        if($Owner -eq $featurePrimary){[AvenPinnedInput]::PrimaryFrame($Owner,$featurePid)}
        else{[AvenPinnedInput]::ProbeChildFrame($Owner,$featurePid)}
    }

    function SE-EmptyGap([IntPtr]$Owner,[Drawing.Rectangle]$Frame,[Drawing.Rectangle]$Gap,[int]$X,[int]$Y) {
        if(!(SE-Owner $Owner) -or !(SE-Frame $Owner).Equals($Frame) -or !$Gap.Contains($X,$Y)){return $false}
        $root=[Windows.Automation.AutomationElement]::FromHandle($Owner)
        $logo=Find-Named $root 'Aven Menu' $featureButton
        if(!$logo -or $logo.Current.ProcessId -ne $featurePid -or $logo.Current.IsOffscreen -or
            $logo.Current.BoundingRectangle.IsEmpty -or $Y -lt $logo.Current.BoundingRectangle.Top -or
            $Y -ge $logo.Current.BoundingRectangle.Bottom){return $false}
        foreach($control in $root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {
            if($control.Current.ProcessId -ne $featurePid -or $control.Current.IsOffscreen){continue}
            if($control.Current.ControlType -in @($featureButton,$featureEdit,$featureMenuItem,
                [Windows.Automation.ControlType]::RadioButton,[Windows.Automation.ControlType]::CheckBox,
                [Windows.Automation.ControlType]::ComboBox,[Windows.Automation.ControlType]::ListItem)) {
                $bounds=$control.Current.BoundingRectangle
                if(!$bounds.IsEmpty -and $bounds.Contains([Windows.Point]::new($X,$Y))){return $false}
            }
        }
        $point=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($X,$Y))
        $point -and $point.Current.ProcessId -eq $featurePid -and !$point.Current.IsOffscreen -and
            $point.Current.ControlType -in @([Windows.Automation.ControlType]::Pane,
                [Windows.Automation.ControlType]::Window,[Windows.Automation.ControlType]::TitleBar)
    }

    function SE-Activate([IntPtr]$Owner) {
        Feature-Require (SE-Owner $Owner) 'The requested regular owner retired or changed identity.'
        if([AvenPinnedInput]::GetForegroundWindow() -eq $Owner){return $true}
        $front=[AvenPinnedInput]::GetForegroundWindow()
        $frontOwner=if(($front -in $se.owners.Values)){$front}else{[AvenPinnedInput]::ModalOwner($front)}
        Feature-Require (SE-Owner $frontOwner) 'Physical activation source is outside this launch and its known owners.'
        $frame=SE-Frame $Owner
        $workArea=[AvenPinnedInput]::WorkArea($Owner)
        $logo=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($Owner)) 'Aven Menu' $featureButton
        if($frame.IsEmpty -or !$logo -or $logo.Current.BoundingRectangle.IsEmpty) {
            $se.pending.Add('Exact owner caption geometry was unavailable; subsequent phases were not reached.')
            $se.phase='activation_geometry_unavailable';return $false
        }
        $row=$logo.Current.BoundingRectangle;$y=[int][Math]::Floor($row.Top+$row.Height/2);$admitted=$null
        for($x=$frame.Left+4;$x -lt $frame.Right-4;$x+=8) {
            if(!$workArea.Contains($x,$y)){continue}
            $gap=[Drawing.Rectangle]::new($x-1,$y-1,3,3)
            $guard=[Func[bool]]{SE-EmptyGap -Owner $Owner -Frame $frame -Gap $gap -X $x -Y $y}
            if($guard.Invoke()) {
                $hit=[AvenPinnedInput]::OwnedBrowserCaptionHit($Owner,$featurePid,$front,$frontOwner,$frame,$gap,$x,$y,$guard)
                if($hit -ne [IntPtr]::Zero){$admitted=[pscustomobject]@{x=$x;y=$y;gap=$gap;guard=$guard;hit=$hit};break}
            }
        }
        if(!$admitted) {
            $se.pending.Add('No exposed qualified title gap for an explicit activation; subsequent phases were not reached.')
            $se.activation_unreached=@{generation=$se.generation;owner=$Owner.ToInt64();frame=$frame;work_area=$workArea}
            $se.phase='activation_admission_unreached';return $false
        }
        [AvenPinnedInput]::ClickOwnedBrowserCaption($Owner,$featurePid,$front,$frontOwner,$frame,$admitted.gap,
            $admitted.x,$admitted.y,$admitted.guard,$admitted.hit)
        Wait-For 'one qualified physical caption activation of the exact regular owner' {
            (SE-Owner $Owner) -and [AvenPinnedInput]::GetForegroundWindow() -eq $Owner
        } | Out-Null
        $se.activations.Add(@{generation=$se.generation;purpose='explicit activation, not automatic return';
            owner=$Owner.ToInt64();from=$front.ToInt64();point=@($admitted.x,$admitted.y);frame=$frame;work_area=$workArea})
        $true
    }
    function SE-Ready {
        Feature-Require ([AvenPinnedInput]::IsDefaultInputDesktop() -and (SE-Owner $featureOwner)) 'Space editor input lost its exact owner/default desktop.'
        $focus=Feature-Focus
        $front=[AvenPinnedInput]::GetForegroundWindow()
        $nativeRoot=if($focus){[AvenPinnedInput]::GetAncestor($focus.native,2)}else{[IntPtr]::Zero}
        Feature-Require ($focus -and [AvenPinnedInput]::Owner($focus.native) -eq $featurePid -and
            ($nativeRoot -eq $featureOwner -or ([AvenPinnedInput]::ModalOwner($nativeRoot) -eq $featureOwner -and
             [AvenPinnedInput]::ClassName($nativeRoot) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'))) 'The focused native endpoint belongs to a sibling or stale surface.'
        Feature-Require ($focus -and ($front -eq $featureOwner -or
            ([AvenPinnedInput]::ModalOwner($front) -eq $featureOwner -and
             [AvenPinnedInput]::ClassName($front) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'))) 'Space editor input lost its owned foreground endpoint.'
    }
    function SE-Key([string]$Key,[string]$FieldId='') {
        if($FieldId) {
            Wait-For 'the exact requested control owns focus before the final desktop guard' {
                $current=Feature-Focus
                [AvenPinnedInput]::IsDefaultInputDesktop() -and (SE-Owner $featureOwner) -and
                    $current -and $current.id -ceq $FieldId
            } | Out-Null
        }
        SE-Ready;Feature-Key $Key $FieldId
    }
    function SE-Type($Field,[string]$Value) {
        SE-Ready;$focus=Feature-Focus
        Feature-Require ($focus.id -ceq ($Field.GetRuntimeId()-join ',') -and
            [AvenPinnedInput]::ClassName($focus.native) -ceq 'InputSiteWindowClass') 'Editor typing lost its exact native WinUI Edit endpoint.'
        Feature-Type $Field $Value -Replace
    }
    function SE-Control([string]$Name,$Type) {if(SE-Owner $featureOwner){Feature-One $Name $Type}}
    function SE-TabTo([string]$Name,$Type) {
        $seen=[Collections.Generic.HashSet[string]]::new()
        for($step=0;$step -lt 64;$step++) {
            SE-Ready;$focus=Feature-Focus
            Feature-Require ($focus -and $seen.Add($focus.id)) 'The editor tab traversal cycled before its exact named control.'
            $target=SE-Control $Name $Type
            if($target -and $target.Current.IsEnabled -and $focus.id -ceq ($target.GetRuntimeId()-join ',')) {return $target}
            $previousId=$focus.id
            SE-Key Tab
            Wait-For 'one physical Tab advances the editor focus before another key' {
                $next=Feature-Focus;$next -and $next.id -cne $previousId
            } | Out-Null
        }
        throw ('The editor did not reach its exact '+$Name+' control.')
    }
    function SE-Press([string]$Name,$Type) {$control=SE-TabTo $Name $Type;SE-Key Space ($control.GetRuntimeId()-join ',')}
    function SE-Property($Value,[string]$Name) {
        if($null -eq $Value){return $null}
        $property=$Value.PSObject.Properties[$Name]
        if($property){$property.Value}
    }
    function SE-Space([string]$Id) {
        $matchedItems=@((Saved-Workspace).spaces|Where-Object {$_.id -ceq $Id})
        Feature-Require ($matchedItems.Count -eq 1) 'The exact saved editor Space disappeared or duplicated.'
        $matchedItems[0]
    }
    function SE-Pairs($Values) {
        $pairs=if($null -eq $Values){@()}else{@($Values)};Feature-Require ($pairs.Count%2 -eq 0) 'A saved child selection list has odd cardinality.'
        $bySpace=@{}
        for($index=0;$index -lt $pairs.Count;$index+=2) {
            Feature-Require (!$bySpace.ContainsKey($pairs[$index])) 'A saved child selection repeats a Space ID.'
            $bySpace[$pairs[$index]]=$pairs[$index+1]
        }
        foreach($id in @($bySpace.Keys|Sort-Object)){[ordered]@{space=$id;tab=$bySpace[$id]}}
    }
    function SE-Selection($State,[string]$SavedId,[string]$SpaceId,[string]$TabId) {
        $records=@($State.regularWindowStates|Where-Object {$_.id -ceq $SavedId})
        if($records.Count -ne 1 -or $records[0].spaceID -cne $SpaceId){return $false}
        $matchedItems=@(SE-Pairs $records[0].selections|Where-Object {$_.space -ceq $SpaceId})
        $matchedItems.Count -eq 1 -and $matchedItems[0].tab -ceq $TabId
    }
    function SE-Selections($State,[switch]$ChildSpareTrip) {
        [ordered]@{selected=$State.selectedSpaceID;side=$State.sidebarPosition;visible=$State.sidebarVisible;
            profiles=@($State.profiles|ForEach-Object {$_.id});spaces=@($State.spaces|ForEach-Object {
                [ordered]@{id=$_.id;profile=$_.profileID;selected=$_.selectedTabID;tabs=@($_.tabs|ForEach-Object {
                    [ordered]@{id=$_.id;profile=$_.profileID;url=$_.url}
                })}
            });children=@($State.regularWindowStates|Sort-Object id|ForEach-Object {
                [ordered]@{id=$_.id;space=$(if($ChildSpareTrip -and $_.id -ceq $savedOwners.child){$workSpace.id}else{$_.spaceID});selections=@(SE-Pairs $_.selections)}
            })} | ConvertTo-Json -Depth 12 -Compress
    }
    $expectedGrain=0.31
    function SE-Isolation {
        Feature-Require ((SE-Selections (Saved-Workspace)) -ceq $se.selection_signature) 'Editing changed another selection, profile, tab identity, URL or sidebar state.'
        Feature-Require ((SE-Space $workSpace.id).theme.grain -eq $expectedGrain) 'An unrelated edit changed saved grain.'
    }
    function SE-TripIsolation([string]$ChildSpace) {
        Feature-Require ($ChildSpace -cin @($workSpace.id,$spareSpace.id)) 'Unexpected keyboard trip destination.'
        $state=Saved-Workspace;$records=@($state.regularWindowStates|Where-Object {$_.id -ceq $savedOwners.child})
        Feature-Require ($records.Count -eq 1 -and $records[0].spaceID -ceq $ChildSpace) 'The exact child did not retain the requested trip Space.'
        $empty=SE-Space $spareSpace.id
        Feature-Require (@($empty.tabs).Count -eq 0 -and !$empty.selectedTabID) 'The same-profile Spare gained an unexpected tab or selection.'
        Feature-Require (@(SE-Pairs $records[0].selections|Where-Object {$_.space -ceq $spareSpace.id}).Count -eq 0) 'An empty Spare cannot have a saved tab UUID.'
        # Only this child's active Space may differ while visiting empty Spare; no expected-state refresh.
        Feature-Require ((SE-Selections $state -ChildSpareTrip) -ceq $se.selection_signature) 'The trip changed a parent/sibling selection, Work tab, profile, document URL or sidebar.'
        Feature-Require ((SE-Space $workSpace.id).theme.grain -eq $expectedGrain) 'The Space trip changed grain.'
    }
    function SE-ShortcutNative([IntPtr]$Owner,[IntPtr]$Front=[IntPtr]::Zero,[IntPtr]$Native=[IntPtr]::Zero) {
        if(![AvenPinnedInput]::IsDefaultInputDesktop() -or $featureOwner -ne $Owner -or !(SE-Owner $Owner)){return $false}
        $currentFront=[AvenPinnedInput]::GetForegroundWindow()
        if(($Front -ne [IntPtr]::Zero -and $currentFront -ne $Front) -or
            ![AvenPinnedInput]::IsWindow($currentFront) -or [AvenPinnedInput]::Owner($currentFront) -ne $featurePid -or
            ![AvenPinnedInput]::IsWindowVisible($currentFront) -or ![AvenPinnedInput]::IsWindowEnabled($currentFront)){return $false}
        if($currentFront -ne $Owner -and ([AvenPinnedInput]::ModalOwner($currentFront) -ne $Owner -or
            [AvenPinnedInput]::ClassName($currentFront) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge')){return $false}
        $currentNative=[AvenPinnedInput]::FocusedWindow($currentFront)
        if($currentNative -eq [IntPtr]::Zero -or ($Native -ne [IntPtr]::Zero -and $currentNative -ne $Native) -or
            ![AvenPinnedInput]::IsWindow($currentNative) -or [AvenPinnedInput]::Owner($currentNative) -ne $featurePid -or
            ![AvenPinnedInput]::IsWindowVisible($currentNative) -or ![AvenPinnedInput]::IsWindowEnabled($currentNative)){return $false}
        $nativeRoot=[AvenPinnedInput]::GetAncestor($currentNative,2)
        if($nativeRoot -ne $Owner -and ([AvenPinnedInput]::ModalOwner($nativeRoot) -ne $Owner -or
            [AvenPinnedInput]::ClassName($nativeRoot) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge')){return $false}
        $ownerPid=0;$frontPid=0;$nativePid=0
        $thread=[AvenPinnedInput]::GetWindowThreadProcessId($Owner,[ref]$ownerPid)
        $frontThread=[AvenPinnedInput]::GetWindowThreadProcessId($currentFront,[ref]$frontPid)
        $nativeThread=[AvenPinnedInput]::GetWindowThreadProcessId($currentNative,[ref]$nativePid)
        $thread -ne 0 -and $thread -eq $frontThread -and $thread -eq $nativeThread -and
            $ownerPid -eq $featurePid -and $frontPid -eq $featurePid -and $nativePid -eq $featurePid -and
            [AvenPinnedInput]::NormalInputIdle($currentFront,$featurePid)
    }
    function SE-SpaceShortcut([bool]$Forward,[string]$SourceSpace,[string]$TargetSpace,[string]$ExpectedId='',
        [string]$ExpectedDraft='',[switch]$Editor) {
        $owner=$featureOwner
        Feature-Require (SE-ShortcutNative $owner) 'Native owner/desktop/focus changed before the first shortcut UIA read.'
        $focus=Feature-Focus
        Feature-Require ($focus -and (!$ExpectedId -or $focus.id -ceq $ExpectedId)) 'The Space key lost its exact input control.'
        $front=$focus.front;$native=$focus.native;$id=$focus.id
        Feature-Require (SE-ShortcutNative -Owner $owner -Front $front -Native $native) 'The frozen shortcut endpoint changed before reading its control type.'
        $type=$focus.item.Current.ControlType.ProgrammaticName;$nativeClass=[AvenPinnedInput]::ClassName($native)
        $scene=[Func[bool]]{
            if(!(SE-ShortcutNative -Owner $owner -Front $front -Native $native)){return $false}
            $current=Feature-Focus
            if($featureOwner -ne $owner -or !(SE-Owner $owner) -or !$current -or
                $current.front -ne $front -or $current.native -ne $native -or $current.id -cne $id -or
                !$current.item.Current.IsEnabled -or $current.item.Current.IsOffscreen){return $false}
            $records=@((Saved-Workspace).regularWindowStates|Where-Object {$_.id -ceq $savedOwners.child})
            if($owner -ne $se.owners.child -or $records.Count -ne 1 -or $records[0].spaceID -cne $SourceSpace){return $false}
            $button=Feature-One ('Space '+(SE-Space $SourceSpace).name) $featureButton
            if(!$button -or $button.Current.ItemStatus -cne 'Selected'){return $false}
            if($Editor) {
                $name=SE-Control 'Name' $featureEdit
                return $name -and ($name.GetRuntimeId()-join ',') -ceq $id -and
                    $current.item.Current.ControlType -eq $featureEdit -and
                    [AvenPinnedInput]::ClassName($native) -ceq 'InputSiteWindowClass' -and
                    (Field-Value $name) -ceq $ExpectedDraft
            }
            !(SE-Control 'Name' $featureEdit) -and !(SE-Control 'Identity' $featureButton) -and !(SE-Control 'Theme' $featureButton)
        }
        $events=[AvenPinnedInput]::PressControlAltSpace($owner,$featurePid,$front,$native,$Forward,$scene)
        $se.keyboard_requests.Add(@{phase=$se.phase;owner=$owner.ToInt64();front=$front.ToInt64();native=$native.ToInt64();
            native_class=$nativeClass;id=$id;type=$type;
            focus_role=$(if($Editor){'editor Name Edit'}else{'closed-editor owned control'});source=$SourceSpace;target=$TargetSpace;
            key=$(if($Forward){'Ctrl+Alt+Right'}else{'Ctrl+Alt+Left'});events=$events})
    }
    function SE-KeyboardSelected([string]$SourceSpace,[string]$TargetSpace) {
        $label='one physical shortcut selects the exact child Space '+$TargetSpace
        try {
            Wait-For $label {
                if(!(SE-ShortcutNative $featureOwner)){return $false}
                $records=@((Saved-Workspace).regularWindowStates|Where-Object {$_.id -ceq $savedOwners.child})
                $button=Feature-One ('Space '+(SE-Space $TargetSpace).name) $featureButton
                $records.Count -eq 1 -and $records[0].spaceID -ceq $TargetSpace -and $button -and $button.Current.ItemStatus -ceq 'Selected'
            }|Out-Null
        } catch {
            if($_.Exception.Message -cne ('Timed out waiting for '+$label+'.')){throw}
            $records=@((Saved-Workspace).regularWindowStates|Where-Object {$_.id -ceq $savedOwners.child})
            if(!(SE-Owner $featureOwner) -or $records.Count -ne 1 -or $records[0].spaceID -cne $SourceSpace){throw}
            SE-Unreached 'The one keyboard positive control did not reach its destination. Contextual Core shortcut capability/delivery is unverified; no failed-flush refusal or full-case PASS is claimed.'
            return $false
        }
        SE-TripIsolation $TargetSpace
        $true
    }
    function SE-Here([string]$Role) {
        $current=Feature-Retained $pages[$Role]
        Feature-Require ((Feature-DomWitness $current).trusted_input -ceq $pages[$Role].value) 'The exact retained document lost its trusted-input witness.'
        $current
    }
    function SE-Popup($Field) {
        $id=$Field.GetRuntimeId()-join ','
        $matchedItems=@(foreach($candidate in [AvenPinnedInput]::NormalOwnedWindows($featurePid)) {
            if([AvenPinnedInput]::ClassName($candidate) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
                [AvenPinnedInput]::ModalOwner($candidate) -ne $featureOwner -or
                ![AvenPinnedInput]::IsWindowVisible($candidate) -or ![AvenPinnedInput]::IsWindowEnabled($candidate)){continue}
            $root=[Windows.Automation.AutomationElement]::FromHandle($candidate)
            $name=Find-Named $root 'Name' $featureEdit
            if($name -and $name.Current.ProcessId -eq $featurePid -and ($name.GetRuntimeId()-join ',') -ceq $id){$candidate}
        })
        Feature-Require ($matchedItems.Count -le 1) 'The editor Name belongs to multiple native popup providers.'
        if($matchedItems.Count){$matchedItems[0]}else{[IntPtr]::Zero}
    }
    function SE-Open([string]$SpaceId) {
        SE-Ready;$saved=SE-Space $SpaceId
        $heading=Wait-For 'the exact current Space heading' {Feature-One $saved.name $featureButton}
        $anchor=$heading.GetRuntimeId()-join ','
        # Explicit physical focus setup; this also toggles this heading's pin disclosure.
        Feature-Click $heading
        SE-Key ContextMenu $anchor
        $entry=Wait-For 'enabled owned Rename Space entry, requiring UI146 for a full child' {
            $item=Feature-One ('Rename Space'+[char]0x2026) $featureMenuItem
            if($item -and $item.Current.IsEnabled){$item}
        }
        Feature-Click $entry
        $field=Wait-For 'automatic exact Name focus on editor entry' {
            $name=SE-Control 'Name' $featureEdit;$focus=Feature-Focus
            if($name -and $focus -and $focus.id -ceq ($name.GetRuntimeId()-join ',') -and
                (Field-Value $name) -ceq $saved.name -and
                (SE-Control 'Identity' $featureButton) -and (SE-Control 'Theme' $featureButton)){$name}
        }
        $focus=Feature-Focus;$popup=SE-Popup $field
        $se.last_open=@{owner=$featureOwner.ToInt64();space=$SpaceId;heading_id=$anchor;name_id=($field.GetRuntimeId()-join ',');
            front=$focus.front.ToInt64();native=$focus.native.ToInt64();native_class=[AvenPinnedInput]::ClassName($focus.native);
            popup=$popup.ToInt64();automatic_name_focus=$true;explicit_heading_click_before_entry=$true;dock=$Dock}
        [pscustomobject]@{field=$field;anchor=$anchor;space=$SpaceId;popup=$popup;id=($field.GetRuntimeId()-join ',')}
    }
    function SE-Closed([string]$Anchor,[switch]$AutomaticFocus) {
        Wait-For 'the editor retired without a focus setter' {
            !(SE-Control 'Identity' $featureButton) -and !(SE-Control 'Theme' $featureButton) -and !(SE-Control 'Name' $featureEdit)
        } | Out-Null
        if($AutomaticFocus) {
            Wait-For 'automatic return to the exact still-live invoking heading' {
                $focus=Feature-Focus
                $focus -and $focus.front -eq $featureOwner -and $focus.id -ceq $Anchor
            } | Out-Null
        }
    }
    function SE-Capture([ValidatePattern('^[a-z][a-z0-9-]{0,63}$')][string]$Label,[IntPtr]$Surface) {
        Feature-Require ((SE-Owner $featureOwner) -and $CaptureHelper -and
            (Get-FileHash -LiteralPath $CaptureHelper).Hash -ieq $CaptureHelperSha256) 'The existing capture helper or exact fixture owner changed.'
        Feature-Require ($Surface -eq $featureOwner -or
            ([AvenPinnedInput]::Owner($Surface) -eq $featurePid -and [AvenPinnedInput]::ModalOwner($Surface) -eq $featureOwner -and
             [AvenPinnedInput]::ClassName($Surface) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge')) 'Capture surface is outside the exact editor owner.'
        $stem='space-editor-'+$Label+'-'+$se.captures.Count;$bmp=Join-Path $temp ($stem+'.bmp');$png=Join-Path $run ($stem+'.png')
        Feature-Require (!(Test-Path -LiteralPath $bmp) -and !(Test-Path -LiteralPath $png)) 'Owned editor capture paths already exist.'
        $before=Feature-Focus
        $arguments='{0} {1} "{2}" "{3}"' -f $Surface.ToInt64(),$featurePid,$exe,$bmp
        $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,$arguments);$start.UseShellExecute=$false;$start.CreateNoWindow=$true
        $capture=[Diagnostics.Process]::Start($start)
        try {Feature-Require ($capture.WaitForExit(10000) -and $capture.ExitCode -eq 0) 'Owned Space editor WGC capture failed.'}
        finally {if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)};$capture.Dispose()}
        $after=Feature-Focus
        Feature-Require ($before -and $after -and $after.front -eq $before.front -and $after.native -eq $before.native -and
            $after.id -ceq $before.id) 'Passive capture changed the exact focus endpoint.'
        $image=[Drawing.Bitmap]::new($bmp)
        try {$stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew);try {$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}}
        finally {$image.Dispose()}
        $se.captures.Add(@{artifact=$stem+'.png';sha256=(Get-FileHash -LiteralPath $png).Hash;owner=$featureOwner.ToInt64();surface=$Surface.ToInt64();pid=$featurePid})
    }
    function SE-Outside($Page) {
        $rect=([Windows.Automation.AutomationElement]::FromHandle($Page.viewport)).Current.BoundingRectangle
        Feature-Require (!$rect.IsEmpty) 'The retained viewport has no outside-click geometry.'
        foreach($fraction in @(0.25,0.5,0.75)) {
            $x=[int][Math]::Floor($rect.Left+$rect.Width*$fraction);$y=[int][Math]::Floor($rect.Top+$rect.Height/2)
            $scrim=[AvenPinnedInput]::BrowserScrimHit($featureOwner,$featurePid,$x,$y)
            if($scrim -ne [IntPtr]::Zero){
                [AvenPinnedInput]::ClickBrowserScrim($featureOwner,$featurePid,$scrim,$x,$y)
                $se.last_outside=@{owner=$featureOwner.ToInt64();scrim=$scrim.ToInt64();point=@($x,$y);requires_exact_owned_scrim=$true}
                return $true
            }
        }
        SE-Unreached 'No exact existing BrowserScrimHit outside point was available; outside phase was not exercised.'
        $false
    }
    function SE-PhysicalClose([string]$ExpectedId='') {
        if($ExpectedId) {
            Wait-For 'exact previously witnessed Edit focus for one physical window close' {
                $current=Feature-Focus;$current -and $current.id -ceq $ExpectedId
            }|Out-Null
        }
        SE-Ready;$focus=Feature-Focus
        if($focus.front -ne $featureOwner -or ![AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) {
            SE-Unreached 'Physical owner Alt+F4 was not admitted from the current popup/focus endpoint; no close assertion was made.'
            return $false
        }
        $se.close_requests.Add(@{phase=$se.phase;owner=$featureOwner.ToInt64();native=$focus.native.ToInt64();id=$focus.id;
            expected_id=$ExpectedId;name=$focus.item.Current.Name;type=$focus.item.Current.ControlType.ProgrammaticName;
            native_class=[AvenPinnedInput]::ClassName($focus.native);key='Alt+F4';explicit_request=$true})
        [AvenPinnedInput]::PressAltF4($featureOwner,$featurePid,$focus.native)
        $true
    }
    function SE-Refused($Edit,[string]$Draft,[string]$Digest) {
        Wait-For 'refused save retains the exact editable draft and original owner' {
            $field=SE-Control 'Name' $featureEdit
            $field -and ($field.GetRuntimeId()-join ',') -ceq $Edit.id -and (Field-Value $field) -ceq $Draft -and
                (SE-Control 'The Space could not be saved.' ([Windows.Automation.ControlType]::Text)) -and
                (SE-Control 'Retry Save' $featureButton) -and (SE-Owner $featureOwner)
        } | Out-Null
        Feature-Require ((Saved-Workspace -Digest) -ceq $Digest) 'A refused editor save changed the original durable Workspace bytes.'
        SE-Isolation
    }

    try {
        SE-Phase 'primary_editor'
        $edit=SE-Open $personalSpace.id
        SE-Key Escape $edit.id
        SE-Closed $edit.anchor -AutomaticFocus
        foreach($route in @(
            @{item='Rename Space';field='Name'},
            @{item='Change Space Icon';field='Emoji'},
            @{item='Edit Theme Color';field='Custom Solid Color'}
        )) {
            SE-Key ContextMenu $edit.anchor
            $item=Wait-For ('direct Space command '+$route.item) {
                $entry=Feature-One ($route.item+[char]0x2026) $featureMenuItem
                if($entry -and $entry.Current.IsEnabled){$entry}
            }
            Feature-Click $item
            $target=Wait-For ('automatic editor focus on '+$route.field) {
                $field=SE-Control $route.field $featureEdit
                $focus=Feature-Focus
                if($field -and $focus -and $focus.id -ceq ($field.GetRuntimeId()-join ',')){$field}
            }
            SE-Key Escape ($target.GetRuntimeId()-join ',')
            SE-Closed $edit.anchor -AutomaticFocus
        }
        $null=SE-Here 'primary'
        SE-Done 'primary_editor'

        SE-Phase 'three_owners'
        # Disposable arrangement only; three minimum-size windows need not fit side-by-side.
        $area=[AvenPinnedInput]::WorkArea($featurePrimary);$dpi=[AvenPinnedInput]::GetDpiForWindow($featurePrimary)
        $minimumWidth=[int][Math]::Ceiling(560*$dpi/96);$minimumHeight=[int][Math]::Ceiling(520*$dpi/96)
        $step=[int][Math]::Ceiling(160*$dpi/96);$childWidth=$area.Width-$minimumWidth-$step
        if($childWidth -lt $minimumWidth -or $area.Height-$step -lt $minimumHeight) {
            SE-Unreached 'The fixture work area cannot admit its primary plus two staggered minimum-size children; later phases were not run.';return
        }
        Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($featurePrimary,$featurePid,
            [Drawing.Rectangle]::new($area.Left,$area.Top,$minimumWidth,$area.Height))) 'Could not arrange the exact primary for this fixture.'
        $null=SE-Here 'primary'
        Feature-Require (@([AvenPinnedInput]::VisibleRegularChildren($featurePid)).Count -eq 0 -and
            @((Saved-Workspace).regularWindowStates).Count -eq 0) 'SpaceEditor must begin with exactly its one primary and no saved child owners.'
        foreach($role in @('child','sibling')) {
            $before=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));$beforeIds=@((Saved-Workspace).regularWindowStates.id)
            $sourcePage=$pages[$(if($role -ceq 'child'){'primary'}else{'child'})]
            Feature-Click $sourcePage.field $sourcePage.viewport
            $focus=Feature-Focus
            Feature-Require ($focus -and $focus.id -ceq $sourcePage.id -and
                [AvenPinnedInput]::ClassName($focus.native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                [AvenPinnedInput]::GetParent($focus.native) -eq $sourcePage.viewport) 'Ctrl+N lost its actual initiating renderer.'
            SE-Key ControlN
            $owner=Wait-For 'one new full regular owner from one physical Ctrl+N' {
                $current=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));$new=@($current|Where-Object {$_ -notin $before})
                if($current.Count -gt $before.Count+1){throw 'One Ctrl+N created extra owners.'}
                if($current.Count -eq $before.Count+1 -and $new.Count -eq 1){$new[0]}
            }
            $se.owners[$role]=$owner;$featureOwner=$owner
            $null=Feature-Command
            SE-Key Escape
            $offset=if($role -ceq 'child'){0}else{$step}
            $frame=[Drawing.Rectangle]::new($area.Left+$minimumWidth+$offset,$area.Top+$offset,$childWidth,$area.Height-$offset)
            Feature-Require ([AvenPinnedInput]::PlaceProbeChild($featurePrimary,$owner,$featurePid,$frame)) 'Could not arrange the exact new child.'
            $targetSpace=if($role -ceq 'child'){$workSpace}else{$personalSpace}
            Feature-Space (SE-Space $targetSpace.id).name
            $url=$script:seed.origin+'/feature-page#space-editor-'+$role
            Feature-Navigate $url
            $page=Wait-For 'a genuine new owner feature document' {Feature-Page}
            Feature-Click $page.field $page.viewport
            Feature-Type $page.field ('editor '+$role+' live draft') -Replace
            $pages[$role]=Feature-Page
            $null=SE-Here $role
            $tab=Wait-For 'one native-saved tab identity in this owner Space' {
                $tabs=@((SE-Space $targetSpace.id).tabs|Where-Object {$_.url -ceq $url});if($tabs.Count -eq 1){$tabs[0]}
            }
            $tabIds[$role]=$tab.id
            $record=Wait-For 'one native-produced saved child record with the exact selection' {
                $records=@((Saved-Workspace).regularWindowStates|Where-Object {$_.id -cnotin $beforeIds})
                if($records.Count -eq 1 -and (SE-Selection -State (Saved-Workspace) -SavedId $records[0].id -SpaceId $targetSpace.id -TabId $tab.id)){$records[0]}
            }
            $savedOwners[$role]=$record.id
        }
        $se.owner_ids=@{primary=$featurePrimary.ToInt64();child=$se.owners.child.ToInt64();sibling=$se.owners.sibling.ToInt64()}
        $se.selection_signature=SE-Selections (Saved-Workspace)
        $loadTokens=@((Fixture-State).loads.'/feature-page');$se.initial_document_tokens=$loadTokens
        SE-Done 'three_owners'
        if(!(SE-Activate $se.owners.child)){SE-Unreached 'Child activation geometry was not admitted; editor phases were not reached.';return}
        $featureOwner=$se.owners.child;$null=SE-Here 'child'

        SE-Phase 'identity'
        $edit=SE-Open $workSpace.id;$se.capability_observed=$true
        SE-Type $edit.field 'Child Identity'
        Wait-For 'child-specific name autosaved without changing other selections' {(SE-Space $workSpace.id).name -ceq 'Child Identity'}|Out-Null
        Feature-Click (SE-Control 'Leaf' $featureButton)
        Wait-For 'named child symbol autosaved' {(SE-Space $workSpace.id).symbol -ceq 'leaf.fill'}|Out-Null
        $symbol=SE-TabTo 'Emoji' $featureEdit
        $leaf=[char]::ConvertFromUtf32(0x1F33F)
        $symbols=@(
            ([char]::ConvertFromUtf32(0x1F469)+[char]0x200D+[char]::ConvertFromUtf32(0x1F4BB)),
            ([char]::ConvertFromUtf32(0x1F1FA)+[char]::ConvertFromUtf32(0x1F1F8)),
            ('e'+[char]0x0301),
            $leaf)
        foreach($prefix in $symbols){
            SE-Type $symbol ($prefix+$leaf)
            Wait-For 'one complete custom-symbol grapheme autosaved' {(SE-Space $workSpace.id).symbol -ceq $prefix}|Out-Null
        }
        SE-Isolation
        SE-Done 'identity'

        SE-Phase 'theme_opacity'
        foreach($section in @('Theme','Identity','Theme')) {
            SE-Press $section $featureButton
            Wait-For ('only the selected Space editor section is active: '+$section) {
                $choice=SE-Control $section $featureButton
                $focus=Feature-Focus
                $name=SE-Control 'Name' $featureEdit
                $color=SE-Control 'Custom Solid Color' $featureEdit
                $choice -and $choice.Current.ItemStatus -eq 'Selected' -and
                    $focus -and $focus.id -ceq ($choice.GetRuntimeId()-join ',') -and
                    $(if($section -eq 'Theme') {
                        $color -and !$name
                    } else {
                        $name -and !$color -and (Field-Value $name) -ceq 'Child Identity'
                    })
            } | Out-Null
        }
        SE-Press 'Light' $featureButton
        Wait-For 'child Light appearance saved' {(SE-Space $workSpace.id).theme.appearance -ceq 'light'}|Out-Null
        SE-Press 'Auto' $featureButton
        Wait-For 'child system appearance saved' {(SE-Space $workSpace.id).theme.appearance -ceq 'automatic'}|Out-Null
        SE-Press 'Dark' $featureButton
        Wait-For 'child Dark appearance saved' {(SE-Space $workSpace.id).theme.appearance -ceq 'dark'}|Out-Null
        SE-Press 'Blue' $featureButton
        Wait-For 'child solid Blue saved' {
            $space=SE-Space $workSpace.id;$space.themeColor -ceq '#6276B8' -and !(SE-Property $space.theme 'gradient')
        }|Out-Null
        $hex=SE-TabTo 'Custom Solid Color' $featureEdit
        SE-Type $hex '#02468A'
        Wait-For 'child numeric solid color saved' {(SE-Space $workSpace.id).themeColor -ceq '#02468A'}|Out-Null
        SE-Type $hex '#02468X'
        Wait-For 'invalid color feedback retained the last accepted value' {
            (SE-Control 'Enter a color in #RRGGBB format. The last valid color is kept.' ([Windows.Automation.ControlType]::Text)) -and
                (SE-Space $workSpace.id).themeColor -ceq '#02468A'
        }|Out-Null
        SE-Press 'Choose Custom Color' $featureButton
        $red=SE-TabTo 'Red channel' ([Windows.Automation.ControlType]::Slider)
        SE-Key Down ($red.GetRuntimeId()-join ',')
        Wait-For 'red channel replaced malformed hex and preserved green and blue' {
            $value=$red.GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern).Current.Value
            $expected=('#{0:X2}468A' -f [int]$value)
            $value -lt 2 -and (Field-Value $hex) -ceq $expected -and
                (SE-Space $workSpace.id).themeColor -ceq $expected
        }|Out-Null
        SE-Press 'Coast' $featureButton
        Wait-For 'child two-color Coast saved' {
            $gradient=(SE-Space $workSpace.id).theme.gradient;$gradient -and $gradient.hue -eq 0.54 -and !$gradient.hasThirdColor
        }|Out-Null
        SE-Press 'Aurora' $featureButton
        Wait-For 'child three-color Aurora saved' {
            $gradient=(SE-Space $workSpace.id).theme.gradient;$gradient -and $gradient.hue -eq 0.45 -and $gradient.hasThirdColor
        }|Out-Null
        $primary=SE-TabTo 'Primary Color' $featureButton
        SE-Key Down ($primary.GetRuntimeId()-join ',')
        Wait-For 'keyboard wheel adjustment saved without changing hue or count' {
            $gradient=(SE-Space $workSpace.id).theme.gradient
            $gradient -and $gradient.hue -eq 0.45 -and $gradient.hasThirdColor -and
                [Math]::Abs($gradient.primarySaturation-0.65) -lt 0.000001
        }|Out-Null
        $custom=SE-TabTo 'Custom opacity' ([Windows.Automation.ControlType]::CheckBox)
        $toggle=$custom.GetCurrentPattern([Windows.Automation.TogglePattern]::Pattern)
        Feature-Require ($toggle.Current.ToggleState -eq [Windows.Automation.ToggleState]::Off) 'The exact opacity override was not initially inherited.'
        SE-Key Space ($custom.GetRuntimeId()-join ',')
        $slider=SE-TabTo 'Background opacity' ([Windows.Automation.ControlType]::Slider)
        $range=$slider.GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern);$beforeOpacity=$range.Current.Value
        SE-Key Down ($slider.GetRuntimeId()-join ',')
        Wait-For 'physical slider key changed the authoritative saved opacity' {
            $current=$slider.GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern).Current.Value
            $saved=SE-Space $workSpace.id
            $current -ne $beforeOpacity -and [Math]::Abs($saved.theme.opacity-$current/100) -lt 0.000001
        }|Out-Null
        SE-Isolation
        $texture=SE-TabTo 'Grain' ([Windows.Automation.ControlType]::Slider)
        $grainRange=$texture.GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern)
        Feature-Require ($grainRange.Current.Value -eq 31) 'Saved grain did not reach the editor.'
        SE-Key Down ($texture.GetRuntimeId()-join ',')
        Wait-For 'Grain slider adjusted' {$grainRange.Current.Value -lt 31}|Out-Null
        $expectedGrain=$grainRange.Current.Value/100
        Wait-For 'child grain saved' {(SE-Space $workSpace.id).theme.grain -eq $expectedGrain}|Out-Null
        $se.saved_theme=(SE-Space $workSpace.id).theme
        SE-Capture ('child-theme-'+$Dock) $featureOwner
        if($edit.popup -ne [IntPtr]::Zero){SE-Capture ('child-theme-popup-'+$Dock) $edit.popup}
        SE-Done 'theme_opacity'

        SE-Phase 'escape_return'
        SE-Key Escape
        SE-Closed $edit.anchor -AutomaticFocus
        $null=SE-Here 'child';SE-Isolation
        SE-Done 'escape_return'

        SE-Phase 'outside_dismiss'
        $pointerBefore=(Feature-DomWitness $pages.child).pointer_count
        $edit=SE-Open $workSpace.id
        SE-Type $edit.field 'Child Outside'
        if(!(SE-Outside $pages.child)){return}
        SE-Closed $edit.anchor -AutomaticFocus
        Wait-For 'outside dismissal saved its child Space name' {(SE-Space $workSpace.id).name -ceq 'Child Outside'}|Out-Null
        $null=SE-Here 'child'
        Feature-Require ((Feature-DomWitness $pages.child).pointer_count -eq $pointerBefore) 'The editor outside click leaked to the live document.'
        SE-Isolation;SE-Done 'outside_dismiss'

        SE-Phase 'deactivation'
        $edit=SE-Open $workSpace.id
        SE-Type $edit.field 'Child Deactivated'
        $se.name_saved_before_deactivation=((SE-Space $workSpace.id).name -ceq 'Child Deactivated')
        if(!(SE-Activate $se.owners.sibling)){SE-Unreached 'Sibling physical activation was not admitted; deactivation phase was not reached.';return}
        $featureOwner=$se.owners.sibling
        Wait-For 'deactivated child edit saved without stealing sibling foreground' {
            (SE-Space $workSpace.id).name -ceq 'Child Deactivated' -and [AvenPinnedInput]::GetForegroundWindow() -eq $se.owners.sibling
        }|Out-Null
        $null=SE-Here 'sibling'
        if(!(SE-Activate $se.owners.child)){SE-Unreached 'Child reactivation was not admitted.';return}
        $featureOwner=$se.owners.child
        SE-Closed $edit.anchor
        $null=SE-Here 'child';SE-Isolation;SE-Done 'deactivation'

        SE-Phase 'footer_positive'
        Feature-Space $spareSpace.name
        SE-TripIsolation $spareSpace.id
        Feature-Space (SE-Space $workSpace.id).name
        $null=SE-Here 'child';SE-Isolation
        $se.footer_switch_positive='Closed-editor physical footer switch to empty same-profile Spare and back; not an editor-focus shortcut proof.'
        SE-Done 'footer_positive'

        SE-Phase 'keyboard_positive'
        Feature-Require (SE-ShortcutNative $featureOwner) 'The native owner is not eligible before keyboard heading setup.'
        $heading=Feature-One (SE-Space $workSpace.id).name $featureButton
        Feature-Require ([bool]$heading) 'The exact Work heading is unavailable for explicit keyboard setup.'
        $headingId=$heading.GetRuntimeId()-join ','
        Feature-Click $heading
        SE-SpaceShortcut -Forward $true -SourceSpace $workSpace.id -TargetSpace $spareSpace.id -ExpectedId $headingId
        if(!(SE-KeyboardSelected $workSpace.id $spareSpace.id)){return}
        SE-SpaceShortcut -Forward $false -SourceSpace $spareSpace.id -TargetSpace $workSpace.id
        if(!(SE-KeyboardSelected $spareSpace.id $workSpace.id)){return}
        $null=SE-Here 'child';SE-Isolation
        $se.keyboard_delivery_before_fault=$true
        SE-Done 'keyboard_positive'

        SE-Phase 'write_refusal'
        $edit=SE-Open $workSpace.id;$draft='Retry Child Space';$digest=Saved-Workspace -Digest
        Feature-Require ([IO.Path]::GetFullPath($workspace) -ieq [IO.Path]::GetFullPath((Join-Path $data 'Default\Workspace.json'))) 'The save fault is not the exact owned disposable Workspace.'
        $fixtureRoot=Get-Item -LiteralPath $temp -Force;$faultFile=Get-Item -LiteralPath $workspace -Force
        Feature-Require ($fixtureRoot.Name -cmatch '^aven-pinned-[a-f0-9]{32}$' -and !$faultFile.PSIsContainer -and !$workspace.StartsWith('\\')) 'The save fault is outside the disposable local GUID fixture.'
        $ancestor=$faultFile
        while($ancestor){Feature-Require (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'The disposable save fault uses a reparse point.';$ancestor=if($ancestor -is [IO.FileInfo]){$ancestor.Directory}else{$ancestor.Parent}}
        # Existing SaveRecovery denial: allow reads/writes but deny atomic replacement/delete.
        $lease=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        $se.fault=@{path=$workspace;method='existing SaveRecovery FileShare.ReadWrite excludes Delete';before_sha256=$digest;released=$false}
        SE-Type $edit.field $draft
        SE-Refused -Edit $edit -Draft $draft -Digest $digest
        SE-Capture ('save-refused-'+$Dock) $featureOwner
        if($edit.popup -ne [IntPtr]::Zero){SE-Capture ('save-refused-popup-'+$Dock) $edit.popup}
        SE-Done 'write_refusal'

        SE-Phase 'failed_flush_requests'
        Feature-Require $se.keyboard_delivery_before_fault 'An unavailable optional Core shortcut cannot count as save refusal.'
        SE-SpaceShortcut -Forward $true -SourceSpace $workSpace.id -TargetSpace $spareSpace.id -ExpectedId $edit.id -ExpectedDraft $draft -Editor
        SE-Refused -Edit $edit -Draft $draft -Digest $digest
        $se.editor_shortcut_refused_pending_positive=$true
        SE-Key Escape $edit.id
        SE-Refused -Edit $edit -Draft $draft -Digest $digest
        $footer=Feature-One ('Space '+$spareSpace.name) $featureButton
        Feature-Require ([bool]$footer) 'The exact Spare footer is missing.'
        $bounds=$footer.Current.BoundingRectangle;$x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
        $barrier=[AvenPinnedInput]::BrowserScrimHit($featureOwner,$featurePid,$x,$y)
        if($barrier -eq [IntPtr]::Zero){SE-Unreached 'No exact covered footer scrim point was admitted; no switch-refusal assertion was made.';return}
        [AvenPinnedInput]::ClickBrowserScrim($featureOwner,$featurePid,$barrier,$x,$y)
        SE-Refused -Edit $edit -Draft $draft -Digest $digest
        $se.covered_footer_press=@{point=@($x,$y);scrim=$barrier.ToInt64();meaning='outside-barrier dismissal attempted; not a delivered Core Space switch'}
        if(!(SE-PhysicalClose $edit.id)){return}
        SE-Refused -Edit $edit -Draft $draft -Digest $digest
        $se.failed_flush_requests_observed_pending_positive=$true

        SE-Phase 'retry'
        $lease.Dispose();$lease=$null;$se.fault.released=$true
        SE-Ready;Feature-Button 'Retry Save'
        SE-Closed $edit.anchor -AutomaticFocus
        Wait-For 'Retry saved the exact child draft after releasing the replacement denial' {(SE-Space $workSpace.id).name -ceq $draft}|Out-Null
        $null=SE-Here 'child';SE-Isolation
        foreach($role in @('primary','sibling','child')) {
            if(!(SE-Activate $se.owners[$role])){SE-Unreached 'Retained owner activation was not admitted.';return}
            $featureOwner=$se.owners[$role];$null=SE-Here $role
        }
        Feature-Require ((@((Fixture-State).loads.'/feature-page') -join ',') -ceq ($loadTokens -join ',')) 'Editing reloaded or replaced an original owner document.'
        SE-Done 'retry'

        SE-Phase 'keyboard_recovery'
        # Reopen the same owner/Space into automatic Name/Edit focus; no focus setter or key retry.
        $edit=SE-Open $workSpace.id
        SE-SpaceShortcut -Forward $true -SourceSpace $workSpace.id -TargetSpace $spareSpace.id -ExpectedId $edit.id -ExpectedDraft $draft -Editor
        if(!(SE-KeyboardSelected $workSpace.id $spareSpace.id)){return}
        SE-Closed $edit.anchor
        SE-SpaceShortcut -Forward $false -SourceSpace $spareSpace.id -TargetSpace $workSpace.id
        if(!(SE-KeyboardSelected $spareSpace.id $workSpace.id)){return}
        $null=SE-Here 'child';SE-Isolation
        $blocked=@($se.keyboard_requests|Where-Object {$_.phase -ceq 'failed_flush_requests' -and $_.focus_role -ceq 'editor Name Edit'})
        $delivered=@($se.keyboard_requests|Where-Object {$_.phase -ceq 'keyboard_recovery' -and $_.focus_role -ceq 'editor Name Edit'})
        Feature-Require ($blocked.Count -eq 1 -and $delivered.Count -eq 1) 'The editor shortcut pair has missing or duplicate requests.'
        foreach($key in @('owner','source','target','key','focus_role','type','native_class','events')) {
            Feature-Require ($blocked[0][$key] -ceq $delivered[0][$key]) 'The failed/successful editor shortcut did not use the same owner, focus role and physical key path.'
        }
        $se.keyboard_flush_pair=@{blocked=$blocked[0];delivered=$delivered[0];runtime_id_may_change_after_reopen=$true}
        $se.keyboard_flush_paired=$true
        Feature-Require ((@((Fixture-State).loads.'/feature-page') -join ',') -ceq ($loadTokens -join ',')) 'Keyboard switching replaced a retained owner document.'
        SE-Done 'keyboard_recovery'

        SE-Phase 'close_and_cleanup'
        # Same editor-focused Alt+F4 path must work after recovery; otherwise no false blocking claim.
        $edit=SE-Open $workSpace.id
        if(!(SE-PhysicalClose $edit.id)){return}
        Feature-UnloadDecision Leave
        $closing=$featureOwner
        Wait-For 'the recovered child closes through its ordinary unload path' {![AvenPinnedInput]::IsWindow($closing)}|Out-Null
        $se.owners.Remove('child')
        $afterChild=Saved-Workspace
        Feature-Require ($afterChild.selectedSpaceID -ceq $personalSpace.id -and
            (SE-Space $personalSpace.id).selectedTabID -ceq $personalSpace.selectedTabID -and
            (SE-Selection -State $afterChild -SavedId $savedOwners.sibling -SpaceId $personalSpace.id -TabId $tabIds.sibling)) 'Closing the edited child changed primary or sibling selection.'
        Feature-Require $se.keyboard_flush_paired 'The editor shortcut refusal has no matching successful delivery control.'
        SE-Done 'failed_flush_requests'
        if(!(SE-Activate $se.owners.sibling)){SE-Unreached 'Sibling cleanup activation was not admitted.';return}
        $featureOwner=$se.owners.sibling;$null=SE-Here 'sibling'
        Feature-Click $pages.sibling.field $pages.sibling.viewport
        if(!(SE-PhysicalClose $pages.sibling.id)){return}
        Feature-UnloadDecision Leave
        $closing=$featureOwner
        Wait-For 'the exact sibling closes with its own unload decision' {![AvenPinnedInput]::IsWindow($closing)}|Out-Null
        $se.owners.Remove('sibling')
        if(!(SE-Activate $featurePrimary)){SE-Unreached 'Primary final activation was not admitted.';return}
        $featureOwner=$featurePrimary;$null=SE-Here 'primary'
        Feature-Click $pages.primary.field $pages.primary.viewport
        if(!(SE-PhysicalClose $pages.primary.id)){return}
        Feature-UnloadDecision Leave
        Wait-For 'clean owned browser exit after editor witness' {$script:browser.Refresh();$script:browser.HasExited}|Out-Null
        Feature-Require ($script:browser.ExitCode -eq 0) 'Editor witness browser did not exit cleanly.'
        SE-Done 'close_and_cleanup'
        $se.requested_coverage_complete=($se.pending.Count -eq 0 -and $se.keyboard_flush_paired -and
            @($se.phases.Values|Where-Object {$_ -cne 'observed'}).Count -eq 0)
        $se.phase='covered_phases_complete';$feature.phase='space-editor-'+$se.phase
    } catch {
        $caseError=$_
        throw
    } finally {
        if($lease) {
            try {$lease.Dispose();$lease=$null;if($se.Contains('fault')){$se.fault.released=$true}}
            catch {
                if($se.Contains('fault')){$se.fault.released=$false;$se.fault.release_error=$_.Exception.Message}
                if(!$caseError){throw}
            }
        } elseif($se.Contains('fault')) {$se.fault.released=$true}
        foreach($name in @($se.phases.Keys)){if($se.phases[$name] -ceq 'running'){$se.phases[$name]='not_completed'}}
    }
}
