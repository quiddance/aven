# Public MultiWindow first-workflow witness. Uses existing owned input/capture/cleanup.
function Invoke-PinnedMultiWindowWitness($Original) {
    $mw=[ordered]@{phase='setup';generation=1;checks=[Collections.Generic.List[string]]::new();
        pending=[Collections.Generic.List[string]]::new();owners=@{primary=$featurePrimary};
        activations=[Collections.Generic.List[object]]::new();launches=[Collections.Generic.List[object]]::new();
        transfers=[Collections.Generic.List[object]]::new();automatic_returns=[Collections.Generic.List[object]]::new()}
    $feature.multi_window=$mw
    foreach($gap in @('startup cancellation/root park/private continuation and larger owner sets',
        'multi-pane/unfocused Split transfers and unload/reentry/replacement races',
        'older mixed capabilities, IME and accessibility announcement delivery',
        'mixed monitors/DPI, lighting/contrast, narrow layout and reduced motion')) {$mw.pending.Add($gap)}
    $script:multiWindowProcesses=[Collections.Generic.List[Diagnostics.Process]]::new()
    $script:multiWindowProcesses.Add($script:browser)
    $featureOwner=$featurePrimary
    $pages=@{primary=$Original};$savedIds=@{};$tabIds=@{}
    $roleUrls=$script:seed.multi_window
    $personalSpace=$script:seed.spaces.personal;$work=$script:seed.spaces.work
    Feature-Require ([bool]$roleUrls) 'MultiWindow needs its exact disposable seed.'
    $identity=Browser-Identity
    Feature-Require ($identity.CommandLine -notmatch '(?:^|\s)--force-renderer-accessibility(?:=|\s|$)') 'MultiWindow must use default renderer accessibility.'
    $mw.launches.Add(@{generation=1;pid=$featurePid;primary=$featurePrimary.ToInt64();forced_renderer_accessibility=$false})

    function MW-Owner([IntPtr]$Owner) {
        if(!($Owner -in $mw.owners.Values) -or $script:browser.HasExited -or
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
    function MW-Frame([IntPtr]$Owner) {
        if(!(MW-Owner $Owner)){return [Drawing.Rectangle]::Empty}
        if($Owner -eq $featurePrimary){[AvenPinnedInput]::PrimaryFrame($Owner,$featurePid)}
        else{[AvenPinnedInput]::ProbeChildFrame($Owner,$featurePid)}
    }
    function MW-EmptyGap([IntPtr]$Owner,[Drawing.Rectangle]$Frame,[Drawing.Rectangle]$Gap,[int]$X,[int]$Y) {
        if(!(MW-Owner $Owner) -or !(MW-Frame $Owner).Equals($Frame) -or !$Gap.Contains($X,$Y)){return $false}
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
    function MW-Activate([IntPtr]$Owner) {
        Feature-Require (MW-Owner $Owner) 'The requested regular owner retired or changed identity.'
        if([AvenPinnedInput]::GetForegroundWindow() -eq $Owner){return $true}
        $front=[AvenPinnedInput]::GetForegroundWindow()
        $frontOwner=if(($front -in $mw.owners.Values)){$front}else{[AvenPinnedInput]::ModalOwner($front)}
        Feature-Require (MW-Owner $frontOwner) 'Physical activation source is outside this launch and its known owners.'
        $frame=MW-Frame $Owner
        $workArea=[AvenPinnedInput]::WorkArea($Owner)
        $logo=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($Owner)) 'Aven Menu' $featureButton
        if($frame.IsEmpty -or !$logo -or $logo.Current.BoundingRectangle.IsEmpty) {
            $mw.pending.Add('Exact owner caption geometry was unavailable; subsequent phases were not reached.')
            $mw.phase='activation_geometry_unavailable';return $false
        }
        $row=$logo.Current.BoundingRectangle;$y=[int][Math]::Floor($row.Top+$row.Height/2);$admitted=$null
        for($x=$frame.Left+4;$x -lt $frame.Right-4;$x+=8) {
            if(!$workArea.Contains($x,$y)){continue}
            $gap=[Drawing.Rectangle]::new($x-1,$y-1,3,3)
            $guard=[Func[bool]]{MW-EmptyGap -Owner $Owner -Frame $frame -Gap $gap -X $x -Y $y}
            if($guard.Invoke()) {
                $hit=[AvenPinnedInput]::OwnedBrowserCaptionHit($Owner,$featurePid,$front,$frontOwner,$frame,$gap,$x,$y,$guard)
                if($hit -ne [IntPtr]::Zero){$admitted=[pscustomobject]@{x=$x;y=$y;gap=$gap;guard=$guard;hit=$hit};break}
            }
        }
        if(!$admitted) {
            $mw.pending.Add('No exposed qualified title gap for an explicit activation; subsequent phases were not reached.')
            $mw.activation_unreached=@{generation=$mw.generation;owner=$Owner.ToInt64();frame=$frame;work_area=$workArea}
            $mw.phase='activation_admission_unreached';return $false
        }
        [AvenPinnedInput]::ClickOwnedBrowserCaption($Owner,$featurePid,$front,$frontOwner,$frame,$admitted.gap,
            $admitted.x,$admitted.y,$admitted.guard,$admitted.hit)
        Wait-For 'one qualified physical caption activation of the exact regular owner' {
            (MW-Owner $Owner) -and [AvenPinnedInput]::GetForegroundWindow() -eq $Owner
        } | Out-Null
        $mw.activations.Add(@{generation=$mw.generation;purpose='explicit activation, not automatic return';
            owner=$Owner.ToInt64();from=$front.ToInt64();point=@($admitted.x,$admitted.y);frame=$frame;work_area=$workArea})
        $true
    }
    function MW-Command {
        $command=Feature-Command;$focus=Feature-Focus
        $direct=if($focus){[AvenPinnedInput]::DirectChild($featureOwner,$focus.native)}else{[IntPtr]::Zero}
        Feature-Require ((MW-Owner $featureOwner) -and $focus -and $focus.front -eq $featureOwner -and
            [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid) -and
            [AvenPinnedInput]::ClassName($focus.native) -ceq 'InputSiteWindowClass' -and
            [AvenPinnedInput]::Owner($direct) -eq $featurePid -and
            [AvenPinnedInput]::GetParent($direct) -eq $featureOwner -and
            [AvenPinnedInput]::ClassName($direct) -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge' -and
            $focus.id -ceq ($command.GetRuntimeId()-join ',') -and
            $focus.item.Current.ControlType -eq $featureEdit) 'The new owner did not receive its exact focused WinUI command field.'
        Feature-Require ((Field-Value $command) -ceq '') 'A new regular window unexpectedly inherited command text.'
        [pscustomobject]@{field=$command;id=$focus.id;native=$focus.native.ToInt64();site=$direct.ToInt64();generation=$mw.generation}
    }
    function MW-FocusedPage($Page) {
        $focus=Feature-Focus
        if($focus -and $focus.front -eq $featureOwner -and (MW-Owner $featureOwner) -and
            [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid) -and
            [AvenPinnedInput]::ClassName($focus.native) -ceq 'Chrome_RenderWidgetHostHWND' -and
            [AvenPinnedInput]::GetParent($focus.native) -eq $Page.viewport -and
            $focus.id -ceq $Page.id -and $focus.item.Current.ControlType -eq $featureEdit){$focus}
    }
    function MW-ReadOnly($Page,[string]$Name) {
        $root=[Windows.Automation.AutomationElement]::FromHandle($Page.viewport)
        $condition=[Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit))
        $nodes=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition))
        Feature-Require ($nodes.Count -eq 1 -and $nodes[0].Current.ProcessId -eq $featurePid) 'The exact document lost its unique profile witness.'
        $pattern=$nodes[0].GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
        Feature-Require $pattern.Current.IsReadOnly 'The profile witness must be read-only.'
        $pattern.Current.Value
    }
    function MW-State {Invoke-RestMethod -Uri ($script:seed.origin+'/multi-window-state') -TimeoutSec 2}
    function MW-Profile($Page,[string]$Role,[switch]$Refresh) {
        Feature-Require ((Feature-Page).token -ceq $Page.token) 'The profile check lost its exact document.'
        $before=Wait-For 'one real controlled profile echo in this exact document' {
            $value=MW-ReadOnly $Page 'Multiwindow profile echo'
            if($value){$value | ConvertFrom-Json}
        }
        if($Refresh) {
            $priorSequence=$before.sequence
            $root=[Windows.Automation.AutomationElement]::FromHandle($Page.viewport)
            $button=Find-Named $root 'Verify multiwindow profile' $featureButton
            Feature-Require ($button -and $button.Current.ProcessId -eq $featurePid) 'The exact document lost its profile action.'
            Feature-Click $button $Page.viewport
            $before=Wait-For 'the one trusted action produces the next exact profile echo' {
                $value=MW-ReadOnly $Page 'Multiwindow profile echo'
                if($value){$next=$value|ConvertFrom-Json;if($next.sequence -eq $priorSequence+1){$next}}
            }
        }
        $state=(MW-ReadOnly $Page 'Multiwindow profile state') | ConvertFrom-Json
        $expected=$script:seed.multi_window_profiles.$Role
        Feature-Require ($expected -cin @('personal','work')) 'The exact fixture role has no profile contract.'
        Feature-Require ($state.token -ceq $Page.token -and $before.token -ceq $Page.token -and
            $before.role -ceq $Role -and $state.cookie -ceq $expected -and $state.storage -ceq $expected -and
            $before.cookie -ceq $expected) 'The actual document/cookie/storage profile does not match its selected Space.'
        $before
    }
    function MW-Page([string]$Role,[string]$Value='', [string]$Token='') {
        $page=Wait-For 'one real current owned multiwindow document' {Feature-Page}
        if($Token){Feature-Require ($page.token -ceq $Token) 'A live handoff reloaded or replaced the document.'}
        Feature-Require ($page.value -ceq $Value) 'A regular document draft changed.'
        $sources=@((MW-State).sources|Where-Object {$_.token -ceq $page.token -and $_.role -ceq $Role})
        Feature-Require ($sources.Count -eq 1) 'The live document lost its issued route/role identity.'
        $page
    }
    function MW-LayoutControls([string]$Role) {
        $frame=MW-Frame $featureOwner
        Feature-Require (!$frame.IsEmpty) 'A regular window has no authentic normal frame.'
        $root=[Windows.Automation.AutomationElement]::FromHandle($featureOwner)
        $sidebar=Find-Named $root 'Sidebar' ([Windows.Automation.ControlType]::Pane)
        Feature-Require ($sidebar -and !$sidebar.Current.IsOffscreen -and !$sidebar.Current.BoundingRectangle.IsEmpty) 'The full regular sidebar is not visible.'
        $controls=@(foreach($name in @('Aven Menu','Hide Sidebar','Back','Forward','Reload','Downloads','Create New',
            ('Space '+$personalSpace.name),('Space '+$work.name))) {
            $control=Feature-One $name $featureButton
            Feature-Require ([bool]$control) ('The regular title/footer lost '+$name)
            $bounds=$control.Current.BoundingRectangle
            Feature-Require (!$bounds.IsEmpty -and $bounds.Left -ge $frame.Left -and $bounds.Top -ge $frame.Top -and
                $bounds.Right -le $frame.Right -and $bounds.Bottom -le $frame.Bottom) ('A regular control is clipped: '+$name)
            @{name=$name;id=($control.GetRuntimeId()-join ',');bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)}
        })
        Feature-Capture ('multiwindow-'+$Role+'-g'+$mw.generation)
        @{role=$Role;generation=$mw.generation;owner=$featureOwner.ToInt64();frame=$frame;
            dpi=[AvenPinnedInput]::GetDpiForWindow($featureOwner);work_area=[AvenPinnedInput]::WorkArea($featureOwner);controls=$controls}
    }
    function MW-Selection($State,[string]$SavedId,[string]$Space,[string]$Tab) {
        $rows=@($State.regularWindowStates|Where-Object {$_.id -ceq $SavedId})
        if($rows.Count -ne 1 -or $rows[0].spaceID -cne $Space){return $false}
        $pairs=@($rows[0].selections)
        if($pairs.Count%2 -ne 0){return $false}
        $matchedItems=@(for($index=0;$index -lt $pairs.Count;$index+=2){if($pairs[$index] -ceq $Space){$pairs[$index+1]}})
        $matchedItems.Count -eq 1 -and $matchedItems[0] -ceq $Tab
    }
    function MW-FrameValid($Frame) {
        if($null -eq $Frame -or @($Frame).Count -ne 2 -or @($Frame[0]).Count -ne 2 -or @($Frame[1]).Count -ne 2){return $false}
        foreach($number in @($Frame[0])+@($Frame[1])) {
            $value=[double]$number
            if([double]::IsNaN($value) -or [double]::IsInfinity($value)){return $false}
        }
        [double]$Frame[1][0] -gt 0 -and [double]$Frame[1][1] -gt 0
    }
    function MW-LayoutEqual($Before,$After) {
        $left=@($Before);$right=@($After)
        if($left.Count -ne $right.Count){return $false}
        for($record=0;$record -lt $left.Count;$record++) {
            if($left[$record].id -cne $right[$record].id -or $left[$record].spaceID -cne $right[$record].spaceID -or
                !(Feature-JsonEqual $left[$record].frame $right[$record].frame)){return $false}
            $a=@($left[$record].selections);$b=@($right[$record].selections)
            if($a.Count%2 -or $b.Count -ne $a.Count){return $false}
            $seen=@{}
            for($index=0;$index -lt $a.Count;$index+=2) {
                if($seen.ContainsKey([string]$a[$index])){return $false}
                $seen[[string]$a[$index]]=$true
                $match=@(for($other=0;$other -lt $b.Count;$other+=2) {
                    if($a[$index] -ceq $b[$other] -and $a[$index+1] -ceq $b[$other+1]){$true}
                })
                if($match.Count -ne 1){return $false}
            }
        }
        $true
    }
    function MW-Saved([int]$Count) {
        Wait-For 'the complete native-produced regular layout and independent selections' {
            $state=Saved-Workspace;$records=@($state.regularWindowStates)
            if($records.Count -ne $Count -or @($records.id|Select-Object -Unique).Count -ne $Count){return}
            if(@($records|Where-Object {$_.id -cnotmatch '^[A-F0-9]{8}(-[A-F0-9]{4}){3}-[A-F0-9]{12}$' -or !(MW-FrameValid $_.frame)}).Count){return}
            if($state.selectedSpaceID -cne $personalSpace.id){return}
            $root=@($state.spaces|Where-Object {$_.id -ceq $personalSpace.id})
            if($root.Count -ne 1 -or $root[0].selectedTabID -cne $script:seed.spaces.personal.selectedTabID){return}
            foreach($role in $savedIds.Keys) {
                if(!(MW-Selection -State $state -SavedId $savedIds[$role] -Space $work.id -Tab $tabIds[$role])){return}
            }
            $state
        }
    }
    function MW-AltF4 {
        $focus=Feature-Focus
        Feature-Require ([AvenPinnedInput]::IsDefaultInputDesktop() -and (MW-Owner $featureOwner) -and $focus -and $focus.front -eq $featureOwner -and
            [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) 'The physical window close lost its exact owned foreground/focus.'
        [AvenPinnedInput]::PressAltF4($featureOwner,$featurePid,$focus.native)
    }
    function MW-BrowserProcesses {
        $all=@(Get-CimInstance -ClassName Win32_Process -Filter "Name='chrome.exe'" |
            Where-Object {$_.ExecutablePath -ieq $exe})
        Feature-Require ($all.Count -le 256) 'The owned process observation exceeds its bound.'
        $ids=[Collections.Generic.HashSet[int]]::new();$null=$ids.Add($script:browser.Id)
        do {
            $added=$false
            foreach($row in $all){if($ids.Contains([int]$row.ParentProcessId) -and $ids.Add([int]$row.ProcessId)){$added=$true}}
        } while($added)
        @($all|Where-Object {$ids.Contains([int]$_.ProcessId) -or ($_.CommandLine -and $_.CommandLine.Contains($data))}|
            ForEach-Object {@{pid=[int]$_.ProcessId;created=$_.CreationDate.ToUniversalTime().Ticks}})
    }
    function MW-Retired($Before) {
        if(!$script:browser.HasExited){return $false}
        $all=@(Get-CimInstance -ClassName Win32_Process -Filter "Name='chrome.exe'" |Where-Object {$_.ExecutablePath -ieq $exe})
        if(@($all|Where-Object {$_.CommandLine -and $_.CommandLine.Contains($data)}).Count){return $false}
        foreach($old in $Before) {
            if(@($all|Where-Object {$_.ProcessId -eq $old.pid -and $_.CreationDate.ToUniversalTime().Ticks -eq $old.created}).Count){return $false}
        }
        $true
    }

    $mw.phase='three_regular_owners';$feature.phase='multiwindow-three-owners'
    $mw.initial_layout=MW-LayoutControls 'primary';$null=MW-Profile $Original primary -Refresh
    Feature-Click $Original.field $Original.viewport
    $baseline=Saved-Workspace
    Feature-Require (@($baseline.regularWindowStates).Count -eq 0 -and @([AvenPinnedInput]::VisibleRegularChildren($featurePid)).Count -eq 0) 'The fixture must start with only its real primary.'
    foreach($role in @('middle','last')) {
        $source=$featureOwner;$before=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));$beforeIds=@((Saved-Workspace).regularWindowStates.id)
        Feature-Require ([bool](MW-FocusedPage $pages[$(if($role -ceq 'middle'){'primary'}else{'middle'})])) 'Ctrl+N source must be its exact live focused renderer.'
        Feature-Key ControlN
        $child=Wait-For 'exactly one new regular HWND after one Ctrl+N' {
            $current=@([AvenPinnedInput]::VisibleRegularChildren($featurePid))
            if($current.Count -gt $before.Count+1){throw 'One Ctrl+N opened more than one owner.'}
            $new=@($current|Where-Object {$_ -notin $before})
            if($current.Count -eq $before.Count+1 -and $new.Count -eq 1){$new[0]}
        }
        $mw.owners[$role]=$child;$featureOwner=$child
        $command=MW-Command
        $mw[$role+'_command']=@{source=$source.ToInt64();owner=$child.ToInt64();generation=$mw.generation;
            native=$command.native;site=$command.site;id=$command.id}
        if($role -ceq 'middle'){Feature-Key Escape;Feature-Space $work.name;Feature-Key ControlL;$command=MW-Command}
        Feature-Type $command.field $roleUrls.$role
        Feature-Key Enter
        $page=MW-Page $role
        Feature-Click $page.field $page.viewport
        Feature-Type $page.field $role
        $page=MW-Page $role $role
        Wait-For 'trusted input in the new exact owner document' {(Feature-DomWitness $page).trusted_input -ceq $role}|Out-Null
        $null=MW-Profile $page $role -Refresh
        Feature-Click $page.field $page.viewport
        $pages[$role]=$page
        $row=Wait-For 'the actual new tab UUID in the selected Work profile' {
            $state=Saved-Workspace;$space=@($state.spaces|Where-Object {$_.id -ceq $work.id})
            $tabs=@($space.tabs|Where-Object {$_.url -ceq $roleUrls.$role})
            if($tabs.Count -eq 1){$tabs[0]}
        }
        $tabIds[$role]=$row.id
        $record=Wait-For 'one actual new saved-owner identity and its current Work selection' {
            $state=Saved-Workspace;$extra=@($state.regularWindowStates|Where-Object {$_.id -cnotin $beforeIds})
            if($extra.Count -eq 1 -and (MW-Selection -State $state -SavedId $extra[0].id -Space $work.id -Tab $tabIds[$role])){$extra[0]}
        }
        $savedIds[$role]=$record.id
        $mw[$role+'_layout']=MW-LayoutControls $role
    }
    Feature-Require (@([AvenPinnedInput]::VisibleRegularChildren($featurePid)).Count -eq 2 -and
        @($mw.owners.Values|ForEach-Object {$_.ToInt64()}|Select-Object -Unique).Count -eq 3) 'Three distinct real regular windows are required.'
    $null=MW-Saved 2;$mw.checks.Add('root-and-full-child-CtrlN-created-three-authenticated-owners-with-independent-Work-tabs')

    $mw.phase='live_page_handoff';$feature.phase='multiwindow-live-handoff'
    Feature-Button ('Multiwindow middle '+[char]0x00B7+' In another window')
    $moved=MW-Page -Role middle -Value middle -Token $pages.middle.token
    Feature-Require (@((MW-State).sources|Where-Object {$_.role -ceq 'middle'}).Count -eq 1) 'The existing middle tab made a second document request.'
    $mw.transfers.Add(@{token=$moved.token;from=$mw.owners.middle.ToInt64();to=$featureOwner.ToInt64();
        old_viewport=$pages.middle.viewport.ToInt64();new_viewport=$moved.viewport.ToInt64();old_id=$pages.middle.id;new_id=$moved.id})
    Feature-Capture 'multiwindow-live-handoff'
    Feature-Button 'Multiwindow last'
    $pages.last=MW-Page -Role last -Value last -Token $pages.last.token
    if(!(MW-Activate $mw.owners.middle)){return};$featureOwner=$mw.owners.middle
    $pages.middle=MW-Page -Role middle -Value middle -Token $pages.middle.token
    $null=MW-Profile $pages.middle middle -Refresh
    Feature-Click $pages.middle.field $pages.middle.viewport
    $layout=MW-Saved 2
    $beforeDigest=Saved-Workspace -Digest
    $share=[IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete
    $stream=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,$share)
    try {$copy=[IO.MemoryStream]::new();try {$stream.CopyTo($copy);$restoreBytes=$copy.ToArray()}finally{$copy.Dispose()}}finally{$stream.Dispose()}
    $restoreState=([Text.Encoding]::UTF8.GetString($restoreBytes))|ConvertFrom-Json
    Feature-Require ((Saved-Workspace -Digest) -ceq $beforeDigest -and
        (Feature-JsonEqual $layout.regularWindowStates $restoreState.regularWindowStates)) 'The native restore snapshot changed while copied.'
    $restoreSeed=Join-Path $run 'multi-window-native-restore.json'
    Feature-Require (!(Test-Path -LiteralPath $restoreSeed)) 'The restore snapshot already exists.'
    [IO.File]::WriteAllBytes($restoreSeed,$restoreBytes)
    $restoreDigest=(Get-FileHash -LiteralPath $restoreSeed).Hash
    Feature-Require ($restoreDigest -ceq $beforeDigest) 'The restore seed must contain every byte from the unchanged native snapshot.'
    $mw.restore_seed=@{path=$restoreSeed;sha256=$restoreDigest;records=$restoreState.regularWindowStates;
        provenance='unmodified bytes produced by the real native layout/selection saves, before any close'}
    $mw.checks.Add('existing-tab-handoff-retained-live-JS-document-draft-and-single-request-with-fresh-native-endpoints')

    $mw.phase='middle_window_unload';$feature.phase='multiwindow-middle-veto'
    $returnPage=$pages.middle;$returnFocus=Wait-For 'the exact invoking middle Edit before native window close' {MW-FocusedPage $returnPage}
    MW-AltF4;Feature-UnloadDecision Cancel
    Wait-For 'Stay returns the exact middle renderer and original Edit without another input' {
        $page=Feature-Page;$focus=if($page){MW-FocusedPage $page}
        if($page -and $focus -and $page.token -ceq $returnPage.token -and $page.id -ceq $returnPage.id -and
            $page.viewport -eq $returnPage.viewport -and $focus.native -eq $returnFocus.native -and
            $page.value -ceq 'middle'){$focus}
    }|Out-Null
    $mw.automatic_returns.Add(@{owner=$featureOwner.ToInt64();token=$returnPage.token;id=$returnPage.id;native=$returnFocus.native.ToInt64();no_repair_input=$true})
    $null=[AvenPinnedInput]::TypeOwnedText($featureOwner,$featurePid,$returnFocus.native,'x',[Func[bool]]{
        $page=Feature-Page;$focus=if($page){MW-FocusedPage $page}
        $focus -and $focus.native -eq $returnFocus.native -and $page.token -ceq $returnPage.token -and $page.id -ceq $returnPage.id
    })
    Wait-For 'one trusted append after automatic middle return' {(Feature-DomWitness $returnPage).trusted_input -ceq 'middlex'}|Out-Null
    Feature-Key Backspace $returnPage.id
    Wait-For 'one trusted Backspace restores the original middle draft' {(Feature-DomWitness $returnPage).trusted_input -ceq 'middle'}|Out-Null
    Feature-Capture 'multiwindow-middle-stay'
    MW-AltF4;Feature-UnloadDecision Leave
    Wait-For 'Leave retires only the middle regular owner' {![AvenPinnedInput]::IsWindow($mw.owners.middle)}|Out-Null
    $mw.owners.Remove('middle');$savedIds.Remove('middle')
    Feature-Require (@([AvenPinnedInput]::VisibleRegularChildren($featurePid)).Count -eq 1 -and
        [AvenPinnedInput]::IsWindow($mw.owners.last) -and [AvenPinnedInput]::IsWindow($featurePrimary)) 'Closing the middle retired another owner.'
    $null=MW-Saved 1
    if(!(MW-Activate $mw.owners.last)){return};$featureOwner=$mw.owners.last
    $pages.last=MW-Page -Role last -Value last -Token $pages.last.token;$null=MW-Profile $pages.last last -Refresh
    Feature-Click $pages.last.field $pages.last.viewport
    Feature-Key ControlL;$null=Feature-Command;Feature-Key Escape
    $pages.last=MW-Page -Role last -Value last -Token $pages.last.token
    Feature-Capture 'multiwindow-last-after-opener-retired'
    if(!(MW-Activate $mw.owners.primary)){return};$featureOwner=$mw.owners.primary
    $pages.primary=MW-Page -Role primary -Value featuredraft -Token $pages.primary.token;$null=MW-Profile $pages.primary primary -Refresh
    Feature-Click $pages.primary.field $pages.primary.viewport
    $mw.checks.Add('middle-window-Stay-exact-return-trusted-pulse-Leave-retained-root-and-last-after-opener-retirement')

    $mw.phase='clean_exit_for_restore';$feature.phase='multiwindow-clean-exit'
    $oldProcesses=MW-BrowserProcesses
    if(!(MW-Activate $mw.owners.last)){return};$featureOwner=$mw.owners.last
    MW-AltF4;Feature-UnloadDecision Leave
    Wait-For 'last regular child retires before primary close' {![AvenPinnedInput]::IsWindow($mw.owners.last)}|Out-Null
    $mw.owners.Remove('last')
    if(!(MW-Activate $mw.owners.primary)){return};$featureOwner=$mw.owners.primary
    Feature-Click $pages.primary.field $pages.primary.viewport
    MW-AltF4;Feature-UnloadDecision Leave
    Wait-For 'clean original browser exit and all recorded/profile processes retire' {MW-Retired $oldProcesses}|Out-Null
    Feature-Require ($script:browser.ExitCode -eq 0 -and !$fixture.HasExited) 'Only the old browser/profile processes may retire; the owned loopback fixture must stay alive.'
    $lock=[IO.File]::Open(($workspace+'.lock'),[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
    try {
        $target=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,[IO.FileShare]::None)
        try {$target.SetLength(0);$target.Write($restoreBytes,0,$restoreBytes.Length);$target.Flush()}finally{$target.Dispose()}
    }finally{$lock.Dispose()}
    Feature-Require ((Saved-Workspace -Digest) -ceq $mw.restore_seed.sha256) 'Restore must replay the exact native-produced bytes.'
    $mw.restore_seed.browser_profile_processes_retired=$true;$mw.restore_seed.workspace_lock_exclusive=$true;$mw.restore_seed.fixture_still_alive=$true

    $mw.phase='restored_fresh_launch';$feature.phase='multiwindow-restored-launch'
    $oldTokens=@($pages.Values|ForEach-Object {$_.token});$pages=@{};$returnPage=$returnFocus=$command=$Original=$null;$mw.generation++
    $opening=Feature-Relaunch;$featurePid=$opening.pid;$featureOwner=$opening.owner;$featurePrimary=$featureOwner
    $script:multiWindowProcesses.Add($script:browser);$mw.owners=@{primary=$featurePrimary}
    $identity=Browser-Identity
    Feature-Require ($identity.CommandLine -notmatch '(?:^|\s)--force-renderer-accessibility(?:=|\s|$)') 'Relaunch unexpectedly forces renderer accessibility.'
    $mw.launches.Add(@{generation=$mw.generation;pid=$featurePid;primary=$featurePrimary.ToInt64();forced_renderer_accessibility=$false})
    $children=Wait-For 'two genuine restored regular children beside the fresh primary' {
        $current=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));if($current.Count -gt 2){throw 'Restore created extra regular owners.'}
        if($current.Count -eq 2){,$current}
    }
    for($index=0;$index -lt $children.Count;$index++){$mw.owners['restored-'+$index]=$children[$index]}
    $page=MW-Page primary
    Feature-Require ($page.token -cnotin $oldTokens) 'A relaunched page reused an old live DOM witness.'
    $pages.primary=$page;$null=MW-Profile $page primary -Refresh;$mw.restored_primary=MW-LayoutControls 'restored-primary'
    for($index=0;$index -lt $children.Count;$index++) {
        $owner=$children[$index]
        if(!(MW-Activate $owner)){return};$featureOwner=$owner
        $page=Wait-For 'fresh restored child document' {Feature-Page}
        $source=@((MW-State).sources|Where-Object {$_.token -ceq $page.token})
        Feature-Require ($source.Count -eq 1 -and $source[0].role -cin @('middle','last') -and
            $page.token -cnotin $oldTokens -and !$pages.ContainsKey($source[0].role) -and $page.value -ceq '') 'Restore reused an old endpoint or duplicated a child role.'
        $role=$source[0].role;$pages[$role]=$page;$mw.owners.Remove('restored-'+$index);$mw.owners[$role]=$owner
        $null=MW-Profile $page $role -Refresh;$mw['restored_'+$role]=MW-LayoutControls ('restored-'+$role)
    }
    $savedIds=@{};foreach($record in $restoreState.regularWindowStates) {
        foreach($role in @('middle','last')){if(MW-Selection -State $restoreState -SavedId $record.id -Space $work.id -Tab $tabIds[$role]){$savedIds[$role]=$record.id}}
    }
    Feature-Require ($savedIds.Count -eq 2) 'Native-produced saved identities must map uniquely to both Work tabs.'
    $restored=MW-Saved 2
    Feature-Require (MW-LayoutEqual $restoreState.regularWindowStates $restored.regularWindowStates) 'Restore changed stable saved IDs/order/frames/selections on the same fixture display.'
    foreach($role in @('primary','middle','last')) {
        Feature-Require (@((MW-State).sources|Where-Object {$_.role -ceq $role}).Count -eq 2) 'Restore made an unexpected extra document load.'
    }
    $mw.checks.Add('exact-native-produced-restore-seed-restored-three-fresh-owners-stable-IDs-frames-selections-and-profile-cookies')
    $mw.duplicates=[Collections.Generic.List[object]]::new()
    foreach($role in @('primary','last')) {
        if(!(MW-Activate $mw.owners[$role])){return};$featureOwner=$mw.owners[$role]
        $original=MW-Page -Role $role -Value '' -Token $pages[$role].token
        Feature-Button 'Aven Menu'
        $available=Feature-One 'Duplicate Tab' $featureMenuItem
        if(!$available) {
            Feature-Key Escape
            $mw.pending.Add('Optional Duplicate Tab capability unavailable in '+$role)
            continue
        }
        Feature-Require $available.Current.IsEnabled 'Duplicate Tab is disabled for the settled regular source.'
        Feature-Key Escape
        Feature-Click $original.field $original.viewport
        $draft='duplicate-'+$role;Feature-Type $original.field $draft
        $original=MW-Page -Role $role -Value $draft -Token $original.token
        $before=Saved-Workspace;$sourceSpace=if($role -ceq 'primary'){$personalSpace.id}else{$work.id}
        $beforeSpace=@($before.spaces|Where-Object {$_.id -ceq $sourceSpace})[0]
        $sourceId=if($role -ceq 'primary'){$beforeSpace.selectedTabID}else{$tabIds[$role]}
        $source=@($beforeSpace.tabs|Where-Object {$_.id -ceq $sourceId})[0]
        $loads=@((MW-State).sources|Where-Object {$_.role -ceq $role}).Count
        Feature-Button 'Aven Menu'
        $entry=Wait-For 'exact enabled Duplicate Tab in the invoking owner menu' {
            $item=Feature-One 'Duplicate Tab' $featureMenuItem
            if($item -and $item.Current.IsEnabled){$item}
        }
        Feature-Click $entry
        $copy=Wait-For 'fresh duplicate document without the original draft' {
            $page=Feature-Page
            if($page -and $page.token -cne $original.token -and $page.value -ceq '' -and (MW-FocusedPage $page)){$page}
        }
        $after=Wait-For 'one genuine duplicate tab ID persisted in the original Space' {
            $state=Saved-Workspace;$space=@($state.spaces|Where-Object {$_.id -ceq $sourceSpace})[0]
            $extra=@($space.tabs|Where-Object {$_.id -cnotin @($beforeSpace.tabs.id)})
            if($extra.Count -eq 1 -and @($space.tabs).Count -eq @($beforeSpace.tabs).Count+1){$state}
        }
        $afterSpace=@($after.spaces|Where-Object {$_.id -ceq $sourceSpace})[0]
        $new=@($afterSpace.tabs|Where-Object {$_.id -cnotin @($beforeSpace.tabs.id)})[0]
        Feature-Require ($new.id -cne $source.id -and $new.url -ceq $source.url -and !$new.pinned -and !$new.folderID -and !$new.essential) 'Duplicate copied an identity or pin/folder placement.'
        Feature-Require ((Feature-JsonEqual @($beforeSpace.tabs) @($afterSpace.tabs|Where-Object {$_.id -cne $new.id})) -and
            $copy.id -cne $original.id -and
            @((MW-State).sources|Where-Object {$_.role -ceq $role}).Count -eq $loads+1) 'Duplicate mutated/reused a source tab or loaded more than one new document.'
        $null=MW-Profile $copy $role -Refresh
        if($role -ceq 'primary') {
            Feature-Require ($afterSpace.selectedTabID -ceq $new.id -and (Feature-JsonEqual $before.regularWindowStates $after.regularWindowStates)) 'Primary duplication changed a child selection.'
        } else {
            Feature-Require ((MW-Selection -State $after -SavedId $savedIds[$role] -Space $sourceSpace -Tab $new.id) -and
                (Feature-JsonEqual @($before.regularWindowStates|Where-Object {$_.id -cne $savedIds[$role]}) @($after.regularWindowStates|Where-Object {$_.id -cne $savedIds[$role]})) -and
                $afterSpace.selectedTabID -ceq $beforeSpace.selectedTabID) 'Child duplication changed another owner selection.'
        }
        $mw.duplicates.Add(@{role=$role;owner=$featureOwner.ToInt64();source=$source.id;copy=$new.id;
            source_token=$original.token;copy_token=$copy.token;source_viewport=$original.viewport.ToInt64();copy_viewport=$copy.viewport.ToInt64()})
        Feature-Key ControlW
        Wait-For 'only the duplicate record retires' {
            $state=Saved-Workspace
            @($state.spaces.tabs|Where-Object {$_.id -ceq $new.id}).Count -eq 0
        }|Out-Null
        $title=if($source.customTitle){$source.customTitle}else{$source.title}
        $row=Feature-One ($title+', selected') $featureButton
        if(!$row){$row=Wait-For 'the retained original row' {Feature-One $title $featureButton}}
        Feature-Click $row
        $retained=MW-Page -Role $role -Value $draft -Token $original.token
        Feature-Require ($retained.viewport -eq $original.viewport -and $retained.id -ceq $original.id) 'Returning to the original replaced its live document.'
        Feature-Click $retained.field $retained.viewport;Feature-Key ControlA;Feature-Key Backspace $retained.id
        $pages[$role]=MW-Page -Role $role -Value '' -Token $original.token
        $mw.checks.Add('optional-'+$role+'-duplicate-used-fresh-ID-page-and-owned-focus-while-original-draft-and-other-selections-survived')
    }
    $mw.phase='cross_owner_pin_capability';$feature.phase='multiwindow-cross-owner-pin-capability'
    $cross=[ordered]@{status='checking';scenarios=[Collections.Generic.List[object]]::new();
        actions=[Collections.Generic.List[object]]::new();inspections=[Collections.Generic.List[object]]::new();
        loaded=@{};originals=@{};visible=@{}}
    $mw.cross_owner_pins=$cross
    $null=Browser-Identity
    $corePath=Join-Path $stage 'AvenCoreDesktopBridge.dll'
    $coreDigest=$report.stage_before.binaries.'AvenCoreDesktopBridge.dll'
    Feature-Require ($coreDigest -cmatch '^[a-f0-9]{64}$') 'The verified stage has no exact mapped Core digest.'
    # File metadata only: this Python helper neither loads Core nor calls an export.
    $pairCode='import json,runpy,sys;print(json.dumps(runpy.run_path(sys.argv[1])["cross_owner_core_pair"](sys.argv[2],sys.argv[3])))'
    $pairOutput=@(& $Python -I -B -c $pairCode (Join-Path $PSScriptRoot 'pinned_child_fixture.py') $corePath $coreDigest)
    Feature-Require ($LASTEXITCODE -eq 0 -and $pairOutput.Count -eq 1) 'The bounded file-only Core-pair inspection failed.'
    $cross.capability=$pairOutput[0]|ConvertFrom-Json
    Feature-Require ($cross.capability.sha256 -ceq $coreDigest -and $cross.capability.complete -is [bool]) 'Core-pair metadata changed its verified module identity.'
    if(!$cross.capability.complete) {
        Feature-Require (@($cross.capability.missing).Count -in @(1,2)) 'Only an explicitly missing optional pair can be unavailable.'
        $cross.status='unavailable_missing_optional_115_116_pair'
        $mw.pending.Add('Cross-owner pin browser coverage unavailable: verified Core lacks '+($cross.capability.missing -join ', '))
    } else {
        Feature-Require (@($cross.capability.missing).Count -eq 0 -and @($cross.capability.present).Count -eq 2) 'The complete requester close pair is inconsistent.'
        Feature-Require ([bool]$script:seed.cross_owner_pins) 'The supported pair requires its exact disposable pin fixture.'

        function MW-PinRow($Tab) {
            $title=[string]$Tab.customTitle
            $rows=@(foreach($name in @($title,($title+', selected'),($title+' '+[char]0x00B7+' In another window'),
                ($title+' '+[char]0x00B7+' In another window, selected'))) {
                $item=Feature-One $name $featureButton;if($item){$item}
            })
            Feature-Require ($rows.Count -le 1) 'The pin/draft row identity is ambiguous.'
            if($rows.Count -eq 1){$rows[0]}
        }
        function MW-PinDocument($Prepared,[switch]$AfterReselect) {
            $featureOwner=$mw.owners[$Prepared.owner]
            $page=Wait-For 'the currently visible exact controlled document' {Feature-Page}
            Feature-Require ($page.token -ceq $Prepared.page.token -and $page.value -ceq $Prepared.page.value -and
                [AvenPinnedInput]::Owner($page.viewport) -eq $featurePid -and
                [AvenPinnedInput]::GetParent($page.viewport) -eq $featureOwner) 'The current owned document/token/draft changed.'
            if(!$AfterReselect){Feature-Require ($page.id -ceq $Prepared.page.id) 'The continuously visible document changed its Edit identity.'}
            $value=(MW-ReadOnly $page 'Multiwindow document state')|ConvertFrom-Json
            Feature-Require ($value.token -ceq $page.token -and $value.draft -ceq $page.value) 'The visible document state is inconsistent.'
            if($AfterReselect) {
                $cross.inspections.Add(@{kind='explicit-reselect-observation';owner=$featureOwner.ToInt64();token=$page.token;
                    cached_edit_id=$Prepared.page.id;observed_edit_id=$page.id;owner_container=$page.viewport.ToInt64()})
            }
            $Prepared.page=$page
            $value
        }
        function MW-PinRetained {
            $children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid))
            Feature-Require ($children.Count -eq 2 -and
                @($children|Where-Object {$_ -notin @($mw.owners.middle,$mw.owners.last)}).Count -eq 0 -and
                (MW-Owner $mw.owners.primary) -and (MW-Owner $mw.owners.middle) -and
                (MW-Owner $mw.owners.last)) 'A pin action changed the exact three-owner graph.'
            # Caption activation is explicit observation, not automatic focus return.
            foreach($role in @('primary','middle','last')) {
                Feature-Require (MW-Activate $mw.owners[$role]) 'A visible-document observation lost its exact owner.'
                $prepared=$cross.visible[$role]
                if($prepared){Feature-Require (Feature-JsonEqual (MW-PinDocument $prepared) $prepared.document) 'A visible retained document URL/title/history/draft changed.'}
                else {
                    $featureOwner=$mw.owners[$role]
                    Feature-Require (!(Feature-Page)) 'An owner with a cleared selection still exposes a fixture document.'
                }
            }
        }
        function MW-PinInspectSource($Pin,$Before) {
            $prior=$cross.visible[$Pin.owner]
            if($prior -and $prior.page.token -ceq $Pin.page.token){return}
            Feature-Require ($prior -and $prior.row) 'Hidden-source inspection needs its exact prior visible page/Space.'
            Feature-Require (MW-Activate $mw.owners[$Pin.owner]) 'Could not explicitly inspect the hidden source owner.'
            $featureOwner=$mw.owners[$Pin.owner]
            Feature-Space $Pin.row.space_name;Feature-Click (Wait-For 'the actual owner pin for explicit retained-document inspection' {MW-PinRow $Pin.row.tab})
            Feature-Require (Feature-JsonEqual (MW-PinDocument $Pin -AfterReselect) $Pin.document) 'The hidden source failed its deliberate token/draft/history revisit.'
            Feature-Space $prior.row.space_name;Feature-Click (Wait-For 'the exact prior visible row after explicit inspection' {MW-PinRow $prior.row.tab})
            $restored=Saved-Workspace
            $expected=$Before.state|ConvertTo-Json -Depth 64|ConvertFrom-Json
            $expected.regularWindowStates=$restored.regularWindowStates
            Feature-Require ((Feature-JsonEqual (MW-PinDocument $prior -AfterReselect) $prior.document) -and
                (MW-LayoutEqual $Before.state.regularWindowStates $restored.regularWindowStates) -and
                (Feature-JsonEqual $restored $expected) -and
                (Feature-JsonEqual @((MW-State).sources) $Before.sources)) 'Explicit source inspection did not restore prior selections/documents without a load.'
        }
        function MW-PinPrepare([string]$OwnerRole,[string]$Role,$Row,[string]$Draft,$ReopenAfter=$null) {
            Feature-Require (MW-Activate $mw.owners[$OwnerRole]) 'A supported pin scenario could not activate its exact owner.'
            $featureOwner=$mw.owners[$OwnerRole]
            Feature-Space $Row.space_name
            $button=Wait-For 'the exact seeded pin or unrelated requester row' {MW-PinRow $Row.tab}
            Feature-Click $button
            $known=if($ReopenAfter){$null}else{$cross.loaded[$Role]}
            $page=MW-Page -Role $Role -Value $(if($known){$Draft}else{''}) -Token $(if($known){$known.page.token}else{''})
            $fresh=(MW-ReadOnly $page 'Multiwindow document state')|ConvertFrom-Json
            if($ReopenAfter) {
                Feature-Require ($page.token -cne $ReopenAfter.page.token -and $fresh.draft -ceq '' -and
                    $fresh.href -ceq $Row.tab.pinnedURL -and $null -eq $fresh.history_state -and
                    $fresh.history_length -eq $ReopenAfter.initial_history_length) 'A deliberate reopen reused the old live document/draft/history.'
            }
            if(!$known) {
                Feature-Click $page.field $page.viewport;Feature-Type $page.field $Draft
                $page=MW-Page -Role $Role -Value $Draft -Token $page.token
                Wait-For 'trusted draft in the exact prepared document' {(Feature-DomWitness $page).trusted_input -ceq $Draft}|Out-Null
                $historyBefore=(MW-ReadOnly $page 'Multiwindow document state')|ConvertFrom-Json
                $history=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($page.viewport)) 'Advance multiwindow history' $featureButton
                Feature-Require ([bool]$history) 'The controlled live page lost its real history action.'
                Feature-Click $history $page.viewport
                Wait-For 'one trusted same-document history entry' {
                    $next=(MW-ReadOnly $page 'Multiwindow document state')|ConvertFrom-Json
                    $next.history_length -eq $historyBefore.history_length+1 -and $next.history_state.step -eq 1
                }|Out-Null
            }
            $null=MW-Profile $page $Role -Refresh
            $prepared=@{owner=$OwnerRole;role=$Role;row=$Row;page=$page;retired=$false}
            $prepared.initial_history_length=if($known){$known.initial_history_length}else{$historyBefore.history_length}
            $prepared.reopen_document=if($ReopenAfter){$fresh}else{$null}
            $prepared.document=MW-PinDocument $prepared -AfterReselect
            if($known){Feature-Require (Feature-JsonEqual $prepared.document $known.document) 'Revisiting a requester replaced its old draft or history.'}
            $cross.loaded[$Role]=$prepared
            $cross.visible[$OwnerRole]=$prepared
            $prepared
        }
        function MW-PinSnapshot($Pin,$Requester) {
            Wait-For 'the exact saved source/requester URLs before one pin action' {
                $digest=Saved-Workspace -Digest;$state=Saved-Workspace
                $pinRow=@($state.spaces.tabs|Where-Object {$_.id -ceq $Pin.row.tab.id})
                $requestRow=@($state.spaces.tabs|Where-Object {$_.id -ceq $Requester.row.tab.id})
                $requestSelected=if($Requester.owner -ceq 'primary') {
                    $state.selectedSpaceID -ceq $Requester.row.space -and
                        @($state.spaces|Where-Object {$_.id -ceq $Requester.row.space})[0].selectedTabID -ceq $Requester.row.tab.id
                }else{MW-Selection -State $state -SavedId $savedIds[$Requester.owner] -Space $Requester.row.space -Tab $Requester.row.tab.id}
                $pinSelected=if($Pin.owner -ceq 'primary') {
                    @($state.spaces|Where-Object {$_.id -ceq $Pin.row.space})[0].selectedTabID -ceq $Pin.row.tab.id
                }else {
                    $owner=@($state.regularWindowStates|Where-Object {$_.id -ceq $savedIds[$Pin.owner]})[0]
                    $matchedItems=@(for($i=0;$i -lt @($owner.selections).Count;$i+=2) {
                        if($owner.selections[$i] -ceq $Pin.row.space -and $owner.selections[$i+1] -ceq $Pin.row.tab.id){$true}
                    });$matchedItems.Count -eq 1
                }
                if($pinRow.Count -eq 1 -and $requestRow.Count -eq 1 -and
                    $requestSelected -and $pinSelected -and
                    $pinRow[0].url -ceq $Pin.document.href -and $requestRow[0].url -ceq $Requester.document.href -and
                    (Saved-Workspace -Digest) -ceq $digest){
                    $actualSpace=if($Pin.owner -ceq 'primary'){$state.selectedSpaceID}else{
                        @($state.regularWindowStates|Where-Object {$_.id -ceq $savedIds[$Pin.owner]})[0].spaceID}
                    @{state=$state;digest=$digest;sources=@((MW-State).sources);source_active_space=$actualSpace}
                }
            }
        }
        function MW-PinUnchanged($Before) {
            # This byte/selection/request snapshot MUST precede every explicit inspection.
            Feature-Require ((Saved-Workspace -Digest) -ceq $Before.digest -and
                (Feature-JsonEqual (Saved-Workspace) $Before.state) -and
                (Feature-JsonEqual @((MW-State).sources) $Before.sources)) 'Veto/save refusal changed workspace bytes, owner selections or document requests.'
        }
        function MW-PinControl($Requester,$Pin,[string]$Action) {
            Feature-Require (MW-Activate $mw.owners[$Requester.owner]) 'The requester could not regain its exact owned foreground.'
            $featureOwner=$mw.owners[$Requester.owner]
            $current=Feature-Page
            Feature-Require ($current -and $current.token -ceq $Requester.page.token -and
                $current.viewport -eq $Requester.page.viewport -and $current.id -ceq $Requester.page.id -and
                $current.value -ceq $Requester.page.value) 'Pin action requires the unrelated requester draft without selecting/rehosting its source.'
            $row=Wait-For 'the represented foreign current-Space pin row' {MW-PinRow $Pin.row.tab}
            $rect=$row.Current.BoundingRectangle
            Feature-Require (!$rect.IsEmpty -and (MW-Owner $featureOwner) -and
                [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) 'The exact requester pin row is not safely hoverable.'
            [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,[int][Math]::Floor($rect.Left+$rect.Width/2),
                [int][Math]::Floor($rect.Top+$rect.Height/2),$false)
            $name=$Action+' '+$Pin.row.tab.customTitle
            $control=Wait-For 'the supported exact foreign pin hover action' {
                $item=Feature-One $name $featureButton;if($item -and $item.Current.IsEnabled){$item}
            }
            $control
        }
        function MW-PinAction($Requester,$Pin,[ValidateSet('Reset Pin','Close Pinned Tab')][string]$Action,$Before=$null) {
            $control=MW-PinControl -Requester $Requester -Pin $Pin -Action $Action
            $featureOwner=$mw.owners[$Requester.owner]
            $current=Feature-Page
            $id=$control.GetRuntimeId()-join ','
            Feature-Click $control
            $cross.actions.Add(@{action=$Action;requester=$featureOwner.ToInt64();actual_owner=$mw.owners[$Pin.owner].ToInt64();
                source_token=$Pin.page.token;source_owner_container=$Pin.page.viewport.ToInt64();control_id=$id;selected_requester_token=$current.token})
            if($Action -ceq 'Reset Pin') {
                $actual=$mw.owners[$Pin.owner]
                $prompt=Wait-For 'the actual source owner hosts the genuine unload prompt' {
                    $front=[AvenPinnedInput]::GetForegroundWindow()
                    if($front -ne $actual -and [AvenPinnedInput]::Owner($front) -eq $featurePid -and
                        [AvenPinnedInput]::ModalOwner($front) -eq $actual -and ![AvenPinnedInput]::IsWindowEnabled($actual)){$front}
                }
                Feature-Require ([AvenPinnedInput]::IsWindow($Pin.page.viewport) -and
                    [AvenPinnedInput]::GetParent($Pin.page.viewport) -eq $actual -and
                    (Saved-Workspace -Digest) -ceq $Before.digest) 'Opening the foreign unload prompt changed its actual owner container or saved state.'
                $cross.actions[$cross.actions.Count-1].prompt=$prompt.ToInt64()
            }
        }
        function MW-PinDecision($Pin,[string]$Decision) {
            $featureOwner=$mw.owners[$Pin.owner]
            Feature-UnloadDecision $Decision
            Wait-For 'the actual owner unload prompt retires after its physical decision' {
                [AvenPinnedInput]::IsWindowEnabled($featureOwner)
            }|Out-Null
        }
        function MW-PinSelections($Before,$After,[string]$PinId,[string]$Requester) {
            Feature-Require ($Before.selectedSpaceID -ceq $After.selectedSpaceID -and
                @($Before.regularWindowStates).Count -eq @($After.regularWindowStates).Count) 'Pin action switched the primary Space or changed the saved owner graph.'
            foreach($space in $Before.spaces) {
                $now=@($After.spaces|Where-Object {$_.id -ceq $space.id})[0]
                $expected=if($Requester -cne 'primary' -and $space.selectedTabID -ceq $PinId){$null}else{$space.selectedTabID}
                Feature-Require ($now.selectedTabID -ceq $expected) 'Reset did not preserve requester semantics in primary selections.'
            }
            foreach($record in $Before.regularWindowStates) {
                $now=@($After.regularWindowStates|Where-Object {$_.id -ceq $record.id})
                Feature-Require ($now.Count -eq 1 -and $record.spaceID -ceq $now[0].spaceID -and
                    @($record.selections).Count%2 -eq 0 -and @($now[0].selections).Count%2 -eq 0 -and
                    (Feature-JsonEqual $record.frame $now[0].frame)) 'Reset changed a child Space, frame or stable identity.'
                $drop=if($Requester -cne 'primary' -and $record.id -ceq $savedIds[$Requester]){''}else{$PinId}
                $expected=@(for($i=0;$i -lt @($record.selections).Count;$i+=2) {
                    if($record.selections[$i+1] -cne $drop){[pscustomobject]@{space=$record.selections[$i];tab=$record.selections[$i+1]}}
                })|Sort-Object space
                $current=@(for($i=0;$i -lt @($now[0].selections).Count;$i+=2) {
                    [pscustomobject]@{space=$now[0].selections[$i];tab=$now[0].selections[$i+1]}
                })|Sort-Object space
                Feature-Require (Feature-JsonEqual @($expected) @($current)) 'Reset cleared selections outside the actual requester context incorrectly.'
            }
        }

        function MW-PinResetCommit($Pin,$Requester,$Before,[string]$Label) {
            MW-PinAction -Requester $Requester -Pin $Pin -Action 'Reset Pin' -Before $Before;MW-PinDecision $Pin Leave
            $after=Wait-For 'successful save retains the same pin with its pinned address' {
                $state=Saved-Workspace;$tab=@($state.spaces.tabs|Where-Object {$_.id -ceq $Pin.row.tab.id})
                if($tab.Count -eq 1 -and $tab[0].pinned -and $tab[0].url -ceq $Pin.row.tab.pinnedURL){$state}
            }
            MW-PinSelections -Before $Before.state -After $after -PinId $Pin.row.tab.id -Requester $Requester.owner
            $expected=$Before.state|ConvertTo-Json -Depth 64|ConvertFrom-Json
            foreach($space in $expected.spaces) {
                $tab=@($space.tabs|Where-Object {$_.id -ceq $Pin.row.tab.id})
                if($tab.Count){$tab[0].url=$Pin.row.tab.pinnedURL;$tab[0].title=$Pin.row.tab.pinnedTitle}
                if($space.selectedTabID -ceq $Pin.row.tab.id){$space.PSObject.Properties.Remove('selectedTabID')}
            }
            if($expected.tabNavigation){$expected.tabNavigation.PSObject.Properties.Remove($Pin.row.tab.id)}
            $expected.regularWindowStates=$after.regularWindowStates
            Feature-Require ((Feature-JsonEqual $expected $after) -and
                (Feature-JsonEqual @((MW-State).sources) $Before.sources)) 'Reset changed unrelated state, placement, archive or loaded another document.'
            if($cross.visible[$Pin.owner] -and $cross.visible[$Pin.owner].page.token -ceq $Pin.page.token) {
                $cross.visible[$Pin.owner]=$null
                Feature-Require (MW-Activate $mw.owners[$Pin.owner]) 'Could not observe the actual owner after reset.'
                $featureOwner=$mw.owners[$Pin.owner]
                Wait-For 'the cleared actual-owner selection exposes no old document' {!(Feature-Page)}|Out-Null
            }
            $Pin.retired=$true
            # The outer renderer HWND belongs to the owner. Observe the public unloaded
            # capability here; a deliberate fresh-document reopen supplies retirement proof.
            $null=MW-PinControl -Requester $Requester -Pin $Pin -Action 'Close Pinned Tab'
            MW-PinRetained
            $featureOwner=$mw.owners[$Requester.owner]
            Feature-Require (MW-Activate $featureOwner) 'The requester lost its normal owner after reset.'
            $null=Feature-Retained $Requester.page
            Feature-Capture $Label
            $after
        }

        foreach($role in @('primary','middle','last')) {
            Feature-Require (MW-Activate $mw.owners[$role]) 'Could not snapshot an original visible document.'
            $prepared=@{owner=$role;page=$pages[$role];retired=$false}
            $prepared.document=MW-PinDocument $prepared
            $cross.originals[$role]=$prepared;$cross.visible[$role]=$prepared
        }
        $pinSeed=$script:seed.cross_owner_pins
        $scenarios=@(
            @{name='primary-to-child-folder';requester='primary';actual='middle';pin='pin-work-folder';request='request-work-primary';deny=$true;other_space=$false},
            @{name='child-to-primary-loose';requester='last';actual='primary';pin='pin-home-loose';request='request-home-last';deny=$false;other_space=$false},
            @{name='child-to-child-other-Space';requester='middle';actual='last';pin='pin-work-loose';request='request-work-middle';deny=$false;other_space=$true})
        $pinLease=$null
        try {
            foreach($scenario in $scenarios) {
                $mw.phase='cross_owner_pin_'+$scenario.name;$feature.phase='multiwindow-'+$mw.phase
                $pin=MW-PinPrepare -OwnerRole $scenario.actual -Role $scenario.pin -Row $pinSeed.pins.($scenario.pin) -Draft ('protected-'+$scenario.pin)
                if($scenario.other_space) {
                    $null=MW-PinPrepare -OwnerRole last -Role request-home-last -Row $pinSeed.requests.'request-home-last' -Draft 'request-last'
                }
                $draft=if($scenario.requester -ceq 'last'){'request-last'}else{'request-'+$scenario.requester}
                $requester=MW-PinPrepare -OwnerRole $scenario.requester -Role $scenario.request -Row $pinSeed.requests.($scenario.request) -Draft $draft
                $before=MW-PinSnapshot $pin $requester
                Feature-Require (($before.source_active_space -cne $pin.row.space) -eq $scenario.other_space) 'The actual source owner is not on the intended same/other Space.'
                Feature-Require ($pin.page.token -cne $requester.page.token -and $pin.page.viewport -ne $requester.page.viewport) 'Requester and actual pin owner need distinct live drafts.'
                MW-PinRetained
                MW-PinAction -Requester $requester -Pin $pin -Action 'Reset Pin' -Before $before;MW-PinDecision $pin Cancel
                MW-PinUnchanged $before
                MW-PinRetained
                MW-PinInspectSource $pin $before
                $vetoDigest=$before.digest;$before=MW-PinSnapshot $pin $requester
                $record=[ordered]@{scenario=$scenario.name;status='veto_verified';pin=$pin.row.tab.id;
                    requester=$mw.owners[$scenario.requester].ToInt64();actual_owner=$mw.owners[$scenario.actual].ToInt64();
                    actual_owner_other_space=$scenario.other_space;source_active_space=$before.source_active_space;veto_workspace_sha256=$vetoDigest}
                $cross.scenarios.Add($record)
                if($scenario.deny) {
                    try {
                        $pinLease=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                        MW-PinAction -Requester $requester -Pin $pin -Action 'Reset Pin' -Before $before;MW-PinDecision $pin Leave
                        $featureOwner=$mw.owners[$requester.owner]
                        Wait-For 'actual failed-save status on the requesting sidebar' {
                            Feature-One 'Could not read or save the workspace.' ([Windows.Automation.ControlType]::Text)
                        }|Out-Null
                        MW-PinUnchanged $before;$record.atomic_save_refusal_preserved=$true
                    } finally {if($pinLease){$pinLease.Dispose();$pinLease=$null}}
                    MW-PinRetained;MW-PinInspectSource $pin $before;$before=MW-PinSnapshot $pin $requester
                }
                $oldPin=$pin
                $null=MW-PinResetCommit -Pin $pin -Requester $requester -Before $before -Label ('cross-pin-reset-'+$scenario.name)
                $record.initial_reset_new_requests=0
                $reopenSources=@((MW-State).sources)
                $pin=MW-PinPrepare -OwnerRole $scenario.actual -Role $scenario.pin -Row $pinSeed.pins.($scenario.pin) -Draft ('verification-'+$scenario.pin) -ReopenAfter $oldPin
                $reopened=@((MW-State).sources)
                Feature-Require ($reopened.Count -eq $reopenSources.Count+1 -and
                    (Feature-JsonEqual @($reopened|Where-Object {$_.token -cne $pin.page.token}) $reopenSources) -and
                    @($reopened|Where-Object {$_.token -ceq $pin.page.token -and $_.role -ceq $scenario.pin}).Count -eq 1) 'Deliberate reopen must make exactly one new source document request.'
                $record.deliberate_reopen=@{kind='explicit-user-reselect-not-automatic-return';old_token=$oldPin.page.token;
                    fresh_token=$pin.page.token;fresh_document=$pin.reopen_document;new_requests=1}
                if($scenario.other_space) {
                    $null=MW-PinPrepare -OwnerRole last -Role request-home-last -Row $pinSeed.requests.'request-home-last' -Draft 'request-last'
                }
                $secondBefore=MW-PinSnapshot $pin $requester
                Feature-Require (($secondBefore.source_active_space -cne $pin.row.space) -eq $scenario.other_space) 'The verification reset did not restore the actual owner to its intended Space.'
                $null=MW-PinResetCommit -Pin $pin -Requester $requester -Before $secondBefore -Label ('cross-pin-verification-reset-'+$scenario.name)
                $record.verification_reset_new_requests=0
                $record.verification_source_active_space=$secondBefore.source_active_space
                $removeBefore=Saved-Workspace;$removeDigest=Saved-Workspace -Digest
                $archives=@($removeBefore.archivedTabs|Where-Object {$_.tab.id -ceq $pin.row.tab.id})
                Feature-Require ($archives.Count -eq 0) 'Reset archived a saved pin before unloaded Remove.'
                MW-PinAction -Requester $requester -Pin $pin -Action 'Close Pinned Tab'
                $removed=Wait-For 'unloaded foreign Remove persists exactly one archive without another document' {
                    $state=Saved-Workspace
                    if(@($state.spaces.tabs|Where-Object {$_.id -ceq $pin.row.tab.id}).Count -eq 0 -and
                        @($state.archivedTabs|Where-Object {$_.tab.id -ceq $pin.row.tab.id}).Count -eq 1){$state}
                }
                $archive=@($removed.archivedTabs|Where-Object {$_.tab.id -ceq $pin.row.tab.id})[0]
                $archivedTab=@($removeBefore.spaces.tabs|Where-Object {$_.id -ceq $pin.row.tab.id})[0]|ConvertTo-Json -Depth 64|ConvertFrom-Json
                $archivedTab.pinned=$false
                foreach($key in @('pinnedURL','pinnedTitle','folderID','essential')){$archivedTab.PSObject.Properties.Remove($key)}
                Feature-Require ($archive.spaceID -ceq $pin.row.space -and $archive.profileID -ceq $pin.row.profile -and
                    $archive.id -cnotin @($removeBefore.archivedTabs.id) -and
                    (Feature-JsonEqual $archive.tab $archivedTab) -and $archive.tab.url -ceq $pin.row.tab.pinnedURL -and
                    !$archive.tab.pinned -and !$archive.tab.folderID -and !$archive.tab.essential -and
                    (Feature-JsonEqual @($removeBefore.archivedTabs|Where-Object {$null -ne $_}) @($removed.archivedTabs|Where-Object {$_.tab.id -cne $pin.row.tab.id})) -and
                    (Feature-JsonEqual @((MW-State).sources) $secondBefore.sources)) 'Unloaded Remove changed another archive or loaded the saved site.'
                $expected=$removeBefore|ConvertTo-Json -Depth 64|ConvertFrom-Json
                foreach($space in $expected.spaces){$space.tabs=@($space.tabs|Where-Object {$_.id -cne $pin.row.tab.id})}
                $expected|Add-Member -NotePropertyName archivedTabs -NotePropertyValue $removed.archivedTabs -Force
                Feature-Require (Feature-JsonEqual $expected $removed) 'Unloaded Remove changed other documents, selections or workspace data.'
                MW-PinRetained
                $featureOwner=$mw.owners[$requester.owner]
                Feature-Require (MW-Activate $featureOwner) 'Could not explicitly observe the requester after unloaded Remove.'
                $null=Feature-Retained $requester.page
                $record.status='browser_reset_remove_verified';$record.reset_retained_same_id=$true
                $record.remove_before_sha256=$removeDigest;$record.archive_id=$archive.id;$record.remove_new_requests=0
                $record.retirement_witness='public unloaded capability, saved reset and deliberate fresh-token/empty-draft/fresh-history reopen; outer HWND is only an owner container; beacons supplementary'
            }
            # Clear only these known disposable drafts, then restore each original real document.
            foreach($prepared in $cross.loaded.Values) {
                if($prepared.retired){continue}
                $featureOwner=$mw.owners[$prepared.owner]
                Feature-Require (MW-Activate $featureOwner) 'Could not activate an exact requester for fixture cleanup.'
                Feature-Space $prepared.row.space_name
                Feature-Click (Wait-For 'the retained requester cleanup row' {MW-PinRow $prepared.row.tab})
                Feature-Require (Feature-JsonEqual (MW-PinDocument $prepared -AfterReselect) $prepared.document) 'A hidden requester draft/history did not survive the complete phase.'
                $page=$prepared.page
                Feature-Click $page.field $page.viewport;Feature-Key ControlA $page.id;Feature-Key Backspace $page.id
                Wait-For 'the owned requester draft is empty before normal close' {(Feature-Page).value -ceq ''}|Out-Null
            }
            foreach($role in @('primary','middle','last')) {
                $featureOwner=$mw.owners[$role]
                Feature-Require (MW-Activate $featureOwner) 'Could not restore an exact original owner.'
                Feature-Space $(if($role -ceq 'primary'){$personalSpace.name}else{$work.name})
                $originalRow=@((Saved-Workspace).spaces.tabs|Where-Object {$_.url -ceq $roleUrls.$role})[0]
                $title=if($originalRow.customTitle){$originalRow.customTitle}else{$originalRow.title}
                $button=Feature-One ($title+', selected') $featureButton
                if(!$button){$button=Wait-For 'the exact retained original document row' {Feature-One $title $featureButton}}
                Feature-Click $button
                Feature-Require (Feature-JsonEqual (MW-PinDocument $cross.originals[$role] -AfterReselect) $cross.originals[$role].document) 'A hidden original document/token/draft/history did not survive the complete phase.'
                $pages[$role]=$cross.originals[$role].page
            }
            $cross.status='browser_reset_remove_three_owner_routes_verified_full_scope_pending'
            $mw.checks.Add('actual-primary-child-and-child-child-foreign-loose-folder-pin-hover-reset-prompt-veto-save-refusal-retry-unloaded-remove')
        } finally {if($pinLease){$pinLease.Dispose()};[AvenPinnedInput]::ReleaseOwnedDrag()}
    }
    $mw.phase='selected_sidebar_reveal';$feature.phase='multiwindow-selected-sidebar-reveal'
    $reveal=[ordered]@{status='running';owners=[Collections.Generic.List[object]]::new();input='existing guarded physical click/Tab/Space; read-only ScrollPattern; existing owned primary resize'}
    $mw.sidebar_reveal=$reveal
    Feature-Require ([bool]$script:seed.sidebar_reveal) 'The late reveal phase requires its exact collapsed-folder fixture.'
    Feature-Require (@((MW-State).sources|Where-Object {$_.role -clike 'reveal-*'}).Count -eq 0) 'The collapsed reveal fixture loaded a document during an earlier phase.'
    function MW-RevealScroll {
        Feature-Require ((MW-Owner $featureOwner) -and [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner) 'The sidebar scroll witness lost its exact owner.'
        $root=[Windows.Automation.AutomationElement]::FromHandle($featureOwner)
        $query=Property ([Windows.Automation.AutomationElement]::NameProperty) 'Space tabs'
        $items=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query)|Where-Object {
            $_.Current.ProcessId -eq $featurePid -and !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty
        })
        Feature-Require ($items.Count -eq 1) 'The owner needs one measured sidebar ScrollViewer.'
        $pattern=$items[0].GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern)
        [pscustomobject]@{bounds=$items[0].Current.BoundingRectangle;id=($items[0].GetRuntimeId() -join ',');
            percent=$pattern.Current.VerticalScrollPercent;view_size=$pattern.Current.VerticalViewSize}
    }
    function MW-RevealSelect($Tab,$Space,[string]$OwnerRole) {
        $before=MW-RevealScroll
        Feature-Key ControlL;$command=Feature-Command
        Feature-Type $command ([string]$Tab.customTitle) -Replace
        Feature-Click (Wait-For 'the exact existing-tab command result' {Feature-One ($Tab.customTitle+', Switch to Tab') $featureButton})
        Wait-For 'saved selection after the explicit command result' {
            $state=Saved-Workspace
            if($OwnerRole -ceq 'primary'){@($state.spaces|Where-Object {$_.id -ceq $Space.id})[0].selectedTabID -ceq $Tab.id}
            else{MW-Selection -State $state -SavedId $savedIds[$OwnerRole] -Space $Space.id -Tab $Tab.id}
        }|Out-Null
        Wait-For 'the exact Command Bar closes after switching the existing tab' {!(Feature-One 'Search or Enter URL' $featureEdit)}|Out-Null
        $after=MW-RevealScroll
        Feature-Require ([Math]::Abs($before.percent-$after.percent) -lt 0.01) 'Selecting a tab automatically scrolled the sidebar.'
    }
    function MW-RevealSettledDigest {
        $probe=@{digest='';same=0}
        Wait-For 'settled saved metadata before the reveal-only snapshot' {
            $digest=Saved-Workspace -Digest
            if($digest -ceq $probe.digest){$probe.same++}else{$probe.digest=$digest;$probe.same=0}
            $probe.same -ge 3
        }|Out-Null
        $probe.digest
    }
    function MW-RevealSnapshot($Page) {
        $digest=MW-RevealSettledDigest
        $current=Feature-Retained $Page
        @{digest=$digest;sources=@((MW-State).sources);token=$current.token;id=$current.id;
            viewport=$current.viewport;value=$current.value;document=((MW-ReadOnly $current 'Multiwindow document state')|ConvertFrom-Json)}
    }
    function MW-RevealRetained($Page,$Before) {
        $after=MW-RevealSnapshot $Page
        Feature-Require ($after.digest -ceq $Before.digest -and (Feature-JsonEqual $after.sources $Before.sources) -and
            $after.token -ceq $Before.token -and $after.id -ceq $Before.id -and $after.viewport -eq $Before.viewport -and
            $after.value -ceq $Before.value -and (Feature-JsonEqual $after.document $Before.document)) 'Reveal changed persistence, selection, live document, draft/history or document requests.'
    }
    function MW-RevealActivate([ValidateSet('up','down')][string]$Direction,[switch]$Keyboard) {
        $button=Wait-For 'the one exact selected-tab reveal button' {Feature-One 'Scroll to Selected Tab' $featureButton}
        $id=$button.GetRuntimeId() -join ','
        Feature-Require ($button.Current.HelpText -ceq ('Scroll '+$Direction+' to selected tab')) 'The reveal direction does not match the wholly-offscreen target.'
        if($Keyboard) {
            Feature-Button 'Aven Menu';Feature-Key Escape
            $found=$false
            for($step=0;$step -lt 48;$step++) {
                Feature-Key Tab
                $focus=Feature-Focus
                if($focus -and $focus.id -ceq $id){$found=$true;break}
                Feature-Require ([bool](Feature-One 'Scroll to Selected Tab' $featureButton)) 'Keyboard traversal scrolled the selected target before reaching its reveal control.'
            }
            Feature-Require $found 'The native reveal button was not reached by normal Tab navigation.'
            Feature-Key Space $id
        } else {Feature-Click $button}
        Wait-For 'the selected row becomes visible and the reveal control retires' {!(Feature-One 'Scroll to Selected Tab' $featureButton)}|Out-Null
    }
    foreach($role in @('primary','last')) {
        $featureOwner=$mw.owners[$role]
        Feature-Require (MW-Activate $featureOwner) 'Could not activate the exact reveal owner.'
        $key=if($role -ceq 'primary'){'personal'}else{'work'}
        $space=$script:seed.spaces.$key;$rows=$script:seed.sidebar_reveal.$key
        Feature-Space $space.name
        $original=Feature-Retained $pages[$role]
        $originalTab=@((Saved-Workspace).spaces.tabs|Where-Object {$_.url -ceq $roleUrls.$role})[0]
        $originalTitle=if($originalTab.customTitle){$originalTab.customTitle}else{$originalTab.title}
        $record=[ordered]@{role=$role;owner=$featureOwner.ToInt64();checks=[Collections.Generic.List[string]]::new()}
        $reveal.owners.Add($record)
        $collapsed=@((Saved-Workspace).spaces.folders|Where-Object {$_.id -ceq $rows.folder.id})[0]
        Feature-Require $collapsed.collapsed 'The long folder must still be collapsed on entry to the final phase.'
        Feature-Click (Wait-For 'the initially collapsed reveal folder' {Feature-One $rows.folder.name $featureButton})
        Wait-For 'the exact folder disclosure persists without scrolling' {
            $folder=@((Saved-Workspace).spaces.folders|Where-Object {$_.id -ceq $rows.folder.id})[0]
            !$folder.collapsed -and (MW-RevealScroll).percent -lt 0.01 -and
                (Feature-One 'Scroll to Selected Tab' $featureButton)
        }|Out-Null
        $before=MW-RevealSnapshot $original
        MW-RevealActivate down
        MW-RevealRetained $original $before
        $ordinary=Wait-For 'the ordinary selected row after explicit reveal' {Feature-One ($originalTitle+', selected') $featureButton}
        $record.checks.Add('folder expansion does not autoscroll; explicit down reveal preserves original document and saved selection')
        if($role -ceq 'primary') {
            $normal=MW-Frame $featureOwner;$fullRow=$ordinary.Current.BoundingRectangle
            Feature-Click $original.field $original.viewport
            $delta=[Math]::Max(1,[int][Math]::Floor($fullRow.Height/2))
            $smaller=[Drawing.Rectangle]::new($normal.X,$normal.Y,$normal.Width,$normal.Height-$delta)
            try {
                Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($featureOwner,$featurePid,$smaller)) 'The existing owned primary resize helper refused the partial-row setup.'
                Wait-For 'a measured partially clipped selected row needs no reveal button' {
                    $scroll=MW-RevealScroll;$row=Feature-One ($originalTitle+', selected') $featureButton
                    if(!$row){return}
                    $box=$row.Current.BoundingRectangle
                    $partial=$box.Top -lt $scroll.bounds.Bottom -and
                        ($box.Bottom -gt $scroll.bounds.Bottom+0.5 -or
                            ([Math]::Abs($box.Bottom-$scroll.bounds.Bottom) -le 1 -and $box.Height -lt $fullRow.Height-0.5))
                    $partial -and !(Feature-One 'Scroll to Selected Tab' $featureButton)
                }|Out-Null
                $record.checks.Add('owned resize produces a partial selected row without reveal')
            } finally {
                Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($featureOwner,$featurePid,$normal)) 'Could not restore the original owned primary frame.'
                Wait-For 'the original primary frame is restored' {(MW-Frame $featureOwner).Equals($normal)}|Out-Null
            }
            Feature-Require ((Feature-Retained $original).token -ceq $before.token -and
                (Feature-JsonEqual @((MW-State).sources) $before.sources)) 'Resizing reloaded the selected document.'
        }
        MW-RevealSelect -Tab $rows.top -Space $space -OwnerRole $role
        $top=Wait-For 'the exact selected loose pin document' {Feature-Page}
        $topBefore=MW-RevealSnapshot $top
        MW-RevealActivate up -Keyboard
        MW-RevealRetained $top $topBefore
        $selectedTop=Wait-For 'the revealed selected pin receives eligible control focus' {Feature-One ($rows.top.customTitle+', selected') $featureButton}
        Feature-Require $selectedTop.Current.HasKeyboardFocus 'The focused arrow did not hand focus to the same selected row.'
        $record.checks.Add('command selection preserves offset; keyboard up reveal focuses the same selected loose pin')
        Feature-Click (Wait-For 'the reveal folder header for collapse' {Feature-One $rows.folder.name $featureButton})
        Wait-For 'the exact long folder collapses' {@((Saved-Workspace).spaces.folders|Where-Object {$_.id -ceq $rows.folder.id})[0].collapsed}|Out-Null
        MW-RevealSelect -Tab $rows.last -Space $space -OwnerRole $role
        $last=Wait-For 'the selected hidden folder child stays live without expansion' {Feature-Page}
        Feature-Require (!(Feature-One 'Scroll to Selected Tab' $featureButton) -and
            @((Saved-Workspace).spaces.folders|Where-Object {$_.id -ceq $rows.folder.id})[0].collapsed) 'A collapsed child invented a reveal target or expanded its folder.'
        Feature-Click $last.field $last.viewport;Feature-Type $last.field ('reveal-'+$role)
        $last=Feature-Page
        $history=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($last.viewport)) 'Advance multiwindow history' $featureButton
        Feature-Click $history $last.viewport
        Feature-Click (Wait-For 'the collapsed folder header remains available' {Feature-One $rows.folder.name $featureButton})
        Wait-For 'the folder child now has a down reveal route' {Feature-One 'Scroll to Selected Tab' $featureButton}|Out-Null
        $lastBefore=MW-RevealSnapshot $last
        MW-RevealActivate down
        MW-RevealRetained $last $lastBefore
        $record.checks.Add('collapsed child has no target; expanded folder-child reveal preserves trusted draft and history')
        Feature-Click $last.field $last.viewport;Feature-Key ControlA $last.id;Feature-Key Backspace $last.id
        Wait-For 'the disposable folder-child draft is cleared before later window close' {(Feature-Page).value -ceq ''}|Out-Null
        MW-RevealSelect -Tab $rows.essential -Space $space -OwnerRole $role
        $essential=Wait-For 'the exact Essential document is selected' {Feature-Page}
        Feature-Require (!(Feature-One 'Scroll to Selected Tab' $featureButton)) 'Essentials must not become a selected row reveal target.'
        $record.checks.Add('selected Essential leaves reveal unavailable without changing hierarchy')
        MW-RevealSelect -Tab $rows.split_b -Space $space -OwnerRole $role
        Wait-For 'the selected non-anchor Split has a down reveal route' {Feature-One 'Scroll to Selected Tab' $featureButton}|Out-Null
        $splitLoaded=Wait-For 'both exact Split documents are visibly loaded before the reveal baseline' {
            $expectedRoles=@(('reveal-'+$key+'-split-a'),('reveal-'+$key+'-split-b'))
            $issued=@((MW-State).sources|Where-Object {$_.role -cin $expectedRoles})
            if($issued.Count -ne 2 -or @($issued.role|Select-Object -Unique).Count -ne 2){return}
            foreach($source in $issued) {
                $seen=@{}
                foreach($container in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
                    if([AvenPinnedInput]::GetParent($container) -ne $featureOwner -or
                        ![AvenPinnedInput]::IsWindowVisible($container)){continue}
                    $root=[Windows.Automation.AutomationElement]::FromHandle($container)
                    $marker=Find-Named $root ('Feature document '+$source.token) ([Windows.Automation.ControlType]::Text)
                    if($marker -and $marker.Current.ProcessId -eq $featurePid -and !$marker.Current.IsOffscreen){
                        $seen[$marker.GetRuntimeId() -join ',']=$true
                    }
                }
                if($seen.Count -ne 1){return}
            }
            $issued
        }
        $record.split_loaded_tokens=@($splitLoaded.token)
        $splitBefore=MW-RevealSettledDigest;$splitSources=@((MW-State).sources)
        MW-RevealActivate down
        $paneName='Split pane '+$rows.split_b.customTitle+', pane 2 of 2'
        $pane=Wait-For 'the original selected non-anchor Split pane is visible after outer-row reveal' {Feature-One $paneName $featureButton}
        Feature-Require ($pane.Current.ItemStatus -ceq 'Selected' -and $pane.Current.HasKeyboardFocus -and
            (Saved-Workspace -Digest) -ceq $splitBefore -and (Feature-JsonEqual @((MW-State).sources) $splitSources)) 'Split reveal changed selection/requests or missed the selected pane focus.'
        $record.checks.Add('non-anchor Split selection reveals its outer anchor row without model mutation')
        # Explicit cleanup returns to the original live page, with the long folder collapsed.
        Feature-Key ControlL;$command=Feature-Command
        Feature-Type $command $originalTitle -Replace
        Feature-Click (Wait-For 'the exact original document command result' {Feature-One ($originalTitle+', Switch to Tab') $featureButton})
        $pages[$role]=Feature-Retained $pages[$role]
        if(Feature-One 'Scroll to Selected Tab' $featureButton){MW-RevealActivate down}
        MW-RevealSelect -Tab $rows.top -Space $space -OwnerRole $role
        if(Feature-One 'Scroll to Selected Tab' $featureButton){MW-RevealActivate up}
        Feature-Click (Wait-For 'the long folder cleanup disclosure' {Feature-One $rows.folder.name $featureButton})
        Feature-Key ControlL;$command=Feature-Command;Feature-Type $command $originalTitle -Replace
        Feature-Click (Wait-For 'the original document after disclosure cleanup' {Feature-One ($originalTitle+', Switch to Tab') $featureButton})
        $pages[$role]=Feature-Retained $pages[$role]
        $record.status='prepared_browser_assertions_completed'
    }
    $reveal.status='selected_reveal_primary_full_child_browser_verified_native_matrix_pending'
    $mw.checks.Add('explicit-selected-row-reveal-no-autoscroll-both-directions-partial-collapse-Essential-Split-resize-live-state')

    $mw.phase='explicit_reload';$feature.phase='multiwindow-explicit-reload'
    $reload=[ordered]@{status='running';owners=[Collections.Generic.List[object]]::new();
        input='existing guarded physical click/Tab/Ctrl+R; no product API or input mechanism'}
    $mw.explicit_reload=$reload
    Feature-Require (@((MW-State).sources|Where-Object {$_.role -clike 'reload-*'}).Count -eq 0) 'Reload routes loaded before their late phase.'
    function MW-ReloadRelease([string]$Role) {
        $null=Invoke-WebRequest -UseBasicParsing -Uri ($script:seed.origin+'/multi-window-reload-release?multi='+$Role) -TimeoutSec 2
    }
    function MW-ReloadPage([string]$Role) {
        $issued=@((MW-State).sources|Where-Object {$_.role -ceq $Role})
        if(!$issued.Count){return}
        $token=$issued[-1].token;$found=@()
        foreach($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
            if([AvenPinnedInput]::GetParent($viewport) -ne $featureOwner -or
                [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1'){continue}
            $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
            $marker=Find-Named $root ('Feature document '+$token) ([Windows.Automation.ControlType]::Text)
            $field=Find-Named $root ('Feature draft '+$Role) $featureEdit
            if(!$marker -or !$field -or $marker.Current.ProcessId -ne $featurePid -or
                $field.Current.ProcessId -ne $featurePid -or $marker.Current.IsOffscreen -or $field.Current.IsOffscreen){continue}
            $box=$field.Current.BoundingRectangle
            if($box.IsEmpty -or $box.Width -lt 4 -or $box.Height -lt 4 -or
                [AvenPinnedInput]::PageHit($featureOwner,$featurePid,[int]($box.Left+$box.Width/2),[int]($box.Top+$box.Height/2)) -ne $viewport){continue}
            $found+= [pscustomobject]@{token=$token;viewport=$viewport;field=$field;
                id=($field.GetRuntimeId()-join ',');value=(Field-Value $field)}
        }
        Feature-Require ($found.Count -le 1) 'The held route exposed duplicate owned document witnesses.'
        if($found.Count -eq 1){$found[0]}
    }
    function MW-ReloadNext([string]$Role,[int]$Count,[string]$OldToken) {
        Wait-For 'one fresh empty held document from this exact selected route' {
            $state=MW-State;$sources=@($state.sources|Where-Object {$_.role -ceq $Role})
            Feature-Require ($sources.Count -le $Count -and !$state.reload_timeouts.Count) 'Reload duplicated a request or its held fixture expired.'
            if($sources.Count -ne $Count){return}
            $page=MW-ReloadPage $Role;$stop=Feature-One 'Stop Loading' $featureButton
            if($page -and $page.token -cne $OldToken -and $page.value -ceq '' -and $stop -and $stop.Current.IsEnabled){$page}
        }
    }
    function MW-ReloadKeyboardButton {
        $button=Wait-For 'the current held Stop button' {Feature-One 'Stop Loading' $featureButton}
        $id=$button.GetRuntimeId()-join ','
        Feature-Button 'Aven Menu';Feature-Key Escape
        $found=$false
        for($step=0;$step -lt 48;$step++) {
            Feature-Key Tab;$focus=Feature-Focus
            if($focus -and $focus.id -ceq $id){$found=$true;break}
            Feature-Require ([bool](Feature-One 'Stop Loading' $featureButton)) 'The held document completed during normal toolbar traversal.'
        }
        Feature-Require $found 'Normal Tab navigation did not reach the exact Stop button.'
        Feature-Key ControlR $id
    }
    # The untouched third owner keeps a real protected draft throughout both selected-Split routes.
    $featureOwner=$mw.owners.middle
    Feature-Require (MW-Activate $featureOwner) 'Could not explicitly observe the third owner before reload checks.'
    Feature-Click $pages.middle.field $pages.middle.viewport;Feature-Type $pages.middle.field 'reload-other-owner'
    $pages.middle=Feature-Page;$otherDocument=(MW-ReadOnly $pages.middle 'Multiwindow document state')|ConvertFrom-Json
    try {
        foreach($ownerRole in @('primary','last')) {
            $featureOwner=$mw.owners[$ownerRole]
            Feature-Require (MW-Activate $featureOwner) 'Could not activate the exact reload owner.'
            $key=if($ownerRole -ceq 'primary'){'personal'}else{'work'}
            $space=$script:seed.spaces.$key;$rows=$script:seed.sidebar_reveal.$key;$role='reload-'+$key
            $record=[ordered]@{owner=$featureOwner.ToInt64();role=$role;checks=[Collections.Generic.List[string]]::new()}
            $reload.owners.Add($record)
            try {
                MW-RevealSelect -Tab $rows.split_b -Space $space -OwnerRole $ownerRole
                Feature-Navigate ($script:seed.origin+'/feature-page?multi='+$role)
                $page=MW-ReloadNext -Role $role -Count 1 -OldToken ''
                $selections=Saved-Workspace
                $sibling=(MW-ReadOnly $page 'Multiwindow document state')|ConvertFrom-Json
                $otherSources=@((MW-State).sources|Where-Object {$_.role -cne $role})
                Feature-Click $page.field $page.viewport;Feature-Type $page.field ('stop-draft-'+$key)
                $page=MW-ReloadPage $role
                $beforeStop=(MW-ReadOnly $page ('Multiwindow document state '+$role))|ConvertFrom-Json
                Feature-Click (Wait-For 'the actual loading navigation button' {Feature-One 'Stop Loading' $featureButton})
                Wait-For 'physical Stop finishes loading without replacing the document' {Feature-One 'Reload' $featureButton}|Out-Null
                $stopped=MW-ReloadPage $role
                Feature-Require ($stopped.token -ceq $page.token -and $stopped.value -ceq $page.value -and
                    (Feature-JsonEqual ((MW-ReadOnly $stopped ('Multiwindow document state '+$role))|ConvertFrom-Json) $beforeStop) -and
                    @((MW-State).sources|Where-Object {$_.role -ceq $role}).Count -eq 1) 'Stop lost the live draft/history or requested a new document.'
                $record.checks.Add('physical Stop retains exact selected Split document, draft and history')
                MW-ReloadRelease $role
                Feature-Click $stopped.field $stopped.viewport;Feature-Key ControlA $stopped.id;Feature-Key Backspace $stopped.id
                Feature-Click (Wait-For 'Reload after the deliberately cleared disposable draft' {Feature-One 'Reload' $featureButton})
                $page=MW-ReloadNext -Role $role -Count 2 -OldToken $stopped.token
                Feature-Click $page.field $page.viewport;Feature-Key ControlR $page.id
                $page=MW-ReloadNext -Role $role -Count 3 -OldToken $page.token
                $record.checks.Add('renderer Ctrl+R while loading issues exactly one fresh document instead of Stop')
                MW-ReloadKeyboardButton
                $page=MW-ReloadNext -Role $role -Count 4 -OldToken $page.token
                $record.checks.Add('WinUI-focused Ctrl+R while loading issues exactly one fresh document instead of Stop')
                Feature-Click $page.field $page.viewport;Feature-Type $page.field ('reload-veto-'+$key)
                $page=MW-ReloadPage $role
                $beforeVeto=MW-RevealSettledDigest;$vetoSources=@((MW-State).sources)
                $vetoDocument=(MW-ReadOnly $page ('Multiwindow document state '+$role))|ConvertFrom-Json
                Feature-Key ControlR $page.id
                Feature-UnloadDecision Cancel -Reload
                Wait-For 'reload veto returns to the same enabled owner' {[AvenPinnedInput]::IsWindowEnabled($featureOwner)}|Out-Null
                $retained=MW-ReloadPage $role
                Feature-Require ($retained.token -ceq $page.token -and $retained.value -ceq $page.value -and
                    (Saved-Workspace -Digest) -ceq $beforeVeto -and (Feature-JsonEqual @((MW-State).sources) $vetoSources) -and
                    (Feature-JsonEqual ((MW-ReadOnly $retained ('Multiwindow document state '+$role))|ConvertFrom-Json) $vetoDocument)) 'Reload veto changed documents, drafts, history, selections or saved bytes.'
                Feature-Click $retained.field $retained.viewport;Feature-Key ControlR $retained.id
                Feature-UnloadDecision Leave -Reload
                $page=MW-ReloadNext -Role $role -Count 5 -OldToken $retained.token
                $record.checks.Add('genuine owned reload prompt Cancel retains exact state; explicit retry approval reloads once')
                $after=Saved-Workspace
                Feature-Require ($after.selectedSpaceID -ceq $selections.selectedSpaceID -and
                    (MW-LayoutEqual $selections.regularWindowStates $after.regularWindowStates)) 'Reload changed the saved owner graph or a child selection.'
                foreach($selectedSpace in $selections.spaces) {
                    $currentSpace=@($after.spaces|Where-Object {$_.id -ceq $selectedSpace.id})
                    Feature-Require ($currentSpace.Count -eq 1 -and $currentSpace[0].selectedTabID -ceq $selectedSpace.selectedTabID) 'Reload changed a saved primary Space selection.'
                }
                Feature-Require ((Feature-JsonEqual @((MW-State).sources|Where-Object {$_.role -cne $role}) $otherSources) -and
                    (Feature-JsonEqual ((MW-ReadOnly $page 'Multiwindow document state')|ConvertFrom-Json) $sibling)) 'Reload replaced another owner or the unselected Split pane.'
                if($ownerRole -ceq 'primary') {
                    Feature-Require (@($after.spaces|Where-Object {$_.id -ceq $space.id})[0].selectedTabID -ceq $rows.split_b.id) 'Reload changed the primary selected pane.'
                } else {Feature-Require (MW-Selection -State $after -SavedId $savedIds[$ownerRole] -Space $space.id -Tab $rows.split_b.id) 'Reload changed the child selected pane.'}
                MW-ReloadRelease $role
                Wait-For 'the explicitly released held response becomes Reload' {Feature-One 'Reload' $featureButton}|Out-Null
                Feature-Require (MW-Activate $mw.owners.middle) 'Could not explicitly inspect the untouched owner after reload.'
                $featureOwner=$mw.owners.middle;$null=Feature-Retained $pages.middle
                Feature-Require (Feature-JsonEqual ((MW-ReadOnly $pages.middle 'Multiwindow document state')|ConvertFrom-Json) $otherDocument) 'Reload changed the third owner draft/history.'
                $featureOwner=$mw.owners[$ownerRole]
                Feature-Require (MW-Activate $featureOwner) 'Could not explicitly restore the reload owner for fixture cleanup.'
                $record.status='browser_reload_routes_verified'
            } finally {MW-ReloadRelease $role}
            # Deliberate command selection resumes the original document for the existing close flow.
            $originalTab=@((Saved-Workspace).spaces.tabs|Where-Object {$_.url -ceq $roleUrls.$ownerRole})[0]
            $title=if($originalTab.customTitle){$originalTab.customTitle}else{$originalTab.title}
            Feature-Key ControlL;$command=Feature-Command;Feature-Type $command $title -Replace
            Feature-Click (Wait-For 'the original document after reload checks' {Feature-One ($title+', Switch to Tab') $featureButton})
            $pages[$ownerRole]=Feature-Retained $pages[$ownerRole]
        }
    } finally {
        foreach($role in @('reload-personal','reload-work')){MW-ReloadRelease $role}
    }
    $featureOwner=$mw.owners.middle
    Feature-Require (MW-Activate $featureOwner) 'Could not explicitly clear the known third-owner disposable draft.'
    Feature-Click $pages.middle.field $pages.middle.viewport;Feature-Key ControlA $pages.middle.id;Feature-Key Backspace $pages.middle.id
    $pages.middle=Wait-For 'the disposable third-owner draft clears' {if((Feature-Page).value -ceq ''){Feature-Page}}
    $reload.status='primary_full_child_both_keyboard_routes_Stop_veto_retry_selected_Split_browser_verified'
    $mw.checks.Add('regular-explicit-reload-loading-renderer-WinUI-Stop-veto-retry-selected-Split-other-owner')

    $mw.phase='background_links';$feature.phase='multiwindow-background-links'
    $background=[ordered]@{status='checking';scenarios=[Collections.Generic.List[object]]::new();
        context_menu='not exercised: native context-menu affordance is outside this physical Ctrl/middle-click phase'}
    $mw.background_links=$background
    $backgroundCode='import json,runpy,sys;print(json.dumps(runpy.run_path(sys.argv[1])["cross_owner_core_pair"](sys.argv[2],sys.argv[3],background_link=True)))'
    $backgroundOutput=@(& $Python -I -B -c $backgroundCode (Join-Path $PSScriptRoot 'pinned_child_fixture.py') $corePath $coreDigest)
    Feature-Require ($LASTEXITCODE -eq 0 -and $backgroundOutput.Count -eq 1) 'The bounded file-only background Core inspection failed.'
    $background.capability=$backgroundOutput[0]|ConvertFrom-Json
    Feature-Require ($background.capability.sha256 -ceq $coreDigest -and $background.capability.complete -is [bool]) 'Background Core metadata lost its exact mapped-module identity.'
    if(!$background.capability.complete) {
        Feature-Require (@($background.capability.missing).Count -eq 1 -and
            $background.capability.missing[0] -ceq 'aven_core_workspace_open_background_link_in_window') 'Only explicitly missing optional117 can be unavailable.'
        $background.status='unavailable_missing_optional_117'
        $mw.pending.Add('Real background-link checks unavailable: verified Core lacks optional117.')
    } else {
        function MW-BackgroundSelections($State) {
            @{space=$State.selectedSpaceID;tabs=@($State.spaces|ForEach-Object {@{id=$_.id;tab=$_.selectedTabID}});
                children=@($State.regularWindowStates|ForEach-Object {@{id=$_.id;space=$_.spaceID;tabs=$_.selections}})}
        }
        function MW-BackgroundOriginal([string]$Role) {
            $row=@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $tabIds[$Role]})
            Feature-Require ($row.Count -eq 1) 'The explicit original-document return lost its Core row.'
            $title=if($row[0].customTitle){$row[0].customTitle}else{$row[0].title}
            Feature-Key ControlL;$command=Feature-Command;Feature-Type $command $title -Replace
            Feature-Click (Wait-For 'the exact original document command result after an explicit inspection' {Feature-One ($title+', Switch to Tab') $featureButton})
            $pages[$Role]=Feature-Retained $pages[$Role]
        }
        # Seed localhost only in the already-authenticated Work context. The assigned target must
        # send that cookie on its FIRST request; the source Personal context has no such marker.
        Feature-Require (@((MW-State).sources|Where-Object {$_.role -clike 'background-*'}).Count -eq 0) 'Background fixtures loaded during an earlier phase.'
        Feature-Require (MW-Activate $mw.owners.middle) 'Supported background coverage requires the exact Work owner.';$featureOwner=$mw.owners.middle
        $assignedBase=([UriBuilder]$script:seed.origin);$assignedBase.Host='localhost'
        $seedURL=$assignedBase.Uri.GetLeftPart([UriPartial]::Authority)+'/feature-page?multi=background-seed-work'
        Feature-Key ControlT;$command=Feature-Command;Feature-Type $command $seedURL -Replace;Feature-Key Enter
        $seedPage=MW-Page background-seed-work
        $null=MW-Profile $seedPage background-seed-work
        Feature-Key ControlW
        MW-BackgroundOriginal middle
        $backgroundRelease=Join-Path $temp 'background-retry-ready';$backgroundReleaseCreated=$false
        Feature-Require (!(Test-Path -LiteralPath $backgroundRelease)) 'The disposable background retry gate already exists.'
        try {
        foreach($route in @(
            @{owner='primary';role='background-primary';link='Background same-profile link';middle=$false;profile='personal'},
            @{owner='middle';role='background-child';link='Background same-profile link';middle=$true;profile='work'},
            @{owner='primary';role='background-assigned';link='Background assigned-profile link';middle=$true;profile='work'})) {
            Feature-Require (MW-Activate $mw.owners[$route.owner]) 'Supported background coverage requires its exact requesting owner.';$featureOwner=$mw.owners[$route.owner]
            MW-BackgroundOriginal $route.owner
            $source=Feature-Retained $pages[$route.owner]
            $null=MW-RevealSettledDigest
            $before=Saved-Workspace;$beforeSources=@((MW-State).sources)
            $beforeSelection=MW-BackgroundSelections $before
            $beforeDocument=MW-ReadOnly $source 'Multiwindow document state'
            $link=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($source.viewport)) $route.link ([Windows.Automation.ControlType]::Hyperlink)
            Feature-Require ($link -and $link.Current.IsEnabled -and !$link.Current.IsOffscreen -and $link.Current.ProcessId -eq $featurePid) 'A supported background hyperlink is unavailable.'
            $linkId=$link.GetRuntimeId()-join ',';$bounds=$link.Current.BoundingRectangle
            Feature-Require (!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4) 'The exact background hyperlink has no stable target.'
            $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
            [AvenPinnedInput]::BackgroundClickPage($featureOwner,$featurePid,$source.viewport,$x,$y,$route.middle,[Func[bool]]{
                $now=Feature-Page
                $now -and $now.token -ceq $source.token -and $now.id -ceq $source.id -and $now.viewport -eq $source.viewport -and
                    ($link.GetRuntimeId()-join ',') -ceq $linkId -and $link.Current.BoundingRectangle.Equals($bounds)
            })
            $issued=Wait-For 'one real HTTP background document in the expected browser profile' {
                $matchedItems=@((MW-State).sources|Where-Object {$_.role -ceq $route.role})
                Feature-Require ($matchedItems.Count -le $(if($route.role -ceq 'background-assigned'){5}else{1})) 'The background request exceeded its separate finite failure/attempt bound.'
                if($matchedItems.Count -ge 1){$matchedItems[0]}
            }
            Feature-Require ($issued.cookie -ceq $route.profile -and
                [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner) 'Background navigation used the wrong context or activated another window.'
            if($route.role -ceq 'background-assigned') {Feature-Require ($issued.host -ceq $assignedBase.Uri.Authority) 'The assigned-profile request lost its localhost destination.'}
            $after=Saved-Workspace
            $added=@($after.spaces.tabs|Where-Object {$_.id -cnotin @($before.spaces.tabs.id)})
            Feature-Require ($added.Count -eq 1 -and !$added[0].pinned -and
                (Feature-JsonEqual (MW-BackgroundSelections $after) $beforeSelection)) 'Background creation selected a tab/Space/owner or did not append exactly one ordinary row.'
            $expectedProfile=$script:seed.spaces.($route.profile).profileID
            $actualProfile=if($added[0].profileID){$added[0].profileID}else{@($after.spaces|Where-Object {$_.tabs.id -ccontains $added[0].id})[0].profileID}
            Feature-Require ($actualProfile -ceq $expectedProfile) 'The background row did not retain the resolved browser profile.'
            foreach($old in @($before.spaces.tabs)) {
                $retained=@($after.spaces.tabs|Where-Object {$_.id -ceq $old.id})
                Feature-Require ($retained.Count -eq 1 -and (Feature-JsonEqual $retained[0] $old)) 'Background creation changed an existing tab, visit or binding.'
            }
            $null=Feature-Retained $source
            Feature-Require ((MW-ReadOnly $source 'Multiwindow document state') -ceq $beforeDocument) 'Background navigation changed the visible source token/draft/history.'
            Feature-Require ((Feature-JsonEqual @((MW-State).sources|Where-Object {$_.role -cne $route.role}) $beforeSources)) 'Background creation reloaded another document.'
            $failedAttempts=0
            if($route.role -ceq 'background-assigned') {
                # Deliberate selection of the failed pending row is also an explicit reselect
                # retry; the gate keeps it failed so the following Reload has a real error to recover.
                Feature-Key ControlL;$command=Feature-Command;Feature-Type $command $added[0].title -Replace
                Feature-Click (Wait-For 'the assigned pending existing-tab command result' {Feature-One ($added[0].title+', Switch to Tab') $featureButton})
                $settled=@{count=0;same=0}
                Wait-For 'the selected assigned request has failed, stopped loading and has no automatic retry loop' {
                    $attempts=@((MW-State).sources|Where-Object {$_.role -ceq $route.role})
                    Feature-Require ($attempts.Count -le 5 -and @($attempts|Where-Object {$_.cookie -cne 'work' -or $_.response -cne 'dropped'}).Count -eq 0) 'The failed assigned navigation used the wrong profile or unexpectedly committed.'
                    $pending=@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $added[0].id})
                    $reload=Feature-One 'Reload' $featureButton
                    if($attempts.Count -eq $settled.count){$settled.same++}else{$settled.count=$attempts.Count;$settled.same=0}
                    $reload -and $reload.Current.IsEnabled -and !(Feature-One 'Stop' $featureButton) -and
                        $pending.Count -eq 1 -and $pending[0].pendingWebNavigation -eq $true -and $settled.same -ge 3
                }|Out-Null
                $failedAttempts=$settled.count
                $release=[IO.File]::Open($backgroundRelease,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
                try {$backgroundReleaseCreated=$true;$release.WriteByte(1)}finally{$release.Dispose()}
                Feature-Button 'Reload'
                $issued=Wait-For 'one real assigned-profile document from the explicit physical Reload retry' {
                    $attempts=@((MW-State).sources|Where-Object {$_.role -ceq $route.role})
                    Feature-Require ($attempts.Count -le $failedAttempts+1) 'One Reload started more than one fresh document request.'
                    if($attempts.Count -eq $failedAttempts+1){$last=$attempts[-1];if($last.response -ceq 'document' -and $last.cookie -ceq 'work'){$last}}
                }
            }
            # This deliberate selection is an inspection, not an automatic focus/selection claim.
            $target=Wait-For 'the saved background row has its actual document title' {
                $row=@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $added[0].id})
                if($row.Count -eq 1 -and $row[0].title -ceq ('Multiwindow '+$route.role)){$row[0]}
            }
            Feature-Key ControlL;$command=Feature-Command;Feature-Type $command $target.title -Replace
            Feature-Click (Wait-For 'the exact background existing-tab command result' {Feature-One ($target.title+', Switch to Tab') $featureButton})
            $loaded=MW-Page -Role $route.role -Value '' -Token $issued.token
            $null=MW-Profile $loaded $route.role
            Feature-Require (@((MW-State).sources|Where-Object {$_.role -ceq $route.role}).Count -eq $failedAttempts+1) 'Selecting the loaded background row fetched it again.'
            $background.scenarios.Add(@{owner=$route.owner;role=$route.role;input=$(if($route.middle){'middle-click'}else{'Ctrl+click'});
                core_id=$added[0].id;token=$issued.token;profile=$actualProfile;first_request_cookie=$issued.cookie;
                source_retained_before_explicit_selection=$true;successful_document_requests=1;failed_attempts_before_physical_reload=$failedAttempts})
            Feature-Key ControlW
            Wait-For 'the inspected empty background tab closes without retiring its source owner' {@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $added[0].id}).Count -eq 0}|Out-Null
            MW-BackgroundOriginal $route.owner
            $pages[$route.owner]=Feature-Retained $source
        }
        } finally {if($backgroundReleaseCreated){Remove-Item -LiteralPath $backgroundRelease -Force}}
        $background.status='browser_ctrl_middle_background_primary_child_assigned_profile_verified_context_menu_pending'
        $mw.checks.Add('real-background-primary-child-HTTP-profile-first-request-source-retention-and-deliberate-document-reuse')
        $mw.pending.Add('Native context-menu background entry and complete background/toast accessibility matrix remain unverified.')
    }

    $mw.phase='recent_tabs';$feature.phase='multiwindow-recent-tabs'
    $recent=[ordered]@{status='checking';owners=[Collections.Generic.List[object]]::new()};$mw.recent_tabs=$recent
    $null=Browser-Identity
    $recentCode='import json,runpy,sys;m=runpy.run_path(sys.argv[1]);print(json.dumps({"core":m["cross_owner_core_pair"](sys.argv[2],sys.argv[3],recent_tabs=True),"ui":m["cross_owner_core_pair"](sys.argv[4],sys.argv[5],recent_ui=True)}))'
    $recentOutput=@(& $Python -I -B -c $recentCode (Join-Path $PSScriptRoot 'pinned_child_fixture.py') $corePath $coreDigest (Join-Path $stage 'AvenWinUI.dll') $report.stage_before.binaries.'AvenWinUI.dll')
    Feature-Require ($LASTEXITCODE -eq 0 -and $recentOutput.Count -eq 1) 'The exact file-only Recent capability check failed.'
    $recent.capability=$recentOutput[0]|ConvertFrom-Json
    if(!$recent.capability.core.complete -or !$recent.capability.ui.complete) {
        Feature-Require (@($recent.capability.core.missing).Count+@($recent.capability.ui.missing).Count -gt 0) 'Recent capability refusal is not an explicit missing optional export.'
        $recent.status='unavailable_missing_optional_scoped_recent_capability'
        $mw.pending.Add('Recent browser coverage is unavailable on this older optional Core/UI pairing.')
    } else {
        function MW-RecentPanel {
            $lists=@{};foreach($root in Feature-Roots) {
                foreach($list in $root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) 'Recent Tabs choices'))) {
                    if($list.Current.ProcessId -eq $featurePid -and !$list.Current.IsOffscreen){$lists[$list.GetRuntimeId()-join ',']=$list}
                }
            }
            if($lists.Count -ne 1){return}
            $list=@($lists.Values)[0];$rows=@($list.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton))|Where-Object {$_.Current.ProcessId -eq $featurePid -and !$_.Current.IsOffscreen})
            $focus=Feature-Focus
            if(!$rows.Count -or !$focus){return}
            $selected=@($rows|Where-Object {$_.Current.ItemStatus -ceq 'Selected'})
            if($selected.Count -ne 1 -or ($selected[0].GetRuntimeId()-join ',') -cne $focus.id){return}
            [pscustomobject]@{rows=$rows;names=@($rows|ForEach-Object {$_.Current.Name});focus=$focus;selected=$selected[0].Current.Name}
        }
        foreach($role in @('primary','middle')) {
            Feature-Require (MW-Activate $mw.owners[$role]) 'Recent requires its exact registered regular owner.';$featureOwner=$mw.owners[$role]
            $original=Feature-Retained $pages[$role]
            Feature-Click $original.field $original.viewport
            Feature-Type $original.field 'r' -Replace
            $original=MW-Page -Role $role -Value 'r' -Token $original.token;$pages[$role]=$original
            $digest=MW-RevealSettledDigest;$before=Saved-Workspace;$requests=MW-State
            $sourceSelection=if($role -ceq 'primary'){@($before.spaces|Where-Object {$_.id -ceq $before.selectedSpaceID})[0].selectedTabID}else{
                $record=@($before.regularWindowStates|Where-Object {$_.id -ceq $savedIds[$role]})[0]
                $pairs=@($record.selections);for($index=0;$index -lt $pairs.Count;$index+=2){if($pairs[$index] -ceq $record.spaceID){$pairs[$index+1]}}
            }
            $sourceSpace=@($before.spaces|Where-Object {$_.tabs.id -ccontains $sourceSelection})
            $sourceRow=@($sourceSpace.tabs|Where-Object {$_.id -ceq $sourceSelection})
            Feature-Require ($sourceSpace.Count -eq 1 -and $sourceRow.Count -eq 1) 'Recent source identity is not one current scoped Core row.'
            $title=if($sourceRow[0].customTitle){$sourceRow[0].customTitle}else{$sourceRow[0].title};$sourceName=$title+', '+$sourceSpace[0].name
            try {
                $focus=Feature-Focus
                [AvenPinnedInput]::BeginRecentTabs($featureOwner,$featurePid,$focus.native,$false,[Func[bool]]{(MW-Owner $featureOwner) -and (Feature-Focus).id -ceq $original.id})
                $first=Wait-For 'actual held Recent rows with exact native and AX focus' {MW-RecentPanel}
                Feature-Require ((Saved-Workspace -Digest) -ceq $digest) 'Holding Recent changed saved selections or visits.'
                [AvenPinnedInput]::AdvanceRecentTabs($featureOwner,$featurePid,$first.focus.front,$first.focus.native,$true,[Func[bool]]{[bool](MW-RecentPanel)})
                $reverse=Wait-For 'reverse Recent returns highlight to the original row without selecting it' {$p=MW-RecentPanel;if($p -and $p.selected -ceq $sourceName){$p}}
                Feature-Require ((Feature-JsonEqual $first.names $reverse.names) -and (Saved-Workspace -Digest) -ceq $digest) 'Advancing reordered held membership or saved selection.'
                [AvenPinnedInput]::CancelRecentTabs($featureOwner,$featurePid,$reverse.focus.front,$reverse.focus.native,[Func[bool]]{[bool](MW-RecentPanel)})
            } finally {[AvenPinnedInput]::ReleaseRecentTabsControl()}
            Wait-For 'Escape closes Recent and restores the same owned source Edit' {$f=Feature-Focus;$f -and $f.id -ceq $original.id -and !(MW-RecentPanel)}|Out-Null
            $null=Feature-Retained $original
            Feature-Require ((Saved-Workspace -Digest) -ceq $digest -and (Feature-JsonEqual (MW-State) $requests)) 'Recent cancel changed workspace bytes or issued another document request.'
            $focus=Feature-Focus
            try {
                [AvenPinnedInput]::BeginRecentTabs($featureOwner,$featurePid,$focus.native,$false,[Func[bool]]{(Feature-Focus).id -ceq $original.id})
                $held=Wait-For 'the actual release-commit panel' {MW-RecentPanel}
                [AvenPinnedInput]::AdvanceRecentTabs($featureOwner,$featurePid,$held.focus.front,$held.focus.native,$true,[Func[bool]]{[bool](MW-RecentPanel)})
                Wait-For 'release will commit the original live row' {$p=MW-RecentPanel;$p -and $p.selected -ceq $sourceName}|Out-Null
            } finally {[AvenPinnedInput]::ReleaseRecentTabsControl()}
            Wait-For 'modifier release commits and returns exact source focus' {$f=Feature-Focus;$f -and $f.id -ceq $original.id -and !(MW-RecentPanel)}|Out-Null
            $original=Feature-Retained $original
            Feature-Require (Feature-JsonEqual (MW-State) $requests) 'Recent release fetched an already loaded document.'
            # A fresh held scene tests actual row activation before Control release.
            try {
                $focus=Feature-Focus
                [AvenPinnedInput]::BeginRecentTabs($featureOwner,$featurePid,$focus.native,$false,[Func[bool]]{(Feature-Focus).id -ceq $original.id})
                $panel=Wait-For 'the second actual Recent panel' {MW-RecentPanel}
                $target=@($panel.rows|Where-Object {$_.Current.Name -ceq $sourceName})
                Feature-Require ($target.Count -eq 1) 'The exact source row is missing or ambiguous in Recent.'
                $bounds=$target[0].Current.BoundingRectangle;$runtime=$target[0].GetRuntimeId()-join ','
                Feature-Require (!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4) 'Recent row has no physical target.'
                $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
                $popup=[AvenPinnedInput]::GetAncestor([AvenPinnedInput]::PhysicalHitWindow($x,$y),2)
                [AvenPinnedInput]::ClickRecentRow($featureOwner,$featurePid,$popup,$panel.focus.native,$x,$y,[Func[bool]]{($target[0].GetRuntimeId()-join ',') -ceq $runtime -and $target[0].Current.BoundingRectangle.Equals($bounds) -and [bool](MW-RecentPanel)})
            } finally {[AvenPinnedInput]::ReleaseRecentTabsControl()}
            Wait-For 'row activation returns to the exact existing source document without a refetch' {$f=Feature-Focus;$f -and $f.id -ceq $original.id -and !(MW-RecentPanel)}|Out-Null
            $null=Feature-Retained $original
            Feature-Require (Feature-JsonEqual (MW-State) $requests) 'Recent selection fetched an already loaded document.'
            $recent.owners.Add(@{role=$role;owner=$featureOwner.ToInt64();source_id=$sourceSelection;token=$original.token;cancel_preserved_workspace_bytes=$true;visible_held_order_stable=$true;physical_row_click=$true;existing_document_reused=$true})
            Feature-Key ControlA;Feature-Key Backspace $original.id
            $pages[$role]=MW-Page -Role $role -Value '' -Token $original.token
        }
        $recent.status='browser_primary_full_child_held_reverse_escape_and_physical_row_reuse_verified'
        $mw.pending.Add('Recent cross-Space/profile, close approval/veto/save retry, IME, remapped chords and accessibility delivery need their remaining native matrix.')
    }

    $mw.phase='native_split';$feature.phase='multiwindow-native-split'
    $split=[ordered]@{status='checking_required_capability';owners=[Collections.Generic.List[object]]::new()};$mw.native_split=$split
    $splitCode='import json,runpy,sys;m=runpy.run_path(sys.argv[1]);print(json.dumps({"core":m["cross_owner_core_pair"](sys.argv[2],sys.argv[3],split_actions=True),"ui":m["cross_owner_core_pair"](sys.argv[4],sys.argv[5],split_ui=True)}))'
    $splitOutput=@(& $Python -I -B -c $splitCode (Join-Path $PSScriptRoot 'pinned_child_fixture.py') $corePath $coreDigest (Join-Path $stage 'AvenWinUI.dll') $report.stage_before.binaries.'AvenWinUI.dll')
    Feature-Require ($LASTEXITCODE -eq 0 -and $splitOutput.Count -eq 1) 'The fixed file-only Split capability inspection failed.'
    $split.capability=$splitOutput[0]|ConvertFrom-Json
    Feature-Require ($split.capability.core.complete -and $split.capability.ui.complete) 'Native Split phase REQUIRES the complete scoped Core and WinUI Split capability; this build cannot pass by skipping it.'
    Feature-Require ([bool]$CaptureHelper) 'Native Split requires the existing owned WGC helper for reviewable screenshots.'

    function MW-SplitSelected($State,[string]$Tab) {
        if($splitOwnerRole -ceq 'primary'){@($State.spaces|Where-Object {$_.id -ceq $splitSpace.id})[0].selectedTabID -ceq $Tab}
        else {MW-Selection -State $State -SavedId $savedIds[$splitOwnerRole] -Space $splitSpace.id -Tab $Tab}
    }
    function MW-SplitGroup([int]$Count) {
        $state=Saved-Workspace;$space=@($state.spaces|Where-Object {$_.id -ceq $splitSpace.id})[0]
        $groups=@($space.splits|Where-Object {$_.tabIDs -ccontains $splitSourceId})
        Feature-Require ($groups.Count -le 1) 'The exact source belongs to duplicate saved Split groups.'
        if($Count -eq 0){return $groups.Count -eq 0}
        if($groups.Count -eq 1 -and @($groups[0].tabIDs).Count -eq $Count){$groups[0]}
    }
    function MW-SplitPage([string]$Role) {
        $issued=@((MW-State).sources|Where-Object {$_.role -ceq $Role})
        Feature-Require ($issued.Count -le 1) 'A Split pane reloaded or cloned its controlled document.'
        if($issued.Count -ne 1){return}
        $found=@(foreach($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
            if([AvenPinnedInput]::GetParent($viewport) -ne $featureOwner -or [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1'){continue}
            $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
            $field=Find-Named $root ('Feature draft '+$Role) $featureEdit
            $marker=Find-Named $root ('Feature document '+$issued[0].token) ([Windows.Automation.ControlType]::Text)
            if(!$field -or !$marker -or $field.Current.ProcessId -ne $featurePid -or $field.Current.IsOffscreen -or $marker.Current.IsOffscreen){continue}
            $box=$field.Current.BoundingRectangle
            if($box.IsEmpty -or $box.Width -lt 4 -or $box.Height -lt 4 -or
                [AvenPinnedInput]::PageHit($featureOwner,$featurePid,[int]($box.Left+$box.Width/2),[int]($box.Top+$box.Height/2)) -ne $viewport){continue}
            [pscustomobject]@{token=$issued[0].token;viewport=$viewport;field=$field;id=($field.GetRuntimeId()-join ',');value=(Field-Value $field)}
        })
        Feature-Require ($found.Count -le 1) 'The Split document has ambiguous live native endpoints.'
        if($found.Count -eq 1){$found[0]}
    }
    function MW-SplitCurrent($Pane) {
        if($Pane.role -clike 'split-*'){MW-SplitPage $Pane.role}else{Feature-Page}
    }
    function MW-SplitDocument($Pane) {
        $suffix=if($Pane.role -clike 'split-*'){' '+$Pane.role}else{''}
        (MW-ReadOnly $Pane.page ('Multiwindow document state'+$suffix))|ConvertFrom-Json
    }
    function MW-SplitRetained($Panes) {
        $count=@($Panes).Count;$group=MW-SplitGroup $count;$expected=@($Panes|ForEach-Object {$_.tab})
        Feature-Require ($group -and @($group.tabIDs|Sort-Object -Unique).Count -eq $expected.Count -and
            @($expected|Where-Object {@($group.tabIDs) -cnotcontains $_}).Count -eq 0) 'The saved Split membership differs from the exact retained document IDs.'
        $selected=$false;$selectionState=Saved-Workspace
        foreach($id in $expected){if(MW-SplitSelected $selectionState $id){$selected=$true}}
        Feature-Require $selected 'The invoking owner has no selected surviving pane in its exact saved group.'
        foreach($pane in $Panes) {
            $current=Wait-For 'the same live Split document and accessible field after the UI operation' {MW-SplitCurrent $pane}
            Feature-Require ($current.token -ceq $pane.page.token -and $current.id -ceq $pane.page.id -and
                $current.viewport -eq $pane.page.viewport -and $current.value -ceq $pane.page.value -and
                (Feature-JsonEqual (MW-SplitDocument $pane) $pane.document)) 'A Split action replaced a live document, history, draft or native endpoint.'
        }
        Feature-Require (Feature-JsonEqual @((MW-State).sources) $splitRequests) 'A layout, move, detach, rejoin or close unexpectedly requested another document.'
        $state=Saved-Workspace
        $beforeOwners=@($splitOwnerState.regularWindowStates|Where-Object {$splitOwnerRole -ceq 'primary' -or $_.id -cne $savedIds[$splitOwnerRole]})
        $afterOwners=@($state.regularWindowStates|Where-Object {$splitOwnerRole -ceq 'primary' -or $_.id -cne $savedIds[$splitOwnerRole]})
        Feature-Require (MW-LayoutEqual $beforeOwners $afterOwners) 'A Split action changed another regular owner selection or frame.'
        Feature-Require ($state.selectedSpaceID -ceq $splitOwnerState.selectedSpaceID) 'Split changed the primary selected Space.'
        foreach($priorSpace in $splitOwnerState.spaces) {
            if($splitOwnerRole -ceq 'primary' -and $priorSpace.id -ceq $splitSpace.id){continue}
            $currentSpace=@($state.spaces|Where-Object {$_.id -ceq $priorSpace.id})
            Feature-Require ($currentSpace.Count -eq 1 -and $currentSpace[0].selectedTabID -ceq $priorSpace.selectedTabID) 'Split changed another saved primary Space selection.'
        }
        Feature-Require (Feature-JsonEqual ((MW-ReadOnly $pages.middle 'Multiwindow document state')|ConvertFrom-Json) $splitThirdDocument) 'Split changed the untouched third owner document/history/draft.'
    }
    function MW-SplitCloseDelta($Before,$After,[string]$Closed) {
        $beforeTabs=@($Before.spaces.tabs);$afterTabs=@($After.spaces.tabs)
        $ordinaryBefore=@($beforeTabs|Where-Object {!$_.pinned})
        $ordinaryAfter=@($afterTabs|Where-Object {!$_.pinned})
        if(@($ordinaryBefore|Where-Object {$_.id -ceq $Closed}).Count -ne 1){return $false}
        $expected=@($ordinaryBefore.id|Where-Object {$_ -cne $Closed}|Sort-Object)
        $actual=@($ordinaryAfter.id|Sort-Object)
        if(!(Feature-JsonEqual $expected $actual) -or $afterTabs.Count -ne $beforeTabs.Count-1){return $false}
        foreach($prior in $beforeTabs) {
            if($prior.id -ceq $Closed){continue}
            $current=@($afterTabs|Where-Object {$_.id -ceq $prior.id})
            # Core finishClosing changes group/Space selection/archive, not surviving tab fields.
            if($current.Count -ne 1 -or !(Feature-JsonEqual $prior $current[0])){return $false}
        }
        $true
    }
    function MW-SplitSelect($Pane) {
        if(MW-SplitSelected (Saved-Workspace) $Pane.tab) {
            $null=Wait-For 'the already selected exact live Split document' {MW-SplitCurrent $Pane}
            return
        }
        $tab=@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $Pane.tab})[0]
        Feature-Require ([bool]$tab) 'The exact deliberate Split selection lost its saved row.'
        $title=if($tab.customTitle){$tab.customTitle}else{$tab.title}
        Feature-Key ControlL;$command=Feature-Command;Feature-Type $command $title -Replace
        Feature-Click (Wait-For 'the exact existing Split document in the command results' {Feature-One ($title+', Switch to Tab') $featureButton})
        Wait-For 'the deliberate native selection names the exact saved pane' {MW-SplitSelected (Saved-Workspace) $Pane.tab}|Out-Null
        Wait-For 'the existing-tab command closes' {!(Feature-One 'Search or Enter URL' $featureEdit)}|Out-Null
        $null=Wait-For 'the selected existing Split document becomes physically available' {MW-SplitCurrent $Pane}
    }
    function MW-SplitHover($Pane) {
        $page=Wait-For 'the exact live pane before hover' {MW-SplitCurrent $Pane}
        Feature-Click $page.field $page.viewport
        Wait-For 'the clicked pane is selected in the independent saved state' {MW-SplitSelected (Saved-Workspace) $Pane.tab}|Out-Null
        $box=$page.field.Current.BoundingRectangle;$x=[int]($box.Left+$box.Width/3);$y=[int]($box.Top+$box.Height/2)
        Feature-Require ([AvenPinnedInput]::PageHit($featureOwner,$featurePid,$x,$y) -eq $page.viewport) 'The hovered pane lost its exact physical viewport.'
        [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$x,$y,$false)
        Wait-For 'the real native floating Split controls above the hovered pane' {Feature-One 'Split layout and pane actions' $featureButton}
    }
    function MW-SplitLayout($Pane,[string]$Label,[string]$Layout,[int]$Count) {
        Feature-Click (MW-SplitHover $Pane)
        Feature-Click (Wait-For 'the compatible native Split layout choice' {$item=Feature-One $Label $featureMenuItem;if($item -and $item.Current.IsEnabled){$item}})
        Wait-For 'the shared saved Split layout changes through the native menu' {$group=MW-SplitGroup $Count;$group -and $group.layout -ceq $Layout -and (MW-SplitSelected (Saved-Workspace) $Pane.tab)}|Out-Null
    }
    function MW-SplitRow($Pane) {
        $state=Saved-Workspace;$space=@($state.spaces|Where-Object {$_.id -ceq $splitSpace.id})[0]
        $tab=@($space.tabs|Where-Object {$_.id -ceq $Pane.tab})[0]
        $title=if($tab.customTitle){$tab.customTitle}else{$tab.title}
        $group=@($space.splits|Where-Object {$_.tabIDs -ccontains $Pane.tab})
        if($group.Count -eq 1) {
            $position=0;for($index=0;$index -lt @($group[0].tabIDs).Count;$index++){if($group[0].tabIDs[$index] -ceq $Pane.tab){$position=$index+1}}
            Feature-Require ($position -gt 0) 'The Core group lost its exact pane index.'
            $title='Split pane '+$title+', pane '+$position+' of '+@($group[0].tabIDs).Count
        }
        $root=[Windows.Automation.AutomationElement]::FromHandle($featureOwner)
        $matchedItems=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $title),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton)))|Where-Object {$_.Current.ProcessId -eq $featurePid})
        Feature-Require ($matchedItems.Count -le 1) 'The exact saved Split row has ambiguous accessible identities.'
        if($matchedItems.Count -eq 1){$matchedItems[0]}
    }
    function MW-SplitRowMenu($Pane) {
        $reveal=Feature-One 'Scroll to Selected Tab' $featureButton;if($reveal){Feature-Click $reveal}
        $row=Wait-For 'the exact pane or ordinary tab row for keyboard context menu' {MW-SplitRow $Pane}
        $id=$row.GetRuntimeId()-join ','
        Feature-Button 'Aven Menu';Feature-Key Escape
        $reached=$false
        for($step=0;$step -lt 96;$step++) {
            Feature-Key Tab;$focus=Feature-Focus
            if($focus -and $focus.id -ceq $id){$reached=$true;break}
        }
        Feature-Require $reached 'Normal bounded Tab navigation did not reach the exact current Split row.'
        Feature-Key ContextMenu $id
    }
    function MW-SplitAdd([string]$Letter,[int]$Count) {
        $before=Saved-Workspace;$beforeSources=@((MW-State).sources);$role='split-'+$splitSpaceKey+'-'+$Letter
        Feature-Menu ('Add a Tab to Split View'+[char]0x2026)
        $command=Feature-Command;Feature-Type $command ($script:seed.origin+'/feature-page?multi='+$role) -Replace
        Feature-Key Enter ($command.GetRuntimeId()-join ',')
        $page=Wait-For 'one real newly submitted Split document' {MW-SplitPage $role}
        $after=Wait-For 'one saved ordinary pane and exact expanded group' {
            $state=Saved-Workspace;$added=@($state.spaces.tabs|Where-Object {@($before.spaces.tabs.id) -cnotcontains $_.id})
            $group=MW-SplitGroup $Count
            if($added.Count -eq 1 -and $group -and $group.tabIDs -ccontains $added[0].id -and (MW-SplitSelected $state $added[0].id)){$state}
        }
        $tab=@($after.spaces.tabs|Where-Object {@($before.spaces.tabs.id) -cnotcontains $_.id})[0]
        Feature-Require (!$tab.pinned -and !$tab.essential -and !$tab.folderID -and !$tab.profileID -and $tab.url -ceq ($script:seed.origin+'/feature-page?multi='+$role)) 'Split submission copied placement or persisted the wrong destination.'
        Feature-Require (Feature-JsonEqual @((MW-State).sources|Where-Object {$_.role -cne $role}) $beforeSources) 'Adding a Split pane requested another existing or unrelated document.'
        $request=@((MW-State).sources|Where-Object {$_.role -ceq $role})[0]
        $profileState=(MW-ReadOnly $page ('Multiwindow profile state '+$role))|ConvertFrom-Json
        Feature-Require ($request.cookie -ceq $splitSpaceKey -and $profileState.token -ceq $page.token -and
            $profileState.cookie -ceq $splitSpaceKey -and $profileState.storage -ceq $splitSpaceKey) 'The added pane made its first request in the wrong inherited profile.'
        Feature-Click $page.field $page.viewport;Feature-Type $page.field ('protected-'+$role)
        $history=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($page.viewport)) ('Advance split history '+$role) $featureButton
        Feature-Click $history $page.viewport
        $page=Wait-For 'the actual protected Split draft' {$p=MW-SplitPage $role;if($p -and $p.value -ceq ('protected-'+$role)){$p}}
        $pane=[pscustomobject]@{role=$role;tab=$tab.id;page=$page;document=$null}
        $pane.document=MW-SplitDocument $pane
        Feature-Require ($pane.document.history_state.step -eq 1 -and $pane.document.draft -ceq $page.value -and
            (MW-ReadOnly $page ('Feature trusted input '+$role)) -ceq $page.value) 'The trusted pane history/draft witness did not advance.'
        $pane
    }

    $featureOwner=$mw.owners.middle;Feature-Require (MW-Activate $featureOwner) 'Could not protect the untouched third owner.'
    $splitThirdOriginal=$pages.middle.value
    Feature-Click $pages.middle.field $pages.middle.viewport;Feature-Type $pages.middle.field 'split-other-owner' -Replace
    $pages.middle=MW-Page -Role middle -Value 'split-other-owner' -Token $pages.middle.token
    $splitThirdDocument=(MW-ReadOnly $pages.middle 'Multiwindow document state')|ConvertFrom-Json
    foreach($splitOwnerRole in @('primary','last')) {
        $featureOwner=$mw.owners[$splitOwnerRole];Feature-Require (MW-Activate $featureOwner) 'Could not activate the exact Split owner.'
        $splitSpaceKey=if($splitOwnerRole -ceq 'primary'){'personal'}else{'work'};$splitSpace=$script:seed.spaces.$splitSpaceKey
        $original=Feature-Retained $pages[$splitOwnerRole];$originalValue=$original.value
        $before=Saved-Workspace
        $splitSourceId=if($splitOwnerRole -ceq 'primary'){@($before.spaces|Where-Object {$_.id -ceq $splitSpace.id})[0].selectedTabID}else{$tabIds[$splitOwnerRole]}
        Feature-Require (MW-SplitGroup 0) 'The original source already belongs to an unexpected Split.'
        Feature-Click $original.field $original.viewport;Feature-Type $original.field ('protected-source-'+$splitOwnerRole) -Replace
        $original=MW-Page -Role $splitOwnerRole -Value ('protected-source-'+$splitOwnerRole) -Token $original.token
        Feature-Require ((Feature-DomWitness $original).trusted_input -ceq $original.value) 'The source draft was not produced by trusted focused input.'
        $source=[pscustomobject]@{role=$splitOwnerRole;tab=$splitSourceId;page=$original;document=$null};$source.document=MW-SplitDocument $source
        $null=MW-RevealSettledDigest;$splitOwnerState=Saved-Workspace
        $record=[ordered]@{role=$splitOwnerRole;owner=$featureOwner.ToInt64();source=$splitSourceId;checks=[Collections.Generic.List[string]]::new()};$split.owners.Add($record)
        $a=MW-SplitAdd a 2;$splitRequests=@((MW-State).sources)
        MW-SplitRetained @($source,$a)
        MW-SplitLayout -Pane $a -Label Stacked -Layout stacked -Count 2;MW-SplitRetained @($source,$a)
        MW-SplitLayout -Pane $a -Label 'Side by Side' -Layout sideBySide -Count 2;MW-SplitRetained @($source,$a)
        $null=MW-SplitHover $a;Feature-Capture ('native-split-'+$splitOwnerRole+'-two-toolbar')
        $b=MW-SplitAdd b 3;$splitRequests=@((MW-State).sources)
        MW-SplitLayout -Pane $b -Label 'Tall Tile on Left' -Layout leadingColumn -Count 3;MW-SplitRetained @($source,$a,$b)
        MW-SplitLayout -Pane $b -Label 'Three Columns' -Layout columns -Count 3
        $c=MW-SplitAdd c 4;$splitRequests=@((MW-State).sources)
        Feature-Require ((MW-SplitGroup 4).layout -ceq 'grid') 'Four panes did not use the shared grid layout.'
        $ids=@((MW-SplitGroup 4).tabIDs)
        Feature-Require (@($ids|Sort-Object -Unique).Count -eq 4 -and @($source.tab,$a.tab,$b.tab,$c.tab|Where-Object {$ids -cnotcontains $_}).Count -eq 0) 'The four-pane group lost an exact saved identity.'
        $null=MW-SplitHover $c;Feature-Capture ('native-split-'+$splitOwnerRole+'-four-toolbar')
        Feature-Require ($ids[3] -ceq $c.tab -and (MW-SplitSelected (Saved-Workspace) $c.tab)) 'Move Left requires selected C in the established grid lower-right slot.'
        $leftOrder=@($ids[0],$ids[1],$ids[3],$ids[2])
        Feature-Click (MW-SplitHover $c);Feature-Click (Wait-For 'the selected lower-right pane can move left' {Feature-One 'Move Selected Pane Left' $featureMenuItem})
        Wait-For 'Move Left swaps only grid slots two and three and preserves selected C' {$g=MW-SplitGroup 4;$g -and $g.layout -ceq 'grid' -and (Feature-JsonEqual @($g.tabIDs) $leftOrder) -and (MW-SplitSelected (Saved-Workspace) $c.tab)}|Out-Null
        MW-SplitRetained @($source,$a,$b,$c)
        MW-SplitRowMenu $c;$null=Wait-For 'the actual keyboard row menu' {Feature-One 'Rotate Splits Clockwise' $featureMenuItem}
        $cancelDigest=MW-RevealSettledDigest;Feature-Key Escape
        Feature-Require ((Saved-Workspace -Digest) -ceq $cancelDigest) 'Cancelling a Split context menu wrote workspace state.'
        MW-SplitRowMenu $c;$null=Wait-For 'the reopened keyboard Split row menu' {Feature-One 'Rotate Splits Clockwise' $featureMenuItem}
        $rotate=$false
        for($step=0;$step -lt 18;$step++) {
            Feature-Require ([bool](Feature-One 'Rotate Splits Clockwise' $featureMenuItem)) 'The exact Split keyboard menu disappeared during traversal.'
            $focus=Feature-Focus
            if($focus -and $focus.item.Current.Name -ceq 'Rotate Splits Clockwise' -and $focus.item.Current.ControlType -eq $featureMenuItem){$rotate=$true;break}
            Feature-Key Down
        }
        Feature-Require $rotate 'Bounded native menu traversal did not reach Rotate.'
        $ids=@((MW-SplitGroup 4).tabIDs)
        $clockwiseOrder=@($ids[2],$ids[0],$ids[3],$ids[1])
        Feature-Key Enter $focus.id
        Wait-For 'clockwise rotation uses the exact immediate grid permutation and preserves selected C' {$g=MW-SplitGroup 4;$g -and $g.layout -ceq 'grid' -and (Feature-JsonEqual @($g.tabIDs) $clockwiseOrder) -and (MW-SplitSelected (Saved-Workspace) $c.tab)}|Out-Null
        MW-SplitRetained @($source,$a,$b,$c)
        $null=MW-SplitHover $c;Feature-Button 'Unsplit Tile'
        Wait-For 'Unsplit retains the ordinary tab outside the remaining group' {$g=MW-SplitGroup 3;$g -and $g.tabIDs -cnotcontains $c.tab -and @((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $c.tab}).Count -eq 1}|Out-Null
        MW-SplitSelect $c
        Feature-Require (Feature-JsonEqual (MW-SplitDocument $c) $c.document) 'Unsplit replaced the detached document or draft/history.'
        MW-SplitSelect $a
        MW-SplitRowMenu $c;Feature-Click (Wait-For 'the detached existing tab can join the current group' {Feature-One 'Open in Split View' $featureMenuItem})
        Wait-For 'the same detached tab rejoins without allocating a copy' {$g=MW-SplitGroup 4;$g -and $g.tabIDs -ccontains $c.tab -and @((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $c.tab}).Count -eq 1}|Out-Null
        MW-SplitRetained @($source,$a,$b,$c)
        $null=MW-SplitHover $b;$null=MW-RevealSettledDigest
        $veto=@{digest=(Saved-Workspace -Digest);state=(Saved-Workspace);group=(MW-SplitGroup 4)}
        $unloadPattern='/event/feature/'+$b.page.token+'/beforeunload/*'
        $unloads=@((Fixture-State).events|Where-Object {$_ -clike $unloadPattern}).Count
        Feature-Button 'Close Tile';Feature-UnloadDecision Cancel
        Wait-For 'the exact protected pane emitted its real beforeunload event' {@((Fixture-State).events|Where-Object {$_ -clike $unloadPattern}).Count -eq $unloads+1}|Out-Null
        Wait-For 'Close Tile veto returns to the same enabled owner' {[AvenPinnedInput]::IsWindowEnabled($featureOwner)}|Out-Null
        Feature-Require ((Saved-Workspace -Digest) -ceq $veto.digest -and (Feature-JsonEqual (Saved-Workspace) $veto.state) -and
            (Feature-JsonEqual (MW-SplitGroup 4) $veto.group)) 'Close Tile veto changed group, selection or saved bytes.'
        MW-SplitRetained @($source,$a,$b,$c)
        $null=MW-SplitHover $b
        $null=MW-RevealSettledDigest;$approvalBefore=Saved-Workspace
        $approvalGroup=MW-SplitGroup 4
        $approvalSurvivors=@($approvalGroup.tabIDs|Where-Object {$_ -cne $b.tab})
        Feature-Require ($approvalSurvivors.Count -eq 3 -and (MW-SplitSelected $approvalBefore $b.tab)) 'Approval needs the exact selected target and three saved survivors.'
        Feature-Button 'Close Tile'
        Feature-UnloadDecision Leave
        Wait-For 'explicit Close Tile retry reaches that same document before approval' {@((Fixture-State).events|Where-Object {$_ -clike $unloadPattern}).Count -eq $unloads+2}|Out-Null
        Wait-For 'approval removes exactly B globally and retains every other tab record' {
            $after=Saved-Workspace;$g=MW-SplitGroup 3
            $g -and (Feature-JsonEqual @($g.tabIDs) $approvalSurvivors) -and
                (MW-SplitSelected $after $approvalSurvivors[0]) -and (MW-SplitCloseDelta -Before $approvalBefore -After $after -Closed $b.tab)
        }|Out-Null
        Feature-Require (!(MW-SplitPage $b.role)) 'The approved closed pane is still exposed as a live document.'
        MW-SplitRetained @($source,$a,$c)
        MW-SplitRowMenu $a;Feature-Click (Wait-For 'the native group can dissolve' {Feature-One 'Unsplit All' $featureMenuItem})
        Wait-For 'Unsplit All removes the group without removing its survivors' {MW-SplitGroup 0}|Out-Null
        foreach($pane in @($a,$c)) {
            MW-SplitSelect $pane
            Feature-Require (Feature-JsonEqual (MW-SplitDocument $pane) $pane.document) 'Dissolving the group replaced a hidden survivor.'
            $page=MW-SplitCurrent $pane;Feature-Click $page.field $page.viewport;Feature-Key ControlA $page.id;Feature-Key Backspace $page.id
            Wait-For 'only the known disposable pane draft clears before ordinary cleanup' {(MW-SplitCurrent $pane).value -ceq ''}|Out-Null
            Feature-Key ControlW $page.id
            Wait-For 'the exact disposable ordinary pane closes' {@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $pane.tab}).Count -eq 0}|Out-Null
        }
        MW-SplitSelect $source;$page=MW-SplitCurrent $source
        Feature-Require ($page.token -ceq $source.page.token -and (Feature-JsonEqual (MW-SplitDocument $source) $source.document)) 'The original live source did not survive the full Split workflow.'
        Feature-Click $page.field $page.viewport;Feature-Key ControlA $page.id;Feature-Key Backspace $page.id
        if($originalValue){Feature-Type $page.field $originalValue}
        $pages[$splitOwnerRole]=MW-Page -Role $splitOwnerRole -Value $originalValue -Token $source.page.token
        $record.checks.Add('native command adds 2/3/4; profile-first-request; layouts; floating move; keyboard menu cancel/rotate; detach/live rejoin; real Close Tile veto/retry; dissolve; exact sibling/third-owner token/history/draft retention')
        $record.status='browser_workflow_verified';$record.closed=$b.tab;$record.retained_source_token=$source.page.token
    }
    $featureOwner=$mw.owners.middle;Feature-Require (MW-Activate $featureOwner) 'Could not restore the untouched third owner draft.'
    $null=Feature-Retained $pages.middle
    Feature-Require (Feature-JsonEqual ((MW-ReadOnly $pages.middle 'Multiwindow document state')|ConvertFrom-Json) $splitThirdDocument) 'The complete Split phase changed the third owner.'
    Feature-Click $pages.middle.field $pages.middle.viewport;Feature-Key ControlA $pages.middle.id;Feature-Key Backspace $pages.middle.id
    if($splitThirdOriginal){Feature-Type $pages.middle.field $splitThirdOriginal}
    $pages.middle=MW-Page -Role middle -Value $splitThirdOriginal -Token $pages.middle.token
    $split.status='browser_primary_full_child_native_split_workflow_verified'
    $mw.pending.Add('Split configured/default shortcut delivery, pane/sidebar drag-drop, animated resizing, save/profile faults, IME, mixed DPI, contrast/motion and full AX matrix remain outside this bounded workflow.')

    $mw.phase='renderer_tab_adoption';$feature.phase='multiwindow-renderer-tab-adoption'
    $adoption=[ordered]@{status='checking';scenarios=[Collections.Generic.List[object]]::new();native_delegate_route='not inferred from physical browser input'}
    $mw.renderer_tab_adoption=$adoption
    $adoptionCode='import json,runpy,sys;print(json.dumps(runpy.run_path(sys.argv[1])["cross_owner_core_pair"](sys.argv[2],sys.argv[3],renderer_tabs=True)))'
    $adoptionOutput=@(& $Python -I -B -c $adoptionCode (Join-Path $PSScriptRoot 'pinned_child_fixture.py') $corePath $coreDigest)
    Feature-Require ($LASTEXITCODE -eq 0 -and $adoptionOutput.Count -eq 1) 'The bounded file-only renderer-tab Core inspection failed.'
    $adoption.capability=$adoptionOutput[0]|ConvertFrom-Json
    Feature-Require ($adoption.capability.sha256 -ceq $coreDigest -and $adoption.capability.complete -is [bool]) 'Renderer-tab Core metadata lost its mapped-module digest.'
    if(!$adoption.capability.complete) {
        Feature-Require (@($adoption.capability.missing).Count -in @(1,2)) 'Only an explicitly missing renderer pair can be unavailable.'
        $adoption.status='unavailable_missing_optional_renderer_pair'
        $mw.pending.Add('Renderer-created tab checks unavailable: verified Core lacks '+($adoption.capability.missing -join ', '))
    } else {
        Feature-Require ($background.status -clike 'browser_*') 'Renderer adoption requires the existing complete background/profile-loading lifecycle.'
        function MW-AdoptionLink($Page,[string]$Name,$Type=([Windows.Automation.ControlType]::Hyperlink)) {
            $link=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($Page.viewport)) $Name $Type
            Feature-Require ($link -and $link.Current.IsEnabled -and
                $link.Current.ProcessId -eq $featurePid) 'The exact renderer-tab hyperlink is unavailable.'
            for($step=0;$step -lt 48 -and $link.Current.IsOffscreen;$step++) {
                Feature-Require ((Feature-Page).token -ceq $Page.token) 'Tab traversal left the exact adoption source document.'
                Feature-Key Tab
            }
            Feature-Require (!$link.Current.IsOffscreen) 'Normal guarded Tab traversal did not reveal the adoption control.'
            $link
        }
        # A renderer-written blank has no HTTP token. Read its own immutable nonce
        # from the visible document; keep the shared viewport only as owner guard.
        function MW-AdoptionBlank {
            $observed=@(foreach($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
                if([AvenPinnedInput]::GetParent($viewport) -ne $featureOwner -or
                    [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1'){continue}
                $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
                $field=Find-Named $root 'Feature draft' $featureEdit
                $identity=Find-Named $root 'Renderer live identity' $featureEdit
                if(!$field -or !$identity -or $field.Current.IsOffscreen -or !$field.Current.IsEnabled -or
                    $field.Current.ProcessId -ne $featurePid -or $identity.Current.ProcessId -ne $featurePid){continue}
                $bounds=$field.Current.BoundingRectangle
                if($bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4 -or
                    [AvenPinnedInput]::PageHit($featureOwner,$featurePid,[int]($bounds.Left+$bounds.Width/2),
                        [int]($bounds.Top+$bounds.Height/2)) -ne $viewport){continue}
                $pattern=$identity.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
                Feature-Require $pattern.Current.IsReadOnly 'The renderer blank nonce must be read-only.'
                if(!$pattern.Current.Value){continue};$state=$pattern.Current.Value|ConvertFrom-Json
                if($state.token -cnotmatch '^[a-f0-9]{32}$' -or
                    !(Find-Named $root ('Feature document '+$state.token) ([Windows.Automation.ControlType]::Text))){continue}
                [pscustomobject]@{viewport=$viewport;field=$field;id=($field.GetRuntimeId()-join ',');
                    token=$state.token;value=(Field-Value $field)}
            })
            Feature-Require ($observed.Count -le 1) 'More than one visible renderer blank was exposed.'
            if($observed.Count -eq 1){$observed[0]}
        }
        foreach($ownerRole in @('primary','middle')) {
            $suffix=if($ownerRole -ceq 'primary'){'primary'}else{'child'}
            foreach($route in @(
                @{name='Renderer foreground tab';role=('adopt-'+$suffix);background=$false;noopener=$false},
                @{name='Renderer noopener tab';role=('adopt-noopener-'+$suffix);background=$false;noopener=$true},
                @{name='Renderer assigned-profile tab';role=('adopt-direct-'+$suffix);background=$false;noopener=$true})) {
                Feature-Require (MW-Activate $mw.owners[$ownerRole]) 'Renderer adoption lost its exact requesting owner.';$featureOwner=$mw.owners[$ownerRole]
                MW-BackgroundOriginal $ownerRole
                $original=Feature-Retained $pages[$ownerRole]
                $null=MW-RevealSettledDigest
                $before=Saved-Workspace;$beforeSources=@((MW-State).sources)
                $beforeDocument=MW-ReadOnly $original 'Multiwindow document state'
                Feature-Click (MW-AdoptionLink $original $route.name) $original.viewport
                $issued=Wait-For 'exactly one real adopted document in the correct first-request profile' {
                    $requests=@((MW-State).sources|Where-Object {$_.role -ceq $route.role})
                    Feature-Require ($requests.Count -le 1) 'Adoption reloaded or cloned its supplied document.'
                    if($requests.Count -eq 1){$requests[0]}
                }
                Feature-Require ($issued.response -ceq 'document' -and $issued.cookie -ceq $script:seed.multi_window_profiles.($route.role)) 'The first adopted request used the wrong profile.'
                $loaded=MW-Page -Role $route.role -Value '' -Token $issued.token
                $null=MW-Profile $loaded $route.role
                $document=(MW-ReadOnly $loaded 'Multiwindow document state')|ConvertFrom-Json
                Feature-Require ($document.opener_null -eq $route.noopener -and
                    [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner) 'Adoption changed the actual opener relationship or regular owner.'
                $null=MW-RevealSettledDigest
                $after=Saved-Workspace
                $added=@($after.spaces.tabs|Where-Object {$_.id -cnotin @($before.spaces.tabs.id)})
                Feature-Require ($added.Count -eq 1 -and !$added[0].pinned -and
                    (Feature-JsonEqual @((MW-State).sources|Where-Object {$_.role -cne $route.role}) $beforeSources)) 'Renderer adoption did not create one ordinary ID without loading other documents.'
                $newId=$added[0].id
                Feature-Click $loaded.field $loaded.viewport;Feature-Type $loaded.field ('adoption '+$route.role)
                $protected=MW-Page -Role $route.role -Value ('adoption '+$route.role) -Token $issued.token
                if($ownerRole -ceq 'primary' -and $route.role -ceq 'adopt-primary') {
                    $beforeVeto=@{digest=(MW-RevealSettledDigest);state=(Saved-Workspace);sources=@((MW-State).sources)}
                    $protectedDocument=MW-ReadOnly $protected 'Multiwindow document state'
                    Feature-Click (MW-AdoptionLink $protected 'Adopted page assigned-profile link') $protected.viewport
                    Feature-UnloadDecision Cancel
                    Feature-Require ((Saved-Workspace -Digest) -ceq $beforeVeto.digest -and
                        (Feature-JsonEqual (Saved-Workspace) $beforeVeto.state) -and
                        (Feature-JsonEqual @((MW-State).sources) $beforeVeto.sources)) 'Adopted-page veto changed a saved row, selection or document request.'
                    $protected=Feature-Retained $protected
                    Feature-Require ((MW-ReadOnly $protected 'Multiwindow document state') -ceq $protectedDocument) 'Veto replaced the actual adopted draft/history.'
                    $adoptionLease=$null
                    try {
                        $adoptionLease=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                        Feature-Click (MW-AdoptionLink $protected 'Adopted page assigned-profile link') $protected.viewport
                        Feature-UnloadDecision Leave
                        Wait-For 'the adopted renderer profile save is explicitly refused' {Feature-One 'Could not read or save the workspace.' ([Windows.Automation.ControlType]::Text)}|Out-Null
                        Feature-Require ((Saved-Workspace -Digest) -ceq $beforeVeto.digest -and
                            (Feature-JsonEqual (Saved-Workspace) $beforeVeto.state) -and
                            (Feature-JsonEqual @((MW-State).sources) $beforeVeto.sources)) 'Failed replacement save changed a document, row or owner selection.'
                    } finally {if($adoptionLease){$adoptionLease.Dispose()}}
                    $protected=Feature-Retained $protected
                    Feature-Click (MW-AdoptionLink $protected 'Adopted page assigned-profile link') $protected.viewport
                    Feature-UnloadDecision Leave
                    $assigned=Wait-For 'one assigned-profile document after the explicit approved retry' {
                        $requests=@((MW-State).sources|Where-Object {$_.role -ceq 'adopt-assigned-primary'})
                        Feature-Require ($requests.Count -le 1) 'One approved replacement requested its document more than once.'
                        if($requests.Count -eq 1){$requests[0]}
                    }
                    Feature-Require ($assigned.cookie -ceq 'work' -and $assigned.response -ceq 'document') 'Assigned replacement leaked its first request to the source context.'
                    $loaded=MW-Page -Role adopt-assigned-primary -Value '' -Token $assigned.token
                    Feature-Require ($loaded.token -cne $protected.token) 'Profile replacement reused the incompatible live document.'
                    $null=MW-Profile $loaded adopt-assigned-primary
                    $replacement=Wait-For 'the fresh assigned renderer ID is saved and acknowledged' {
                        $rows=@((Saved-Workspace).spaces.tabs|Where-Object {$_.url -clike 'http://localhost:*/feature-page?multi=adopt-assigned-primary'})
                        if($rows.Count -eq 1 -and $rows[0].id -cne $newId -and !$rows[0].pendingWebNavigation){$rows[0]}
                    }
                    $newId=$replacement.id
                    $adoption.scenarios.Add(@{owner=$ownerRole;veto_and_save_refusal=$true;replacement_id=$newId;first_request_cookie=$assigned.cookie;token=$assigned.token})
                } else {
                    Feature-Click $protected.field $protected.viewport;Feature-Key ControlA $protected.id;Feature-Key Backspace $protected.id
                }
                if($ownerRole -ceq 'primary' -and $route.role -ceq 'adopt-primary') {
                    Feature-Key ControlW # The assigned-profile replacement is a fresh browser-created page.
                } else {
                    Feature-Click (MW-AdoptionLink -Page $protected -Name 'Close renderer-created tab' -Type $featureButton) $protected.viewport
                }
                Wait-For 'only the inspected adopted row closes' {@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $newId}).Count -eq 0}|Out-Null
                MW-BackgroundOriginal $ownerRole
                $pages[$ownerRole]=Feature-Retained $original
                Feature-Require ((MW-ReadOnly $pages[$ownerRole] 'Multiwindow document state') -ceq $beforeDocument) 'Adoption changed its retained opener token/draft/history.'
                $adoption.scenarios.Add(@{owner=$ownerRole;role=$route.role;original_token=$original.token;adopted_token=$issued.token;actual_noopener=$document.opener_null;document_requests=1})
            }
            Feature-Require (MW-Activate $mw.owners[$ownerRole]) 'Live blank adoption lost its exact regular owner.';$featureOwner=$mw.owners[$ownerRole]
            MW-BackgroundOriginal $ownerRole;$original=Feature-Retained $pages[$ownerRole]
            $blankBefore=Saved-Workspace;$blankSources=@((MW-State).sources)
            Feature-Click (MW-AdoptionLink -Page $original -Name 'Renderer live blank tab' -Type $featureButton) $original.viewport
            $live=Wait-For 'the actual WindowProxy-written draft appears without a document request' {
                $page=MW-AdoptionBlank
                if($page -and $page.value -ceq ('renderer-created draft '+$page.token.Substring(0,8))){$page}
            }
            $identity=(MW-ReadOnly $live 'Renderer live identity')|ConvertFrom-Json
            Feature-Require ($identity.token -ceq $live.token -and $identity.draft -ceq $live.value -and
                $identity.opener_live -eq $true -and $identity.history_state.rendererNonce -ceq $live.token -and
                (Feature-JsonEqual @((MW-State).sources) $blankSources)) 'The provided live blank document or its initial script/history was replaced.'
            $blankRow=Wait-For 'the same blank UUID persists its renderer title' {
                $rows=@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -cnotin @($blankBefore.spaces.tabs.id)})
                if($rows.Count -eq 1 -and $rows[0].url -ceq 'about:blank' -and $rows[0].title -ceq 'Renderer live blank'){$rows[0]}
            }
            $blankDigest=MW-RevealSettledDigest
            Feature-Click $live.field $live.viewport;Feature-Key ControlW;Feature-UnloadDecision Cancel
            Feature-Require ((Saved-Workspace -Digest) -ceq $blankDigest -and
                (Feature-JsonEqual @((MW-State).sources) $blankSources)) 'Blank-tab close veto changed the saved state or issued a document request.'
            $retainedBlank=Wait-For 'the same renderer-written blank returns after veto' {MW-AdoptionBlank}
            Feature-Require ($retainedBlank.token -ceq $live.token -and $retainedBlank.id -ceq $live.id -and
                $retainedBlank.viewport -eq $live.viewport -and $retainedBlank.value -ceq $live.value) 'Veto replaced the actual blank document or Edit.'
            $live=$retainedBlank
            Feature-Require (Feature-JsonEqual ((MW-ReadOnly $live 'Renderer live identity')|ConvertFrom-Json) $identity) 'Veto lost the renderer-written blank draft/history.'
            Feature-Click $live.field $live.viewport;Feature-Key ControlA $live.id;Feature-Key Backspace $live.id;Feature-Key ControlW
            Wait-For 'only the cleared live blank tab closes' {@((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $blankRow.id}).Count -eq 0}|Out-Null
            MW-BackgroundOriginal $ownerRole;$pages[$ownerRole]=Feature-Retained $original
            Feature-Require (Feature-JsonEqual @((MW-State).sources) $blankSources) 'Live blank adoption reloaded its retained opener.'
            $adoption.scenarios.Add(@{owner=$ownerRole;role='live-blank';core_id=$blankRow.id;token=$identity.token;initial_script_and_history=$true;veto_retained=$true;document_requests=0})
        }
        $adoption.status='foreground_and_noopener_primary_child_and_primary_profile_veto_save_retry_verified'
        $mw.checks.Add('renderer-tab-foreground-noopener-primary-full-child-live-opener-retention-first-request-profile-veto-save-refusal-retry')
        $mw.pending.Add('Renderer-created background delegate, iframe creator races and opposite-profile child unload remain native integration cases; physical input alone does not identify the backend delegate.')
    }

    $finalProcesses=MW-BrowserProcesses
    foreach($role in @('middle','last')) {
        if(!(MW-Activate $mw.owners[$role])){return};$featureOwner=$mw.owners[$role]
        Feature-Click $pages[$role].field $pages[$role].viewport
        MW-AltF4
        Wait-For 'empty restored document permits the exact child window close' {![AvenPinnedInput]::IsWindow($featureOwner)}|Out-Null
        $mw.owners.Remove($role)
    }
    if(!(MW-Activate $mw.owners.primary)){return};$featureOwner=$mw.owners.primary
    Feature-Click $pages.primary.field $pages.primary.viewport
    MW-AltF4
    Wait-For 'final restored browser and profile processes retire cleanly' {MW-Retired $finalProcesses}|Out-Null
    Feature-Require ($script:browser.ExitCode -eq 0 -and !$fixture.HasExited) 'Final clean browser exit must not claim loopback fixture retirement.'
    $mw.clean_browser_exits=$true;$mw.phase='first_workflow_complete_full_scope_pending'
}
