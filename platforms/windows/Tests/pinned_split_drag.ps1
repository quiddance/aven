# First regular Split-drag witness; uses the public pinned entry, MultiWindow server and owned cleanup.
function Read-PinnedSplitDragAdmission($StageBefore, [string]$StageReceipt, [string]$MetadataReceipt) {
    if ((Get-FileHash -LiteralPath $StageReceipt).Hash -ine $StageBefore.receipt_sha256) {
        throw 'The Split stage receipt changed before metadata admission.'
    }
    $stageProof = Get-Content -LiteralPath $StageReceipt -Raw | ConvertFrom-Json
    $item = Get-Item -LiteralPath $MetadataReceipt -Force
    if ($item.PSIsContainer -or ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        $item.Length -le 0 -or $item.Length -gt 1048576) { throw 'Split metadata must be one bounded ordinary file.' }
    $digest = (Get-FileHash -LiteralPath $item.FullName).Hash
    if ($digest -ine $stageProof.metadata_receipt_sha256) { throw 'Split metadata is not linked by this exact stage receipt.' }
    $proof = Get-Content -LiteralPath $item.FullName -Raw | ConvertFrom-Json
    if ((Get-FileHash -LiteralPath $item.FullName).Hash -ine $digest -or
        $proof.Native.sha256 -ine $StageBefore.binaries.'chrome.dll' -or
        $proof.UI.sha256 -ine $StageBefore.binaries.'AvenWinUI.dll' -or
        $proof.Core.sha256 -ine $StageBefore.binaries.'AvenCoreDesktopBridge.dll' -or
        $proof.UI.only_addition.AvenGetPinnedSplitDropApi1 -ne 89 -or
        @($proof.UI.only_addition.PSObject.Properties).Count -ne 1 -or
        !$proof.UI.API1_87_Motion88_unchanged -or !$proof.Native.old_exports_unchanged -or
        !$proof.Core.old_ordinals_holes_unchanged -or
        $proof.paired_header.getter -cne 'AvenGetPinnedSplitDropApi1' -or
        $proof.paired_header.version -ne 1 -or $proof.paired_header.size -ne 32 -or
        ($proof.paired_header.function_pointer_offsets -join ',') -cne '8,16,24' -or
        $proof.paired_header.actual_ARM64_syntax_exit -ne 0) {
        throw 'SplitDrag requires the matched regular API89 contract, not the older API75 alone.'
    }
    [pscustomobject]@{metadata_sha256=$digest;stage_receipt_sha256=$StageBefore.receipt_sha256;
        native=$proof.Native.sha256;ui=$proof.UI.sha256;core=$proof.Core.sha256;ordinal=89;version=1;size=32}
}

function Invoke-PinnedSplitDragWitness($Original) {
    $drag = [ordered]@{phase='setup';checks=[Collections.Generic.List[string]]::new();
        gestures=[Collections.Generic.List[object]]::new();pending=@('child/private owners','2-to-3-to-4 and fifth-pane refusal',
        'outbound placement, cancel, capture loss and save refusal','display, reduced-motion and accessibility matrices')}
    $feature.split_drag = $drag
    $identity = Browser-Identity
    $birth = $script:browser.StartTime.ToUniversalTime().Ticks
    $drag.process = @{pid=$featurePid;creation_ticks=$identity.CreationDate.ToUniversalTime().Ticks;retained_start_ticks=$birth;
        stage_receipt=$report.stage_before.receipt_sha256;metadata=$report.split_drag_admission.metadata_sha256}
    function SD-Identity {
        !$script:browser.HasExited -and $script:browser.Id -eq $featurePid -and
            $script:browser.StartTime.ToUniversalTime().Ticks -eq $birth
    }
    Feature-Require ([bool]$report.split_drag_admission) 'Split metadata admission must finish before browser launch.'
    Feature-Require ($featureOwner -eq $featurePrimary -and $script:seed.feature_case -ceq 'MultiWindow' -and
        $identity.CommandLine -notmatch '(?:^|\s)--force-renderer-accessibility(?:=|\s|$)') 'SplitDrag needs the exact regular primary fixture and default accessibility.'
    $spaceID = $script:seed.spaces.personal.id
    $aRole = 'split-personal-a'
    $panes = @()
    function SD-State { (Invoke-WebRequest -UseBasicParsing -Uri ($script:seed.origin+'/multi-window-state') -TimeoutSec 2).Content | ConvertFrom-Json }
    function SD-Space { @((Saved-Workspace).spaces | Where-Object {$_.id -ceq $spaceID})[0] }
    function SD-Read($Node) {
        $pattern = $Node.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
        Feature-Require $pattern.Current.IsReadOnly 'The Split witness must remain read-only.'
        $pattern.Current.Value
    }
    function SD-Page([string]$Role) {
        if ($Role -ceq 'primary') { return (Feature-Page) }
        $issued = @((SD-State).sources | Where-Object {$_.role -ceq $Role})
        Feature-Require ($issued.Count -le 1) 'A Split fixture document reloaded or cloned.'
        if ($issued.Count -ne 1) { return }
        $found = @(foreach ($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
            if ([AvenPinnedInput]::GetParent($viewport) -ne $featureOwner -or [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1') { continue }
            $root = [Windows.Automation.AutomationElement]::FromHandle($viewport)
            $field = Find-Named $root ('Feature draft '+$Role) $featureEdit
            $marker = Find-Named $root ('Feature document '+$issued[0].token) ([Windows.Automation.ControlType]::Text)
            if (!$field -or !$marker -or $field.Current.IsOffscreen -or !$field.Current.IsEnabled) { continue }
            $box = $field.Current.BoundingRectangle
            if (!$box.IsEmpty -and [AvenPinnedInput]::PageHit($featureOwner,$featurePid,[int]($box.Left+$box.Width/2),[int]($box.Top+$box.Height/2)) -eq $viewport) {
                [pscustomobject]@{viewport=$viewport;field=$field;token=$issued[0].token;id=($field.GetRuntimeId()-join ',');value=(Field-Value $field)}
            }
        })
        Feature-Require ($found.Count -le 1) 'The Split page has ambiguous native endpoints.'
        if ($found.Count -eq 1) { $found[0] }
    }
    function SD-Reveal($Page, $Control) {
        Feature-Require ([bool]$Control) 'The original Split page lost its exact visibility target.'
        $controlID = $Control.GetRuntimeId()-join ','
        $name = $Control.Current.Name
        $type = $Control.Current.ControlType
        $draft = Field-Value $Page.field
        $bounds = [AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Page.viewport)
        $endpoint = {
            param($Node)
            for ($step=0; $step -lt 20 -and $Node; $step++) {
                if ($Node.Current.ProcessId -ne $featurePid) { return [IntPtr]::Zero }
                $native = [IntPtr]$Node.Current.NativeWindowHandle
                if ($native -ne [IntPtr]::Zero -and
                    [AvenPinnedInput]::ClassName($native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                    [AvenPinnedInput]::GetParent($native) -eq $Page.viewport) { return $native }
                $Node = [Windows.Automation.TreeWalker]::RawViewWalker.GetParent($Node)
            }
            [IntPtr]::Zero
        }
        $renderer = & $endpoint $Page.field
        $current = {
            if (!(SD-Identity) -or [AvenPinnedInput]::GetForegroundWindow() -ne $featureOwner -or
                ![AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid) -or
                [AvenPinnedInput]::Owner($Page.viewport) -ne $featurePid -or
                [AvenPinnedInput]::GetParent($Page.viewport) -ne $featureOwner -or
                ![AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Page.viewport).Equals($bounds) -or
                $renderer -eq [IntPtr]::Zero -or [AvenPinnedInput]::Owner($renderer) -ne $featurePid -or
                [AvenPinnedInput]::GetParent($renderer) -ne $Page.viewport -or
                ![AvenPinnedInput]::IsWindowVisible($renderer) -or ![AvenPinnedInput]::IsWindowEnabled($renderer) -or
                $Page.field.Current.ProcessId -ne $featurePid -or ($Page.field.GetRuntimeId()-join ',') -cne $Page.id -or
                (Field-Value $Page.field) -cne $draft -or $Control.Current.ProcessId -ne $featurePid -or
                ($Control.GetRuntimeId()-join ',') -cne $controlID -or $Control.Current.Name -cne $name -or
                $Control.Current.ControlType -ne $type -or !$Control.Current.IsEnabled -or
                (& $endpoint $Page.field) -ne $renderer -or (& $endpoint $Control) -ne $renderer) { return $false }
            $marker = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($renderer)) ('Feature document '+$Page.token) ([Windows.Automation.ControlType]::Text)
            $null -ne $marker
        }
        Feature-Require (& $current) 'The original actor, document or Split visibility target changed.'
        $scrolled = $Control.Current.IsOffscreen
        if ($scrolled) {
            $pattern = $Control.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern)
            Feature-Require (& $current) 'The exact Split scroll target changed before visibility preparation.'
            $pattern.ScrollIntoView()
        }
        Wait-For 'the same owned Split control visible after natural scrolling' {
            Feature-Require (& $current) 'The retained Split control changed during visibility preparation.'
            !$Control.Current.IsOffscreen -and !$Control.Current.BoundingRectangle.IsEmpty
        } | Out-Null
        if (!$drag.Contains('visibility_preparations')) { $drag.Add('visibility_preparations',[Collections.Generic.List[object]]::new()) }
        $drag.visibility_preparations.Add(@{control=$controlID;document=$Page.token;renderer=$renderer.ToInt64();scroll_into_view_calls=[int]$scrolled;visible=$true})
    }

    function SD-Remember([string]$Role, [string]$Tab) {
        $page = Wait-For 'the live Split document before recording identity' { SD-Page $Role }
        Feature-Click $page.field $page.viewport
        $suffix = if ($Role -ceq 'primary') { '' } else { ' '+$Role }
        $root = [Windows.Automation.AutomationElement]::FromHandle($page.viewport)
        $document = Find-Named $root ('Multiwindow document state'+$suffix) $featureEdit
        $profileControl = Find-Named $root ('Multiwindow profile state'+$suffix) $featureEdit
        $trusted = Find-Named $root ('Feature trusted input'+$suffix) $featureEdit
        $marker = Find-Named $root ('Feature document '+$page.token) ([Windows.Automation.ControlType]::Text)
        Feature-Require ($document -and $profileControl -and $trusted -and $marker) 'The exact Split document lost its public witnesses.'
        $native = Wait-For 'the exact focused Split renderer' {
            $focus = Feature-Focus
            if (!$focus -or $focus.id -cne $page.id) { return }
            $current = $focus.native
            for ($step=0; $step -lt 16 -and $current -ne [IntPtr]::Zero; $step++) {
                if ([AvenPinnedInput]::ClassName($current) -ceq 'Chrome_RenderWidgetHostHWND' -and
                    [AvenPinnedInput]::GetParent($current) -eq $page.viewport) { return $current }
                $current = [AvenPinnedInput]::GetParent($current)
            }
        }
        $state = (SD-Read $document) | ConvertFrom-Json
        $profileValue = (SD-Read $profileControl) | ConvertFrom-Json
        Feature-Require ($state.token -ceq $page.token -and $state.draft -ceq $page.value -and
            $state.history_state.step -eq 1 -and $profileValue.token -ceq $page.token -and
            $profileValue.cookie -ceq 'personal' -and $profileValue.storage -ceq 'personal' -and
            (SD-Read $trusted) -ceq $page.value) 'The trusted Split draft, history or actual profile witness differs.'
        [pscustomobject]@{role=$Role;tab=$Tab;page=$page;renderer=$native;document_node=$document;document=$state;
            profile_node=$profileControl;profile=$profileValue;trusted=$trusted;marker=$marker}
    }
    function SD-Documents {
        if (!(SD-Identity)) { return $false }
        foreach ($pane in $panes) {
            $page = $pane.page
            if ($page.field.Current.ProcessId -ne $featurePid -or ($page.field.GetRuntimeId()-join ',') -cne $page.id -or
                (Field-Value $page.field) -cne $page.value -or $pane.marker.Current.Name -cne ('Feature document '+$page.token) -or
                !(Feature-JsonEqual ((SD-Read $pane.document_node)|ConvertFrom-Json) $pane.document) -or
                !(Feature-JsonEqual ((SD-Read $pane.profile_node)|ConvertFrom-Json) $pane.profile) -or
                (SD-Read $pane.trusted) -cne $page.value -or
                [AvenPinnedInput]::Owner($pane.renderer) -ne $featurePid -or
                [AvenPinnedInput]::GetParent($pane.renderer) -ne $page.viewport) { return $false }
        }
        (Feature-JsonEqual @((SD-State).sources) $requests)
    }
    function SD-Row($Pane) {
        $space = SD-Space
        $tab = @($space.tabs | Where-Object {$_.id -ceq $Pane.tab})[0]
        $title = if ($tab.customTitle) { $tab.customTitle } else { $tab.title }
        $groups = @($space.splits | Where-Object {$_.tabIDs -ccontains $Pane.tab})
        Feature-Require ($groups.Count -le 1) 'The Split source belongs to duplicate groups.'
        if ($groups.Count -eq 1) {
            $order = @($groups[0].tabIDs)
            $position = [Array]::IndexOf($order,$Pane.tab)+1
            $title = 'Split pane '+$title+', pane '+$position+' of '+$order.Count
        }
        Feature-One $title $featureButton
    }
    function SD-Command {
        Wait-For 'the exact owned focused Add a Tab to Split View Edit' {
            $field = Feature-One 'Add a Tab to Split View' $featureEdit
            $focus = Feature-Focus
            if (!$field -or !$focus -or !$field.Current.IsEnabled -or !$field.Current.HasKeyboardFocus -or
                $focus.id -cne ($field.GetRuntimeId()-join ',')) { return }
            $site = [AvenPinnedInput]::DirectChild($featureOwner,$focus.native)
            $popup = [AvenPinnedInput]::GetAncestor($focus.native,2)
            if (($site -ne [IntPtr]::Zero -and [AvenPinnedInput]::ClassName($site) -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge') -or
                ([AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                 [AvenPinnedInput]::ModalOwner($popup) -eq $featureOwner)) { $field }
        }
    }
    function SD-Hover($Pane) {
        $page = SD-Page $Pane.role
        Feature-Require ($page -and $page.id -ceq $Pane.page.id) 'The hovered pane lost its original Edit.'
        Feature-Click $page.field $page.viewport
        $box = $page.field.Current.BoundingRectangle
        [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,[int]($box.Left+$box.Width/3),[int]($box.Top+$box.Height/2),$false)
        Wait-For 'the actual hovered Split grip' { Feature-One 'Split layout and pane actions' $featureButton }
    }
    function SD-SourcePoint([string]$Id, [int[]]$Point) {
        $node = [Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($Point[0],$Point[1]))
        for ($step=0; $step -lt 8 -and $node; $step++) {
            if ($node.Current.ProcessId -ne $featurePid) { return $false }
            if (($node.GetRuntimeId()-join ',') -ceq $Id) { return $true }
            $node = [Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($node)
        }
        $false
    }
    function SD-FocusPulse($Pane) {
        $focus = Wait-For 'automatic exact native and accessible focus after Split commit' {
            $current = Feature-Focus
            if ((SD-Identity) -and $current -and $current.front -eq $featureOwner -and $current.id -ceq $Pane.page.id -and
                ($current.native -eq $Pane.renderer -or [AvenPinnedInput]::IsChild($Pane.renderer,$current.native)) -and
                [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) { $current }
        }
        $null = [AvenPinnedInput]::TypeOwnedText($featureOwner,$featurePid,$focus.native,'x',[Func[bool]]{
            $current = Feature-Focus
            (SD-Identity) -and $current -and $current.native -eq $focus.native -and $current.id -ceq $Pane.page.id
        })
        Wait-For 'trusted append in the same committed Split document' { (SD-Read $Pane.trusted) -ceq ($Pane.page.value+'x') } | Out-Null
        Feature-Key Backspace $Pane.page.id
        Wait-For 'trusted Backspace restores the exact original Split draft and history' { SD-Documents } | Out-Null
        [pscustomobject]@{id=$focus.id;native=$focus.native.ToInt64();document=$Pane.page.token;no_focus_repair=$true}
    }

    Feature-Type $Original.field 'split-drag-source' -Replace
    $history = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($Original.viewport)) 'Advance multiwindow history' $featureButton
    SD-Reveal $Original $history
    Feature-Click $history $Original.viewport
    SD-Reveal $Original $Original.field
    $sourceID = (SD-Space).selectedTabID
    $source = SD-Remember primary $sourceID
    $before = Saved-Workspace
    Feature-Menu ('Add a Tab to Split View'+[char]0x2026)
    $command = SD-Command
    Feature-Type $command ($script:seed.origin+'/feature-page?multi='+$aRole) -Replace
    Feature-Key Enter ($command.GetRuntimeId()-join ',')
    $aPage = Wait-For 'one real second Split page' { SD-Page $aRole }
    $added = Wait-For 'one new ordinary saved Split pane' {
        $state = Saved-Workspace
        $rows = @($state.spaces.tabs | Where-Object {@($before.spaces.tabs.id) -cnotcontains $_.id})
        if ($rows.Count -eq 1 -and @((SD-Space).splits | Where-Object {@($_.tabIDs).Count -eq 2 -and $_.tabIDs -ccontains $sourceID}).Count -eq 1) { $rows[0] }
    }
    Feature-Click $aPage.field $aPage.viewport
    Feature-Type $aPage.field 'split-drag-incoming' -Replace
    $history = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($aPage.viewport)) ('Advance split history '+$aRole) $featureButton
    SD-Reveal $aPage $history
    Feature-Click $history $aPage.viewport
    SD-Reveal $aPage $aPage.field
    $a = SD-Remember $aRole $added.id
    $panes = @($source,$a)
    $requests = @((SD-State).sources)
    Feature-Require ($requests.Count -eq 2 -and @($requests.role|Sort-Object -Unique).Count -eq 2 -and
        $source.page.viewport -eq $a.page.viewport -and $source.renderer -ne $a.renderer -and (SD-Documents)) 'SplitDrag requires exactly two original live documents in one exact native viewport.'
    $baseline = Saved-Workspace
    $viewport = $source.page.viewport
    $menuBox = (Feature-One 'Aven Menu' $featureButton).Current.BoundingRectangle
    $island = [AvenPinnedInput]::IslandHit($featureOwner,$featurePid,[int]($menuBox.Left+$menuBox.Width/2),[int]($menuBox.Top+$menuBox.Height/2))
    Feature-Require ($island -ne [IntPtr]::Zero) 'The primary Split fixture needs its exact main island.'
    $frame = [AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid)
    $bounds = [AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$viewport)
    $dpi = [AvenPinnedInput]::GetDpiForWindow($featureOwner)

    foreach ($kind in @('grip-reorder','sidebar-first-drop')) {
        $feature.phase = 'split-drag-'+$kind
        $drag.phase = $kind
        $moving = $a
        if ($kind -ceq 'sidebar-first-drop') {
            $null = SD-Hover $a
            Feature-Click (Wait-For 'the actual pane detach control' { Feature-One 'Unsplit Tile' $featureButton })
            Wait-For 'both original pages detached with no saved Split' { @((SD-Space).splits).Count -eq 0 } | Out-Null
            Feature-Click (Wait-For 'the original source ordinary row' { SD-Row $source })
            Wait-For 'the original source selected before Sidebar drop' { (SD-Space).selectedTabID -ceq $source.tab } | Out-Null
            $control = Wait-For 'the exact inactive incoming Sidebar row' { SD-Row $a }
            $popup = [IntPtr]::Zero
        } else {
            $control = SD-Hover $a
            $box = $control.Current.BoundingRectangle
            $popup = [AvenPinnedInput]::GetAncestor([AvenPinnedInput]::PhysicalHitWindow([int]($box.Left+$box.Width/2),[int]($box.Top+$box.Height/2)),2)
            Feature-Require ([AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                [AvenPinnedInput]::ModalOwner($popup) -eq $featureOwner) 'The exact Split grip is not in its owned native popup.'
        }
        $sourceRow = Wait-For 'the exact current Sidebar source face' { SD-Row $moving }
        $rowID = $sourceRow.GetRuntimeId()-join ','
        $controlID = $control.GetRuntimeId()-join ','
        $controlName = $control.Current.Name
        $box = $control.Current.BoundingRectangle
        $from = @([int][Math]::Floor($box.Left+$box.Width/2),[int][Math]::Floor($box.Top+$box.Height/2))
        $lift = @($from[0]+[int][Math]::Ceiling(8*$dpi/96),$from[1])
        Feature-Require ($box.Contains([Windows.Point]::new($lift[0],$lift[1]))) 'The threshold point must stay inside this exact source control.'
        $modelReady = @{last='';same=0}
        Wait-For 'the current saved Split model settles before the physical press' {
            $value = (Saved-Workspace -Digest)+':'+[IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
            if ($value -ceq $modelReady.last) { $modelReady.same++ } else { $modelReady.last=$value; $modelReady.same=0 }
            $modelReady.same -ge 2
        } | Out-Null
        $digest = Saved-Workspace -Digest
        $write = [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
        $scene = [Func[bool]] { (Saved-Workspace -Digest) -ceq $digest -and
            [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -ceq $write -and (SD-Documents) -and
            [AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($frame) -and
            [AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$viewport).Equals($bounds) }
        $sourcePoint = @{point=$from}
        $sourceGuard = [Func[bool]] { $control.Current.ProcessId -eq $featurePid -and $control.Current.IsEnabled -and
            !$control.Current.IsOffscreen -and ($control.GetRuntimeId()-join ',') -ceq $controlID -and
            $control.Current.Name -ceq $controlName -and $control.Current.BoundingRectangle.Equals($box) -and
            (SD-SourcePoint $controlID $sourcePoint.point) }
        $sample = [ordered]@{kind=$kind;source_tab=$moving.tab;source_row=$rowID;source_control=$controlID;
            popup=$popup.ToInt64();from=$from;threshold=$lift;before_digest=$digest;before_write=$write}
        $drag.gestures.Add($sample)
        Feature-Require (@([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid)).Count -eq 0) 'An earlier drag ghost still exists.'
        Feature-Capture ('split-drag-'+$kind+'-before')
        $firstError = $null
        try {
            [AvenPinnedInput]::BeginSplitSourceDrag($featureOwner,$featurePid,$island,$popup,$from[0],$from[1],$sourceGuard,$scene)
            $initial = Wait-For 'capture by the exact pressed Split source' {
                $queue = [AvenPinnedInput]::ProbeGuiState($featureOwner)
                if ($queue.Count -ne 7 -or $queue[2] -ne $featureOwner.ToInt64() -or $queue[5] -ne 0 -or $queue[6] -ne 0 -or ($queue[1] -band 0x1e)) { throw 'The Split press lost its exact native queue.' }
                $site = if ($popup -ne [IntPtr]::Zero) { $popup } else { $island }
                if ($queue[4] -ne 0 -and $queue[3] -ne 0) {
                    $capture = [IntPtr]$queue[4]
                    Feature-Require ($capture -eq $site -or [AvenPinnedInput]::IsChild($site,$capture)) 'The pressed Split source acquired foreign capture.'
                    $queue
                }
            }
            $sample.initial_capture = $initial[4]
            $sample.initial_focus = $initial[3]
            $sourcePoint.point = $lift
            [AvenPinnedInput]::MoveSplitThreshold($featureOwner,$featurePid,$island,$popup,[IntPtr]$initial[4],[IntPtr]$initial[3],$lift[0],$lift[1],$sourceGuard,$scene)
            $handoff = Wait-For 'one exact source-to-Sidebar capture handoff and fresh inert ghost' {
                $state = [AvenPinnedInput]::SplitHandoffState($featureOwner,$featurePid,$island,$popup,[IntPtr]$initial[4],[IntPtr]::Zero,$scene)
                if ($state.Length -eq 4) { $state }
            }
            $capture = [IntPtr]$handoff[0]; $focus = [IntPtr]$handoff[1]; $ghost = [IntPtr]$handoff[2]; $generation = [long]$handoff[3]
            $sample.handoff = @{capture=$handoff[0];focus=$handoff[1];ghost=$handoff[2];generation=$generation}
            Feature-Require ([AvenPinnedInput]::HeldReorderPoint($lift[0],$lift[1])) 'The one threshold move did not reach its exact physical point.'
            $held = [Func[bool]] { [AvenPinnedInput]::SplitHeldScene($featureOwner,$featurePid,$island,$viewport,
                $source.renderer,$a.renderer,$frame,$bounds,$dpi,$capture,$focus,$ghost,$generation,$scene) -and
                $sourceRow.Current.ProcessId -eq $featurePid -and ($sourceRow.GetRuntimeId()-join ',') -ceq $rowID -and
                !$sourceRow.Current.IsControlElement -and !$sourceRow.Current.IsContentElement }
            Feature-Require ($held.Invoke()) 'The handed-off source did not retain its exact Raw face, documents, focus and capture.'
            # The board's middle-height outer thirds deterministically select side-by-side slots.
            $point = @($bounds.Left+[int]($bounds.Width*(0.15)), $bounds.Top+[int]($bounds.Height/2))
            if ($kind -ceq 'sidebar-first-drop') { $point[0] = $bounds.Left+[int]($bounds.Width*0.85) }
            $sample.drop = $point
            [AvenPinnedInput]::MoveHeldSplitPointer($featureOwner,$featurePid,$island,$viewport,$source.renderer,$a.renderer,$bounds,$ghost,$generation,$point[0],$point[1],$held)
            $previewReady = @{last='';same=0}
            Wait-For 'the owned Split preview settles while the saved model remains unchanged' {
                if (!$held.Invoke()) { throw 'The Split preview lost capture, source identity or precommit model purity.' }
                $firstFrame = [AvenPinnedInput]::SplitRendererFrame($viewport,$source.renderer,$a.renderer,$source.renderer,$bounds,$held)
                $secondFrame = [AvenPinnedInput]::SplitRendererFrame($viewport,$source.renderer,$a.renderer,$a.renderer,$bounds,$held)
                $value = $firstFrame.ToString()+':'+$secondFrame.ToString()
                if ($value -ceq $previewReady.last) { $previewReady.same++ } else { $previewReady.last=$value; $previewReady.same=0 }
                $previewReady.same -ge 2 -and !$moving.page.field.Current.IsOffscreen
            } | Out-Null
            $sample.before_release_digest = Saved-Workspace -Digest
            Feature-Require ($sample.before_release_digest -ceq $digest) 'The held preview published a model change before release.'
            # Reuse the existing guarded pixel copy, restricted to this live incoming renderer.
            $area = [AvenPinnedInput]::SplitRendererFrame($viewport,$source.renderer,$a.renderer,$moving.renderer,$bounds,$held)
            Feature-Require ($area.Contains($point[0],$point[1])) 'The visible ghost point must lie inside the exact held renderer crop.'
            $image = [AvenPinnedInput]::CaptureHeldSplit($featureOwner,$featurePid,$island,$viewport,$source.renderer,$a.renderer,$bounds,$ghost,$generation,$area,$held)
            try {
                $leaf = 'split-drag-'+$kind+'-held.png'
                $path = Join-Path $run $leaf
                $stream = [IO.File]::Open($path,[IO.FileMode]::CreateNew)
                try { $image.Save($stream,[Drawing.Imaging.ImageFormat]::Png) } finally { $stream.Dispose() }
                $sample.held_capture = @{artifact=$leaf;sha256=(Get-FileHash -LiteralPath $path).Hash;area=@($area.Left,$area.Top,$area.Width,$area.Height)}
            } finally { $image.Dispose() }
            Feature-Require ($held.Invoke()) 'The Split scene changed before its one release.'
            [AvenPinnedInput]::ReleaseOwnedDrag()
        } catch { $firstError = $_; throw }
        finally {
            try { [AvenPinnedInput]::ReleaseOwnedDrag() }
            catch { $sample.release_error = $_.Exception.Message; if (!$firstError) { throw } }
        }
        $expected = if ($kind -ceq 'grip-reorder') { @($a.tab,$source.tab) } else { @($source.tab,$a.tab) }
        Wait-For 'one complete committed Split order and selected incoming document after release' {
            $space = SD-Space
            $groups = @($space.splits | Where-Object {$_.tabIDs -ccontains $source.tab})
            $queue = [AvenPinnedInput]::ProbeGuiState($featureOwner)
            $space.selectedTabID -ceq $moving.tab -and $groups.Count -eq 1 -and $groups[0].layout -ceq 'sideBySide' -and
                (Feature-JsonEqual @($groups[0].tabIDs) $expected) -and $queue.Count -eq 7 -and $queue[4] -eq 0 -and
                @([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid)).Count -eq 0 -and (SD-Documents)
        } | Out-Null
        $sample.focus_return = SD-FocusPulse $moving
        $sample.committed_order = @((SD-Space).splits | Where-Object {$_.tabIDs -ccontains $source.tab})[0].tabIDs
        Feature-Capture ('split-drag-'+$kind+'-settled')
        $drag.checks.Add($kind+'-same-documents-drafts-history-profile-one-load-model-purity-order-capture-focus')
    }
    $after = Saved-Workspace
    Feature-Require (Feature-JsonEqual @($after.spaces.tabs.id|Sort-Object) @($baseline.spaces.tabs.id|Sort-Object)) 'Split dragging copied or removed a saved tab.'
    foreach ($oldSpace in $baseline.spaces) {
        if ($oldSpace.id -cne $spaceID) {
            Feature-Require (Feature-JsonEqual $oldSpace @($after.spaces|Where-Object {$_.id -ceq $oldSpace.id})[0]) 'Split dragging changed an unrelated Space.'
        }
    }
    Feature-Require (Feature-JsonEqual $baseline.regularWindowStates $after.regularWindowStates) 'Primary Split dragging changed another regular owner.'
    $drag.documents = @($panes | ForEach-Object { @{tab=$_.tab;token=$_.page.token;edit=$_.page.id;renderer=$_.renderer.ToInt64();history=$_.document.history_state} })
    $drag.requests = $requests
    $drag.phase = 'first_two_physical_drags_verified_broader_matrices_pending'
    $drag.scope = 'regular primary; exactly two fixture pages and two physical drags'
    # Clear only these synthetic trusted drafts, then use the entry's retained normal cleanup.
    foreach ($pane in $panes) {
        $page = SD-Page $pane.role
        Feature-Click $page.field $page.viewport
        Feature-Type $page.field '' -Replace
    }
    Feature-Exit
    $drag.retained_exit_code = $script:browser.ExitCode
    $drag.normal_browser_exit = $true
}
