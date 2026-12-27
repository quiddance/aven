# Separate regular two-pane group-close/visual witness; selected only by a reviewed RAM dispatch.
function Invoke-PinnedSplitGroupCloseWitness($Original) {
    $close = [ordered]@{phase='setup';status='running';checks=[Collections.Generic.List[string]]::new();
        decisions=[Collections.Generic.List[object]]::new();prompts=[Collections.Generic.List[object]]::new();pending=@('physical Split drags and larger groups',
        'private/child owners, save refusal and remaining display/accessibility matrices')}
    $feature.split_group_close = $close
    $feature.scenario = 'regular-split-group-close-ui1-to4'
    $report.scenario = $feature.scenario
    $close.scope = 'regular primary; one inactive two-pane group; visual capture, late veto and fresh all-consent only; no drag gesture'
    $close.route = $script:SplitGroupCloseRouteProof
    Feature-Require ($close.route -and $close.route.scenario -ceq 'NEW regular-split-group-close-ui1-to4' -and
        !$close.route.original_two_gesture_case_executed) 'This separate witness needs its exact reviewed RAM dispatch.'
    Feature-Require ($report.stage_before.receipt_sha256 -ieq 'B87E258B8616E3A9AF131133FA09A0CCFF46589C1879CF1F8ABAA15518579F3F' -and
        $report.stage_before.binaries.'chrome.dll' -ieq 'CC862949CCA14B618EA29FC9780688179E4EF32CCF8D9EF2C7034A2A2F291E4D' -and
        $report.stage_before.binaries.'AvenWinUI.dll' -ieq 'B6D66A6FB30F195AF289E903CF1A60B44B95E75C4A345C6355E767379558C7DB' -and
        $report.stage_before.binaries.'AvenCoreDesktopBridge.dll' -ieq 'C8E81345E5212DBFB12DC4977B25E5E737867CC70007A8D8F0D4E560EE04C6C9' -and
        $report.split_drag_admission.metadata_sha256 -ieq '9AF0D2AF96161086D16BA9C3B4EC1E0F8916DE07F5960B0573483AE5B0D65273') 'The group-close case requires the exact compiled layout-focus and menu tuple plus its linked API89 metadata.'
    $identity = Browser-Identity
    $birth = $script:browser.StartTime.ToUniversalTime().Ticks
    $close.process = @{pid=$featurePid;birth=$birth;stage=$report.stage_before.receipt_sha256;
        metadata=$report.split_drag_admission.metadata_sha256}
    function GC-Identity {
        !$script:browser.HasExited -and $script:browser.Id -eq $featurePid -and
            $script:browser.StartTime.ToUniversalTime().Ticks -eq $birth
    }
    Feature-Require ((GC-Identity) -and $featureOwner -eq $featurePrimary -and
        $script:seed.feature_case -ceq 'MultiWindow' -and [bool]$report.split_drag_admission -and
        [bool]$CaptureHelper -and $identity.CommandLine -notmatch '(?:^|\s)--force-renderer-accessibility(?:=|\s|$)') 'The separate group-close witness needs the exact admitted regular primary, default accessibility and owned capture.'
    $splitOwnerRole = 'primary'
    $splitSpaceKey = 'personal'
    $splitSpace = $script:seed.spaces.personal
    $splitSourceId = @((Saved-Workspace).spaces | Where-Object {$_.id -ceq $splitSpace.id})[0].selectedTabID
    $panes = @()
    $requests = @()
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

    function MW-SplitSelected($State,[string]$Tab) {
        if($splitOwnerRole -ceq 'primary'){@($State.spaces|Where-Object {$_.id -ceq $splitSpace.id})[0].selectedTabID -ceq $Tab}
        else {MW-Selection $State $savedIds[$splitOwnerRole] $splitSpace.id $Tab}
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

    function GC-Read($Node) {
        $pattern = $Node.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
        Feature-Require $pattern.Current.IsReadOnly 'The Split witness must remain read-only.'
        $pattern.Current.Value
    }

    function GC-Remember([string]$Role, [string]$Tab) {
        $page = Wait-For 'the live Split document before recording identity' { GC-Page $Role }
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
        $state = (GC-Read $document) | ConvertFrom-Json
        $profileValue = (GC-Read $profileControl) | ConvertFrom-Json
        Feature-Require ($state.token -ceq $page.token -and $state.draft -ceq $page.value -and
            $state.history_state.step -eq 1 -and $profileValue.token -ceq $page.token -and
            $profileValue.cookie -ceq 'personal' -and $profileValue.storage -ceq 'personal' -and
            (GC-Read $trusted) -ceq $page.value) 'The trusted Split draft, history or actual profile witness differs.'
        [pscustomobject]@{role=$Role;tab=$Tab;page=$page;renderer=$native;document_node=$document;document=$state;
            profile_node=$profileControl;profile=$profileValue;trusted=$trusted;marker=$marker}
    }

    function GC-Documents {
        if (!(GC-Identity)) { return $false }
        foreach ($pane in $panes) {
            $page = $pane.page
            if ($page.field.Current.ProcessId -ne $featurePid -or ($page.field.GetRuntimeId()-join ',') -cne $page.id -or
                (Field-Value $page.field) -cne $page.value -or $pane.marker.Current.Name -cne ('Feature document '+$page.token) -or
                !(Feature-JsonEqual ((GC-Read $pane.document_node)|ConvertFrom-Json) $pane.document) -or
                !(Feature-JsonEqual ((GC-Read $pane.profile_node)|ConvertFrom-Json) $pane.profile) -or
                (GC-Read $pane.trusted) -cne $page.value -or
                [AvenPinnedInput]::Owner($pane.renderer) -ne $featurePid -or
                [AvenPinnedInput]::GetParent($pane.renderer) -ne $page.viewport) { return $false }
        }
        (Feature-JsonEqual @((MW-State).sources) $requests)
    }

    function GC-SplitCommand {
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

    function GC-FocusPulse($Pane) {
        $focus = Wait-For 'automatic exact native and accessible focus after Split commit' {
            $current = Feature-Focus
            if ((GC-Identity) -and $current -and $current.front -eq $featureOwner -and $current.id -ceq $Pane.page.id -and
                ($current.native -eq $Pane.renderer -or [AvenPinnedInput]::IsChild($Pane.renderer,$current.native)) -and
                [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) { $current }
        }
        $null = [AvenPinnedInput]::TypeOwnedText($featureOwner,$featurePid,$focus.native,'x',[Func[bool]]{
            $current = Feature-Focus
            (GC-Identity) -and $current -and $current.native -eq $focus.native -and $current.id -ceq $Pane.page.id
        })
        Wait-For 'trusted append in the same committed Split document' { (GC-Read $Pane.trusted) -ceq ($Pane.page.value+'x') } | Out-Null
        Feature-Key Backspace $Pane.page.id
        Wait-For 'trusted Backspace restores the exact original Split draft and history' { GC-Documents } | Out-Null
        [pscustomobject]@{id=$focus.id;native=$focus.native.ToInt64();document=$Pane.page.token;no_focus_repair=$true}
    }

    function GC-Page([string]$Role) {
        if ($Role -ceq 'primary') { Feature-Page } else { MW-SplitPage $Role }
    }
    function GC-Snapshot {
        $digest = Saved-Workspace -Digest
        $state = Saved-Workspace
        $sources = @((MW-State).sources)
        Feature-Require ((Saved-Workspace -Digest) -ceq $digest) 'The saved-state baseline changed while recording it; no close action was taken.'
        [pscustomobject]@{digest=$digest;state=$state;requests=$sources}
    }
    function GC-Unchanged($Before) {
        Feature-Require ((GC-Identity) -and (Saved-Workspace -Digest) -ceq $Before.digest -and
            (Feature-JsonEqual (Saved-Workspace) $Before.state) -and
            (Feature-JsonEqual @((MW-State).sources) $Before.requests)) 'Pending or vetoed group close changed a saved member, order, selection, workspace bytes or document request.'
        $group = MW-SplitGroup 2
        Feature-Require ($group -and (Feature-JsonEqual $group $Before.group)) 'Pending group close lost its exact two-member saved group.'
    }
    function GC-Counts {
        $events = @((Fixture-State).events)
        $counts = @{}
        foreach ($pane in $members) {
            $counts[$pane.role] = @($events | Where-Object {$_ -clike ('/event/feature/'+$pane.page.token+'/beforeunload/*')}).Count
        }
        $counts
    }
    function GC-PendingMember($Baseline,[string[]]$Seen,$Before) {
        Wait-For 'one fresh real beforeunload from the next exact group member' {
            GC-Unchanged $Before
            $counts = GC-Counts
            $next = @()
            foreach ($pane in $members) {
                $delta = $counts[$pane.role]-$Baseline[$pane.role]
                Feature-Require ($delta -ge 0 -and $delta -le 1) 'A member close was replayed or its original event baseline changed.'
                if ($delta -eq 1 -and $Seen -cnotcontains $pane.role) { $next += $pane }
            }
            Feature-Require ($next.Count -le 1) 'More than one fresh member prompt appeared before the current decision.'
            if ($next.Count -eq 1) {
                $prompt = [AvenPinnedInput]::GetForegroundWindow()
                if ($prompt -eq $featureOwner -or [AvenPinnedInput]::Owner($prompt) -ne $featurePid -or
                    [AvenPinnedInput]::ModalOwner($prompt) -ne $featureOwner -or
                    [AvenPinnedInput]::IsWindowEnabled($featureOwner)) { return }
                $close.prompts.Add(@{role=$next[0].role;token=$next[0].page.token;tab=$next[0].tab;
                    beforeunload_baseline=$Baseline[$next[0].role];beforeunload_observed=$counts[$next[0].role];
                    hwnd=$prompt.ToInt64();owner=$featureOwner.ToInt64();pid=$featurePid})
                $next[0]
            }
        }
    }
    function GC-CloseInactive($Before) {
        Feature-Require (@((Saved-Workspace).spaces | Where-Object {$_.id -ceq $splitSpace.id})[0].selectedTabID -ceq $unrelated.tab) 'Close Split View must target the inactive group beside the unrelated selected tab.'
        MW-SplitRowMenu $a
        GC-Unchanged $Before
        Feature-Click (Wait-For 'the exact inactive group Close Split View menu command' {
            $item = Feature-One 'Close Split View' $featureMenuItem
            if ($item -and $item.Current.IsEnabled) { $item }
        })
    }
    function GC-Inspect($Pane) {
        $current = Wait-For 'the original document after its explicit deliberate selection' { GC-Page $Pane.role }
        Feature-Require ($current.token -ceq $Pane.page.token -and $current.id -ceq $Pane.page.id -and
            $current.viewport -eq $Pane.page.viewport -and $current.value -ceq $Pane.page.value -and
            (Feature-JsonEqual (MW-SplitDocument $Pane) $Pane.document)) 'Group close changed an original page, Edit, renderer endpoint, draft or history.'
        Feature-Click $current.field $current.viewport
        GC-FocusPulse $Pane
    }

    # Two dirty real pages in the same ordinary group, each with trusted history/draft witnesses.
    Feature-Type $Original.field 'group-close-source' -Replace
    $history = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($Original.viewport)) 'Advance multiwindow history' $featureButton
    Feature-Click $history $Original.viewport
    $source = GC-Remember primary $splitSourceId
    $beforeAdd = Saved-Workspace
    Feature-Menu ('Add a Tab to Split View'+[char]0x2026)
    $command = GC-SplitCommand
    Feature-Type $command ($script:seed.origin+'/feature-page?multi=split-personal-a') -Replace
    Feature-Key Enter ($command.GetRuntimeId()-join ',')
    $aPage = Wait-For 'the one real incoming group member' { GC-Page split-personal-a }
    $added = Wait-For 'one ordinary saved second member in the exact two-pane group' {
        $state = Saved-Workspace
        $rows = @($state.spaces.tabs | Where-Object {@($beforeAdd.spaces.tabs.id) -cnotcontains $_.id})
        $group = MW-SplitGroup 2
        if ($rows.Count -eq 1 -and $group -and $group.tabIDs -ccontains $rows[0].id) { $rows[0] }
    }
    Feature-Click $aPage.field $aPage.viewport
    Feature-Type $aPage.field 'group-close-incoming' -Replace
    $history = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($aPage.viewport)) 'Advance split history split-personal-a' $featureButton
    Feature-Click $history $aPage.viewport
    $a = GC-Remember split-personal-a $added.id
    $members = @($source,$a)
    $panes = $members
    $requests = @((MW-State).sources)
    Feature-Require ($requests.Count -eq 2 -and (GC-Documents)) 'The two-member setup replaced a document, draft, history or first request.'
    foreach ($pane in $members) {
        $tab = @((Saved-Workspace).spaces.tabs | Where-Object {$_.id -ceq $pane.tab})[0]
        Feature-Require (!$tab.pinned -and !$tab.essential -and !$tab.folderID) 'This scoped close witness requires two ordinary group members.'
    }
    $close.retained_members = @($members | ForEach-Object {@{role=$_.role;tab=$_.tab;token=$_.page.token;
        edit=$_.page.id;renderer=$_.renderer.ToInt64();draft=$_.page.value;document=$_.document;profile=$_.profile}})
    $hud = MW-SplitHover $a
    $close.active_visual = @{group=(MW-SplitGroup 2);source_row=(MW-SplitRow $source).Current.BoundingRectangle;
        selected_row=(MW-SplitRow $a).Current.BoundingRectangle;hud=$hud.Current.BoundingRectangle;
        selected=$a.tab;documents=@($members | ForEach-Object {@{tab=$_.tab;token=$_.page.token;edit=$_.page.id;renderer=$_.renderer.ToInt64()}})}
    Feature-Capture 'group-close-active-strip-ring-hud'
    $close.checks.Add('active-strip-selected-ring-and-hover-HUD-owned-capture')

    # One unrelated retained ordinary document makes the group inactive.
    $beforeUnrelated = Saved-Workspace
    Feature-Key ControlT
    $command = Feature-Command
    Feature-Type $command ($script:seed.origin+'/feature-page?multi=split-personal-b') -Replace
    Feature-Key Enter ($command.GetRuntimeId()-join ',')
    $page = Wait-For 'one real unrelated ordinary page' { GC-Page split-personal-b }
    $unrelatedTab = Wait-For 'one unrelated ordinary row without changing group membership' {
        $rows = @((Saved-Workspace).spaces.tabs | Where-Object {@($beforeUnrelated.spaces.tabs.id) -cnotcontains $_.id})
        if ($rows.Count -eq 1 -and (MW-SplitGroup 2) -and (MW-SplitSelected (Saved-Workspace) $rows[0].id)) { $rows[0] }
    }
    Feature-Click $page.field $page.viewport
    Feature-Type $page.field 'group-close-unrelated' -Replace
    $history = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($page.viewport)) 'Advance split history split-personal-b' $featureButton
    Feature-Click $history $page.viewport
    $unrelated = GC-Remember split-personal-b $unrelatedTab.id
    $requests = @((MW-State).sources)
    Feature-Require ($requests.Count -eq 3 -and @($requests.role | Sort-Object -Unique).Count -eq 3) 'The group witness loaded or cloned an existing document.'
    foreach ($role in @('split-personal-a','split-personal-b')) {
        $issued = @($requests | Where-Object {$_.role -ceq $role})
        Feature-Require ($issued.Count -eq 1 -and $issued[0].cookie -ceq 'personal') 'A new fixture page made its first request outside the inherited personal profile.'
    }
    $baseline = GC-Snapshot
    $baseline | Add-Member -NotePropertyName group -NotePropertyValue (MW-SplitGroup 2)
    $counts = GC-Counts
    $close.before_veto = @{digest=$baseline.digest;group=$baseline.group;selected=$unrelated.tab;beforeunload=$counts}
    $close.phase = 'inactive_leave_first_cancel_last'
    GC-CloseInactive $baseline
    $first = GC-PendingMember -Baseline $counts -Seen @() -Before $baseline
    Feature-UnloadDecision Leave
    $close.decisions.Add(@{attempt='late-veto';role=$first.role;token=$first.page.token;decision='Leave';baseline=$counts[$first.role]})
    $last = GC-PendingMember -Baseline $counts -Seen @($first.role) -Before $baseline
    GC-Unchanged $baseline
    Feature-Require ($last.tab -cne $first.tab) 'The late veto must belong to the other exact group member.'
    $close.first_approved_still_saved = $true
    Feature-UnloadDecision Cancel
    $close.decisions.Add(@{attempt='late-veto';role=$last.role;token=$last.page.token;decision='Cancel';baseline=$counts[$last.role]})
    Wait-For 'the real veto dismisses its prompt without changing the original owner' {
        [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner -and [AvenPinnedInput]::IsWindowEnabled($featureOwner)
    } | Out-Null
    GC-Unchanged $baseline
    $close.checks.Add('inactive-group-late-veto-no-intermediate-saved-member-order-selection-or-digest-change')

    # Saved digest is checked above before any deliberate selection used to inspect hidden members.
    $panes = @($unrelated)
    $close.unrelated_after_veto = GC-Inspect $unrelated
    $panes = $members
    $close.members_after_veto = @(foreach ($pane in $members) {
        MW-SplitSelect $pane
        GC-Inspect $pane
    })
    Feature-Require (GC-Documents) 'Late veto replaced a member approved earlier in the same attempt.'
    $close.checks.Add('late-veto-retains-both-documents-drafts-history-request-counts-and-strict-native-AX-page-input')
    MW-SplitSelect $unrelated
    $panes = @($unrelated)
    $null = GC-Inspect $unrelated
    $retry = GC-Snapshot
    $retry | Add-Member -NotePropertyName group -NotePropertyValue (MW-SplitGroup 2)
    Feature-Require (Feature-JsonEqual @($retry.group.tabIDs) @($baseline.group.tabIDs)) 'Deliberate inspection changed saved group order.'
    $retryCounts = GC-Counts
    $close.before_retry = @{digest=$retry.digest;group=$retry.group;beforeunload=$retryCounts}
    $close.phase = 'fresh_inactive_all_consent'
    GC-CloseInactive $retry
    $approved = @()
    for ($index=0; $index -lt 2; $index++) {
        $pending = GC-PendingMember -Baseline $retryCounts -Seen $approved -Before $retry
        GC-Unchanged $retry
        Feature-UnloadDecision Leave
        $close.decisions.Add(@{attempt='all-consent';role=$pending.role;token=$pending.page.token;decision='Leave';baseline=$retryCounts[$pending.role]})
        $approved += $pending.role
    }
    Feature-Require (@($approved | Sort-Object -Unique).Count -eq 2) 'All consent did not visit both exact original members.'
    $memberIds = @($members | ForEach-Object {$_.tab})
    $after = Wait-For 'all consent retires exactly the two intended saved members and group' {
        $state = Saved-Workspace
        if (@($state.spaces.tabs | Where-Object {$memberIds -ccontains $_.id}).Count -eq 0 -and (MW-SplitGroup 0) -and
            (MW-SplitSelected $state $unrelated.tab)) { $state }
    }
    $expected = @($retry.state.spaces.tabs.id | Where-Object {$memberIds -cnotcontains $_} | Sort-Object)
    Feature-Require (Feature-JsonEqual @($after.spaces.tabs.id | Sort-Object) $expected) 'Group close retired an unrelated saved tab.'
    foreach ($tab in $retry.state.spaces.tabs) {
        if ($memberIds -ccontains $tab.id) { continue }
        $current = @($after.spaces.tabs | Where-Object {$_.id -ceq $tab.id})
        Feature-Require ($current.Count -eq 1 -and (Feature-JsonEqual $tab $current[0])) 'Group close changed a surviving unrelated row.'
    }
    foreach ($space in $retry.state.spaces) {
        if ($space.id -ceq $splitSpace.id) { continue }
        Feature-Require (Feature-JsonEqual $space @($after.spaces | Where-Object {$_.id -ceq $space.id})[0]) 'Group close changed another Space.'
    }
    $beforeSpace = @($retry.state.spaces | Where-Object {$_.id -ceq $splitSpace.id})[0]
    $afterSpace = @($after.spaces | Where-Object {$_.id -ceq $splitSpace.id})[0]
    $remainingGroups = @($beforeSpace.splits | Where-Object {$_.tabIDs -cnotcontains $source.tab})
    Feature-Require ((Feature-JsonEqual @($afterSpace.splits) $remainingGroups) -and
        $after.selectedSpaceID -ceq $retry.state.selectedSpaceID -and
        (Feature-JsonEqual $after.regularWindowStates $retry.state.regularWindowStates) -and
        (Feature-JsonEqual @((MW-State).sources) $requests)) 'Group close changed another group, Space, owner or retained document request.'
    Wait-For 'the exact member renderer endpoints retire after all consent' {
        @($members | Where-Object {[AvenPinnedInput]::IsWindow($_.renderer)}).Count -eq 0
    } | Out-Null
    $close.unrelated_after_commit = GC-Inspect $unrelated
    $close.checks.Add('fresh-all-consent-exact-two-member-retirement-with-unrelated-document-and-selection-preserved')
    $close.final = @{group_absent=$true;removed=$memberIds;survivor=$unrelated.tab;requests=$requests;beforeunload=(GC-Counts)}
    Feature-Capture 'group-close-unrelated-survivor'
    Feature-Require ($close.checks.Count -eq 4 -and $close.decisions.Count -eq 4 -and $close.prompts.Count -eq 4) 'The scoped group-close witness missed a required visual/veto/consent check.'
    $page = GC-Page $unrelated.role
    Feature-Click $page.field $page.viewport
    Feature-Type $page.field '' -Replace
    Feature-Exit
    $close.retained_exit_code = $script:browser.get_ExitCode()
    Feature-Require ($close.retained_exit_code.GetType().FullName -ceq 'System.Int32' -and $close.retained_exit_code -eq 0) 'The scoped witness lacks retained typed normal exit.'
    $close.normal_browser_exit = $true
    $close.phase = 'scoped_ui1_to4_group_close_verified_broader_split_matrices_pending'
    $close.status = 'scoped_checks_passed'
}
