# Focused opt-in leaf for the existing MultiWindow fixture and owned house runner.
function Invoke-PinnedTabWindowDragWitness($Original, $Admission) {
    $case=[ordered]@{phase='setup';checks=[Collections.Generic.List[string]]::new();
        captures=[Collections.Generic.List[object]]::new();gestures=[Collections.Generic.List[object]]::new();
        endpoint_transitions=[Collections.Generic.List[object]]::new();
        pending=[Collections.Generic.List[string]]::new();owners=@{primary=$featurePrimary}}
    $feature.tab_window_drag=$case
    Feature-Require ($PinnedCase -ceq 'MultiWindow' -and $script:seed.feature_case -ceq 'MultiWindow' -and
        $Admission -and $Admission.CompanionVersion -eq 2 -and
        $Admission.CoreTransferExportName -ceq 'aven_core_workspace_transfer_window_tab') 'The focused leaf requires its qualified companion-v2/Core transfer admission.'
    foreach($name in @('StageReceiptSha256','MetadataReceiptSha256','SourceBindingsSha256')) {
        Feature-Require ([string]$Admission.$name -cmatch '^[A-Fa-f0-9]{64}$') ('Missing qualified '+$name)
    }
    $case.admission=$Admission
    Feature-Require ($CaptureHelper -and (Get-FileHash $CaptureHelper).Hash -ieq $CaptureHelperSha256) 'The pinned static WGC helper is required.'
    $birth=$script:browser.StartTime.ToUniversalTime().Ticks
    $personal=$script:seed.spaces.personal
    $sourceTab=$personal.tabs[0].id
    $targetRole='tab-window-target'
    $targetUrl=$script:seed.origin+'/feature-page?multi='+$targetRole
    function TWD-Identity {
        !$script:browser.HasExited -and $script:browser.Id -eq $featurePid -and
            $script:browser.StartTime.ToUniversalTime().Ticks -eq $birth
    }
    function TWD-Owner([IntPtr]$Owner) {
        (TWD-Identity) -and $Owner -in $case.owners.Values -and
            [AvenPinnedInput]::Owner($Owner) -eq $featurePid -and [AvenPinnedInput]::IsWindowVisible($Owner) -and
            [AvenPinnedInput]::IsWindowEnabled($Owner) -and [AvenPinnedInput]::GetAncestor($Owner,2) -eq $Owner -and
            [AvenPinnedInput]::GetWindow($Owner,4) -eq [IntPtr]::Zero -and
            [AvenPinnedInput]::ClassName($Owner) -cin @('AvenPrimaryIslandWindow','AvenRegularChildIslandWindow')
    }
    function TWD-State {Invoke-RestMethod -Uri ($script:seed.origin+'/multi-window-state') -TimeoutSec 2}
    function TWD-Read($Page,[string]$Name) {
        $root=[Windows.Automation.AutomationElement]::FromHandle($Page.viewport)
        $node=Find-Named $root $Name $featureEdit
        Feature-Require ($node -and $node.Current.ProcessId -eq $featurePid) ('The exact document lost '+$Name)
        $value=$node.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
        Feature-Require $value.Current.IsReadOnly 'A synthetic document witness must be read-only.'
        $value.Current.Value
    }
    function TWD-Page([string]$Role,[string]$Token='') {
        $page=Feature-Page
        if(!$page){return}
        if($Token){Feature-Require ($page.token -ceq $Token) 'The transferred document reloaded or changed token.'}
        $issued=@((TWD-State).sources|Where-Object {$_.role -ceq $Role})
        Feature-Require ($issued.Count -le 1) 'The exact synthetic role loaded more than once.'
        if($issued.Count -ne 1 -or $issued[0].token -cne $page.token){return}
        $node=$page.field;$renderer=[IntPtr]::Zero
        for($step=0;$node -and $step -lt 20;$step++) {
            Feature-Require ($node.Current.ProcessId -eq $featurePid) 'The document endpoint left its fixture process.'
            $native=[IntPtr]$node.Current.NativeWindowHandle
            if($native -ne [IntPtr]::Zero -and [AvenPinnedInput]::ClassName($native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                [AvenPinnedInput]::GetParent($native) -eq $page.viewport){$renderer=$native;break}
            $node=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($node)
        }
        Feature-Require ($renderer -ne [IntPtr]::Zero) 'The exact original Edit has no native renderer endpoint.'
        $page|Add-Member NoteProperty renderer $renderer -Force
        $page|Add-Member NoteProperty role $Role -Force
        $page
    }
    function TWD-Remember($Page) {
        [pscustomobject]@{token=$Page.token;viewport=$Page.viewport;renderer=$Page.renderer;id=$Page.id;value=(Field-Value $Page.field);
            document=((TWD-Read $Page 'Multiwindow document state')|ConvertFrom-Json);
            profile=((TWD-Read $Page 'Multiwindow profile state')|ConvertFrom-Json)}
    }
    function TWD-Retained($Page,$Before,[switch]$SameEndpoint) {
        Feature-Require ($Page.token -ceq $Before.token -and
            $Page.renderer -eq $Before.renderer -and
            (Field-Value $Page.field) -ceq $Before.value -and
            (Feature-JsonEqual ((TWD-Read $Page 'Multiwindow document state')|ConvertFrom-Json) $Before.document) -and
            (Feature-JsonEqual ((TWD-Read $Page 'Multiwindow profile state')|ConvertFrom-Json) $Before.profile)) 'A transfer changed the retained document, renderer, draft, history or profile.'
        if($SameEndpoint) {
            Feature-Require ($Page.renderer -eq $Before.renderer -and $Page.viewport -eq $Before.viewport) 'Cancel changed the retained source native endpoint.'
        } else {
            $case.endpoint_transitions.Add(@{owner=$featureOwner.ToInt64();token=$Page.token;
                from_viewport=$Before.viewport.ToInt64();to_viewport=$Page.viewport.ToInt64();
                from_renderer=$Before.renderer.ToInt64();to_renderer=$Page.renderer.ToInt64();
                authenticated_fresh_destination=$true;legacy_hwnd_identity_required=$true})
        }
    }
    function TWD-Focused($Page) {
        $focus=Feature-Focus
        $focus -and $focus.front -eq $featureOwner -and (TWD-Owner $featureOwner) -and
            $focus.id -ceq $Page.id -and $focus.item.Current.ControlType -eq $featureEdit -and
            $focus.native -eq $Page.renderer -and [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)
    }
    function TWD-Pulse($Page) {
        Wait-For 'automatic destination native and AX Edit focus' {TWD-Focused $Page}|Out-Null
        $before=Field-Value $Page.field
        $null=[AvenPinnedInput]::TypeOwnedText($featureOwner,$featurePid,$Page.renderer,'x',[Func[bool]]{TWD-Focused $Page})
        Wait-For 'one trusted append after automatic handoff' {(Feature-DomWitness $Page).trusted_input -ceq ($before+'x')}|Out-Null
        Feature-Key Backspace $Page.id
        Wait-For 'trusted Backspace restores the retained draft' {(Feature-DomWitness $Page).trusted_input -ceq $before}|Out-Null
    }
    function TWD-Tab([string]$Id) { @((Saved-Workspace).spaces.tabs|Where-Object {$_.id -ceq $Id})[0] }
    function TWD-Row([string]$Id) {
        $tab=TWD-Tab $Id
        Feature-Require ([bool]$tab) 'The expected ordinary tab disappeared from the own saved workspace.'
        $title=if($tab.customTitle -and (!$tab.customTitleURL -or $tab.customTitleURL -ceq $tab.url)){$tab.customTitle}else{$tab.title}
        $rows=@(foreach($name in @($title,($title+', selected'))){Feature-One $name $featureButton})
        Feature-Require ($rows.Count -le 1) 'The exact ordinary row is ambiguous.'
        if($rows.Count -eq 1){$rows[0]}
    }
    function TWD-SetupActivate([IntPtr]$Owner) {
        Feature-Require (TWD-Owner $Owner) 'The explicit setup owner is not registered.'
        if([AvenPinnedInput]::GetForegroundWindow() -eq $Owner){return $true}
        $front=[AvenPinnedInput]::GetForegroundWindow()
        Feature-Require (TWD-Owner $front) 'Explicit setup activation started outside the known fixture owners.'
        $frame=[AvenPinnedInput]::TabWindowDragFrame($Owner,$featurePid)
        $logo=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($Owner)) 'Aven Menu' $featureButton
        if(!$logo -or $logo.Current.BoundingRectangle.IsEmpty){return $false}
        $y=[int]($logo.Current.BoundingRectangle.Top+$logo.Current.BoundingRectangle.Height/2)
        for($x=$frame.Left+4;$x -lt $frame.Right-4;$x+=8) {
            $gap=[Drawing.Rectangle]::new($x-1,$y-1,3,3)
            $guard=[Func[bool]]{
                (TWD-Owner $Owner) -and [AvenPinnedInput]::TabWindowDragFrame($Owner,$featurePid).Equals($frame) -and
                    $gap.Contains($x,$y) -and
                    @(([Windows.Automation.AutomationElement]::FromHandle($Owner)).FindAll([Windows.Automation.TreeScope]::Descendants,
                        [Windows.Automation.Condition]::TrueCondition)|Where-Object {
                            $_.Current.ProcessId -eq $featurePid -and !$_.Current.IsOffscreen -and
                            $_.Current.ControlType -cin @($featureButton,$featureEdit,$featureMenuItem) -and
                            $_.Current.BoundingRectangle.Contains([Windows.Point]::new($x,$y))}).Count -eq 0
            }
            if(!$guard.Invoke()){continue}
            $hit=[AvenPinnedInput]::OwnedBrowserCaptionHit($Owner,$featurePid,$front,$front,$frame,$gap,$x,$y,$guard)
            if($hit -eq [IntPtr]::Zero){continue}
            [AvenPinnedInput]::ClickOwnedBrowserCaption($Owner,$featurePid,$front,$front,$frame,$gap,$x,$y,$guard)
            Wait-For 'one explicit setup caption activation' {[AvenPinnedInput]::GetForegroundWindow() -eq $Owner}|Out-Null
            $case.checks.Add('explicit-setup-caption-activation')
            return $true
        }
        $false
    }
    function TWD-NewOwner($Before) {
        $children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid))
        $extra=@($children|Where-Object {$_ -notin $Before})
        Feature-Require ($extra.Count -le 1) 'One action created more than one new regular owner.'
        if($extra.Count -eq 1){$extra[0]}
    }
    function TWD-Record($BeforeIds,[string]$Tab) {
        $rows=@((Saved-Workspace).regularWindowStates|Where-Object {$_.id -cnotin $BeforeIds})
        Feature-Require ($rows.Count -le 1) 'One action created multiple saved regular identities.'
        if($rows.Count -ne 1 -or $rows[0].spaceID -cne $personal.id){return}
        $pairs=@($rows[0].selections)
        if(@(for($i=0;$i+1 -lt $pairs.Count;$i+=2){if($pairs[$i] -ceq $personal.id -and $pairs[$i+1] -ceq $Tab){$true}}).Count -eq 1){$rows[0]}
    }
    function TWD-TabsOnly {
        foreach($name in @('Space '+$script:seed.spaces.personal.name,'Space '+$script:seed.spaces.work.name,'Pins','Essentials')) {
            $matchedItems=@(([Windows.Automation.AutomationElement]::FromHandle($featureOwner)).FindAll(
                [Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) $name))|
                Where-Object {$_.Current.ProcessId -eq $featurePid -and !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty})
            Feature-Require ($matchedItems.Count -eq 0) ('A detached owner exposed '+$name)
        }
        foreach($name in @('Downloads','New Tab')) {
            Feature-Require ([bool](Feature-One $name $featureButton)) ('The tabs-only owner lost '+$name)
        }
    }
    function TWD-CaptureGhost($Proof,[string]$Label) {
        $before=@([AvenPinnedInput]::ObserveHeldTabWindowDrag($Proof))
        Feature-Require ($before.Count -eq 8) 'The exact held preview is required before WGC.'
        $bmp=Join-Path $temp ('tab-window-'+$Label+'.bmp');$png=Join-Path $run ('tab-window-'+$Label+'.png')
        Feature-Require (!(Test-Path $bmp) -and !(Test-Path $png) -and
            (Get-FileHash $CaptureHelper).Hash -ieq $CaptureHelperSha256) 'The pinned static ghost capture path changed.'
        $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,('{0} {1} "{2}" "{3}"' -f $before[0],$featurePid,$exe,$bmp))
        $start.UseShellExecute=$false;$start.CreateNoWindow=$true
        $capture=[Diagnostics.Process]::Start($start);$null=$capture.Handle
        try {Feature-Require ($capture.WaitForExit(10000) -and $capture.ExitCode -eq 0) 'Exact-ghost static WGC failed.'}
        finally {if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)};$capture.Dispose()}
        $after=@([AvenPinnedInput]::ObserveHeldTabWindowDrag($Proof))
        Feature-Require (Feature-JsonEqual $before $after) 'The stationary source/ghost/focus/capture/frame changed during WGC.'
        $image=[Drawing.Bitmap]::new($bmp)
        try {
            $dpi=[AvenPinnedInput]::GetDpiForWindow([IntPtr]$before[0])
            Feature-Require ($dpi -gt 0 -and $image.Width -eq $before[6] -and $image.Height -eq $before[7] -and
                $image.Width -ge [Math]::Ceiling(320*$dpi/96) -and $image.Height -ge [Math]::Ceiling(224*$dpi/96)) 'The outside envelope clipped its card or remained at first-exit size.'
            $ghost=[Drawing.Rectangle]::new([int]$before[4],[int]$before[5],[int]$before[6],[int]$before[7])
            Feature-Require (!$Proof.Frame.Contains($ghost)) 'The preview did not extend outside its source window.'
            # The transparent host is symmetric around the physical title anchor.
            $pointer=$Proof.Destination.Point
            Feature-Require ([Math]::Abs($ghost.Left+$ghost.Width/2-$pointer.X) -le 2 -and
                [Math]::Abs($ghost.Top+$ghost.Height/2-$pointer.Y) -le 2) 'The held preview center drifted away from the pointer.'
            $sourceDpi=[AvenPinnedInput]::GetDpiForWindow($Proof.Source)
            $targetDpi=[AvenPinnedInput]::GetDpiForWindow($Proof.Destination.Window)
            Feature-Require ($sourceDpi -gt 0 -and $targetDpi -gt 0) 'The registered drag endpoints lost their scale.'
            $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew)
            try{$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}
            $case.captures.Add(@{artifact=[IO.Path]::GetFileName($png);sha256=(Get-FileHash $png).Hash;
                ghost=$before[0];generation=$before[1];focus=$before[2];capture=$before[3];frame=$ghost.ToString();source_frame=$Proof.Frame.ToString();
                source_dpi=$sourceDpi;preview_dpi=$dpi;target_dpi=$targetDpi;pointer=$pointer.ToString()})
            Feature-Require (Feature-JsonEqual $before @([AvenPinnedInput]::ObserveHeldTabWindowDrag($Proof))) 'The held scene changed while the PNG was recorded.'
        } finally {$image.Dispose()}
    }
    function TWD-Drag($Page,$Row,$Destination,[bool]$Cancel,[string]$Label) {
        $frame=[AvenPinnedInput]::TabWindowDragFrame($featureOwner,$featurePid)
        $box=$Row.Current.BoundingRectangle;$id=$Row.GetRuntimeId()-join ','
        $from=@([int]($box.Left+$box.Width*0.3),[int]($box.Top+$box.Height/2))
        $digest=Saved-Workspace -Digest;$write=[IO.File]::GetLastWriteTimeUtc($workspace).ToString('o');$issued=@((TWD-State).sources)
        [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$from[0],$from[1],$false)
        Feature-Require ((TWD-Identity) -and ($Row.GetRuntimeId()-join ',') -ceq $id -and
            $Row.Current.BoundingRectangle.Equals($box) -and $Row.Current.IsControlElement -and $Row.Current.IsContentElement) 'The exact source row changed before its press.'
        $island=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$from[0],$from[1])
        $proof=$null;$held=@()
        try {
            $proof=[AvenPinnedInput]::BeginTabWindowDrag($featureOwner,$featurePid,$birth,$exe,$island,
                $Page.viewport,$Page.renderer,$frame,$Destination,$from[0],$from[1])
            [AvenPinnedInput]::MoveHeldTabWindowDrag($proof)
            $held=@(Wait-For 'the real source-created external ghost' {
                $scene=@([AvenPinnedInput]::ObserveHeldTabWindowDrag($proof));if($scene.Count -eq 8){$scene}
            })
            Feature-Require ((Saved-Workspace -Digest) -ceq $digest -and [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -ceq $write -and
                (Feature-JsonEqual @((TWD-State).sources) $issued)) 'Hover saved state or requested another document.'
            TWD-CaptureGhost $proof $Label
            if($Cancel) {
                [AvenPinnedInput]::PressEscape($featureOwner,$featurePid,[IntPtr]$held[2])
                $hidden=$false
                for($sample=0;$sample -lt 20;$sample++) {
                    Feature-Require (TWD-Owner $featureOwner) 'Escape retired the source before pointer release.'
                    if(@([AvenPinnedInput]::TabWindowDragGhost($featureOwner,$featurePid)).Count -eq 0){$hidden=$true;break}
                    Start-Sleep -Milliseconds 25
                }
                Feature-Require $hidden 'Escape did not dismiss the preview before pointer release.'
            }
        } finally {if($proof){$proof.Dispose()}}
        Wait-For 'the drag preview retires on release' {
            (TWD-Identity) -and @([AvenPinnedInput]::TabWindowDragGhost($featureOwner,$featurePid)).Count -eq 0
        }|Out-Null
        $case.gestures.Add(@{label=$Label;source=$featureOwner.ToInt64();from=$from;destination=$Destination.Point.ToString();
            desktop=$Destination.Desktop;ghost=if($held.Count){$held[0]}else{$null};cancel=$Cancel})
        if($Cancel) {
            Wait-For 'Escape restores the exact source without a focus repair' {
                $queue=[AvenPinnedInput]::ProbeGuiState($featureOwner)
                (TWD-Identity) -and $queue.Count -eq 7 -and $queue[3] -eq $held[2] -and $queue[4] -eq 0 -and
                    @([AvenPinnedInput]::TabWindowDragGhost($featureOwner,$featurePid)).Count -eq 0 -and
                    ($Row.GetRuntimeId()-join ',') -ceq $id -and $Row.Current.IsControlElement -and $Row.Current.IsContentElement
            }|Out-Null
            Feature-Require ((Saved-Workspace -Digest) -ceq $digest -and (Feature-JsonEqual @((TWD-State).sources) $issued)) 'Cancel changed the saved/model/request baseline.'
        }
    }

    $source=Wait-For 'the exact initial source document' {TWD-Page primary $Original.token}
    $root=[Windows.Automation.AutomationElement]::FromHandle($source.viewport)
    $history=Find-Named $root 'Advance multiwindow history' $featureButton
    Feature-Require ([bool]$history) 'The synthetic source lost its history action.'
    $initialDocument=(TWD-Read $source 'Multiwindow document state')|ConvertFrom-Json
    Feature-Click $history $source.viewport
    Feature-Click $source.field $source.viewport;Feature-Type $source.field 'featuredraft' -Replace
    Wait-For 'the source trusted draft and history settle' {
        (Feature-DomWitness $source).trusted_input -ceq 'featuredraft' -and
            (((TWD-Read $source 'Multiwindow document state')|ConvertFrom-Json).history_state.step -eq 1)
    }|Out-Null
    $sourceBefore=TWD-Remember $source
    $before=@([AvenPinnedInput]::VisibleRegularChildren($featurePid))
    Feature-Key ControlN
    $target=Wait-For 'one explicit setup regular window' {TWD-NewOwner $before}
    $case.owners.target=$target;$featureOwner=$target
    $command=Wait-For 'the new regular command field' {Feature-Command}
    Feature-Type $command $targetUrl;Feature-Key Enter
    $targetPage=Wait-For 'the target synthetic document in the same personal profile' {TWD-Page $targetRole}
    Feature-Click $targetPage.field $targetPage.viewport;Feature-Type $targetPage.field 'targetdraft' -Replace
    Wait-For 'the target trusted draft settles' {(Feature-DomWitness $targetPage).trusted_input -ceq 'targetdraft'}|Out-Null
    $targetBefore=TWD-Remember $targetPage
    Feature-Require ($targetBefore.profile.cookie -ceq 'personal' -and $sourceBefore.profile.cookie -ceq 'personal') 'The focused witness requires one inherited personal profile.'
    $targetTab=Wait-For 'the exact target ordinary tab identity' {
        $rows=@((Saved-Workspace).spaces.tabs|Where-Object {$_.url -ceq $targetUrl});if($rows.Count -eq 1){$rows[0].id}
    }

    $case.phase='keyboard-row-menu';$feature.phase='tab-window-keyboard-row-menu'
    $reveal=Feature-One 'Scroll to Selected Tab' $featureButton;if($reveal){Feature-Click $reveal}
    $row=Wait-For 'the target ordinary row for its real keyboard menu' {TWD-Row $targetTab};$rowID=$row.GetRuntimeId()-join ','
    Feature-Button 'Aven Menu';Feature-Key Escape
    $reached=$false
    for($step=0;$step -lt 96;$step++){Feature-Key Tab;$focus=Feature-Focus;if($focus -and $focus.id -ceq $rowID){$reached=$true;break}}
    if(!$reached){$case.pending.Add('Keyboard Tab did not reach the exact ordinary row for Show in New Window.');return}
    Feature-Key ContextMenu $rowID
    $menu=Feature-One 'Show in New Window' $featureMenuItem
    if(!$menu){Feature-Key Escape;$case.pending.Add('The real ordinary-row Show in New Window menu seam is unavailable.');return}
    $before=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));$savedBefore=@((Saved-Workspace).regularWindowStates.id);$menuSource=$featureOwner
    $menuID=$menu.GetRuntimeId()-join ',';$menuReached=$false
    for($step=0;$step -lt 24;$step++) {
        $focus=Feature-Focus
        if($focus -and $focus.id -ceq $menuID){$menuReached=$true;break}
        Feature-Key Down
    }
    Feature-Require $menuReached 'Normal menu navigation did not focus Show in New Window.'
    Feature-Key Enter $menuID
    $target=Wait-For 'one new owner after the genuine row-menu command' {TWD-NewOwner $before}
    Wait-For 'the emptied menu source retires' {![AvenPinnedInput]::IsWindow($menuSource)}|Out-Null
    $case.owners.Remove('target');$case.owners.target=$target;$featureOwner=$target
    $targetRecord=Wait-For 'the menu-created saved regular identity' {TWD-Record $savedBefore $targetTab}
    $targetPage=Wait-For 'the retained menu-transferred target document' {TWD-Page $targetRole $targetBefore.token}
    TWD-Retained $targetPage $targetBefore;TWD-Pulse $targetPage;TWD-TabsOnly
    Feature-Require (@([AvenPinnedInput]::TabWindowDragGhost($menuSource,$featurePid)).Count -eq 0 -and
        ([AvenPinnedInput]::ProbeGuiState($target))[4] -eq 0) 'The explicit menu command fabricated pointer capture or a drag ghost.'
    $case.checks.Add('real-keyboard-row-menu-detach-retained-document-no-fake-capture-empty-source-close')

    Feature-Require (TWD-SetupActivate $featurePrimary) 'No exposed exact source caption is available for explicit setup.'
    $featureOwner=$featurePrimary
    $source=Wait-For 'the original source after explicit setup activation' {TWD-Page primary $sourceBefore.token}
    TWD-Retained $source $sourceBefore
    $sourceFrame=[AvenPinnedInput]::TabWindowDragFrame($featureOwner,$featurePid)
    $targetFrame=[AvenPinnedInput]::TabWindowDragFrame($target,$featurePid)
    $workArea=[AvenPinnedInput]::WorkArea($featureOwner);$outside=$null
    foreach($fraction in @(0.15,0.35,0.65,0.85)) {
        foreach($vertical in @(0.15,0.35,0.65,0.85)) {
            $x=[int]($workArea.Left+$workArea.Width*$fraction);$y=[int]($workArea.Top+$workArea.Height*$vertical)
            if($sourceFrame.Contains($x,$y) -or $targetFrame.Contains($x,$y)){continue}
            $candidate=[AvenPinnedInput]::TryTabWindowDragDesktop($x,$y)
            if($candidate){$outside=$candidate;break}
        }
        if($outside){break}
    }
    if(!$outside){$case.pending.Add('No unobstructed desktop point is admitted; a separately bound existing inert underlay is required.');return}
    $case.outside_admission=@{window=$outside.Window.ToInt64();pid=$outside.Pid;point=$outside.Point.ToString();frame=$outside.Frame.ToString()}
    $case.phase='outside-cancel';$feature.phase='tab-window-outside-cancel'
    $sourceRow=Wait-For 'the exact original drag row' {TWD-Row $sourceTab}
    TWD-Drag -Page $source -Row $sourceRow -Destination $outside -Cancel $true -Label 'cancel'
    $source=Wait-For 'the retained original after Escape' {TWD-Page primary $sourceBefore.token};TWD-Retained $source $sourceBefore -SameEndpoint
    $case.checks.Add('direct-first-exit-unclipped-preview-Escape-source-restoration-no-save-no-load')

    $case.phase='outside-detach';$feature.phase='tab-window-outside-detach'
    $before=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));$savedBefore=@((Saved-Workspace).regularWindowStates.id)
    $sourceRow=Wait-For 'the same original row before genuine outside release' {TWD-Row $sourceTab}
    TWD-Drag -Page $source -Row $sourceRow -Destination $outside -Cancel $false -Label 'detach'
    $detached=Wait-For 'one actual nonprivate detached owner' {TWD-NewOwner $before}
    $case.owners.detached=$detached;$featureOwner=$detached
    $detachedRecord=Wait-For 'one detached saved identity selecting the exact tab' {TWD-Record $savedBefore $sourceTab}
    $source=Wait-For 'the original document in its new standalone owner' {TWD-Page primary $sourceBefore.token}
    TWD-Retained $source $sourceBefore;TWD-Pulse $source;TWD-TabsOnly
    $case.checks.Add('physical-outside-release-one-nonprivate-tabs-only-owner-retained-document-focus-trusted-input')

    $case.phase='return-to-owned-window';$feature.phase='tab-window-owned-return'
    $targetRoot=[Windows.Automation.AutomationElement]::FromHandle($target)
    $targetName=(TWD-Tab $targetTab).title
    $targetRows=@(foreach($name in @($targetName,($targetName+', selected'))){
        $item=Find-Named $targetRoot $name $featureButton;if($item -and !$item.Current.IsOffscreen){$item}
    })
    Feature-Require ($targetRows.Count -eq 1) 'The known receiving ordinary row is not uniquely exposed.'
    $box=$targetRows[0].Current.BoundingRectangle
    $destination=[AvenPinnedInput]::TabWindowDragTarget($target,$featurePid,
        [AvenPinnedInput]::TabWindowDragFrame($target,$featurePid),[int]($box.Left+$box.Width/2),[int]($box.Top+$box.Height*0.75))
    $sourceRow=Wait-For 'the sole detached ordinary row' {TWD-Row $sourceTab}
    TWD-Drag -Page $source -Row $sourceRow -Destination $destination -Cancel $false -Label 'return'
    Wait-For 'the emptied detached source HWND retires' {![AvenPinnedInput]::IsWindow($detached)}|Out-Null
    $case.owners.Remove('detached');$featureOwner=$target
    $source=Wait-For 'the retained original in the receiving owner' {TWD-Page primary $sourceBefore.token}
    TWD-Retained $source $sourceBefore;TWD-Pulse $source
    $saved=Saved-Workspace
    Feature-Require (@($saved.regularWindowStates|Where-Object {$_.id -ceq $detachedRecord.id}).Count -eq 0 -and
        @($saved.regularWindowStates|Where-Object {$_.id -ceq $targetRecord.id}).Count -eq 1 -and
        (TWD-Owner $target) -and (TWD-Owner $featurePrimary)) 'Return retired the destination/primary or retained the empty source record.'
    $order=@(@($saved.spaces|Where-Object {$_.id -ceq $personal.id})[0].tabs.id)
    Feature-Require (@($order|Where-Object {$_ -ceq $targetTab}).Count -eq 1 -and
        @($order|Where-Object {$_ -ceq $sourceTab}).Count -eq 1 -and
        [Array]::IndexOf($order,$targetTab) -lt [Array]::IndexOf($order,$sourceTab)) 'The lower receiving-row band did not append once after its exact tab.'
    $case.checks.Add('physical-owned-return-destination-native-AX-focus-trusted-input-empty-source-only-retirement')

    $case.phase='retained-history';$feature.phase='tab-window-retained-history'
    $returned=TWD-Remember $source
    Feature-Button 'Back'
    Wait-For 'Back visits the retained first entry with its draft' {
        $page=TWD-Page primary $sourceBefore.token
        if(!$page){return}
        $document=(TWD-Read $page 'Multiwindow document state')|ConvertFrom-Json
        $document.href -ceq $initialDocument.href -and $document.history_length -eq $sourceBefore.document.history_length -and
            $document.draft -ceq $sourceBefore.value -and $page.renderer -eq $sourceBefore.renderer
    }|Out-Null
    Feature-Button 'Forward'
    $source=Wait-For 'Forward visits the retained second entry' {
        $page=TWD-Page primary $sourceBefore.token
        if($page -and (Feature-JsonEqual ((TWD-Read $page 'Multiwindow document state')|ConvertFrom-Json) $sourceBefore.document)){$page}
    }
    TWD-Retained $source $returned -SameEndpoint
    $case.checks.Add('Back-and-Forward-retain-one-document-renderer-and-draft')

    $case.phase='normal-cleanup';$feature.phase='tab-window-normal-cleanup'
    $knownTokens=@($sourceBefore.token,$targetBefore.token);$cleanup=@{decisions=0;seen=@()}
    foreach($owner in @($target,$featurePrimary)) {
        if($script:browser.HasExited -or ![AvenPinnedInput]::IsWindow($owner)){continue}
        Feature-Require (TWD-Owner $owner) 'Normal cleanup owner changed identity.'
        $featureOwner=$owner;$cleanup.seen=@((Fixture-State).events)
        [AvenPinnedInput]::RequireIdleMouse()
        Feature-Require ([AvenPinnedInput]::IsDefaultInputDesktop() -and
            ([AvenPinnedInput]::ProbeGuiState($owner))[4] -eq 0) 'Normal own cleanup lost its desktop or idle capture.'
        Feature-Require ([AvenPinnedInput]::PostMessage($owner,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request one normal own window close.'
        Wait-For 'normal own close or exact synthetic unload decision' {
            if(![AvenPinnedInput]::IsWindow($owner)){return $true}
            $front=[AvenPinnedInput]::GetForegroundWindow()
            if([AvenPinnedInput]::Owner($front) -eq $featurePid -and
                ($front -eq $owner -or [AvenPinnedInput]::ModalOwner($front) -eq $owner) -and
                (Feature-One 'Leave' $featureButton) -and (Feature-One 'Cancel' $featureButton)) {
                $new=@((Fixture-State).events|Where-Object {$_ -cnotin $cleanup.seen -and $_ -clike '/event/feature/*/beforeunload/*'})
                Feature-Require ($new.Count -eq 1 -and @($knownTokens|Where-Object {$new[0] -clike ('/event/feature/'+$_+'/beforeunload/*')}).Count -eq 1 -and $cleanup.decisions -lt 2) 'An unknown or excess unload prompt blocked cleanup.'
                $cleanup.seen=@((Fixture-State).events);$cleanup.decisions++;Feature-UnloadDecision Leave
            }
            $false
        }|Out-Null
    }
    Wait-For 'the fixture browser exits normally' {$script:browser.Refresh();$script:browser.HasExited}|Out-Null
    Feature-Require ($script:browser.ExitCode -is [int] -and $script:browser.ExitCode -eq 0) 'The synthetic browser did not return typed Int32 zero.'
    $case.cleanup=@{normal_exit=$true;exit_code=$script:browser.ExitCode;own_unload_decisions=$cleanup.decisions}
    $case.phase='complete'
}
