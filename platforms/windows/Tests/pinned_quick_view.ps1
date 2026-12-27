# Actual public -PinnedCase QuickView routes; old cases keep their helpers and guards.
function Invoke-PinnedQuickViewWitness($Original) {
    $quick = [ordered]@{ phase='setup'; basis='prepared first-scope fixture; native execution pending';
        checks=[Collections.Generic.List[string]]::new(); pending=[Collections.Generic.List[string]]::new();
        owners=[Collections.Generic.List[object]]::new(); returns=[Collections.Generic.List[object]]::new();
        refusals=[Collections.Generic.List[object]]::new(); primary=$featurePrimary.ToInt64() }
    $feature.quick_view = $quick
    foreach ($gap in @('unmodified pinned trigger and modifier/context-menu matrix',
        'renderer-handled Escape, iframe target and redirect/profile refusal matrix',
        'focused-source retained-Edit variant when a normal link click moves DOM focus',
        'replacement, stale document/owner and hidden/minimized recovery matrix',
        'visible unfocused Split source and broader multi-child capability limits',
        'old optional pairing absence and durable promotion relaunch',
        'mixed DPI, both-dock qualification, themes/contrast, AX delivery and reduced motion')) {
        $quick.pending.Add($gap)
    }
    $textType = [Windows.Automation.ControlType]::Text
    $linkType = [Windows.Automation.ControlType]::Hyperlink
    function QV-State {
        Invoke-RestMethod -Uri ($script:seed.origin+'/quick-view-state') -TimeoutSec 2
    }
    function QV-ReadOnly($Root,[string]$Name) {
        $condition=[Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit))
        $nodes=@($Root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition))
        Feature-Require ($nodes.Count -eq 1 -and $nodes[0].Current.ProcessId -eq $featurePid) 'A document lost its unique owned read-only witness.'
        $pattern=$nodes[0].GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
        Feature-Require $pattern.Current.IsReadOnly 'The document witness must be read-only.'
        $pattern.Current.Value
    }
    function QV-Owner([IntPtr]$Owner) {
        $kind=[AvenPinnedInput]::ClassName($Owner)
        [AvenPinnedInput]::Owner($Owner) -eq $featurePid -and
            [AvenPinnedInput]::GetAncestor($Owner,2) -eq $Owner -and
            $kind -cin @('AvenPrimaryIslandWindow','AvenRegularChildIslandWindow') -and
            [AvenPinnedInput]::IsWindowVisible($Owner) -and [AvenPinnedInput]::IsWindowEnabled($Owner)
    }
    function QV-Shell([IntPtr]$Owner) {
        if (!(QV-Owner $Owner)) { return }
        $ownerProcess=0;$ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($Owner,[ref]$ownerProcess)
        $matchedItems=@(foreach ($candidate in [AvenPinnedInput]::NormalOwnedWindows($featurePid)) {
            $candidateProcess=0;$candidateThread=[AvenPinnedInput]::GetWindowThreadProcessId($candidate,[ref]$candidateProcess)
            if ($candidate -ne $Owner -and $ownerThread -ne 0 -and $candidateThread -eq $ownerThread -and
                $candidateProcess -eq $featurePid -and [AvenPinnedInput]::ModalOwner($candidate) -eq $Owner -and
                [AvenPinnedInput]::GetAncestor($candidate,2) -eq $candidate -and
                [AvenPinnedInput]::ClassName($candidate) -ceq 'AvenQuickView' -and
                [AvenPinnedInput]::IsWindowVisible($candidate) -and [AvenPinnedInput]::IsWindowEnabled($candidate)) { $candidate }
        })
        Feature-Require ($matchedItems.Count -le 1) 'More than one Quick View shell belongs to this exact owner.'
        if ($matchedItems.Count -eq 1) { $matchedItems[0] }
    }
    function QV-ShellWaitSnapshot([IntPtr]$Owner,[string]$Key,$Source) {
        $data=[ordered]@{expected=[ordered]@{owner=$Owner.ToInt64();key=$Key;viewport=$Source.viewport.ToInt64();
            native=$Source.native.ToInt64();id=$Source.id;token=$Source.token};shell_poll_cap=16;inventory_cap=256;
            traversed=0;truncated=$false;cycle=$false;windows=@()}
        try { $data.quick_view_state=QV-State } catch { $data.quick_view_state_error=$_.Exception.GetType().FullName }
        try { $data.fixture_state=Fixture-State } catch { $data.fixture_state_error=$_.Exception.GetType().FullName }
        try {
            $saved=Saved-Workspace
            $savedPreference=$null
            if($saved.preferences){$savedPreference=$saved.preferences.PSObject.Properties['peekShiftClick']}
            $data.saved_quick_view_shift_click=[ordered]@{field='peekShiftClick';recorded=($null -ne $savedPreference);
                value=$(if($savedPreference -and $savedPreference.Value -is [bool]){$savedPreference.Value}else{$null});
                valid_bool=($null -ne $savedPreference -and $savedPreference.Value -is [bool])}
            $data.workspace=[ordered]@{selected=$saved.selectedSpaceID;spaces=@(foreach($space in $saved.spaces){
                [ordered]@{id=$space.id;profile=$space.profileID;selected=$space.selectedTabID;
                    tabs=@(foreach($tab in $space.tabs){[ordered]@{id=$tab.id;url=$tab.url}})}
            })}
        } catch { $data.workspace_error=$_.Exception.GetType().FullName }
        $observed=[Collections.Generic.List[object]]::new()
        try {
            $ownerProcess=0;$ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($Owner,[ref]$ownerProcess)
            if ($ownerProcess -ne $featurePid -or !$ownerThread -or
                [AvenPinnedInput]::GetAncestor($Owner,2) -ne $Owner -or
                [AvenPinnedInput]::ClassName($Owner) -cnotin @('AvenPrimaryIslandWindow','AvenRegularChildIslandWindow')) {
                $data.owner_refused=$true
                return $data
            }
            $foreground=[AvenPinnedInput]::GetForegroundWindow()
            $nativeFocus=[AvenPinnedInput]::FocusedWindow($Owner)
            $data.foreground=$foreground.ToInt64();$data.native_focus=$nativeFocus.ToInt64()
            $seen=[Collections.Generic.HashSet[long]]::new()
            $candidate=[AvenPinnedInput]::GetWindow($Owner,0)
            while ($candidate -ne [IntPtr]::Zero -and $data.traversed -lt $data.inventory_cap) {
                if (!$seen.Add($candidate.ToInt64())) { $data.cycle=$true;break }
                $data.traversed++
                $candidateProcess=0;$candidateThread=[AvenPinnedInput]::GetWindowThreadProcessId($candidate,[ref]$candidateProcess)
                if ($candidateProcess -eq $featurePid -and $candidateThread) {
                    $observed.Add([ordered]@{hwnd=$candidate.ToInt64();class=[AvenPinnedInput]::ClassName($candidate);
                        owner=[AvenPinnedInput]::GetWindow($candidate,4).ToInt64();root=[AvenPinnedInput]::GetAncestor($candidate,2).ToInt64();
                        thread=$candidateThread;process=$candidateProcess;visible=[AvenPinnedInput]::IsWindowVisible($candidate);
                        enabled=[AvenPinnedInput]::IsWindowEnabled($candidate);foreground=($candidate -eq $foreground);
                        native_focus=($candidate -eq $nativeFocus)})
                }
                $candidate=[AvenPinnedInput]::GetWindow($candidate,2)
            }
            $data.truncated=($candidate -ne [IntPtr]::Zero -and $data.traversed -ge $data.inventory_cap)
        } catch { $data.native_observation_error=$_.Exception.GetType().FullName }
        $data.windows=$observed.ToArray()
        $data
    }
    function QV-Document([IntPtr]$RootOwner,[string]$Label,[string]$Token,[switch]$Preview) {
        $matchedItems=@(foreach ($viewport in [AvenPinnedInput]::ChromiumChildren($RootOwner,$featurePid)) {
            if ([AvenPinnedInput]::GetParent($viewport) -ne $RootOwner -or
                [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1') { continue }
            $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
            $query=[Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $Label),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit))
            $fields=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query))
            Feature-Require ($fields.Count -le 1) 'The exact fixture document has ambiguous draft fields.'
            $field=if($fields.Count -eq 1){$fields[0]}else{$null}
            $marker=if($Preview){'Quick View document '+$Token}else{'Feature document '+$Token}
            if (!$field -or $field.Current.ProcessId -ne $featurePid -or !$field.Current.IsEnabled -or
                $field.Current.IsOffscreen -or !(Find-Named $root $marker $textType)) { continue }
            $bounds=$field.Current.BoundingRectangle
            if ($bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4) { continue }
            [pscustomobject]@{owner=$RootOwner;viewport=$viewport;root=$root;field=$field;token=$Token;
                id=($field.GetRuntimeId()-join ',');value=(Field-Value $field);bounds=$bounds}
        })
        Feature-Require ($matchedItems.Count -le 1) 'A fixture token is exposed by multiple native viewports.'
        if ($matchedItems.Count -eq 1) { $matchedItems[0] }
    }
    function QV-Source([IntPtr]$Owner,[string]$Key) {
        if (!(QV-Owner $Owner)) { return }
        $rows=@((QV-State).sources | Where-Object {$_.owner -ceq $Key})
        Feature-Require ($rows.Count -le 1) 'The source document reloaded.'
        if ($rows.Count -eq 1) { QV-Document -RootOwner $Owner -Label 'Feature draft' -Token $rows[0].token }
    }
    function QV-Preview($Scene) {
        if ((QV-Shell $Scene.owner) -ne $Scene.shell) { return }
        QV-Document -RootOwner $Scene.shell -Label 'Quick View draft' -Token $Scene.token -Preview
    }
    function QV-Control($Scene,[string]$Name) {
        if ((QV-Shell $Scene.owner) -ne $Scene.shell) { return }
        $root=[Windows.Automation.AutomationElement]::FromHandle($Scene.shell)
        $query=[Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton))
        $nodes=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query) | Where-Object {
            $_.Current.ProcessId -eq $featurePid -and !$_.Current.IsOffscreen })
        Feature-Require ($nodes.Count -le 1) 'Ambiguous owned Quick View action.'
        if ($nodes.Count -eq 1) { $nodes[0] }
    }
    function QV-Capture([IntPtr]$Owner,[IntPtr]$Target,[string]$Label,[switch]$Prompt) {
        Feature-Require ([AvenPinnedInput]::Owner($Owner) -eq $featurePid -and
            [AvenPinnedInput]::GetAncestor($Owner,2) -eq $Owner -and
            [AvenPinnedInput]::ClassName($Owner) -cin @('AvenPrimaryIslandWindow','AvenRegularChildIslandWindow')) 'Capture lost the exact regular source owner.'
        if ($Target -ne $Owner) {
            Feature-Require ([AvenPinnedInput]::Owner($Target) -eq $featurePid -and
                [AvenPinnedInput]::ModalOwner($Target) -eq $Owner -and
                [AvenPinnedInput]::GetAncestor($Target,2) -eq $Target) 'Capture lost its exact owned auxiliary window.'
            if (!$Prompt) { Feature-Require ((QV-Shell $Owner) -eq $Target) 'Capture target is not the current Quick View.' }
        }
        $featureOwner=$Target
        Feature-Capture ('quick-view-'+$Label)
    }
    function QV-ClickControl($Scene,[string]$Name) {
        $control=Wait-For ('one enabled owned '+$Name) {
            $node=QV-Control $Scene $Name
            if ($node -and $node.Current.IsEnabled) { $node }
        }
        $id=$control.GetRuntimeId()-join ',';$bounds=$control.Current.BoundingRectangle
        Feature-Require (!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4) 'Quick View action has no usable physical rectangle.'
        $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
        $raw=[AvenPinnedInput]::PhysicalHitWindow($x,$y);$site=[AvenPinnedInput]::DirectChild($Scene.shell,$raw)
        $quick.last_input=@{kind='action';name=$Name;owner=$Scene.owner.ToInt64();shell=$Scene.shell.ToInt64();
            x=$x;y=$y;hit=$raw.ToInt64();hit_class=[AvenPinnedInput]::ClassName($raw);
            site=$site.ToInt64();site_class=[AvenPinnedInput]::ClassName($site);control_id=$id;document_id=$Scene.page.id}
        Feature-Require ([AvenPinnedInput]::QuickViewIslandHit($Scene.owner,$Scene.shell,$featurePid,$site,$x,$y) -eq $raw -and $raw -ne [IntPtr]::Zero) 'Quick View action lost its exact XAML site.'
        [AvenPinnedInput]::ClickQuickViewIsland($Scene.owner,$Scene.shell,$featurePid,$site,$raw,$x,$y,[Func[bool]]{
            $now=QV-Control $Scene $Name
            $page=QV-Preview $Scene
            $now -and $page -and ($now.GetRuntimeId()-join ',') -ceq $id -and
                $now.Current.IsEnabled -and $now.Current.BoundingRectangle.Equals($bounds) -and $page.id -ceq $Scene.page.id
        })
    }
    function QV-FocusSnapshot($Scene,$Page,[IntPtr]$Hit,[string]$Phase) {
        $sample=[ordered]@{phase=$Phase;expected=@{owner=$Scene.owner.ToInt64();shell=$Scene.shell.ToInt64();
            viewport=$Page.viewport.ToInt64();edit_id=$Page.id;hit=$Hit.ToInt64();pid=$featurePid};scene_owned=$false}
        try {
            $ownerPid=0;$shellPid=0
            $ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($Scene.owner,[ref]$ownerPid)
            $shellThread=[AvenPinnedInput]::GetWindowThreadProcessId($Scene.shell,[ref]$shellPid)
            $sample.scene_owned=($ownerPid -eq $featurePid -and $shellPid -eq $featurePid -and
                $ownerThread -ne 0 -and $ownerThread -eq $shellThread -and
                [AvenPinnedInput]::GetAncestor($Scene.owner,2) -eq $Scene.owner -and
                [AvenPinnedInput]::ClassName($Scene.owner) -cin @('AvenPrimaryIslandWindow','AvenRegularChildIslandWindow') -and
                [AvenPinnedInput]::GetAncestor($Scene.shell,2) -eq $Scene.shell -and
                [AvenPinnedInput]::ClassName($Scene.shell) -ceq 'AvenQuickView' -and
                [AvenPinnedInput]::ModalOwner($Scene.shell) -eq $Scene.owner)
            if(!$sample.scene_owned){return $sample}
            $front=[AvenPinnedInput]::GetForegroundWindow()
            # Query only this authenticated browser UI thread, including when foreground left it.
            $native=[AvenPinnedInput]::FocusedWindow($Scene.shell)
            foreach($entry in @(@{key='foreground';hwnd=$front},@{key='native';hwnd=$native},
                @{key='viewport';hwnd=$Page.viewport},@{key='shell';hwnd=$Scene.shell})) {
                $handle=$entry.hwnd;$owned=($handle -ne [IntPtr]::Zero -and [AvenPinnedInput]::Owner($handle) -eq $featurePid)
                $window=[ordered]@{hwnd=$handle.ToInt64();owned=$owned}
                if($owned) {
                    $window.pid=$featurePid;$window.class=[AvenPinnedInput]::ClassName($handle)
                    $window.parent=[AvenPinnedInput]::GetParent($handle).ToInt64()
                    $window.root=[AvenPinnedInput]::GetAncestor($handle,2).ToInt64()
                    $window.modal_owner=[AvenPinnedInput]::ModalOwner($handle).ToInt64()
                    $window.visible=[AvenPinnedInput]::IsWindowVisible($handle);$window.enabled=[AvenPinnedInput]::IsWindowEnabled($handle)
                }
                $sample[$entry.key]=$window
            }
            $sample.gates=[ordered]@{foreground_is_shell=($front -eq $Scene.shell);
                feature_foreground_allowed=($front -eq $Scene.owner -or ($sample.foreground.owned -and
                    $sample.foreground.modal_owner -eq $Scene.owner.ToInt64()));native_present=($native -ne [IntPtr]::Zero);
                native_owned=$sample.native.owned;native_parent_is_viewport=($sample.native.owned -and
                    $sample.native.parent -eq $Page.viewport.ToInt64());native_is_RWH=($sample.native.owned -and
                    $sample.native.class -ceq 'Chrome_RenderWidgetHostHWND')}
            $sample.ax=[ordered]@{present=$false;owned=$false;complete=$false}
            try {
                $item=[Windows.Automation.AutomationElement]::FocusedElement
                $sample.ax.present=($null -ne $item)
                if($item -and $item.Current.ProcessId -eq $featurePid) {
                    $sample.ax.owned=$true;$sample.ax.pid=$featurePid;$sample.ax.id=($item.GetRuntimeId()-join ',')
                    $sample.ax.type=$item.Current.ControlType.ProgrammaticName
                    $sample.ax.focused=$item.Current.HasKeyboardFocus;$sample.ax.offscreen=$item.Current.IsOffscreen
                    $sample.ax.enabled=$item.Current.IsEnabled;$sample.ax.complete=$true
                }
            } catch {$sample.ax.error=$_.Exception.GetBaseException().GetType().Name}
            $sample.gates.ax_present=$sample.ax.present;$sample.gates.ax_owned=$sample.ax.owned
            $sample.gates.ax_id_is_expected=($sample.ax.owned -and $sample.ax.id -ceq $Page.id)
            $sample.gates.ax_read_complete=$sample.ax.complete
            $sample.gates.ax_has_focus=($sample.ax.owned -and $sample.ax.complete -and $sample.ax.focused)
            $sample.gates.ax_not_offscreen=($sample.ax.owned -and $sample.ax.complete -and !$sample.ax.offscreen)
            $sample.gates.foreground_stable=([AvenPinnedInput]::GetForegroundWindow() -eq $front)
            $sample.gates.native_stable=([AvenPinnedInput]::FocusedWindow($Scene.shell) -eq $native)
        } catch {$sample.error=$_.Exception.GetBaseException().GetType().Name}
        $sample
    }
    function QV-ClickDraft($Scene) {
        $page=Wait-For 'the exact current Quick View document before physical input' { QV-Preview $Scene }
        $bounds=$page.field.Current.BoundingRectangle
        $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
        $point=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
        $quick.last_input=@{kind='preview-draft';owner=$Scene.owner.ToInt64();shell=$Scene.shell.ToInt64();
            x=$x;y=$y;hit=$point.ToInt64();hit_class=[AvenPinnedInput]::ClassName($point);
            hit_pid=[AvenPinnedInput]::Owner($point);hit_root=[AvenPinnedInput]::GetAncestor($point,2).ToInt64();
            viewport=$page.viewport.ToInt64();viewport_class=[AvenPinnedInput]::ClassName($page.viewport);document_id=$page.id}
        $raw=[AvenPinnedInput]::QuickViewPageHit($Scene.owner,$Scene.shell,$featurePid,$page.viewport,$x,$y)
        Feature-Require ($raw -ne [IntPtr]::Zero) 'The known Quick View Widget/RWH does not own its draft point.'
        $focusAttempt=[ordered]@{owner=$Scene.owner.ToInt64();shell=$Scene.shell.ToInt64();expected_id=$page.id;
            sample_cap=3;before=(QV-FocusSnapshot -Scene $Scene -Page $page -Hit $raw -Phase 'before-click')}
        if(!$quick.Contains('focus_attempts')){$quick.focus_attempts=[Collections.Generic.List[object]]::new()}
        if($quick.focus_attempts.Count -lt 8){$quick.focus_attempts.Add($focusAttempt)}
        [AvenPinnedInput]::ClickQuickViewPage($Scene.owner,$Scene.shell,$featurePid,$page.viewport,$raw,$x,$y,[Func[bool]]{
            $now=QV-Preview $Scene
            $now -and $now.id -ceq $page.id -and $now.viewport -eq $page.viewport -and
                $now.field.Current.BoundingRectangle.Equals($bounds)
        })
        $focusAttempt.after=QV-FocusSnapshot -Scene $Scene -Page $page -Hit $raw -Phase 'after-click'
        $featureOwner=$Scene.owner
        try {
            $null=Wait-For 'the exact Quick View Edit and renderer focus after its one click' {
                $focus=Feature-Focus
                if ($focus -and $focus.front -eq $Scene.shell -and $focus.id -ceq $page.id -and
                    [AvenPinnedInput]::GetParent($focus.native) -eq $page.viewport -and
                    [AvenPinnedInput]::ClassName($focus.native) -ceq 'Chrome_RenderWidgetHostHWND') { $focus }
            }
        } catch {
            $focusFailure=$_
            $focusAttempt.failure=QV-FocusSnapshot -Scene $Scene -Page $page -Hit $raw -Phase 'focus-wait-failed'
            $focusAttempt.script_stack=$focusFailure.ScriptStackTrace
            $quick.focus_failure=$focusAttempt
            try {
                # Reuse the existing owned preview capture guard; do not repair focus for a screenshot.
                if($CaptureHelper){QV-Capture -Owner $Scene.owner -Target $Scene.shell -Label ($Scene.key+'-draft-focus-timeout');$focusAttempt.capture='existing-guarded-preview-capture'}
                else {$focusAttempt.capture='helper-unavailable'}
            } catch {$focusAttempt.capture_error=$_.Exception.GetBaseException().GetType().Name}
            throw $focusFailure
        }
        $page
    }
    function QV-Type($Scene,[string]$Value) {
        $featureOwner=$Scene.owner
        $page=QV-ClickDraft $Scene
        Feature-Type $page.field $Value -Replace
        $page=QV-Preview $Scene
        Feature-Require ((QV-ReadOnly $page.root 'Quick View trusted input') -ceq $Value) 'The preview draft has no synchronous trusted input witness.'
        $Scene.page=$page;$Scene.native=[AvenPinnedInput]::FocusedWindow($Scene.shell)
        $Scene.live=QV-ReadOnly $page.root 'Quick View live document state'
        $state=$Scene.live | ConvertFrom-Json
        Feature-Require ($state.token -ceq $Scene.token -and $state.history -ceq $Scene.token -and
            $state.cookie -ceq $Scene.profile_cookie -and $state.storage -ceq $Scene.profile_cookie) 'The live preview state witness is inconsistent.'
    }
    function QV-Inert($Scene) {
        Feature-Require ([AvenPinnedInput]::GetParent($Scene.source.viewport) -eq $Scene.owner -and
            [AvenPinnedInput]::Owner($Scene.source.viewport) -eq $featurePid -and
            ![AvenPinnedInput]::IsWindowEnabled($Scene.source.viewport)) 'The original renderer is not suspended.'
        $root=[Windows.Automation.AutomationElement]::FromHandle($Scene.owner)
        $edits=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit)) | Where-Object {
                $_.Current.ProcessId -eq $featurePid -and ($_.GetRuntimeId()-join ',') -ceq $Scene.source.id })
        Feature-Require ($edits.Count -eq 0) 'The suspended source Edit remains exposed through its owner accessibility tree.'
        $page=QV-Preview $Scene
        Feature-Require ($page -and $page.value -ceq $Scene.page.value) 'Suspension lost the live preview.'
    }
    function QV-Open([IntPtr]$Owner,[string]$Key,$Source) {
        $featureOwner=$Owner
        $before=@((QV-State).previews).Count
        $gesturePrefix='/event/feature/'+$Source.token+'/quick-view-link/'
        $gestureCount=@((Fixture-State).events | Where-Object {$_.StartsWith($gesturePrefix)}).Count
        $page=Wait-For 'the same foreground source before Shift-click' { Feature-Page }
        Feature-Require ($page.token -ceq $Source.token -and $page.id -ceq $Source.id -and
            $page.viewport -eq $Source.viewport -and $page.value -ceq $Source.value) 'The source changed before opening its preview.'
        $link=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($page.viewport)) 'Preview same-profile page' $linkType
        Feature-Require ($link -and $link.Current.IsEnabled -and !$link.Current.IsOffscreen -and $link.Current.ProcessId -eq $featurePid) 'The actual source hyperlink is unavailable.'
        $linkId=$link.GetRuntimeId()-join ',';$bounds=$link.Current.BoundingRectangle
        Feature-Require (!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4) 'The source hyperlink has no stable rectangle.'
        $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
        [AvenPinnedInput]::ShiftClickPage($Owner,$featurePid,$page.viewport,$x,$y,[Func[bool]]{
            $now=Feature-Page
            $now -and $now.token -ceq $page.token -and $now.id -ceq $page.id -and $now.viewport -eq $page.viewport -and
                ($link.GetRuntimeId()-join ',') -ceq $linkId -and $link.Current.BoundingRectangle.Equals($bounds)
        })
        try {
            $shell=Wait-For 'one real Quick View shell owned by that source window' { QV-Shell $Owner }
        } catch {
            $originalShellWaitFailure=$_
            try { $quick.shell_wait_failure=QV-ShellWaitSnapshot -Owner $Owner -Key $Key -Source $Source }
            catch {
                try { $quick.shell_wait_observation_error = $_.Exception.GetType().FullName }
                catch { Write-Warning 'Could not record the Quick View shell observation failure.' -WarningAction Continue }
            }
            try { QV-Capture -Owner $Owner -Target $Owner -Label ($Key+'-shell-timeout') }
            catch {
                try { $quick.shell_wait_capture_error = $_.Exception.GetType().FullName }
                catch { Write-Warning 'Could not record the Quick View shell capture failure.' -WarningAction Continue }
            }
            throw $originalShellWaitFailure
        }
        $record=Wait-For 'exactly one new actual loopback preview document' {
            $rows=@((QV-State).previews)
            Feature-Require ($rows.Count -le $before+1) 'Opening a preview made duplicate document requests.'
            if ($rows.Count -eq $before+1 -and $rows[-1].owner -ceq $Key) { $rows[-1] }
        }
        $gesture=Wait-For 'the actual source element active during the trusted link click' {
            $events=@((Fixture-State).events | Where-Object {$_.StartsWith($gesturePrefix)})
            Feature-Require ($events.Count -le $gestureCount+1) 'The source observed duplicate link clicks.'
            if ($events.Count -eq $gestureCount+1) { $events[-1].Substring($gesturePrefix.Length) | ConvertFrom-Json }
        }
        Feature-Require ($gesture.shift -and !$gesture.control -and !$gesture.alt -and !$gesture.meta -and
            $gesture.activeId -cin @('draft','qv')) 'The trusted source click has an unknown invoking element or modifier.'
        $returnId=if($gesture.activeId -ceq 'draft'){$Source.id}else{$linkId}
        $returnType=if($gesture.activeId -ceq 'draft'){$featureEdit}else{$linkType}
        $scene=[pscustomobject]@{owner=$Owner;shell=$shell;key=$Key;token=$record.token;url=($script:seed.origin+$record.path);
            source=$Source;page=$null;native=[IntPtr]::Zero;requests=($before+1);profile_cookie=$record.profile_cookie;
            return_id=$returnId;return_type=$returnType;return_element=$gesture.activeId;live=''}
        $scene.page=Wait-For 'the real owned preview document and draft' { QV-Preview $scene }
        $expected=if($Key -ceq 'primary'){'personal'}else{'work'}
        Feature-Require ($record.profile_cookie -ceq $expected -and
            (QV-ReadOnly $scene.page.root 'Quick View stored profile marker') -ceq $expected) 'The preview did not use its source actual Chromium profile.'
        $shellRoot=[Windows.Automation.AutomationElement]::FromHandle($shell)
        $origins=@($shellRoot.FindAll([Windows.Automation.TreeScope]::Descendants,
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $textType)) | Where-Object {
                $_.Current.ProcessId -eq $featurePid -and $_.Current.Name -ceq $script:seed.origin })
        Feature-Require ($origins.Count -eq 1) 'Quick View did not project its actual committed origin.'
        $close=QV-Control $scene 'Close Quick View';$maximize=QV-Control $scene 'Maximize Quick View'
        Feature-Require ($close -and $maximize -and $close.Current.IsEnabled) 'The real Quick View actions are missing.'
        QV-Inert $scene
        $scene
    }
    function QV-Prompt([IntPtr]$Owner,[string]$Label) {
        $featureOwner=$Owner
        $prompt=Wait-For 'the genuine exact-owner unload prompt' {
            $front=[AvenPinnedInput]::GetForegroundWindow()
            if ($front -ne $Owner -and [AvenPinnedInput]::Owner($front) -eq $featurePid -and
                [AvenPinnedInput]::ModalOwner($front) -eq $Owner -and ![AvenPinnedInput]::IsWindowEnabled($Owner)) {
                $root=[Windows.Automation.AutomationElement]::FromHandle($front)
                $cancel=Find-Named $root 'Cancel' $featureButton;$leave=Find-Named $root 'Leave' $featureButton
                if ($cancel -and $leave -and $cancel.Current.ProcessId -eq $featurePid -and
                    $leave.Current.ProcessId -eq $featurePid -and $cancel.Current.HasKeyboardFocus -and
                    $leave.Current.IsEnabled -and (Find-Named $root 'Leave site?' $textType)) { $front }
            }
        }
        QV-Capture -Owner $Owner -Target $prompt -Label $Label -Prompt
        $prompt
    }
    function QV-Returned($Scene,[string]$Label) {
        $featureOwner=$Scene.owner
        $source=Wait-For 'Quick View retired with the independently recorded invoking element and exact source renderer focused' {
            if ([AvenPinnedInput]::IsWindow($Scene.shell)) { return }
            $now=Feature-Page;$focus=Feature-Focus
            if ($now -and $focus -and $focus.front -eq $Scene.owner -and $focus.id -ceq $Scene.return_id -and $focus.item.Current.ControlType -eq $Scene.return_type -and
                $focus.native -eq $Scene.source.native -and $now.id -ceq $Scene.source.id -and $now.token -ceq $Scene.source.token -and
                $now.viewport -eq $Scene.source.viewport -and $now.value -ceq $Scene.source.value) { $now }
        }
        $gesture=(QV-ReadOnly ([Windows.Automation.AutomationElement]::FromHandle($source.viewport)) 'Quick View source gesture') | ConvertFrom-Json
        Feature-Require ($gesture.shift -and !$gesture.control -and !$gesture.alt -and !$gesture.meta -and
            $gesture.activeId -ceq $Scene.return_element) 'The source lost its independently recorded trusted invoking element.'
        Feature-Require (@((QV-State).previews).Count -eq $Scene.requests -and @((QV-State).sources).Count -eq $Scene.source.source_count) 'A temporary close reloaded a source or preview document.'
        $automatic=Feature-Focus
        $quick.returns.Add(@{label=$Label;owner=$Scene.owner.ToInt64();expected_id=$Scene.return_id;
            actual_id=$automatic.id;invoking_element=$Scene.return_element;native=$automatic.native.ToInt64();
            explicit_draft_click=($Scene.return_element -ceq 'qv')})
        QV-Capture -Owner $Scene.owner -Target $Scene.owner -Label ($Label+'-automatic-return')
        if ($Scene.return_element -ceq 'qv') { Feature-Click $source.field $source.viewport }
        $focus=Wait-For 'the exact source Edit before its separately labelled typing check' {
            $now=Feature-Focus
            if ($now -and $now.front -eq $Scene.owner -and $now.id -ceq $source.id -and
                $now.native -eq $Scene.source.native) { $now }
        }
        Feature-Require ($focus -and $focus.front -eq $Scene.owner -and $focus.id -ceq $source.id -and
            $focus.native -eq $Scene.source.native) 'The exact returned source Edit lost focus before its typing pulse.'
        $null=[AvenPinnedInput]::TypeOwnedText($Scene.owner,$featurePid,$focus.native,'x',[Func[bool]]{
            $typingFocus=Feature-Focus
            $typingFocus -and $typingFocus.front -eq $Scene.owner -and $typingFocus.id -ceq $source.id -and
                $typingFocus.native -eq $Scene.source.native -and $typingFocus.item.Current.ControlType -eq $featureEdit
        })
        Wait-For 'one trusted x appends to the exact retained source draft' {
            $current=Feature-Page
            $current -and $current.id -ceq $source.id -and $current.value -ceq ($source.value+'x') -and
                (Feature-DomWitness $current).trusted_input -ceq ($source.value+'x')
        } | Out-Null
        Feature-Require ((Feature-DomWitness $source).trusted_input -ceq ($source.value+'x')) 'A fresh source typing pulse was not trusted.'
        Feature-Key Backspace $source.id
        $restored=Wait-For 'trusted Backspace restores the exact original source draft' {
            $current=Feature-Page
            if ($current -and $current.value -ceq $Scene.source.value -and
                (Feature-DomWitness $current).trusted_input -ceq $Scene.source.value) { $current }
        }
        QV-Capture -Owner $Scene.owner -Target $Scene.owner -Label ($Label+'-typing')
        $restored
    }
    function QV-RefusalSample($Scene,[string]$Digest) {
        $sample=[ordered]@{elapsed_ms=[int]$refusalClock.ElapsedMilliseconds;
            basis='read-only observation after the unchanged refusal predicate';
            expected=@{edit_id=$Scene.page.id;value=$Scene.page.value;token=$Scene.token;
                live=$Scene.live;requests=$Scene.requests;workspace_sha256=$Digest};
            gates=[ordered]@{preview_present=$null;draft_equal=$null;live_equal=$null;
                requests_equal=$null;action_present=$null;action_enabled=$null;
                error_status_single=$null;workspace_digest_equal=$null};errors=[ordered]@{}}
        try {
            $current=QV-Preview $Scene
            $sample.gates.preview_present=($null -ne $current)
            if($current) {
                $sample.preview=@{edit_id=$current.id;value=$current.value;token=$current.token;
                    viewport=$current.viewport.ToInt64();same_edit=($current.id -ceq $Scene.page.id)}
                $sample.gates.draft_equal=($current.value -ceq $Scene.page.value)
                try {
                    $sample.live=QV-ReadOnly $current.root 'Quick View live document state'
                    $sample.gates.live_equal=($sample.live -ceq $Scene.live)
                } catch {$sample.errors.live=$_.Exception.GetType().FullName}
            }
        } catch {$sample.errors.preview=$_.Exception.GetType().FullName}
        try {
            $sample.requests=@((QV-State).previews).Count
            $sample.gates.requests_equal=($sample.requests -eq $Scene.requests)
        } catch {$sample.errors.requests=$_.Exception.GetType().FullName}
        try {
            $action=QV-Control $Scene 'Maximize Quick View'
            $sample.gates.action_present=($null -ne $action)
            if($action){$sample.action=@{id=($action.GetRuntimeId()-join ',');enabled=$action.Current.IsEnabled};$sample.gates.action_enabled=$sample.action.enabled}
        } catch {$sample.errors.action=$_.Exception.GetType().FullName}
        try {
            if((QV-Shell $Scene.owner) -eq $Scene.shell) {
                $root=[Windows.Automation.AutomationElement]::FromHandle($Scene.shell)
                $names=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $textType)) | Where-Object {
                        $_.Current.ProcessId -eq $featurePid -and $_.Current.Name.StartsWith($script:seed.origin) } | ForEach-Object {$_.Current.Name})
                $sample.origin_text=@($names | Select-Object -First 8 | ForEach-Object {$_.Substring(0,[Math]::Min($_.Length,512))})
                $sample.error_status_count=@($names | Where-Object {$_.Contains('  '+[char]0x00B7+'  ')}).Count
                $sample.gates.error_status_single=($sample.error_status_count -eq 1)
            }
        } catch {$sample.errors.status=$_.Exception.GetType().FullName}
        try {
            $sample.workspace_sha256=Saved-Workspace -Digest
            $sample.gates.workspace_digest_equal=($sample.workspace_sha256 -ceq $Digest)
        } catch {$sample.errors.workspace=$_.Exception.GetType().FullName}
        $sample.first_failed_condition=$null;$sample.first_unobserved_condition=$null
        foreach($gate in $sample.gates.GetEnumerator()) {
            if($null -eq $gate.Value){if(!$sample.first_unobserved_condition){$sample.first_unobserved_condition=$gate.Key}}
            elseif(!$gate.Value -and !$sample.first_failed_condition){$sample.first_failed_condition=$gate.Key}
        }
        $sample
    }
    function QV-RunOwner([IntPtr]$Owner,[string]$Key) {
        $featureOwner=$Owner;$quick.phase=$Key+'-source'
        $source=Wait-For 'one actual source document in the exact regular owner' { Feature-Page }
        Feature-Click $source.field $source.viewport
        # Keep the explicit field-center click beyond this short fixture draft.
        $draft=if($Key -ceq 'primary'){'qvp'}else{'qvc'}
        Feature-Type $source.field $draft -Replace
        $source=QV-Source $Owner $Key
        $source | Add-Member -NotePropertyName native -NotePropertyValue ([AvenPinnedInput]::FocusedWindow($Owner))
        $source | Add-Member -NotePropertyName source_count -NotePropertyValue (@((QV-State).sources).Count)
        Feature-Require ([AvenPinnedInput]::GetParent($source.native) -eq $source.viewport -and
            [AvenPinnedInput]::ClassName($source.native) -ceq 'Chrome_RenderWidgetHostHWND') 'The source has no exact native renderer witness.'
        $expectedProfileMarker=if($Key -ceq 'primary'){'personal'}else{'work'}
        Feature-Require ((QV-ReadOnly $source.root 'Quick View stored profile marker') -ceq $expectedProfileMarker) 'The actual source profile marker is not ready.'
        QV-Capture -Owner $Owner -Target $Owner -Label ($Key+'-source')
        $saved=(Saved-Workspace).selectedSpaceID
        $quick.phase=$Key+'-physical-close';$scene=QV-Open -Owner $Owner -Key $Key -Source $source
        QV-Capture -Owner $Owner -Target $scene.shell -Label ($Key+'-empty-preview')
        QV-ClickControl $scene 'Close Quick View'
        $null=QV-Returned $scene ($Key+'-source-after-physical-close')
        $quick.checks.Add($Key+'-physical-close-retained-source-exact-focus')
        $quick.phase=$Key+'-close-and-veto';$scene=QV-Open -Owner $Owner -Key $Key -Source $source
        QV-Type $scene ('Quick View '+$Key+' retained preview')
        QV-Capture -Owner $Owner -Target $scene.shell -Label ($Key+'-preview')
        Feature-Require ([AvenPinnedInput]::PostMessage($Owner,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request owner close through its real lifecycle.'
        $null=QV-Prompt $Owner ($Key+'-source-veto')
        Wait-For 'the source document itself observed the genuine owner-close preflight' {
            @((Fixture-State).events | Where-Object {$_ -clike ('/event/feature/'+$source.token+'/beforeunload/*')}).Count -ge 1
        } | Out-Null
        Feature-UnloadDecision Cancel
        try {
            $null=Wait-For 'source veto retains the same preview document and draft' {
                $current=QV-Preview $scene
                if ($current -and $current.id -ceq $scene.page.id -and $current.value -ceq $scene.page.value) { $current }
            }
        } catch {
            $retainedFailure=$_
            $quick.source_veto_timeout=[ordered]@{phase=($Key+'-source-veto-timeout');decision='Cancel';
                scope='read-only after the original retained-preview wait failed'}
            try {$quick.source_veto_timeout.shell=QV-ShellWaitSnapshot -Owner $Owner -Key $Key -Source $source}
            catch {$quick.source_veto_timeout.shell_error=$_.Exception.GetType().FullName}
            try {$quick.source_veto_timeout.focus=QV-FocusSnapshot -Scene $scene -Page $scene.page -Hit ([IntPtr]::Zero) -Phase 'source-veto-timeout'}
            catch {$quick.source_veto_timeout.focus_error=$_.Exception.GetType().FullName}
            try {
                $front=[AvenPinnedInput]::GetForegroundWindow()
                QV-Capture -Owner $Owner -Target $front -Label ($Key+'-source-veto-timeout') -Prompt
            } catch {$quick.source_veto_timeout.capture_error=$_.Exception.GetType().FullName}
            throw $retainedFailure
        }
        QV-Inert $scene
        QV-ClickControl $scene 'Close Quick View'
        $null=QV-Prompt $Owner ($Key+'-preview-veto')
        Wait-For 'the preview itself observed its genuine Close request' {
            @((Fixture-State).events | Where-Object {$_ -clike ('/event/feature/'+$scene.token+'/quick-view-beforeunload/*')}).Count -ge 1
        } | Out-Null
        Feature-UnloadDecision Cancel
        $retained=Wait-For 'preview veto retains its same actual document' { QV-Preview $scene }
        Feature-Require ($retained.id -ceq $scene.page.id -and $retained.value -ceq $scene.page.value -and
            @((QV-State).previews).Count -eq $scene.requests) 'Cancel replaced or reloaded the preview.'
        $null=QV-ClickDraft $scene
        Feature-Key Escape $scene.page.id
        $null=QV-Prompt $Owner ($Key+'-escape-leave')
        Feature-UnloadDecision Leave
        $null=QV-Returned $scene ($Key+'-source-after-escape')
        Feature-Require ((Saved-Workspace).selectedSpaceID -ceq $saved) 'A transient preview changed primary Space selection.'
        $quick.checks.Add($Key+'-trusted-open-source-inert-owner-and-preview-veto-physical-close-escape-focus')
        $quick.phase=$Key+'-control-w';$scene=QV-Open -Owner $Owner -Key $Key -Source $source
        QV-Type $scene ('Quick View '+$Key+' CtrlW preview')
        Feature-Key ControlW $scene.page.id
        $null=QV-Prompt $Owner ($Key+'-control-w-leave')
        Feature-UnloadDecision Leave
        $null=QV-Returned $scene ($Key+'-source-after-control-w')
        $quick.checks.Add($Key+'-renderer-control-w-retained-source-trusted-typing')
        $quick.phase=$Key+'-promotion-save-refusal';$scene=QV-Open -Owner $Owner -Key $Key -Source $source
        QV-Type $scene ('Quick View '+$Key+' promoted draft')
        $digest=Saved-Workspace -Digest;$lease=$null
        $beforeSavedIds=@((Saved-Workspace).spaces.tabs.id)
        try {
            $lease=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
            QV-ClickControl $scene 'Maximize Quick View'
            $refusalClock=[Diagnostics.Stopwatch]::StartNew()
            $observation=[ordered]@{owner=$Key;sample_cap=128;samples=[Collections.Generic.List[object]]::new();sample_count=0;truncated=$false}
            if(!$quick.Contains('promotion_refusal_observations')){$quick.promotion_refusal_observations=[Collections.Generic.List[object]]::new()}
            $quick.promotion_refusal_observations.Add($observation)
            try {
                $refused=Wait-For 'actual promotion save refusal keeps original bytes and the same live preview' {
                    try {
                        $current=QV-Preview $scene;$action=QV-Control $scene 'Maximize Quick View'
                        $root=[Windows.Automation.AutomationElement]::FromHandle($scene.shell)
                        $status=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,
                            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $textType)) | Where-Object {
                                $_.Current.ProcessId -eq $featurePid -and $_.Current.Name.StartsWith($script:seed.origin) -and
                                $_.Current.Name.Contains('  '+[char]0x00B7+'  ') })
                        if ($current -and $current.value -ceq $scene.page.value -and
                            (QV-ReadOnly $current.root 'Quick View live document state') -ceq $scene.live -and
                            @((QV-State).previews).Count -eq $scene.requests -and
                            $action -and $action.Current.IsEnabled -and $status.Count -eq 1 -and
                            (Saved-Workspace -Digest) -ceq $digest) { $current }
                    } finally {
                        try {
                            $sample=QV-RefusalSample $scene $digest
                            $observation.sample_count++
                            if($observation.samples.Count -eq $observation.sample_cap){$observation.samples.RemoveAt(0);$observation.truncated=$true}
                            $observation.samples.Add($sample)
                        } catch {
                            try { $observation.observation_error = $_.Exception.GetType().FullName }
                            catch { Write-Warning 'Could not record the promotion observation failure.' -WarningAction Continue }
                        }
                    }
                }
            } catch {
                $refusalFailure=$_
                $observation.failure=@{message=$refusalFailure.Exception.Message;script_stack=$refusalFailure.ScriptStackTrace}
                try {
                    if($CaptureHelper){QV-Capture -Owner $scene.owner -Target $scene.shell -Label ($Key+'-promotion-refusal-timeout');$observation.capture='existing-guarded-preview-capture'}
                    else {$observation.capture='helper-unavailable'}
                } catch {
                    try { $observation.capture_error = $_.Exception.GetType().FullName }
                    catch { Write-Warning 'Could not record the preview capture failure.' -WarningAction Continue }
                }
                try {
                    $ownerCapture=Feature-OwnedFailureCapture $scene.owner $featurePid ($Key+'-promotion-refusal-owner')
                    if($ownerCapture){$observation.owner_capture=$ownerCapture}
                } catch {
                    try { $observation.owner_capture_error = $_.Exception.GetType().FullName }
                    catch { Write-Warning 'Could not record the owner capture failure.' -WarningAction Continue }
                }
                throw $refusalFailure
            }
            $quick.refusals.Add(@{owner=$Key;token=$scene.token;edit_before=$scene.page.id;edit_after=$refused.id;
                live_document_state=$scene.live;workspace_sha256=$digest;requests=$scene.requests})
            $scene.page=$refused
            QV-Inert $scene
        } finally { if ($lease) { $lease.Dispose() } }
        QV-ClickControl $scene 'Maximize Quick View'
        $promoted=Wait-For 'same JavaScript preview adopted with a qualified native renderer and no second load' {
            if ([AvenPinnedInput]::IsWindow($scene.shell)) { return }
            $current=QV-Document -RootOwner $Owner -Label 'Quick View draft' -Token $scene.token -Preview
            $focus=Feature-Focus
            if ($current -and $current.value -ceq $scene.page.value -and
                (QV-ReadOnly $current.root 'Quick View live document state') -ceq $scene.live -and
                $focus -and $focus.front -eq $Owner -and $focus.id -ceq $current.id -and
                [AvenPinnedInput]::GetParent($focus.native) -eq $current.viewport -and
                [AvenPinnedInput]::GetAncestor($focus.native,2) -eq $Owner -and
                [AvenPinnedInput]::ClassName($focus.native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                @((QV-State).previews).Count -eq $scene.requests) { $current }
        }
        $snapshot=Saved-Workspace
        $rows=@($snapshot.spaces.tabs | Where-Object {$_.url -ceq $scene.url})
        $spaceSeed=if($Key -ceq 'primary'){$script:seed.spaces.personal}else{$script:seed.spaces.work}
        $spaceRows=@($snapshot.spaces | Where-Object {$_.id -ceq $spaceSeed.id})
        Feature-Require ($rows.Count -eq 1 -and $rows[0].id -cmatch '^[A-Fa-f0-9]{8}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{4}-[A-Fa-f0-9]{12}$' -and
            $rows[0].id -cnotin $beforeSavedIds -and $spaceRows.Count -eq 1 -and
            @($spaceRows[0].tabs | Where-Object {$_.id -ceq $rows[0].id}).Count -eq 1 -and
            $snapshot.selectedSpaceID -ceq $saved) 'Promotion did not persist one real tab in its exact owner Space.'
        $profileIdentifier=if($rows[0].profileID){$rows[0].profileID}else{$spaceRows[0].profileID}
        Feature-Require ($profileIdentifier -ceq $spaceSeed.profileID) 'Promotion persisted a different effective profile.'
        QV-Capture -Owner $Owner -Target $Owner -Label ($Key+'-promoted')
        $quick.checks.Add($Key+'-real-save-refusal-retry-same-js-document-draft-history-profile-one-load-one-tab')
        Feature-Require (@((Saved-Workspace).spaces.tabs | Where-Object {$_.url -ceq $scene.url -and $_.id -ceq $rows[0].id}).Count -eq 1) 'The adopted saved tab identity changed.'
        $promotedNative=[AvenPinnedInput]::FocusedWindow($Owner)
        Feature-Key ControlW $promoted.id
        $null=QV-Prompt $Owner ($Key+'-promoted-tab-close')
        Feature-UnloadDecision Leave
        $again=Wait-For 'the original source remains live after closing the promoted tab' { Feature-Page }
        Feature-Require ($again.token -ceq $source.token -and $again.value -ceq $source.value -and
            @((QV-State).sources).Count -eq $source.source_count -and
            @((Saved-Workspace).spaces.tabs | Where-Object {$_.url -ceq $scene.url}).Count -eq 0) 'Promotion lost the original source or left a duplicate saved tab.'
        $quick.owners.Add(@{key=$Key;hwnd=$Owner.ToInt64();source_token=$source.token;source_edit=$source.id;
            promoted_token=$scene.token;preview_edit=$scene.page.id;promoted_edit=$promoted.id;
            preview_native=$scene.native.ToInt64();promoted_native=$promotedNative.ToInt64();
            source_edit_after_promotion=$again.id;live_document_state=$scene.live;
            promoted_tab=$rows[0].id;requests=$scene.requests})
        Feature-Click $again.field $again.viewport
        Feature-Key ControlA $again.id
        Feature-Key Backspace $again.id
        Wait-For 'cleanup cleared the same source draft with trusted Backspace' {(Field-Value $again.field) -ceq ''} | Out-Null
        Feature-Require ((Feature-DomWitness $again).trusted_input -ceq '') 'Cleanup did not clear the actual source draft through trusted input.'
    }

    Feature-Require ([bool]$script:seed.quick_view) 'The actual Quick View fixture seed is missing.'
    $work=[AvenPinnedInput]::WorkArea($featurePrimary);$half=[int][Math]::Floor($work.Width/2)
    $dpi=[AvenPinnedInput]::GetDpiForWindow($featurePrimary)
    $quick.capacity=[ordered]@{
        owner_hwnd=$featurePrimary.ToInt64();owner_pid=$featurePid
        owner_work_area=$work;zero_work_area=[AvenPinnedInput]::WorkArea([IntPtr]::Zero)
        owner_window_dpi=$dpi;system_dpi=[AvenPinnedInput]::PrimaryMonitorDpi()
        owner_per_monitor_v2=[AvenPinnedInput]::PrimaryIsPerMonitorV2($featurePrimary)
        owner_primary_frame=[AvenPinnedInput]::PrimaryFrame($featurePrimary,$featurePid)
        half_work_width=$half;required_owner_width=[Math]::Ceiling(560*$dpi/96)
        required_owner_height=[Math]::Ceiling(520*$dpi/96)
        passes_original_capacity_predicate=($half -ge [Math]::Ceiling(560*$dpi/96) -and $work.Height -ge [Math]::Ceiling(520*$dpi/96))
    }
    $sideBySide=($half -ge [Math]::Ceiling(560*$dpi/96) -and $work.Height -ge [Math]::Ceiling(520*$dpi/96))
    $ownerFrames=[AvenPinnedInput]::QuickViewOwnerFrames($work,$dpi)
    Feature-Require ($ownerFrames.Count -eq 2) 'This work area cannot fit one required 560x520-DIP browser owner.'
    $quick.placement=[ordered]@{mode=$(if($sideBySide){'side-by-side'}else{'cascade'});
        primary_frame=$ownerFrames[0];child_frame=$ownerFrames[1];overlap=$ownerFrames[0].IntersectsWith($ownerFrames[1]);
        primary_dpi=$dpi;child_dpi=$null;actual_primary=$null;actual_child=$null;
        side_by_side_qualification=$(if($sideBySide){'selected; behavior checks pending'}else{'pending on a sufficient work area'});
        basis='two real owners; foreground interaction only; unchanged background document/state assertions'}
    Feature-Require ([AvenPinnedInput]::QuickViewPlacementReady($featurePrimary,[IntPtr]::Zero,$featurePid,$work,$dpi,[Drawing.Rectangle]::Empty)) 'The exact primary placement scene changed.'
    if($sideBySide){
        Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($featurePrimary,$featurePid,[Drawing.Rectangle]::new($work.Left,$work.Top,$half,$work.Height))) 'Could not arrange the exact primary without changing its document.'
    }else{
        Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($featurePrimary,$featurePid,$ownerFrames[0])) 'Could not arrange the exact cascaded primary without changing its document.'
    }
    Feature-Require ([AvenPinnedInput]::QuickViewOwnerPlacementMatches($featurePrimary,[IntPtr]::Zero,$featurePid,$work,$dpi,$ownerFrames[0],[Drawing.Rectangle]::Empty)) 'The exact primary frame did not settle at its planned fit.'
    $null=Feature-Retained $Original
    QV-RunOwner $featurePrimary primary
    $featureOwner=$featurePrimary
    Feature-Key ControlN
    $child=Wait-For 'one actual regular child for Quick View isolation' {
        $children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid))
        if ($children.Count -eq 1) { $children[0] }
    }
    $featureOwner=$child;$null=Feature-Command
    Feature-Require ([AvenPinnedInput]::QuickViewPlacementReady($featurePrimary,$child,$featurePid,$work,$dpi,$ownerFrames[0])) 'The exact child placement scene or retained primary frame changed.'
    if($sideBySide){
        Feature-Require ([AvenPinnedInput]::PlaceProbeChild($featurePrimary,$child,$featurePid,[Drawing.Rectangle]::new($work.Left+$half,$work.Top,$work.Width-$half,$work.Height))) 'Could not arrange the exact child.'
    }else{
        Feature-Require ([AvenPinnedInput]::PlaceQuickViewChild($featurePrimary,$child,$featurePid,$work,$dpi,$ownerFrames[0],$ownerFrames[1])) 'Could not arrange the exact cascaded child.'
    }
    Feature-Require ([AvenPinnedInput]::QuickViewOwnerPlacementMatches($featurePrimary,$child,$featurePid,$work,$dpi,$ownerFrames[0],$ownerFrames[1])) 'Child placement changed the primary or missed its exact planned fit.'
    $quick.placement.child_dpi=[AvenPinnedInput]::GetDpiForWindow($child)
    $quick.placement.actual_primary=[AvenPinnedInput]::PrimaryFrame($featurePrimary,$featurePid)
    $quick.placement.actual_child=[AvenPinnedInput]::ProbeChildFrame($child,$featurePid)
    Feature-Key Escape
    Feature-Space 'Work Draft'
    Feature-Navigate $script:seed.quick_view.child
    $primaryBefore=QV-Source $featurePrimary primary
    $primarySnapshot=Saved-Workspace
    $primarySelection=$primarySnapshot.selectedSpaceID
    $primarySelectedTab=@($primarySnapshot.spaces | Where-Object {$_.id -ceq $primarySelection})[0].selectedTabID
    QV-RunOwner $child child
    $primaryAfter=QV-Source $featurePrimary primary
    Feature-Require ($primaryAfter -and $primaryAfter.token -ceq $primaryBefore.token -and
        $primaryAfter.id -ceq $primaryBefore.id -and $primaryAfter.value -ceq $primaryBefore.value -and
        (Saved-Workspace).selectedSpaceID -ceq $primarySelection -and
        @((Saved-Workspace).spaces | Where-Object {$_.id -ceq $primarySelection})[0].selectedTabID -ceq $primarySelectedTab) 'Child Quick View changed the unrelated primary document or selection.'
    Feature-Require ([AvenPinnedInput]::PostMessage($child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request clean child retirement.'
    Wait-For 'the exact child retired without leaving an auxiliary shell' {
        ![AvenPinnedInput]::IsWindow($child) -and @([AvenPinnedInput]::VisibleRegularChildren($featurePid)).Count -eq 0
    } | Out-Null
    Feature-Require (@([AvenPinnedInput]::NormalOwnedWindows($featurePid) | Where-Object {
        [AvenPinnedInput]::ClassName($_) -ceq 'AvenQuickView' }).Count -eq 0) 'An auxiliary Quick View survived its owner or promotion.'
    $featureOwner=$featurePrimary
    $quick.phase='clean-exit'
    Feature-Exit
    $quick.first_scope_completed=$true
    $quick.phase='completed-with-qualification-gaps'
}
