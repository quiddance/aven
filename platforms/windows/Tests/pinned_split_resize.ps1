# AUTHOR-ONLY regular-primary qualification. Enter after the first real Sidebar A -> B join.
function Invoke-PinnedSplitResizeWitness {
    $feature.scenario='regular-split-resize';$report.scenario='regular-split-resize'
    $report.original_six_join_case_executed=$false
    $resize=[ordered]@{status='setup';phase='warm-two';public_entry_alias='SidebarSplitJoin';
        original_six_join_case_executed=$false;scope='regular primary only';
        popup_snapshot_retries=0;popup_snapshot_last=$null;popup_containment_failure=$null;
        checks=[Collections.Generic.List[string]]::new();samples=[Collections.Generic.List[object]]::new();
        pending=@('registered full-child and detached owners need separate setup/admission',
            'save-refusal, navigation/title and deactivation cancellation need separate controlled cases',
            'physical haptics, reduced-motion OS preference, mixed DPI and real AT are unqualified',
            'exact internal save-call count is covered by owning tests, not inferred from filesystem events')}
    $feature.split_resize=$resize
    Feature-Require ($join.gestures.Count -eq 1 -and $join.checks.Count -eq 1 -and $join.initial_target_unloaded -and
        (RJ-Identity) -and (RJ-Live) -and $report.sidebar_split_join_admission -and $CaptureHelper -and
        (Get-FileHash -LiteralPath $CaptureHelper).Hash -ieq $CaptureHelperSha256) 'Resize requires the exact first unloaded-target Sidebar join, capture helper and original admission.'
    $resize.setup_first_join=@{checks=@($join.checks);gestures=@($join.gestures);initial_target_unloaded=$join.initial_target_unloaded}
    $feature.Remove('sidebar_split_join')
    RJ-Warm 'b'
    $groupID=$first.id;$sliderType=[Windows.Automation.ControlType]::Slider
    $titles=@('Resize pages horizontally','Resize pages vertically','Resize top pages','Resize bottom pages','Resize left pages','Resize right pages')
    $scale=[AvenPinnedInput]::GetDpiForWindow($featureOwner)/96.0
    $initialFrame=[AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid)
    $work=[AvenPinnedInput]::WorkArea($featureOwner)
    $wide=[Drawing.Rectangle]::new([Math]::Max($work.Left,[Math]::Min($initialFrame.Left,$work.Right-[int](1200*$scale))),
        [Math]::Max($work.Top,[Math]::Min($initialFrame.Top,$work.Bottom-[int](800*$scale))),[int](1200*$scale),[int](800*$scale))
    Feature-Require ($work.Contains($wide) -and [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid) -and
        [AvenPinnedInput]::SetNormalPrimaryFrame($featureOwner,$featurePid,$wide)) 'The owned work area must fit the fixed 1200 by 800 DIP preparation frame.'
    Wait-For 'the exact owned normal preparation frame' {[AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($wide)}|Out-Null

    function SR-Group {
        $found=@((RJ-Space).splits|Where-Object{$_.id -ceq $groupID})
        Feature-Require ($found.Count -eq 1) 'The original saved Split identity changed.'
        $found[0]
    }
    function SR-Frames {
        @(foreach($id in (SR-Group).tabIDs){
            $key=@($seed.tabs.PSObject.Properties|Where-Object{$_.Value.id -ceq $id})[0].Name
            Feature-Require ($pages.ContainsKey($key)) 'A mounted pane lacks its original cached document.'
            $page=$pages[$key]
            Feature-Require ([AvenPinnedInput]::IsWindowVisible($page.renderer) -and
                [AvenPinnedInput]::Owner($page.renderer) -eq $featurePid -and
                [AvenPinnedInput]::GetParent($page.renderer) -eq $page.viewport) 'A live pane left its original renderer/viewport.'
            $box=([Windows.Automation.AutomationElement]::FromHandle($page.renderer)).Current.BoundingRectangle
            Feature-Require (!$box.IsEmpty -and $box.Width -gt 0 -and $box.Height -gt 0) 'A live pane has no positive physical bounds.'
            [pscustomobject]@{key=$key;box=$box;renderer=$page.renderer.ToInt64()}
        })
    }
    function SR-Handles {
        # Keep the authenticated native popup HWND, never infer it from a provider's NativeWindowHandle.
        $seen=@{};$found=@(foreach($popup in [AvenPinnedInput]::PageActionsPopupWindows($featureOwner,$featurePid)){
            $frame=[AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$popup)
            if($frame.IsEmpty){continue}
            $root=[Windows.Automation.AutomationElement]::FromHandle($popup)
            foreach($title in $titles){
                $nodes=@($root.FindAll([Windows.Automation.TreeScope]::Subtree,[Windows.Automation.AndCondition]::new(
                    (Property ([Windows.Automation.AutomationElement]::NameProperty) $title),
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $sliderType))))
                foreach($node in $nodes){
                    $id=$node.GetRuntimeId()-join ',';$box=$node.Current.BoundingRectangle
                    if($seen.ContainsKey($id)){continue}
                    $after=[AvenPinnedInput]::ProbePrimaryPopupFrame($featureOwner,$featurePid,$popup)
                    $resize.popup_snapshot_last=@{before=$frame.ToString();after=$after.ToString();box=$box.ToString()}
                    # A moving or recreated popup makes this mixed UIA/native snapshot unavailable.
                    if(!$after.Equals($frame)){
                        $resize.popup_snapshot_retries++
                        throw [Windows.Automation.ElementNotAvailableException]::new('The owned popup changed during its bounds read.')
                    }
                    $nodePid=$node.Current.ProcessId;$enabled=$null;$offscreen=$null;$positive=$null;$startInside=$null;$endInside=$null
                    $usable=($nodePid -eq $featurePid -and ($enabled=$node.Current.IsEnabled) -and
                        !($offscreen=$node.Current.IsOffscreen) -and ($positive=(!$box.IsEmpty -and $box.Width -gt 0 -and $box.Height -gt 0)))
                    $contained=($usable -and ($startInside=$frame.Contains([int]$box.Left,[int]$box.Top)) -and
                        ($endInside=$frame.Contains([int]($box.Right-1),[int]($box.Bottom-1))))
                    if(!$contained -and !$resize.popup_containment_failure){
                        # Keep the exact failed values; the outer failure handler reads the controls again.
                        $resize.popup_containment_failure=@{id=$id;popup=$popup.ToInt64();expected_pid=$featurePid;pid=$nodePid;
                            enabled=$enabled;offscreen=$offscreen;positive=$positive;start_inside=$startInside;end_inside=$endInside;
                            before=$frame.ToString();after=$after.ToString();box=$box.ToString();retriable=$usable}
                    }
                    Feature-Require $usable 'The exact resize Slider is not inside its owned popup.'
                    if(!$contained){
                        $resize.popup_snapshot_retries++
                        throw [Windows.Automation.ElementNotAvailableException]::new('The authenticated resize Slider bounds have not settled inside its owned popup.')
                    }
                    $range=$node.GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern)
                    Feature-Require (!$range.Current.IsReadOnly -and $range.Current.Value -gt 0 -and $range.Current.Value -lt 100 -and
                        $range.Current.Minimum -le $range.Current.Value -and $range.Current.Maximum -ge $range.Current.Value) 'The actual Slider RangeValue is unavailable or inconsistent.'
                    $seen[$id]=$true
                    [pscustomobject]@{name=$title;node=$node;id=$id;popup=$popup;box=$box;range=$range;
                        horizontal=($box.Width -lt $box.Height)}
                }
            }
        })
        Feature-Require ($found.Count -le 4) 'More than four resize handles were published.'
        $found
    }
    function SR-Handle([string]$Name,[int]$Index=0) {
        $found=@(SR-Handles|Where-Object{$_.name -ceq $Name}|Sort-Object {$_.box.Left})
        Feature-Require ($found.Count -le 1 -or ((SR-Group).layout -ceq 'columns' -and
            $Name -ceq 'Resize pages horizontally' -and $found.Count -eq 2)) 'An exact named resize handle is ambiguous outside the real two-column-boundary topology.'
        if($found.Count -gt $Index){$found[$Index]}
    }
    function SR-Topology([string[]]$Names) {
        $current=Wait-For 'the exact accessible full-gap resize topology' {
            $h=@(SR-Handles)
            if((Feature-JsonEqual @($h.name|Sort-Object) @($Names|Sort-Object))){,$h}
        }
        $frames=@(SR-Frames)
        $board=[Windows.Rect]::Empty
        foreach($pane in $frames){$board.Union($pane.box)}
        foreach($handle in $current){
            $b=$handle.box
            Feature-Require ($board.Contains($b) -and $(if($handle.horizontal){$b.Width}else{$b.Height}) -le [Math]::Ceiling(6*$scale)+1) 'A resize popup extends outside the board or covers adjacent page pixels.'
            foreach($pane in $frames){
                $overlap=[Windows.Rect]::Intersect($pane.box,$b)
                Feature-Require ($overlap.IsEmpty -or $overlap.Width -le 1 -or $overlap.Height -le 1) 'The gap input overlaps page content.'
            }
        }
        if($frames.Count -eq 2 -or (SR-Group).layout -ceq 'columns'){
            foreach($h in $current){Feature-Require ($(if($h.horizontal){[Math]::Abs($h.box.Height-$board.Height)}else{[Math]::Abs($h.box.Width-$board.Width)}) -le 1) 'A two-pane/column divider does not span its whole gap.'}
        }
        if($frames.Count -eq 3 -and (SR-Group).layout -cne 'columns'){
            $groupHorizontal=(SR-Group).layout -cin @('leadingColumn','trailingColumn')
            $h=@($current|Where-Object{$_.horizontal -eq $groupHorizontal})[0]
            Feature-Require ($(if($groupHorizontal){[Math]::Abs($h.box.Height-$board.Height)}else{[Math]::Abs($h.box.Width-$board.Width)}) -le 1) 'The pair-to-singleton group divider is not full length.'
        }
        if($frames.Count -eq 4 -and $current.Count -eq 3){
            $rows=(SR-Group).sizing.gridAxis -ceq 'rows'
            $h=@($current|Where-Object{$_.name -ceq $(if($rows){'Resize pages vertically'}else{'Resize pages horizontally'})})[0]
            Feature-Require ($(if($rows){[Math]::Abs($h.box.Width-$board.Width)}else{[Math]::Abs($h.box.Height-$board.Height)}) -le 1) 'The grouped four-pane cross-divider is not continuous.'
            if($rows){
                Feature-Require ($frames[0].box.Bottom -eq $frames[1].box.Bottom -and $frames[2].box.Top -eq $frames[3].box.Top) 'The shared row divider did not couple both columns.'
            }else{
                Feature-Require ($frames[0].box.Right -eq $frames[2].box.Right -and $frames[1].box.Left -eq $frames[3].box.Left) 'The shared column divider did not couple both rows.'
            }
        }
        ,$current
    }
    function SR-FocusedPopup {
        if([AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner){return}
        $f=Feature-Focus
        if(!$f){return}
        $matchedItems=@(SR-Handles|Where-Object{$_.id -ceq $f.id -and $_.popup -eq $f.front})
        if($matchedItems.Count -eq 1 -and
            [AvenPinnedInput]::SplitResizePopupInputIdle($featureOwner,$featurePid,$f.front,$f.native)){
            [pscustomobject]@{popup=$f.front;native=$f.native;id=$f.id}
        }
    }
    function SR-InputIdle {
        if([AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner){
            [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)
        }else{[bool](SR-FocusedPopup)}
    }
    function SR-Continuity {
        if(!((RJ-Identity) -and (RJ-Live) -and [AvenPinnedInput]::IsDefaultInputDesktop())){return $false}
        if([AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner){
            return @([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid)).Count -eq 0
        }
        $popup=SR-FocusedPopup
        return [bool]$popup -and @([AvenPinnedInput]::SplitResizePopupSidebarDragGhost(
            $featureOwner,$featurePid,$popup.popup,$popup.native)).Count -eq 0
    }
    function SR-Click($Item,[IntPtr]$ExpectedViewport=[IntPtr]::Zero,$Observation=$null) {
        $popup=SR-FocusedPopup
        if(!$popup){Feature-Click $Item $ExpectedViewport $Observation;return}
        $id=$Item.GetRuntimeId()-join ',';$box=$Item.Current.BoundingRectangle
        Feature-Require ($Item.Current.ProcessId -eq $featurePid -and $Item.Current.IsEnabled -and
            !$Item.Current.IsOffscreen -and !$box.IsEmpty -and $box.Width -ge 4 -and $box.Height -ge 4 -and
            (SR-Continuity)) 'The original post-grip click target is unavailable.'
        $x=[int][Math]::Floor($box.Left+$box.Width/2);$y=[int][Math]::Floor($box.Top+$box.Height/2)
        $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
        $surface=if($ExpectedViewport -ne [IntPtr]::Zero){$ExpectedViewport}else{[AvenPinnedInput]::DirectChild($featureOwner,$hit)}
        $selected=(RJ-Space).selectedTabID
        if($Observation){$Observation.click=@{id=$id;bounds=$box.ToString();x=$x;y=$y;
            expected_viewport=$ExpectedViewport.ToInt64();resize_popup=$popup.popup.ToInt64();hit=$hit.ToInt64()}}
        $same={
            $current=SR-FocusedPopup
            $current -and $current.popup -eq $popup.popup -and $current.native -eq $popup.native -and
                $current.id -ceq $popup.id -and (SR-Continuity) -and (RJ-Space).selectedTabID -ceq $selected -and
                ($Item.GetRuntimeId()-join ',') -ceq $id -and $Item.Current.IsEnabled -and !$Item.Current.IsOffscreen -and
                $Item.Current.BoundingRectangle.Equals($box)
        }
        [AvenPinnedInput]::ClickSplitResizeTarget($featureOwner,$featurePid,$popup.popup,$popup.native,
            $surface,$x,$y,($ExpectedViewport -ne [IntPtr]::Zero),[Func[bool]]$same)
    }
    function SR-SetFrame([Drawing.Rectangle]$Frame) {
        $popup=SR-FocusedPopup
        if(!$popup){return [AvenPinnedInput]::SetNormalPrimaryFrame($featureOwner,$featurePid,$Frame)}
        [AvenPinnedInput]::SetSplitResizePrimaryFrame($featureOwner,$featurePid,$popup.popup,$popup.native,$Frame,[Func[bool]]{
            $current=SR-FocusedPopup
            $current -and $current.popup -eq $popup.popup -and $current.native -eq $popup.native -and
                $current.id -ceq $popup.id -and (SR-Continuity)
        })
    }
    function SR-Warm([string]$Key) {
        $body=(Get-Command RJ-Warm).ScriptBlock.ToString()
        $before='Feature-Click $row';$after='SR-Click $row'
        Feature-Require (($body.Split([string[]]@($before),[StringSplitOptions]::None).Count -eq 2) -and
            !$body.Contains($after)) 'The fixed warm-page activation body changed.'
        & ([scriptblock]::Create($body.Replace($before,$after))) $Key
    }
    function SR-DocumentInput {
        @(foreach($pane in SR-Frames){
            $page=$pages[$pane.key];$root=[Windows.Automation.AutomationElement]::FromHandle($page.renderer)
            $pointer=Find-Named $root ('Feature trusted pointer count'+$page.suffix) $featureEdit
            Feature-Require ([bool]$pointer) 'The original document pointer witness is missing.'
            $scroll=@($root.FindAll([Windows.Automation.TreeScope]::Subtree,
                (Property ([Windows.Automation.AutomationElement]::IsScrollPatternAvailableProperty) $true)))
            Feature-Require ($scroll.Count -eq 1 -and $scroll[0].Current.ProcessId -eq $featurePid) 'One exact document ScrollPattern is required for the release scroll-loss witness.'
            $state=$scroll[0].GetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern).Current
            [pscustomobject]@{key=$pane.key;pointers=(RJ-Read $pointer);scroll_id=($scroll[0].GetRuntimeId()-join ',');
                horizontal=$state.HorizontalScrollPercent;vertical=$state.VerticalScrollPercent;
                horizontal_view=$state.HorizontalViewSize;vertical_view=$state.VerticalViewSize}
        })
    }
    function SR-NoSizing($Workspace) {
        foreach($space in $Workspace.spaces){foreach($g in $space.splits){
            if($g.id -ceq $groupID){$g.PSObject.Properties.Remove('sizing')}
        }}
        $Workspace
    }
    function SR-SavedValue([string]$Name,[int]$Index) {
        $g=SR-Group
        $member=if($g.layout -ceq 'columns'){if($Index -eq 0){'primary'}else{'secondary'}}
            elseif($Name -cin @('Resize top pages','Resize left pages')){'secondary'}
            elseif($Name -cin @('Resize bottom pages','Resize right pages')){'tertiary'}
            elseif(($g.layout -cin @('leadingColumn','trailingColumn') -and $Name -ceq 'Resize pages vertically') -or
                ($g.layout -cin @('topRow','bottomRow') -and $Name -ceq 'Resize pages horizontally')){'secondary'}
            else{'primary'}
        if($g.sizing){[double]$g.sizing.$member*100}
        elseif($g.layout -ceq 'columns'){if($Index -eq 0){100.0/3}else{200.0/3}}
        else{50.0}
    }
    function SR-LiveValue([string]$Name) {
        $frames=@(SR-Frames)
        $pair=switch -CaseSensitive ($Name){
            'Resize top pages' {@(0,1)}
            'Resize bottom pages' {@(2,3)}
            'Resize left pages' {@(0,2)}
            'Resize right pages' {@(1,3)}
            default {
                Feature-Require ($frames.Count -eq 2) 'The RangeValue geometry witness requires its original two-pane pair.'
                @(0,1)
            }
        }
        Feature-Require ($pair.Count -eq 2 -and $frames.Count -gt $pair[1]) 'The original RangeValue pane pair is missing.'
        $horizontal=$Name -cin @('Resize pages horizontally','Resize top pages','Resize bottom pages')
        $first=if($horizontal){$frames[$pair[0]].box.Width}else{$frames[$pair[0]].box.Height}
        $last=if($horizontal){$frames[$pair[1]].box.Width}else{$frames[$pair[1]].box.Height}
        @{first=$first;length=($first+$last);percentage=100*$first/($first+$last)}
    }
    function SR-Menu([string]$Label,[string]$Layout) {
        Feature-Require (SR-Continuity) 'The original pages are required before a layout command.'
        $pane=$pages[@($pages.Keys|Sort-Object)[0]]
        SR-Click (RJ-Row 'a');$pane=Wait-For 'the original selected A page' {RJ-Page 'a'}
        RJ-Reveal $pane $pane.field
        Feature-Click $pane.field $pane.viewport
        $box=$pane.field.Current.BoundingRectangle
        [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,[int]($box.Left+$box.Width/3),[int]($box.Top+$box.Height/2),$false)
        Feature-Click (Wait-For 'the real Split layout menu grip' {Feature-One 'Split layout and pane actions' $featureButton})
        Feature-Click (Wait-For 'the real compatible Split layout menu item' {$item=Feature-One $Label $featureMenuItem;if($item -and $item.Current.IsEnabled){$item}})
        Wait-For 'the requested saved layout and retained documents' {(SR-Group).layout -ceq $Layout -and (SR-Continuity)}|Out-Null
        RJ-Settle
    }
    function SR-Drag([string]$Label,[string]$Name,[double[]]$Offsets,[switch]$Escape,[switch]$Capture,[switch]$Normalizes,[int]$Index=0) {
        $feature.phase='split-resize-'+$Label;$resize.phase=$Label
        $selected=(RJ-Space).selectedTabID
        $key=@($seed.tabs.PSObject.Properties|Where-Object{$_.Value.id -ceq $selected})[0].Name
        Feature-Require ($pages.ContainsKey($key)) 'The selected original page is required for pointer preparation.'
        RJ-Reveal $pages[$key] $pages[$key].field
        $preparation=$null
        if($Label -ceq 'midpoint-8-12-hysteresis'){
            $f=Feature-Focus
            $preparation=[ordered]@{selected=$selected;expected_edit=$pages[$key].id;expected_renderer=$pages[$key].renderer.ToInt64();
                before_input=@(SR-DocumentInput);click_returned=$false}
            if($f){$preparation.before_focus=@{id=$f.id;native=$f.native.ToInt64();native_class=[AvenPinnedInput]::ClassName($f.native)}}
            $resize.preparation=$preparation
        }
        SR-Click -Item $pages[$key].field -ExpectedViewport $pages[$key].viewport -Observation $preparation
        if($preparation){$preparation.click_returned=$true}
        try {
            Wait-For 'the one natural preparation click focuses the exact retained selected Edit' {
                $f=Feature-Focus
                $f -and $f.front -eq $featureOwner -and $f.id -ceq $pages[$key].id -and $f.native -eq $pages[$key].renderer
            }|Out-Null
            if($preparation){
                $field=$pages[$key].field;$draft=Field-Value $field
                $root=[Windows.Automation.AutomationElement]::FromHandle($pages[$key].renderer)
                $trusted=Find-Named $root ('Feature trusted input'+$pages[$key].suffix) $featureEdit
                Feature-Require ([bool]$trusted) 'The original trusted keyboard witness is missing.'
                Feature-Type $field ($draft+'-focus') -Replace
                Wait-For 'trusted keyboard input in the naturally focused page' {(RJ-Read $trusted) -ceq ($draft+'-focus')}|Out-Null
                Feature-Type $field $draft -Replace
                Wait-For 'the exact original draft restored through trusted keyboard input' {(RJ-Read $trusted) -ceq $draft}|Out-Null
                $preparation.trusted_keyboard_roundtrip=$true
                $resize.checks.Add('page-click-native-AX-trusted-typing-restores-draft')
            }
        } finally {
            if($preparation){
                try {
                    $preparation.after_input=@(SR-DocumentInput);$f=Feature-Focus
                    if($f){$preparation.after_focus=@{id=$f.id;native=$f.native.ToInt64();native_class=[AvenPinnedInput]::ClassName($f.native)}}
                } catch {$preparation.observation_error=$_.Exception.GetBaseException().GetType().Name}
            }
        }
        RJ-Settle
        $handle=Wait-For 'the exact current resize Slider' {SR-Handle $Name $Index}
        $box=$handle.box;$x=[int]($box.Left+$box.Width/2);$y=[int]($box.Top+$box.Height/2)
        # Press well away from the centered 28-DIP indicator, inside the full gap.
        if($handle.horizontal){$y=[int]($box.Top+$box.Height*.2)}else{$x=[int]($box.Left+$box.Width*.2)}
        Feature-Require ($(if($handle.horizontal){[Math]::Abs($y-($box.Top+$box.Height/2))}else{[Math]::Abs($x-($box.Left+$box.Width/2))}) -gt 15*$scale) 'The full-gap press must be outside the visible center grip.'
        $focus=Feature-Focus;$before=Saved-Workspace;$digest=Saved-Workspace -Digest
        $write=[IO.File]::GetLastWriteTimeUtc($workspace).ToString('o');$requests=@((RJ-State).sources)
        $initial=@(SR-Frames|ForEach-Object{$_.box.ToString()});$initialInput=@(SR-DocumentInput)
        $ownerFrame=[AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid)
        $viewportFrame=[AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$pages['a'].viewport)
        Feature-Require ($focus -and $focus.front -eq $featureOwner -and (SR-Continuity) -and
            [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) 'The exact idle document focus is required before resize.'
        $same={
            $f=Feature-Focus;$q=[AvenPinnedInput]::ProbeGuiState($featureOwner)
            (SR-Continuity) -and $f -and $f.front -eq $focus.front -and $f.native -eq $focus.native -and $f.id -ceq $focus.id -and
                $q.Count -eq 7 -and $q[5] -eq 0 -and $q[6] -eq 0 -and ($q[1] -band 0x1e) -eq 0 -and
                ($q[4] -eq 0 -or $q[4] -eq $featureOwner.ToInt64() -or
                    [AvenPinnedInput]::DirectChild($featureOwner,[IntPtr]$q[4]) -eq $island) -and
                (Saved-Workspace -Digest) -ceq $digest -and [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -ceq $write -and
                (Feature-JsonEqual @((RJ-State).sources) $requests) -and
                [AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($ownerFrame) -and
                [AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$pages['a'].viewport).Equals($viewportFrame)
        }
        $source={
            $current=SR-Handle $Name $Index
            $current -and $current.id -ceq $handle.id -and $current.popup -eq $handle.popup -and $current.box.Equals($box)
        }
        $sample=[ordered]@{label=$Label;name=$Name;slider=$handle.id;popup=$handle.popup.ToInt64();from=@($x,$y);
            offsets_DIP=$Offsets;before_digest=$digest;before_write=$write;start_value=$handle.range.Current.Value;
            initial_slider_bounds=$box.ToString();horizontal=$handle.horizontal;dpi_scale=$scale;initial_page_bounds=$initial;
            steps=[Collections.Generic.List[object]]::new();escape=[bool]$Escape;normalizes=[bool]$Normalizes;focus=$focus.id}
        $resize.samples.Add($sample)
        try {
            [AvenPinnedInput]::BeginSplitSourceDrag($featureOwner,$featurePid,$island,$handle.popup,$x,$y,[Func[bool]]$source,[Func[bool]]$same)
            foreach($offset in $Offsets){
                Feature-Require (& $same) 'Resize changed a source, selection, focus, model, viewport or request count while held.'
                $atX=$x;$atY=$y
                if($handle.horizontal){$atX+=[int][Math]::Round($offset*$scale)}else{$atY+=[int][Math]::Round($offset*$scale)}
                Feature-Require ($ownerFrame.Contains($atX,$atY)) 'The held move would leave the exact owned primary frame.'
                [AvenPinnedInput]::MoveMediaDividerPointer($featureOwner,$featurePid,$atX,$atY)
                $settle=@{key='';count=0};$clock=[Diagnostics.Stopwatch]::StartNew()
                $step=Wait-For 'live retained page bounds settle before release' {
                    Feature-Require (& $same) 'A held resize changed a protected document/input/model invariant.'
                    $current=SR-Handle $Name $Index
                    if($current -and $current.id -ceq $handle.id){
                        $bounds=@(SR-Frames|ForEach-Object{$_.box.ToString()})
                        $now=([string]$current.range.Current.Value)+'|'+($bounds -join ';')
                        if($settle.key -ceq $now){$settle.count++}else{$settle.key=$now;$settle.count=0}
                        if($clock.ElapsedMilliseconds -ge 80 -and $settle.count -ge 2){
                            @{value=$current.range.Current.Value;bounds=$bounds;slider=$current.id}
                        }
                    }
                }
                $sample.steps.Add($step)
            }
            Feature-Require (& $same) 'The held resize scene changed before its terminal action.'
            $heldFrames=@(SR-Frames|ForEach-Object{$_.box.ToString()});$heldInput=@(SR-DocumentInput)
            Feature-Require (!(Feature-JsonEqual $initial $heldFrames) -and
                (Feature-JsonEqual @($initialInput.pointers) @($heldInput.pointers))) 'Resize must change live bounds without delivering document clicks.'
            if($Normalizes){Feature-Require (@(SR-Handles).Count -eq 3) 'The grouped grid must keep its three handles until actual physical release.'}
            if($Capture){Feature-Capture ('resize-held-'+$Label);Feature-Require (& $same) 'WGC changed the held scene.'}
            if($Escape){
                [AvenPinnedInput]::PressEscape($featureOwner,$featurePid,$focus.native)
                Wait-For 'Escape restores original live bounds with no save' {(& $same) -and (Feature-JsonEqual @(SR-Frames|ForEach-Object{$_.box.ToString()}) $initial)}|Out-Null
                [AvenPinnedInput]::MoveMediaDividerPointer($featureOwner,$featurePid,$x,$y)
                Feature-Require ((& $same) -and (Feature-JsonEqual @(SR-Frames|ForEach-Object{$_.box.ToString()}) $initial)) 'A canceled gesture resumed before physical release.'
            }
        } finally {[AvenPinnedInput]::ReleaseOwnedDrag()}
        Wait-For 'resize release retires capture and retains exact native/global accessible document focus' {
            $f=Feature-Focus
            (SR-Continuity) -and [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid) -and
                $f -and $f.native -eq $focus.native -and $f.id -ceq $focus.id
        }|Out-Null
        RJ-Settle
        if($Escape){Feature-Require ((Saved-Workspace -Digest) -ceq $digest) 'Escape persisted an uncommitted size.'}
        else {
            Feature-Require ((Feature-JsonEqual @(SR-Frames|ForEach-Object{$_.box.ToString()}) $heldFrames) -and
                (Feature-JsonEqual @(SR-DocumentInput) $heldInput) -and
                (Feature-JsonEqual (SR-NoSizing (Saved-Workspace)) (SR-NoSizing $before)) -and
                [Math]::Abs((SR-SavedValue $Name $Index)-$sample.steps[$sample.steps.Count-1].value) -lt .15) 'Release lost scroll/pointer state, live/saved proportions, selection or unrelated saved data.'
        }
        $sample.after_group=SR-Group;$sample.after_digest=Saved-Workspace -Digest
        $sample.after_page_bounds=@(SR-Frames|ForEach-Object{$_.box.ToString()})
        $resize.checks.Add($Label)
        $sample
    }
    function SR-Value([string]$Name,[double]$Value) {
        Feature-Require ((SR-Continuity) -and (SR-InputIdle)) 'The exact idle owner is required before RangeValue.'
        $selected=(RJ-Space).selectedTabID
        $requests=@((RJ-State).sources);$before=SR-NoSizing (Saved-Workspace)
        $handle=Wait-For 'the exact Slider for accessibility adjustment' {SR-Handle $Name}
        if(!$resize.Contains('value_adjustments')){$resize['value_adjustments']=[Collections.Generic.List[object]]::new()}
        $adjustment=[ordered]@{name=$Name;requested_value=$Value;selected_before=$selected;
            original=@{id=$handle.id;popup=$handle.popup.ToInt64();bounds=$handle.box.ToString();value=$null;value_error=$null};
            focus_before_set=$null;set_value_started=$false;set_value_returned=$false;first_false=$null;last_completed_evaluation=$null;pass=$null}
        $resize.value_adjustments.Add($adjustment)
        $handle.node.SetFocus()
        Wait-For 'the exact actual Slider owns global accessible focus' {
            $f=Feature-Focus;$matched=($f -and $f.id -ceq $handle.id)
            if($matched){$adjustment.focus_before_set=@{id=$f.id;front=$f.front.ToInt64();native=$f.native.ToInt64()}}
            $matched
        }|Out-Null
        try{$adjustment.original.value=$handle.range.Current.Value}
        catch{$adjustment.original.value_error=$_.Exception.GetBaseException().GetType().Name}
        $adjustment.set_value_started=$true
        $handle.range.SetValue($Value)
        $adjustment.set_value_returned=$true
        Wait-For 'the actual Slider reports the requested committed percentage' {
            $current=SR-Handle $Name;$f=Feature-Focus
            $present=$null;$sameID=$null;$focused=$null;$sameFocus=$null;$atValue=$null;$sameSelected=$null;$continuous=$null
            $atSaved=$null;$atLive=$null;$savedNow=$null;$live=$null
            $currentID=$null;$focusID=$null;$actualValue=$null;$selectedNow=$null
            $passed=(($present=[bool]$current) -and ($sameID=(($currentID=$current.id) -ceq $handle.id)) -and
                ($focused=[bool]$f) -and ($sameFocus=(($focusID=$f.id) -ceq $handle.id)) -and
                ($atValue=([Math]::Abs(($actualValue=$current.range.Current.Value)-$Value) -lt .15)) -and
                ($sameSelected=(($selectedNow=(RJ-Space).selectedTabID) -ceq $selected)) -and
                ($atSaved=([Math]::Abs(($savedNow=SR-SavedValue $Name 0)-$Value) -lt .15)) -and
                ($atLive=($live=SR-LiveValue $Name) -and
                    [Math]::Abs($live.first-$live.length*$savedNow/100) -le $scale) -and
                ($continuous=[bool](SR-Continuity)))
            $failed=if($present -eq $false){'current'}elseif($sameID -eq $false){'current_id'}elseif($focused -eq $false){'focus'}elseif($sameFocus -eq $false){'focus_id'}elseif($atValue -eq $false){'value'}elseif($sameSelected -eq $false){'selected_tab'}elseif($atSaved -eq $false){'saved_value'}elseif($atLive -eq $false){'live_geometry'}elseif($continuous -eq $false){'continuity'}else{$null}
            $snapshot=@{failed=$failed;original_id=$handle.id;current_id=$currentID;focus_id=$focusID;
                current_present=$present;current_id_matches=$sameID;focus_present=$focused;focus_id_matches=$sameFocus;
                actual_value=$actualValue;requested_value=$Value;value_matches=$atValue;
                selected_tab=$selectedNow;selected_matches=$sameSelected;saved_value=$savedNow;saved_matches=$atSaved;
                live=$live;live_matches=$atLive;continuity=$continuous}
            $adjustment.last_completed_evaluation=$snapshot
            if(!$passed -and !$adjustment.first_false){$adjustment.first_false=$snapshot}
            if($passed){$adjustment.pass=$snapshot}
            $passed
        }|Out-Null
        RJ-Settle
        Feature-Require ((Feature-JsonEqual @((RJ-State).sources) $requests) -and
            (Feature-JsonEqual (SR-NoSizing (Saved-Workspace)) $before)) 'RangeValue changed an unrelated model field or reloaded a document.'
    }

    try {
        $resize.status='running'
        $null=SR-Topology @('Resize pages horizontally')
        $null=SR-Drag -Label 'two-full-gap-live-release' -Name 'Resize pages horizontally' -Offsets @(32) -Capture
        $null=SR-Drag -Label 'two-escape-rollback-ignore-until-release' -Name 'Resize pages horizontally' -Offsets @(-26) -Escape
        SR-Value 'Resize pages horizontally' 50
        $snap=SR-Drag -Label 'midpoint-8-12-hysteresis' -Name 'Resize pages horizontally' -Offsets @(14,9,7,10,14)
        Feature-Require ($snap.steps.Count -eq 5 -and [Math]::Abs($snap.steps[0].value-50) -gt .2 -and
            [Math]::Abs($snap.steps[1].value-50) -gt .2 -and [Math]::Abs($snap.steps[2].value-50) -lt .05 -and
            [Math]::Abs($snap.steps[3].value-50) -lt .05 -and [Math]::Abs($snap.steps[4].value-50) -gt .2) 'Visual/RangeValue endpoints do not show the 8-DIP capture and 12-DIP release bands.'

        # Save an uneven feasible value, shrink without a resize intent, then explicitly recover it.
        SR-Value 'Resize pages horizontally' 20
        $saved=SR-Group;$oldFrame=[AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid)
        $small=[Drawing.Rectangle]::new($oldFrame.Left,$oldFrame.Top,[int][Math]::Round(800*$scale),[int][Math]::Round(600*$scale))
        Feature-Require ([AvenPinnedInput]::WorkArea($featureOwner).Contains($small) -and
            (SR-SetFrame $small)) 'The synthetic owner cannot fit the bounded shrink-recovery frame.'
        Wait-For 'the actual owner reaches the exact small normal frame' {[AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($small)}|Out-Null
        Wait-For 'shrink keeps saved sizing and exposes its actual out-of-feasible value' {
            $h=SR-Handle 'Resize pages horizontally'
            $h -and (Feature-JsonEqual (SR-Group).sizing $saved.sizing) -and [Math]::Abs($h.range.Current.Value-20) -lt .15 -and
                $h.range.Current.Minimum -le $h.range.Current.Value -and $h.range.Current.Maximum -ge $h.range.Current.Value -and
                (@(SR-Frames))[0].box.Width/$scale -lt 160
        }|Out-Null
        $resize.checks.Add('shrink-retains-uneven-value-with-usable-grip-no-sizing-write')
        SR-Value 'Resize pages horizontally' 50
        Feature-Require (SR-SetFrame $oldFrame) 'The original normal owner frame could not be restored.'
        Wait-For 'original normal primary frame restored' {[AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($oldFrame)}|Out-Null
        SR-Menu 'Stacked' 'stacked'
        $null=SR-Topology @('Resize pages vertically')
        $null=SR-Drag -Label 'two-stacked-full-gap-live-release' -Name 'Resize pages vertically' -Offsets @(24)
        SR-Value 'Resize pages vertically' 50
        $h=SR-Handle 'Resize pages vertically';$value=$h.range.Current.Value
        $length=(@(SR-Frames|ForEach-Object{$_.box.Height})|Measure-Object -Sum).Sum/$scale
        Feature-Key Down $h.id
        Wait-For 'one real Down key adjusts the focused vertical divider without changing document identity' {
            $current=SR-Handle 'Resize pages vertically';$f=Feature-Focus
            $current -and $f -and $f.id -ceq $h.id -and
                [Math]::Abs(($current.range.Current.Value-$value)*$length/100-20) -lt 2/$scale -and (SR-Continuity)
        }|Out-Null
        $resize.checks.Add('stacked-RangeValue-and-real-arrow-preserve-slider-focus')
        Feature-Capture 'resize-two-stacked'

        foreach($key in 'c','d'){SR-Warm $key}
        RJ-Drag 'resize-grow-three' 'c' 'a' 'join' 2
        $null=RJ-AssertGroup @('a','b','c') 'c'
        foreach($layout in @(@('Three Columns','columns','Resize pages horizontally'),
            @('Tall Tile on Left','leadingColumn','Resize pages horizontally'),
            @('Tall Tile on Right','trailingColumn','Resize pages horizontally'),
            @('Wide Tile on Top','topRow','Resize pages vertically'),
            @('Wide Tile on Bottom','bottomRow','Resize pages vertically'))){
            SR-Menu $layout[0] $layout[1]
            $names=if($layout[1] -ceq 'columns'){@('Resize pages horizontally','Resize pages horizontally')}else{@('Resize pages horizontally','Resize pages vertically')}
            # Columns use two identically named Sliders; retain each exact identity in left-to-right order.
            if($layout[1] -ceq 'columns'){
                $h=@(SR-Handles);Feature-Require ($h.Count -eq 2 -and @($h|Where-Object{$_.horizontal}).Count -eq 2 -and $h[0].id -cne $h[1].id) 'Three columns require two distinct full-height controls.'
                $null=SR-Topology $names
                $null=SR-Drag -Label 'three-columns-first-boundary' -Name 'Resize pages horizontally' -Offsets @(22) -Index 0
                $null=SR-Drag -Label 'three-columns-second-boundary' -Name 'Resize pages horizontally' -Offsets @(-22) -Index 1
            }else{
                $null=SR-Topology $names
                $null=SR-Drag -Label ('three-'+$layout[1]+'-group') -Name $layout[2] -Offsets @(22)
                $pair=if($layout[2] -ceq 'Resize pages horizontally'){'Resize pages vertically'}else{'Resize pages horizontally'}
                $null=SR-Drag -Label ('three-'+$layout[1]+'-pair') -Name $pair -Offsets @(-22)
            }
        }
        Feature-Capture 'resize-three-rotated-pair-group'
        RJ-Drag 'resize-grow-four' 'd' 'a' 'join' 3
        $null=RJ-AssertGroup @('a','b','c','d') 'd'
        $four=@('Resize top pages','Resize bottom pages','Resize left pages','Resize right pages')
        $null=SR-Topology $four
        $null=SR-Drag -Label 'grid-top-pair-forms-row-group' -Name 'Resize top pages' -Offsets @(28)
        $null=SR-Topology @('Resize top pages','Resize bottom pages','Resize pages vertically')
        $null=SR-Drag -Label 'grid-shared-row-divider' -Name 'Resize pages vertically' -Offsets @(24)
        SR-Value 'Resize top pages' 50
        SR-Value 'Resize bottom pages' 50
        $null=SR-Drag -Label 'grid-row-shared-snap-release-restores-four' -Name 'Resize pages vertically' -Offsets @(-24) -Normalizes
        $null=SR-Topology $four
        $null=SR-Drag -Label 'grid-left-pair-forms-column-group' -Name 'Resize left pages' -Offsets @(24)
        $null=SR-Topology @('Resize left pages','Resize right pages','Resize pages horizontally')
        $null=SR-Drag -Label 'grid-shared-column-divider' -Name 'Resize pages horizontally' -Offsets @(-24)
        Feature-Capture 'resize-four-shared-column'
        SR-Value 'Resize left pages' 50
        SR-Value 'Resize right pages' 50
        $null=SR-Drag -Label 'grid-column-shared-snap-release-restores-four' -Name 'Resize pages horizontally' -Offsets @(24) -Normalizes
        $null=SR-Topology $four
        Feature-Require (!(SR-Group).sizing) 'All-default four-pane sizing was not normalized out of the saved group.'
        Feature-Require ((SR-Continuity) -and @((RJ-State).sources).Count -eq 4) 'The matrix must retain exactly four original loaded documents.'
        $resize.documents=@($pages.Values|ForEach-Object{@{tab=$_.tab;token=$_.token;edit=$_.id;renderer=$_.renderer.ToInt64();history=$_.document.history_state;profile=$_.profile}})
    } catch {
        $firstError=$_;$resize.status='failed'
        try{$resize.failure=@{phase=$resize.phase;group=(SR-Group);handles=@(SR-Handles|ForEach-Object{@{name=$_.name;id=$_.id;popup=$_.popup.ToInt64();bounds=$_.box.ToString();value=$_.range.Current.Value}});focus=(Feature-Focus)}}catch{$resize.snapshot_error=$_.Exception.GetBaseException().GetType().Name}
        try{$resize.failure_capture=Feature-OwnedFailureCapture $featureOwner $featurePid 'resize-failure'}catch{$resize.capture_error=$_.Exception.GetBaseException().GetType().Name}
        throw $firstError
    } finally {
        [AvenPinnedInput]::ReleaseOwnedDrag()
        if($resize.status -cne 'failed' -and (RJ-Identity) -and [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid) -and
            ![AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($initialFrame)){
            $resize.frame_restored=[AvenPinnedInput]::SetNormalPrimaryFrame($featureOwner,$featurePid,$initialFrame)
        }
    }
    # Exact original normal-close tail is supplied by the reversible RAM adapter; no field clearing or focus repair.
    $join=$resize
    . ([scriptblock]::Create($script:SplitResizeCleanupSource))
    Feature-Require ($resize.unload_decisions.Count -le 4 -and $resize.normal_browser_exit -and
        $resize.retained_exit_code -is [int] -and $resize.retained_exit_code -eq 0) 'Resize cleanup must use at most four exact synthetic unload decisions and retained typed zero.'
    $resize.checks.Add('normal-owned-cleanup-retained-typed-zero')
    $resize.status='scoped_checks_passed';$resize.phase='done'
}
