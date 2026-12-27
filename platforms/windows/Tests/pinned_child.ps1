# Runs in the specialized tracked regular-child fixture scope with the original native guards.
function Invoke-PinnedChildFooterWitness {
    $requestedCaptureHelper = $CaptureHelper
    $requestedCaptureHelperSha = $CaptureHelperSha256
    $proof = $report.pinned_regular_child
    $proof.phase = 'primary_before_child'
    $primary = [AvenPinnedInput]::VisiblePrimary($script:browser.Id)
    $browserPid = $script:browser.Id
    if (!$primary -or $primary -ne [IntPtr]$script:window.Current.NativeWindowHandle -or
        ![AvenPinnedInput]::ProbeInputIdle($primary, $browserPid)) { throw 'The exact owned primary is not ready.' }
    $childPid = 0
    $thread = [AvenPinnedInput]::GetWindowThreadProcessId($primary, [ref]$childPid)
    if (!$thread -or $childPid -ne $browserPid) { throw 'The primary native UI thread differs.' }
    $edit = [Windows.Automation.ControlType]::Edit
    $button = [Windows.Automation.ControlType]::Button
    $personal = 'Personal Draft field'
    $spaceNames = @{ personal = 'Space Personal Draft'; work = 'Space Work Draft' }
    $childFields = @{ personal = 'Child Personal field'; work = 'Child Work field' }
    $childFields.next = 'Child Personal Next field'
    # Dot-sourced within the exact child witness; no additional browser or global input.
    function Child2-Command {
        Wait-For 'the same child owned focused blank new-tab Command Bar' {
            $focus = Read-TabFocus $child -ObserveTransition
            if (!$focus -or $focus.surface -cne 'chrome' -or $focus.name -cne 'Search or Enter URL' -or
                $focus.control_type -cne 'ControlType.Edit' -or $focus.uia_pid -ne $browserPid) { return }
            $field = [Windows.Automation.AutomationElement]::FocusedElement
            if ($field -and ($field.GetRuntimeId() -join ',') -ceq $focus.runtime_id -and (Field-Value $field) -ceq '') {
                [pscustomobject]@{ focus=$focus; field=$field }
            }
        }
    }

    function Child2-Tab([string]$TargetTitle) {
        if (!(Exact-Child)) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($child)
        $matchedItems = @(foreach ($label in @($TargetTitle, ($TargetTitle + ', selected'))) {
            $node = Find-Named $root $label $button
            if ($node -and $node.Current.ProcessId -eq $browserPid -and !$node.Current.IsOffscreen -and
                $node.Current.IsEnabled -and !$node.Current.BoundingRectangle.IsEmpty) {
                [pscustomobject]@{ id=($node.GetRuntimeId() -join ','); bounds=$node.Current.BoundingRectangle
                    selected=$node.Current.ItemStatus -ceq 'Selected' }
            }
        })
        if ($matchedItems.Count -gt 1) { throw 'The child tab title is not unique.' }
        if ($matchedItems.Count -eq 1) { $matchedItems[0] }
    }

    function Child2-ClickTab([string]$TargetTitle) {
        $tab = Wait-For 'one exact saved child tab button' { Child2-Tab $TargetTitle }
        $x = [int][Math]::Floor($tab.bounds.Left + $tab.bounds.Width / 2)
        $y = [int][Math]::Floor($tab.bounds.Top + $tab.bounds.Height / 2)
        $site = [AvenPinnedInput]::IslandHit($child, $browserPid, $x, $y)
        $fresh = Child2-Tab $TargetTitle
        if (!$site -or [AvenPinnedInput]::GetParent($site) -ne $child -or !$fresh -or $fresh.id -cne $tab.id -or
            !$fresh.bounds.Equals($tab.bounds) -or ![AvenPinnedInput]::ProbeInputIdle($child, $browserPid) -or
            [AvenPinnedInput]::IslandHit($child, $browserPid, $x, $y) -ne $site) {
            throw 'Exact child tab identity or physical hit changed before selection.'
        }
        [AvenPinnedInput]::ClickIsland($child, $browserPid, $site, $x, $y)
    }

    function Child2-AssertOriginal {
        $null = Retained-ChildDocument 'personal'
        Assert-PrimarySelection
        $viewport = [IntPtr]$primaryPage.viewport_hwnd
        if ([AvenPinnedInput]::Owner($viewport) -ne $browserPid -or [AvenPinnedInput]::GetParent($viewport) -ne $primary) {
            throw 'The original primary viewport changed while the child owned foreground.'
        }
        $primaryNow = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($viewport)) $personal $edit
        if (!$primaryNow -or $primaryNow.Current.ProcessId -ne $browserPid -or
            ($primaryNow.GetRuntimeId() -join ',') -cne $primaryPage.runtime_id -or
            (Field-Value $primaryNow) -cne $primaryPage.value) { throw 'A child new-tab command changed the original primary draft.' }
    }

    function Invoke-Child2WorkCommandModeRoundTrip {
        # Runs within the existing exact child fixture. One existing guarded physical plus and Escape.
        $proof.phase = 'work_mounted_command_after_inline'
        $commandModeBefore = Retained-ChildDocument 'work'
        $commandModeDigest = Saved-Workspace -Digest
        $proof.command_mode_roundtrip = [ordered]@{
            prior_mounted_popup_cancel = $proof.mounted.escape_preserved_original
            blank_work_committed = $proof.documents.work.doc
            blank_work_request_count = @((Fixture-State).requests | Where-Object { $_ -ceq '/child-work' }).Count
            before = $commandModeBefore
            passed = $false
        }
        if (!$proof.command_mode_roundtrip.prior_mounted_popup_cancel -or
            $proof.command_mode_roundtrip.blank_work_request_count -ne 1) {
            throw 'The command transition requires the original mounted cancellation and one Work document.'
        }
        $proof.command_mode_roundtrip.input = Footer-Click 'New Tab'
        $commandModeOpened = Child2-Command
        $proof.command_mode_roundtrip.command = $commandModeOpened.focus
        [AvenPinnedInput]::PressEscape($child, $browserPid, [IntPtr]$commandModeOpened.focus.focus_hwnd)
        $commandModeReturned = Wait-For 'exact Work renderer and original Edit after the repeated mounted command' {
            $commandModeCurrent = Read-ChildEdit 'work'
            $commandModeFocus = Read-TabFocus $child -ObserveTransition
            if ($commandModeCurrent -and $commandModeFocus -and
                $commandModeCurrent.id -ceq $commandModeBefore.id -and
                $commandModeCurrent.viewport -eq $commandModeBefore.viewport -and
                $commandModeCurrent.value -ceq $commandModeBefore.value -and
                $commandModeFocus.surface -ceq 'page' -and
                $commandModeFocus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                $commandModeFocus.runtime_id -ceq $commandModeBefore.id -and
                $commandModeFocus.native_child_hwnd -eq $commandModeBefore.viewport) { $commandModeFocus }
        }
        $proof.command_mode_roundtrip.after = Retained-ChildDocument 'work'
        $proof.command_mode_roundtrip.returned_focus = $commandModeReturned
        Assert-PrimarySelection
        if ((Saved-Workspace -Digest) -cne $commandModeDigest) {
            throw 'The repeated mounted command cancellation changed Workspace bytes.'
        }
        $proof.command_mode_roundtrip.passed = $true
    }

    function Invoke-Child2MountedProof {
        $proof.phase = 'mounted_plus_escape'
        $proof.mounted = [ordered]@{ inputs=[Collections.Generic.List[object]]::new() }
        if ($PinnedCase -ceq 'Strong') { $proof.mounted.captures = [Collections.Generic.List[object]]::new() }
        $beforeCommand = Saved-Workspace -Digest
        $proof.mounted.inputs.Add((Footer-Click 'New Tab'))
        $command = Child2-Command
        [AvenPinnedInput]::PressEscape($child, $browserPid, [IntPtr]$command.focus.focus_hwnd)
        Wait-For 'old child document after mounted plus Escape' { Read-ChildEdit 'personal' } | Out-Null
        Child2-AssertOriginal
        if ((Saved-Workspace -Digest) -cne $beforeCommand) { throw 'Cancelled mounted plus wrote Workspace bytes.' }
        $proof.mounted.escape_preserved_original = $true

        $proof.phase = 'mounted_new_child_tab'
        $proof.mounted.inputs.Add((Footer-Click 'New Tab'))
        $command = Child2-Command
        $newAddress = $script:seed.origin + '/child-personal-next'
        $command.field.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($newAddress)
        Wait-For 'same child new-tab Edit and enabled Open URL' {
            $focus = Read-TabFocus $child -ObserveTransition
            $open = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($child)) 'Open URL' $button
            $focus -and $focus.runtime_id -ceq $command.focus.runtime_id -and
                (Field-Value $command.field) -ceq $newAddress -and $open -and $open.Current.IsEnabled -and !$open.Current.IsOffscreen
        } | Out-Null
        if (!(Exact-Child) -or (Fixture-State).requests -ccontains '/child-personal-next') { throw 'New child submit changed before Enter.' }
        [AvenPinnedInput]::PressEnter($child, $browserPid, [IntPtr]$command.focus.focus_hwnd)
        $selected = Wait-For 'new live child tab is selected through the normal sidebar' {
            $tab = Child2-Tab 'Child Personal Next'
            $field = Read-ChildEdit 'next'
            if ($tab -and $tab.selected -and $field) { [pscustomobject]@{ tab=$tab; field=$field } }
        }
        $savedTab = Wait-For 'one new child-owned Swift tab with a distinct saved UUID' {
            $space = @((Saved-Workspace).spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id })
            $row = @($space.tabs | Where-Object { $_.url -ceq $newAddress })
            if ($space.Count -eq 1 -and $row.Count -eq 1 -and $row[0].id -and
                $row[0].id -cne $proof.documents.personal.tab -and $space[0].profileID -ceq $proof.documents.personal.profile) {
                [pscustomobject]@{ id=$row[0].id; profile=$space[0].profileID }
            }
        }
        $state = Fixture-State
        if (@($state.requests | Where-Object { $_ -ceq '/child-personal-next' }).Count -ne 1 -or
            @($state.loads.'child-personal-next').Count -ne 1) { throw 'New child tab requested or mounted more than once.' }
        $proof.mounted.new_tab = [ordered]@{ swift_tab=$savedTab.id; profile=$savedTab.profile
            document=$state.loads.'child-personal-next'[0]; selected_button=$selected.tab.id; field=$selected.field }
        Child2-ClickTab 'Child Personal'
        Wait-For 'the original child tab selected again' { $tab=Child2-Tab 'Child Personal'; $tab -and $tab.selected } | Out-Null
        Child2-AssertOriginal
        $proof.mounted.old_tab_reselected_without_reload = $true

        if ($PinnedCase -ceq 'Strong') { Capture-Child2CommandWindow 'before-hidden-command' $proof.documents.personal.field }
        $proof.phase = 'hidden_sidebar_control_t'
        $focus = Wait-For 'owned child input before hiding sidebar' { Read-TabFocus $child -ObserveTransition }
        if ($PinnedCase -ceq 'Strong') { $proof.mounted.hidden_origins = [ordered]@{ before_sidebar_hide=$focus } }
        [AvenPinnedInput]::PressControlS($child, $browserPid, [IntPtr]$focus.focus_hwnd)
        Wait-For 'the child footer is hidden without changing its live document' {
            !(Footer-Control 'New Tab') -and !(Footer-Control 'Downloads') -and (Read-ChildEdit 'personal')
        } | Out-Null
        $focus = Wait-For 'exact child input after sidebar hide' { Read-TabFocus $child -ObserveTransition }
        if ($PinnedCase -ceq 'Strong') { $proof.mounted.hidden_origins.after_sidebar_hide_before_control_t = $focus }
        [AvenPinnedInput]::PressControlT($child, $browserPid, [IntPtr]$focus.focus_hwnd)
        $command = Child2-Command
        if ($PinnedCase -ceq 'Strong') { $proof.mounted.hidden_origins.command_before_escape = $command.focus }
        [AvenPinnedInput]::PressEscape($child, $browserPid, [IntPtr]$command.focus.focus_hwnd)
        $hiddenEscapeField = Wait-For 'original child after hidden-sidebar Ctrl+T Escape' { Read-ChildEdit 'personal' }
        if ($PinnedCase -ceq 'Strong') {
            $proof.mounted.hidden_escape_observations = [Collections.Generic.List[object]]::new()
            $focusClock = [Diagnostics.Stopwatch]::StartNew()
            $hiddenEscapeSchedule = [Collections.Generic.Queue[int]]::new()
            foreach ($at in @(150,500,1500,4000,9000)) { $hiddenEscapeSchedule.Enqueue($at) }
            Record-Child2HiddenEscape -ExpectedHiddenField $hiddenEscapeField -ObservationPoint 'before_wait' -ObservedHiddenFocus $null
            try {
                $focus = Wait-For 'same child input before showing sidebar' {
                    $observedHiddenFocus = Read-TabFocus $child -ObserveTransition
                    if ($hiddenEscapeSchedule.Count -and $focusClock.ElapsedMilliseconds -ge $hiddenEscapeSchedule.Peek()) {
                        $null = $hiddenEscapeSchedule.Dequeue()
                        Record-Child2HiddenEscape -ExpectedHiddenField $hiddenEscapeField -ObservationPoint 'sample' -ObservedHiddenFocus $observedHiddenFocus
                    }
                    if ($observedHiddenFocus -and $observedHiddenFocus.surface -ceq 'page' -and
                        $observedHiddenFocus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                        $observedHiddenFocus.runtime_id -ceq $hiddenEscapeField.id -and
                        $observedHiddenFocus.native_child_hwnd -eq $hiddenEscapeField.viewport) { $observedHiddenFocus }
                }
            } finally {
                Record-Child2HiddenEscape -ExpectedHiddenField $hiddenEscapeField -ObservationPoint 'finished_wait' -ObservedHiddenFocus $null
            }
            $proof.mounted.hidden_command_return_exact = $true
            $proof.mounted.hidden_command_focus = $focus
            Capture-Child2CommandWindow 'after-exact-escape' $hiddenEscapeField
            Assert-Child2CommandTrustedPulse $focus $hiddenEscapeField
        } else {
            $focus = Wait-For 'same child input before showing sidebar' { Read-TabFocus $child -ObserveTransition }
        }
        [AvenPinnedInput]::PressControlS($child, $browserPid, [IntPtr]$focus.focus_hwnd)
        Wait-For 'original footer returned on the saved dock side' { Footer-Selected 'personal' } | Out-Null
        Child2-AssertOriginal
        if ($PinnedCase -ceq 'Strong') { Capture-Child2CommandWindow 'after-footer-return' $hiddenEscapeField }
        $proof.mounted.hidden_sidebar_control_t = $true
    }

    # Passive booleans mirror the existing Read-TabFocus returns; no focus or input calls.
    function Record-Child2HiddenEscape($ExpectedHiddenField, [string]$ObservationPoint, $ObservedHiddenFocus) {
        if ($proof.mounted.hidden_escape_observations.Count -ge 8) { return }
        $entry = [ordered]@{ point=$ObservationPoint; elapsed_ms=$focusClock.ElapsedMilliseconds
            read_tab_focus_returned=[bool]$ObservedHiddenFocus; filters=[ordered]@{} }
        $proof.mounted.hidden_escape_observations.Add($entry)
        try {
            if ($ObservationPoint -cne 'sample') {
                try {
                    $ObservedHiddenFocus = Read-TabFocus $child -ObserveTransition
                    $entry.read_tab_focus_returned = [bool]$ObservedHiddenFocus
                } catch { $entry.read_tab_focus_error = $_.Exception.GetBaseException().GetType().Name }
            }
            $entry.owned_focus = Observe-ChildEdit 'personal' $ExpectedHiddenField
            $flags = $entry.filters
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $native = [AvenPinnedInput]::FocusedWindow($child)
            $direct = [AvenPinnedInput]::DirectChild($child, $native)
            $flags.browser_running = !$script:browser.HasExited
            $flags.foreground_is_child = $foreground -eq $child
            $flags.child_owned = [AvenPinnedInput]::Owner($child) -eq $browserPid
            $flags.native_present = $native -ne [IntPtr]::Zero
            $flags.direct_child_present = $direct -ne [IntPtr]::Zero
            $flags.native_owned = $native -ne [IntPtr]::Zero -and [AvenPinnedInput]::Owner($native) -eq $browserPid
            $flags.direct_child_owned = $direct -ne [IntPtr]::Zero -and [AvenPinnedInput]::Owner($direct) -eq $browserPid
            $nativeClass = if ($flags.native_owned) { [AvenPinnedInput]::ClassName($native) } else { '' }
            $directClass = if ($flags.direct_child_owned) { [AvenPinnedInput]::ClassName($direct) } else { '' }
            $flags.native_input_site = $nativeClass -ceq 'InputSiteWindowClass'
            $flags.direct_child_winui_site = $directClass -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge'
            $flags.direct_child_chromium = $directClass.StartsWith('Chrome_', [StringComparison]::Ordinal)
            $global = [Windows.Automation.AutomationElement]::FocusedElement
            $flags.global_uia_present = [bool]$global
            if ($global) {
                $current = $global.Current
                $flags.global_uia_keyboard_focus = [bool]$current.HasKeyboardFocus
                $flags.global_uia_offscreen = [bool]$current.IsOffscreen
                $flags.global_uia_browser_pid = $current.ProcessId -eq $browserPid
                $id = $global.GetRuntimeId() -join ','
                $flags.global_uia_runtime_id_present = ![string]::IsNullOrEmpty($id)
                $flags.global_uia_is_expected_edit = $id -ceq $ExpectedHiddenField.id
                $flags.chrome_branch = $flags.direct_child_winui_site -and $flags.native_input_site -and $flags.global_uia_browser_pid
                $flags.page_branch = $flags.direct_child_chromium
            }
            $flags.native_focus_stable = [AvenPinnedInput]::FocusedWindow($child) -eq $native
            $flags.foreground_stable = [AvenPinnedInput]::GetForegroundWindow() -eq $foreground
        } catch { $entry.read_error = $_.Exception.GetBaseException().GetType().Name }
    }

    # Uses the already verified exact-HWND WGC executable; no desktop capture or input.
    function Capture-Child2CommandWindow([string]$CaptureLabel, $ExpectedCaptureField) {
        if ($CaptureLabel -cnotin @('before-hidden-command','after-exact-escape','after-footer-return') -or
            !(Exact-Child) -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
            throw 'The exact child scene is unavailable for its owned capture.'
        }
        $captureFocus = Read-TabFocus $child -ObserveTransition
        $captureField = Read-ChildEdit 'personal'
        $captureFrame = [AvenPinnedInput]::ProbeChildFrame($child, $browserPid)
        $captureViewport = [IntPtr]$ExpectedCaptureField.viewport
        $captureViewportBounds = [AvenPinnedInput]::ViewportBounds($child, $browserPid, $captureViewport)
        if (!$captureFocus -or !$captureField -or $captureField.id -cne $ExpectedCaptureField.id -or
            $captureField.viewport -ne $ExpectedCaptureField.viewport -or $captureFrame.IsEmpty -or
            $captureViewportBounds.IsEmpty) { throw 'The original child document or capture geometry changed.' }
        $captureHelper = $requestedCaptureHelper
        $captureHelperSha = $requestedCaptureHelperSha
        $captureBinary = Get-Item -LiteralPath $captureHelper -Force
        if ($captureBinary.PSIsContainer -or $captureBinary.LinkType -or $captureBinary.Length -le 0 -or
            ($captureBinary.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            (Get-FileHash -LiteralPath $captureHelper).Hash -cne $captureHelperSha) {
            throw 'The exact verified owned-window WGC helper differs.'
        }
        $captureBmp = Join-Path $temp ('child-' + $CaptureLabel + '.bmp')
        $capturePng = Join-Path $run ('child-' + $CaptureLabel + '.png')
        if ((Test-Path -LiteralPath $captureBmp) -or (Test-Path -LiteralPath $capturePng)) {
            throw 'Expected fresh owned screenshot files.'
        }
        $captureArguments = '{0} {1} "{2}" "{3}"' -f $child.ToInt64(),$browserPid,$exe,$captureBmp
        $captureStart = [Diagnostics.ProcessStartInfo]::new($captureHelper,$captureArguments)
        $captureStart.UseShellExecute = $false
        $captureStart.CreateNoWindow = $true
        $captureProcess = [Diagnostics.Process]::Start($captureStart)
        try {
            if (!$captureProcess.WaitForExit(10000) -or $captureProcess.ExitCode -ne 0) {
                throw 'The exact owned-window WGC capture did not complete.'
            }
        } finally {
            if (!$captureProcess.HasExited) { $captureProcess.Kill(); $null=$captureProcess.WaitForExit(1000) }
            $captureProcess.Dispose()
        }
        $captureAfter = Read-TabFocus $child -ObserveTransition
        if (!(Exact-Child) -or !$captureAfter -or $captureAfter.focus_hwnd -ne $captureFocus.focus_hwnd -or
            $captureAfter.runtime_id -cne $captureFocus.runtime_id -or
            !([AvenPinnedInput]::ProbeChildFrame($child, $browserPid)).Equals($captureFrame) -or
            !([AvenPinnedInput]::ViewportBounds($child, $browserPid, $captureViewport)).Equals($captureViewportBounds)) {
            throw 'Owned capture changed the child frame, viewport or focus.'
        }
        $captureFile = Get-Item -LiteralPath $captureBmp -Force
        if ($captureFile.PSIsContainer -or $captureFile.LinkType -or
            ($captureFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected owned capture file.' }
        $captureImage = [Drawing.Bitmap]::new($captureBmp)
        try {
            if ($captureImage.Width -lt $captureFrame.Width-64 -or $captureImage.Width -gt $captureFrame.Width+2 -or
                $captureImage.Height -lt $captureFrame.Height-64 -or $captureImage.Height -gt $captureFrame.Height+2) {
                throw 'The captured image does not match the exact child window.'
            }
            $captureStream = [IO.File]::Open($capturePng,[IO.FileMode]::CreateNew)
            try { $captureImage.Save($captureStream,[Drawing.Imaging.ImageFormat]::Png) } finally { $captureStream.Dispose() }
            $proof.mounted.captures.Add([ordered]@{ label=$CaptureLabel; hwnd=$child.ToInt64(); owner=$browserPid
                viewport=$captureViewport.ToInt64(); focus=$captureAfter; width=$captureImage.Width; height=$captureImage.Height
                helper_sha256=$captureHelperSha; artifact=(Split-Path -Leaf $capturePng)
                png_sha256=(Get-FileHash -LiteralPath $capturePng).Hash; kind='Windows Graphics Capture, exact HWND' })
        } finally { $captureImage.Dispose() }
    }

    function Assert-Child2CommandTrustedPulse($FocusForCommandPulse, $ExpectedCommandField) {
        $commandKeyPrefix = '/event/child-command-return-key/child-personal/' + $proof.documents.personal.doc + '/'
        $commandKeysBefore = @((Fixture-State).events | Where-Object { $_.StartsWith($commandKeyPrefix,[StringComparison]::Ordinal) })
        [AvenPinnedInput]::PressLowercase($child, $browserPid, [IntPtr]$FocusForCommandPulse.focus_hwnd, 'x')
        Wait-For 'one trusted x in the exact child Edit after command cancellation' {
            $commandPulseField = Read-ChildEdit 'personal'
            if (!$commandPulseField -or $commandPulseField.id -cne $ExpectedCommandField.id -or
                $commandPulseField.viewport -ne $ExpectedCommandField.viewport) { return }
            for ($commandPulseIndex=0; $commandPulseIndex -lt $commandPulseField.value.Length; $commandPulseIndex++) {
                if ($commandPulseField.value[$commandPulseIndex] -ceq 'x' -and
                    $commandPulseField.value.Remove($commandPulseIndex,1) -ceq $ExpectedCommandField.value) {
                    $commandKeysNow = @((Fixture-State).events | Where-Object { $_.StartsWith($commandKeyPrefix,[StringComparison]::Ordinal) })
                    if ($commandKeysNow.Count -eq $commandKeysBefore.Count+1 -and
                        $commandKeysNow[-1] -ceq ($commandKeyPrefix + 'x')) { return $true }
                }
            }
        } | Out-Null
        [AvenPinnedInput]::PressBackspace($child, $browserPid, [IntPtr]$FocusForCommandPulse.focus_hwnd)
        Wait-For 'trusted Backspace restores the same original child draft' {
            $commandPulseField = Read-ChildEdit 'personal'
            $commandKeysNow = @((Fixture-State).events | Where-Object { $_.StartsWith($commandKeyPrefix,[StringComparison]::Ordinal) })
            $commandPulseFocus = Read-TabFocus $child -ObserveTransition
            if ($commandPulseField -and $commandPulseField.id -ceq $ExpectedCommandField.id -and
                $commandPulseField.value -ceq $ExpectedCommandField.value -and $commandPulseFocus -and
                $commandPulseFocus.focus_hwnd -eq $FocusForCommandPulse.focus_hwnd -and
                $commandPulseFocus.runtime_id -ceq $ExpectedCommandField.id -and
                $commandKeysNow.Count -eq $commandKeysBefore.Count+2 -and
                $commandKeysNow[-2] -ceq ($commandKeyPrefix + 'x') -and
                $commandKeysNow[-1] -ceq ($commandKeyPrefix + 'Backspace')) { return $true }
        } | Out-Null
        $proof.mounted.hidden_command_trusted_keys = $true
        $proof.mounted.hidden_command_key_events = @(($commandKeyPrefix + 'x'), ($commandKeyPrefix + 'Backspace'))
    }

    # Runs inside the exact two-Space child fixture. All transfer targets are disposable.
    function Child2Dl-Foreground {
        if (![AvenPinnedInput]::IsProbeChild($child, $browserPid) -or ![AvenPinnedInput]::IsDefaultInputDesktop()) { return $false }
        $foreground = [AvenPinnedInput]::GetForegroundWindow()
        $popups = @([AvenPinnedInput]::ChildFooterPopupWindows($child, $browserPid))
        if ($foreground -ne $child -and $popups -notcontains $foreground) { return $false }
        $gui = [AvenPinnedInput]::ProbeGuiState([IntPtr]::Zero)
        $gui.Length -eq 7 -and $gui[4] -eq 0 -and $gui[5] -eq 0 -and $gui[6] -eq 0
    }

    function Child2Dl-Roots {
        if (Child2Dl-Foreground) {
            $child
            [AvenPinnedInput]::ChildFooterPopupWindows($child, $browserPid)
        }
    }

    function Child2Dl-Read([string]$ExpectedLabel, [switch]$RequireButton) {
        if (!(Child2Dl-Foreground)) { return }
        $matchedItems = @{}
        $condition = Property ([Windows.Automation.AutomationElement]::NameProperty) $ExpectedLabel
        foreach ($handle in Child2Dl-Roots) {
            $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
            foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants, $condition)) {
                $current = $node.Current
                if ($current.ProcessId -ne $browserPid -or $current.Name -cne $ExpectedLabel -or
                    $current.IsOffscreen -or !$current.IsEnabled) { continue }
                $invoke = $null
                if ($RequireButton -and ($current.ControlType -ne $button -or
                    !$node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$invoke))) { continue }
                $id = $node.GetRuntimeId() -join ','
                if ($id) { $matchedItems[$id] = [pscustomobject]@{ id=$id; node=$node; invoke=$invoke; owner=$handle } }
            }
        }
        if ($matchedItems.Count -gt 1) { throw 'More than one exact enabled child Downloads control matched.' }
        if ($matchedItems.Count -eq 1) { $matchedItems.Values | Select-Object -First 1 }
    }

    function Child2Dl-Invoke([string]$ExpectedActionLabel) {
        $action = Wait-For 'one exact current child Downloads action' { Child2Dl-Read $ExpectedActionLabel -RequireButton }
        $fresh = Child2Dl-Read $ExpectedActionLabel -RequireButton
        if (!(Child2Dl-Foreground) -or !$fresh -or $fresh.id -cne $action.id -or $fresh.owner -ne $action.owner) {
            throw 'The exact current child transfer action changed before UI Automation invocation.'
        }
        $proof.downloads.actions.Add([ordered]@{ label=$ExpectedActionLabel; id=$fresh.id; owner=$fresh.owner.ToInt64() })
        $fresh.invoke.Invoke()
    }

    function Child2Dl-Open([string]$ExpectedFooterLabel) {
        $proof.downloads.actions.Add((Footer-Click $ExpectedFooterLabel))
        Wait-For 'the exact owned child Downloads popup' { Child2Dl-Read 'Close Downloads' -RequireButton } | Out-Null
        if ($PinnedCase -ceq 'Downloads') { Child2Dl-AssertFooterClearance $ExpectedFooterLabel | Out-Null }
    }

    function Child2Dl-NativeClosePopup($ExpectedCloseControl) {
        if(!$ExpectedCloseControl){return [IntPtr]::Zero}
        $current=$ExpectedCloseControl.node
        for($depth=0;$depth -lt 10 -and $current;$depth++) {
            $data=$current.Current
            if($data.ProcessId -ne $browserPid){return [IntPtr]::Zero}
            if($data.ClassName -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and $data.NativeWindowHandle) {
                $candidate=[IntPtr]$data.NativeWindowHandle
                if([AvenPinnedInput]::ChildFooterPopupWindows($child,$browserPid) -notcontains $candidate){return [IntPtr]::Zero}
                $root=[Windows.Automation.AutomationElement]::FromHandle($candidate)
                $condition=[Windows.Automation.AndCondition]::new(
                    (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Close Downloads'),
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Button)))
                $matchedItems=@(foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)) {
                    $value=$node.Current
                    if($value.ProcessId -eq $browserPid -and !$value.IsOffscreen -and $value.IsEnabled -and
                        ($node.GetRuntimeId() -join ',') -ceq $ExpectedCloseControl.id){$node}
                })
                if($matchedItems.Count -eq 1 -and ($ExpectedCloseControl.node.GetRuntimeId() -join ',') -ceq $ExpectedCloseControl.id) {
                    return $candidate
                }
                return [IntPtr]::Zero
            }
            $current=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($current)
        }
        [IntPtr]::Zero
    }
    function Child2Dl-ContentBounds($ExpectedCloseControl) {
        $current=$ExpectedCloseControl.node
        $content=$null;$popup=$null
        for($depth=0;$depth -lt 10 -and $current;$depth++) {
            $data=$current.Current
            if($data.ProcessId -ne $browserPid){return}
            if($data.ClassName -ceq 'Flyout' -and $data.ControlType -eq [Windows.Automation.ControlType]::Pane) {
                if($content){throw 'More than one Downloads content ancestor matched.'}
                $content=$data.BoundingRectangle
            }
            if($data.ClassName -ceq 'Popup' -and $data.ControlType -eq [Windows.Automation.ControlType]::Window) {
                if($popup){throw 'More than one Downloads popup ancestor matched.'}
                $popup=$data.BoundingRectangle
            }
            if($data.ClassName -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'){break}
            $current=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($current)
        }
        if($content -and !$content.IsEmpty -and $popup -and $popup.Equals($content)){ $content }
    }

    function Child2Dl-AssertFooterClearance([string]$PanelState) {
        $close = Child2Dl-Read 'Close Downloads' -RequireButton
        if (!$close -or !(Child2Dl-Foreground)) { throw 'Exact Downloads owner unavailable for footer clearance.' }
        $presentation = Wait-For 'the exact Close provider in its current native popup' {
            $control = Child2Dl-Read 'Close Downloads' -RequireButton
            $handle = Child2Dl-NativeClosePopup $control
            $content = if ($handle) { Child2Dl-ContentBounds $control }
            if ($handle -and $content) { [pscustomobject]@{control=$control;popup=$handle;content=$content} }
        }
        $close = $presentation.control
        $popup = $presentation.popup
        $content = $presentation.content
        $native = [AvenPinnedInput]::ProbeFooterPopupFrame($child, $browserPid, $popup)
        $controls = @(foreach ($label in @($spaceNames.personal, $spaceNames.work, 'New Tab')) {
            $control = Footer-Control $label -DuringDownloads
            if (!$control) { throw 'A complete footer control is unavailable while Downloads is open.' }
            [pscustomobject]@{ name=$label; id=$control.id; bounds=$control.bounds }
        })
        $downloadButton = Footer-Control 'Downloads' -DuringDownloads
        if (!$downloadButton) { $downloadButton = Footer-Control 'Downloads, 1 in progress' -DuringDownloads }
        if (!$downloadButton) { throw 'The Downloads footer invoker is unavailable.' }
        $controls += [pscustomobject]@{ name='Downloads'; id=$downloadButton.id; bounds=$downloadButton.bounds }
        $clear = !$native.IsEmpty -and $content.Left -ge $native.Left -and $content.Right -le $native.Right -and
            $content.Top -ge $native.Top -and $content.Bottom -le $native.Bottom
        $centers = @(foreach ($control in $controls) {
            $bounds=$control.bounds
            if ($content.Left -lt $bounds.Right -and $content.Right -gt $bounds.Left -and
                $content.Top -lt $bounds.Bottom -and $content.Bottom -gt $bounds.Top) { $clear=$false }
            $x=[int][Math]::Floor(($bounds.Left+$bounds.Right)/2)
            $y=[int][Math]::Floor(($bounds.Top+$bounds.Bottom)/2)
            $site=[AvenPinnedInput]::IslandHit($child,$browserPid,$x,$y)
            [ordered]@{name=$control.name;id=$control.id;x=$x;y=$y;site=$site.ToInt64()
                eligible=($site -ne [IntPtr]::Zero -and [AvenPinnedInput]::GetParent($site) -eq $child -and
                    [AvenPinnedInput]::ClassName($site) -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge')}
        })
        $eligible=$centers.Count -eq 4 -and @($centers | Where-Object {!$_.eligible}).Count -eq 0
        $snapshot=[ordered]@{state=$PanelState;popup=$popup.ToInt64();native_popup_bounds=$native
            owned_content_bounds=$content;controls=$controls;centers=$centers
            owned_content_clear=$clear;all_centers_eligible=$eligible;native_frame_observation_only=$true}
        $proof.downloads.footer_clearance.Add($snapshot)
        $fresh=Child2Dl-Read 'Close Downloads' -RequireButton
        if (!$clear -or !$eligible -or !$fresh -or $fresh.id -cne $close.id -or
            (Child2Dl-NativeClosePopup $fresh) -ne $popup -or
            !([AvenPinnedInput]::ProbeFooterPopupFrame($child,$browserPid,$popup)).Equals($native)) {
            throw 'Downloads content intersects the footer, a real center lost its site, or popup ownership changed.'
        }
        $snapshot
    }

    function Child2Dl-Close {
        Child2Dl-Invoke 'Close Downloads'
        Wait-For 'child Downloads dismissed to the same foreground child' {
            (Exact-Child) -and !(Child2Dl-Read 'Close Downloads' -RequireButton)
        } | Out-Null
    }

    function Child2Dl-Link([string]$ExpectedProfileKey) {
        $field = Read-ChildEdit $ExpectedProfileKey
        if (!$field -or !(Exact-Child)) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle([IntPtr]$field.viewport)
        $label = 'Download ' + $(if ($ExpectedProfileKey -ceq 'personal') { 'Personal' } else { 'Work' }) + ' fixture'
        $link = Find-Named $root $label ([Windows.Automation.ControlType]::Hyperlink)
        if (!$link -or $link.Current.ProcessId -ne $browserPid -or $link.Current.IsOffscreen -or !$link.Current.IsEnabled) { return }
        $bounds = $link.Current.BoundingRectangle
        if ($bounds.IsEmpty -or $bounds.Width -lt 8 -or $bounds.Height -lt 8) { return }
        [pscustomobject]@{ id=($link.GetRuntimeId() -join ','); bounds=$bounds; viewport=$field.viewport }
    }

    function Child2Dl-Start([string]$ExpectedProfileKey) {
        $link = Wait-For 'one genuine child loopback transfer hyperlink' { Child2Dl-Link $ExpectedProfileKey }
        $x = [int][Math]::Floor($link.bounds.Left + $link.bounds.Width / 2)
        $y = [int][Math]::Floor($link.bounds.Top + $link.bounds.Height / 2)
        $fresh = Child2Dl-Link $ExpectedProfileKey
        if (!$fresh -or $fresh.id -cne $link.id -or !$fresh.bounds.Equals($link.bounds) -or
            $fresh.viewport -ne $link.viewport -or ![AvenPinnedInput]::ProbeInputIdle($child, $browserPid) -or
            [AvenPinnedInput]::PageHit($child, $browserPid, $x, $y) -ne [IntPtr]$link.viewport) {
            throw 'Exact child transfer link or physical renderer hit changed before input.'
        }
        [AvenPinnedInput]::ClickPage($child, $browserPid, [IntPtr]$link.viewport, $x, $y)
        $document = $proof.documents[$ExpectedProfileKey].doc
        Wait-For 'one trusted child link and exact profile-cookie attachment request' {
            $state = Fixture-State
            $download = $state.downloads.$ExpectedProfileKey
            $state.events -ccontains "/event/child2-download-click/child-$ExpectedProfileKey/$document/trusted" -and
                @($state.requests | Where-Object { $_ -ceq "/child2-download-$ExpectedProfileKey" }).Count -eq 1 -and
                $download.cookie_matches -eq $true -and $download.bytes_sent -gt 0
        } | Out-Null
        Child2Dl-Open 'Downloads, 1 in progress'
        $filename = 'aven-child-' + $ExpectedProfileKey + '.bin'
        Wait-For 'current child manager exposes its genuine pending filename' {
            (Child2Dl-Read $filename) -and (Child2Dl-Read 'Downloading') -and
                (Child2Dl-Read ('Pause ' + $filename) -RequireButton)
        } | Out-Null
        Child2Dl-Invoke ('Pause ' + $filename)
        $paused = Wait-For 'current Chromium manager reports Paused and a live Resume action' {
            if (Child2Dl-Read 'Paused') { Child2Dl-Read ('Resume ' + $filename) -RequireButton }
        }
        Start-Sleep -Milliseconds 900
        if (!(Child2Dl-Read 'Paused') -or !(Child2Dl-Read ('Resume ' + $filename) -RequireButton)) {
            throw 'The real paused child transfer did not retain its state.'
        }
        $expectedDownloadDirectory = Join-Path (Join-Path $temp 'downloads') $proof.documents[$ExpectedProfileKey].profile
        $partial = Wait-For 'the real child transfer remains inside its disposable profile target' {
            $files = @(Get-ChildItem -LiteralPath $expectedDownloadDirectory -File -Force)
            if ($files.Count -ne 1 -or $files[0].Length -le 0 -or $files[0].Length -ge 33554432 -or
                ($files[0].Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                !$files[0].Name.EndsWith('.crdownload', [StringComparison]::OrdinalIgnoreCase)) { return }
            $files[0]
        }
        if ($ExpectedProfileKey -ceq 'personal') { Capture-Child2DownloadsRow $ExpectedProfileKey $paused }
        $proof.downloads.profiles[$ExpectedProfileKey] = [ordered]@{ profile=$proof.documents[$ExpectedProfileKey].profile
            document=$document; filename=$filename; resume_id=$paused.id; route="/child2-download-$ExpectedProfileKey"
            cookie_matches=$true; trusted_link=$true; paused=$true
            disposable_target_verified=$true; partial_bytes=$partial.Length }
        $paused
    }

    function Child2Dl-SwitchWhileOpen([string]$ExpectedDestinationKey) {
        $close = Child2Dl-Read 'Close Downloads' -RequireButton
        if (!$close -or !(Child2Dl-Foreground)) { throw 'The original child Downloads popup is not open before the profile switch.' }
        $root = [Windows.Automation.AutomationElement]::FromHandle($child)
        $target = Footer-Control $spaceNames[$ExpectedDestinationKey] -DuringDownloads
        $condition = [Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $spaceNames[$ExpectedDestinationKey]),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $button))
        $matchedItems = @(if ($target) {
            foreach ($item in $root.FindAll([Windows.Automation.TreeScope]::Descendants, $condition)) {
                if (($item.GetRuntimeId() -join ',') -ceq $target.id -and
                    $item.Current.BoundingRectangle.Equals($target.bounds)) { $item }
            }
        })
        if ($matchedItems.Count -gt 1) { throw 'The exact footer Space provider is not unique.' }
        $node = if ($matchedItems.Count -eq 1) { $matchedItems[0] } else { $null }
        $pattern = $null
        if (!$node -or $node.Current.ProcessId -ne $browserPid -or $node.Current.IsOffscreen -or !$node.Current.IsEnabled -or
            !$node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$pattern)) {
            throw 'The exact visible child Space button cannot accept standard UI Automation input.'
        }
        $id = $node.GetRuntimeId() -join ','
        $bounds = $node.Current.BoundingRectangle
        $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
        $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
        $hit = [AvenPinnedInput]::PhysicalHitWindow($x, $y)
        $fresh = Footer-Control $spaceNames[$ExpectedDestinationKey] -DuringDownloads
        $proof.downloads.profile_switch_guard = [ordered]@{
            destination=$ExpectedDestinationKey; footer_runtime_id=$target.id; selected_provider_id=$id
            same_footer=($fresh -and $fresh.id -ceq $id -and $fresh.bounds.Equals($bounds))
            same_process=([AvenPinnedInput]::Owner($hit) -eq $browserPid)
            same_parent=([AvenPinnedInput]::GetParent($hit) -eq $child)
            exact_site=([AvenPinnedInput]::ClassName($hit) -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge')
            owned_foreground=[bool](Child2Dl-Foreground)
        }
        $hitOwned = [AvenPinnedInput]::Owner($hit) -eq $browserPid
        $popupHandles = @([AvenPinnedInput]::ChildFooterPopupWindows($child, $browserPid))
        $proof.downloads.profile_switch_guard.hit = [ordered]@{
            x=$x; y=$y; button_bounds=$bounds; same_process=$hitOwned
            hwnd=$(if ($hitOwned) { $hit.ToInt64() } else { 0 })
            class=$(if ($hitOwned) { [AvenPinnedInput]::ClassName($hit) } else { '<unowned>' })
            parent=$(if ($hitOwned) { ([AvenPinnedInput]::GetParent($hit)).ToInt64() } else { 0 })
            root=$(if ($hitOwned) { ([AvenPinnedInput]::GetAncestor($hit,2)).ToInt64() } else { 0 })
            root_owner=$(if ($hitOwned) { ([AvenPinnedInput]::GetAncestor($hit,3)).ToInt64() } else { 0 })
            exact_owned_popup=($popupHandles -contains $hit)
        }
        $proof.downloads.profile_switch_guard.popup_count = $popupHandles.Count
        $proof.downloads.profile_switch_guard.popups_truncated = $popupHandles.Count -gt 4
        $proof.downloads.profile_switch_guard.owned_popups = @(foreach ($popup in ($popupHandles | Select-Object -First 4)) {
            $popupState = [ordered]@{ hwnd=$popup.ToInt64(); class=[AvenPinnedInput]::ClassName($popup)
                parent=([AvenPinnedInput]::GetParent($popup)).ToInt64()
                root=([AvenPinnedInput]::GetAncestor($popup,2)).ToInt64()
                root_owner=([AvenPinnedInput]::GetAncestor($popup,3)).ToInt64() }
            try {
                $popupRoot = [Windows.Automation.AutomationElement]::FromHandle($popup)
                if ($popupRoot -and $popupRoot.Current.ProcessId -eq $browserPid) {
                    $popupState.uia_root_bounds = $popupRoot.Current.BoundingRectangle
                }
            } catch { $popupState.observation_error_type=$_.Exception.GetBaseException().GetType().Name }
            $popupState
        })
        if (!$fresh -or $fresh.id -cne $id -or !$fresh.bounds.Equals($bounds) -or
            !$id -or $bounds.IsEmpty -or [AvenPinnedInput]::Owner($hit) -ne $browserPid -or
            [AvenPinnedInput]::GetParent($hit) -ne $child -or
            [AvenPinnedInput]::ClassName($hit) -cne 'Microsoft.UI.Content.DesktopChildSiteBridge' -or
            !(Child2Dl-Foreground) -or ($node.GetRuntimeId() -join ',') -cne $id -or
            !$bounds.Equals($node.Current.BoundingRectangle)) { throw 'The visible exact Space button hit changed before owned invocation.' }
        Child2Dl-AssertFooterClearance 'live_before_physical_profile_switch' | Out-Null
        $proof.downloads.physical_profile_switch = [ordered]@{ destination=$ExpectedDestinationKey
            runtime_id=$id; x=$x; y=$y; site=$hit.ToInt64(); sent=$false; method='guarded physical ClickIsland' }
        [AvenPinnedInput]::ClickIsland($child, $browserPid, $hit, $x, $y)
        $proof.downloads.physical_profile_switch.sent = $true
        Wait-For 'profile switch retired the old child Downloads popup' {
            (Footer-Selected $ExpectedDestinationKey) -and !(Child2Dl-Read 'Close Downloads' -RequireButton)
        } | Out-Null
        $proof.downloads.popup_closed_by_profile_switch = $true
        Assert-PrimarySelection
    }

    function Child2Dl-AssertStaleNotExposed($OldAction) {
        $seen = @()
        foreach ($handle in Child2Dl-Roots) {
            $root = [Windows.Automation.AutomationElement]::FromHandle($handle)
            foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $button))) {
                if ($node.Current.ProcessId -eq $browserPid -and !$node.Current.IsOffscreen -and $node.Current.IsEnabled) {
                    $seen += $node.GetRuntimeId() -join ','
                }
            }
        }
        if ($seen -ccontains $OldAction.id -or (Child2Dl-Read 'aven-child-personal.bin') -or
            (Child2Dl-Read 'Resume aven-child-personal.bin' -RequireButton)) { throw 'An old profile row or action remains exposed in active child roots.' }
        $proof.downloads.stale_personal = [ordered]@{ old_runtime_id=$OldAction.id; old_action_not_exposed=$true
            direct_old_provider_invocation=$false }
    }

    function Child2Dl-Cancel([string]$ExpectedProfileKey) {
        $filename = 'aven-child-' + $ExpectedProfileKey + '.bin'
        Child2Dl-Invoke ('Cancel ' + $filename)
        Wait-For 'exact child manager reports Cancelled with no active transfer action' {
            (Child2Dl-Read $filename) -and (Child2Dl-Read 'Cancelled') -and
                !(Child2Dl-Read ('Cancel ' + $filename) -RequireButton)
        } | Out-Null
        $current = (Fixture-State).downloads.$ExpectedProfileKey
        $path = Join-Path (Join-Path $temp 'downloads') $proof.documents[$ExpectedProfileKey].profile
        $root = Get-Item -LiteralPath $path -Force
        if (!$root.PSIsContainer -or ($root.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            [IO.Path]::GetFullPath($path).IndexOf([IO.Path]::GetFullPath($temp) + '\', [StringComparison]::OrdinalIgnoreCase) -ne 0 -or
            $current.bytes_sent -ge 33554432) { throw 'The exact disposable transfer root or before-completion cancellation differs.' }
        Wait-For 'cancel removed only the unfinished disposable child transfer' {
            @(Get-ChildItem -LiteralPath $path -Force).Count -eq 0
        } | Out-Null
        $proof.downloads.profiles[$ExpectedProfileKey].cancelled = $true
        $proof.downloads.profiles[$ExpectedProfileKey].cancelled_before_full_body = $true
        Child2Dl-Close
    }

    function Child2Dl-ObserveInvoker([string]$FlyoutInvokerRuntimeId) {
        Wait-For 'the exact owned invoker after flyout closure' {
            $invokerFocus=[Windows.Automation.AutomationElement]::FocusedElement
            (Exact-Child) -and !(Child2Dl-Read 'Close Downloads' -RequireButton) -and $invokerFocus -and
                $invokerFocus.Current.ProcessId -eq $browserPid -and $invokerFocus.Current.HasKeyboardFocus -and
                ($invokerFocus.GetRuntimeId() -join ',') -ceq $FlyoutInvokerRuntimeId
        } | Out-Null
        $clock=[Diagnostics.Stopwatch]::StartNew()
        Wait-For 'one closed flyout and stable exact invoker focus' {
            $global=[Windows.Automation.AutomationElement]::FocusedElement
            if(!(Exact-Child) -or (Child2Dl-Read 'Close Downloads' -RequireButton) -or !$global -or
                $global.Current.ProcessId -ne $browserPid -or !$global.Current.HasKeyboardFocus -or
                ($global.GetRuntimeId() -join ',') -cne $FlyoutInvokerRuntimeId){
                throw 'The flyout close did not retain its exact owned invoker focus.'
            }
            $clock.ElapsedMilliseconds -ge 600
        } | Out-Null
    }

    function Child2Dl-PageTarget($RetainedPageField) {
        $viewport=[IntPtr]$RetainedPageField.viewport
        if(!(Child2Dl-Foreground) -or [AvenPinnedInput]::Owner($viewport) -ne $browserPid -or
            [AvenPinnedInput]::GetParent($viewport) -ne $child -or ![AvenPinnedInput]::IsWindowVisible($viewport)) {
            throw 'The retained page viewport changed before plus focus capture.'
        }
        $renderers=@([AvenPinnedInput]::ChromiumChildren($viewport,$browserPid) | Where-Object {
            [AvenPinnedInput]::ClassName($_) -ceq 'Chrome_RenderWidgetHostHWND' -and
                [AvenPinnedInput]::GetParent($_) -eq $viewport
        })
        if($renderers.Count -ne 1){throw 'The retained page has no unique exact native renderer.'}
        $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
        $knownEdit=[Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $childFields.personal),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $edit))
        $knownLink=[Windows.Automation.AndCondition]::new(
            (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Download Personal fixture'),
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Hyperlink)))
        $known=[Windows.Automation.OrCondition]::new($knownEdit,$knownLink)
        $targets=@{}
        foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$known)) {
            $data=$node.Current
            if($data.ProcessId -eq $browserPid -and $data.HasKeyboardFocus -and !$data.IsOffscreen -and $data.IsEnabled) {
                $id=$node.GetRuntimeId() -join ','
                if($id){$targets[$id]=[pscustomobject]@{id=$id;control_type=$data.ControlType.ProgrammaticName
                    renderer=$renderers[0].ToInt64();viewport=$viewport.ToInt64()}}
            }
        }
        if($targets.Count -ne 1){throw 'The retained document has no unique known locally focused fixture target.'}
        $targets.Values | Select-Object -First 1
    }

    function Invoke-Child2DlInteractions {
        $test=[ordered]@{phase='same_button'}
        $proof.downloads.interactions=$test
        $test.phase='same_button'
        $originalDocument=Retained-ChildDocument 'personal'
        $workspaceBefore=Saved-Workspace -Digest
        Child2Dl-Open 'Downloads'
        $sameButton=Footer-Click 'Downloads'
        Wait-For 'one physical invoker click closes Downloads' {(Exact-Child) -and !(Child2Dl-Read 'Close Downloads' -RequireButton)} | Out-Null
        Child2Dl-ObserveInvoker $sameButton.id
        $test.same_button_closed=$true
        Child2Dl-Open 'Downloads'
        $test.same_button_reopened=$true
        $test.phase='plus_and_escape'
        $originalPageTarget=Child2Dl-PageTarget $originalDocument
        $test.plus_return_target=$originalPageTarget
        $plus=Footer-Click 'New Tab'
        $command=Child2-Command
        $clock=[Diagnostics.Stopwatch]::StartNew()
        Wait-For 'no late flyout focus return into the new command' {
            $currentFocus=Read-TabFocus $child -ObserveTransition
            if(!$currentFocus -or $currentFocus.runtime_id -cne $command.focus.runtime_id -or
                $currentFocus.name -cne 'Search or Enter URL' -or (Field-Value $command.field) -cne '' -or
                (Child2Dl-Read 'Close Downloads' -RequireButton)){throw 'The old flyout stole or retained the new command focus.'}
            $clock.ElapsedMilliseconds -ge 600
        } | Out-Null
        $test.plus_command_focused=$true
        [AvenPinnedInput]::PressEscape($child,$browserPid,[IntPtr]$command.focus.focus_hwnd)
        Wait-For 'same prior page target and exact mounted renderer after plus cancellation' {
            $returnedFocus=Read-TabFocus $child -ObserveTransition
            $retained=Read-ChildEdit 'personal'
            $returnedFocus -and $retained -and $returnedFocus.surface -ceq 'page' -and
                $returnedFocus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                $returnedFocus.runtime_id -ceq $originalPageTarget.id -and
                $returnedFocus.control_type -ceq $originalPageTarget.control_type -and
                $returnedFocus.focus_hwnd -eq $originalPageTarget.renderer -and
                $returnedFocus.native_child_hwnd -eq $originalDocument.viewport -and
                [AvenPinnedInput]::ProbeInputIdle($child,$browserPid) -and $retained.id -ceq $originalDocument.id -and
                $retained.value -ceq $originalDocument.value -and $retained.viewport -eq $originalDocument.viewport
        } | Out-Null
        $test.plus_escape_exact_renderer=$true
        $test.phase='downloads_escape'
        Child2Dl-Open 'Downloads'
        $invoker=Footer-Control 'Downloads' -DuringDownloads
        $nativeFocus=[AvenPinnedInput]::FocusedWindow($child)
        if(!$nativeFocus -or [AvenPinnedInput]::Owner($nativeFocus) -ne $browserPid){throw 'The open flyout has no exact owned keyboard focus.'}
        [AvenPinnedInput]::PressEscape($child,$browserPid,$nativeFocus)
        Wait-For 'Escape retires the exact Downloads panel' {(Exact-Child) -and !(Child2Dl-Read 'Close Downloads' -RequireButton)} | Out-Null
        Child2Dl-ObserveInvoker $invoker.id
        $test.escape_invoker_focus=$true
        $test.phase='outside_page_dismissal'
        $field=Read-ChildEdit 'personal'
        $beforeState=Fixture-State
        $prefix='/event/child-footer-edit-'
        $pageEventsBefore=@($beforeState.events | Where-Object {($_.StartsWith($prefix,[StringComparison]::Ordinal)) -and
            $_ -match '/child-personal/' -and $_ -match 'child-footer-edit-(pointerdown|pointerup|click)/'})
        Child2Dl-Open 'Downloads'
        $focusClock=[Diagnostics.Stopwatch]::StartNew()
        $fresh=Observe-ChildEdit 'personal' $field
        $pageShield=[AvenPinnedInput]::BrowserScrimHit($child,$browserPid,$field.x,$field.y)
        if(!$field -or !$fresh -or $fresh.read_error -or
            !$fresh.uia_local.same_browser -or $fresh.uia_local.runtime_id -cne $field.id -or
            $fresh.uia_local.control_type -cne 'ControlType.Edit' -or $fresh.uia_local.offscreen -or
            !$fresh.uia_local.enabled -or !$fresh.local_value_unchanged -or
            !$fresh.exact_viewport.owned -or !$fresh.exact_viewport.visible -or
            $fresh.exact_viewport.hwnd -ne $field.viewport -or $fresh.exact_viewport.parent -ne $child.ToInt64() -or
            !$pageShield -or !(Child2Dl-Foreground) -or
            [AvenPinnedInput]::BrowserScrimHit($child,$browserPid,$field.x,$field.y) -ne $pageShield){
            throw 'The intended outside page field has no exact owned browser page shield.'
        }
        $test.outside_input=[ordered]@{field_runtime_id=$field.id;viewport=$field.viewport;x=$field.x;y=$field.y
            scrim=$pageShield.ToInt64();scrim_class=[AvenPinnedInput]::ClassName($pageShield);sent=$false}
        [AvenPinnedInput]::ClickBrowserScrim($child,$browserPid,$pageShield,$field.x,$field.y)
        $test.outside_input.sent=$true
        Wait-For 'the one outside page click dismisses Downloads' {(Exact-Child) -and !(Child2Dl-Read 'Close Downloads' -RequireButton)} | Out-Null
        $clock=[Diagnostics.Stopwatch]::StartNew()
        Wait-For 'outside page click remains consumed without DOM pointer delivery' {
            $afterState=Fixture-State
            $pageEventsAfter=@($afterState.events | Where-Object {($_.StartsWith($prefix,[StringComparison]::Ordinal)) -and
                $_ -match '/child-personal/' -and $_ -match 'child-footer-edit-(pointerdown|pointerup|click)/'})
            $unchanged=Read-ChildEdit 'personal'
            $released=[AvenPinnedInput]::ProbeGuiState($child)
            if(($pageEventsAfter -join "`n") -cne ($pageEventsBefore -join "`n") -or !$unchanged -or
                $unchanged.id -cne $field.id -or $unchanged.value -cne $field.value -or
                $released.Length -ne 7 -or $released[4] -ne 0 -or
                [AvenPinnedInput]::BrowserScrimHit($child,$browserPid,$field.x,$field.y) -ne [IntPtr]::Zero){
                throw 'The dismissing click reached the page, changed its draft or retained mouse capture/shield.'
            }
            $clock.ElapsedMilliseconds -ge 600
        } | Out-Null
        $test.outside_page_dom_mouse_events_unchanged=$true
        $test.outside_capture_released=$true
        $test.outside_shield_retired=$true
        $test.outside_page_observation_ms=$clock.ElapsedMilliseconds
        $test.final_personal=Retained-ChildDocument 'personal'
        Assert-PrimarySelection
        if((Saved-Workspace -Digest) -cne $workspaceBefore){throw 'Flyout footer interactions changed Workspace bytes.'}
        $test.workspace_unchanged=$true
        $test.phase='passed'
    }

    function Invoke-Child2DownloadsProof {
        $proof.phase = 'child_profile_downloads'
        $proof.downloads = [ordered]@{ phase='personal'; actions=[Collections.Generic.List[object]]::new(); profiles=[ordered]@{} }
        $proof.downloads.footer_clearance = [Collections.Generic.List[object]]::new()
        $null = Footer-Click $spaceNames.personal
        Wait-For 'original child Personal selected for its download manager' { Footer-Selected 'personal' } | Out-Null
        Child2-AssertOriginal
        Child2Dl-Open 'Downloads'
        Wait-For 'new Personal child profile has no recent downloads' { Child2Dl-Read 'No recent downloads' } | Out-Null
        Child2Dl-Close
        $oldPersonal = Child2Dl-Start 'personal'
        Child2Dl-SwitchWhileOpen 'work'
        $null = Retained-ChildDocument 'work'
        Child2Dl-Open 'Downloads'
        Wait-For 'new Work child manager omits paused Personal rows' { Child2Dl-Read 'No recent downloads' } | Out-Null
        Child2Dl-AssertStaleNotExposed $oldPersonal
        Child2Dl-Close
        $proof.downloads.phase = 'work'
        $null = Child2Dl-Start 'work'
        $beforeResume = (Fixture-State).downloads.work.bytes_sent
        Child2Dl-Invoke 'Resume aven-child-work.bin'
        Wait-For 'Work resume uses its own manager and continued body bytes' {
            (Child2Dl-Read 'Downloading') -and (Fixture-State).downloads.work.bytes_sent -gt $beforeResume
        } | Out-Null
        $proof.downloads.profiles.work.resumed = $true
        Child2Dl-Cancel 'work'
        $null = Footer-Click $spaceNames.personal
        Wait-For 'same child Personal profile after Work actions' { Footer-Selected 'personal' } | Out-Null
        Child2-AssertOriginal
        Child2Dl-Open 'Downloads, 1 in progress'
        Wait-For 'the original Personal transfer stayed paused during all Work actions' {
            (Child2Dl-Read 'aven-child-personal.bin') -and (Child2Dl-Read 'Paused') -and
                (Child2Dl-Read 'Resume aven-child-personal.bin' -RequireButton) -and !(Child2Dl-Read 'aven-child-work.bin')
        } | Out-Null
        $proof.downloads.personal_unchanged_during_work_actions = $true
        Child2Dl-Cancel 'personal'
        Invoke-Child2DlInteractions
        Assert-PrimarySelection
        $proof.downloads.phase = 'passed'
    }

    # Observation only, called after the original genuine Paused/Resume assertion.
    function Capture-Child2DownloadsRow([ValidateSet('personal','work')][string]$ExpectedCaptureKey, $PausedCaptureAction) {
        $proof.downloads.capture = [ordered]@{ status='unavailable'; profile=$ExpectedCaptureKey }
        try {
            $captureLabel = 'aven-child-' + $ExpectedCaptureKey + '.bin'
            $captureActionLabel = 'Resume ' + $captureLabel
            $captureAction = Child2Dl-Read $captureActionLabel -RequireButton
            $captureFilename = Child2Dl-Read $captureLabel
            $captureRoots = @(Child2Dl-Roots)
            if (!(Child2Dl-Foreground) -or !$captureAction -or !$captureFilename -or
                $captureAction.id -cne $PausedCaptureAction.id -or
                $captureAction.owner -ne $PausedCaptureAction.owner -or
                $captureRoots -notcontains $captureAction.owner -or !(Child2Dl-Read 'Paused')) { return }
            $captureOwner = [IntPtr]$captureAction.owner
            $captureRoot = [Windows.Automation.AutomationElement]::FromHandle($captureOwner)
            $captureFrame = $captureRoot.Current.BoundingRectangle
            if ($captureRoot.Current.ProcessId -ne $browserPid -or $captureFrame.IsEmpty -or
                [AvenPinnedInput]::Owner($captureOwner) -ne $browserPid -or
                ![AvenPinnedInput]::IsDefaultInputDesktop()) { return }
            $captureHelper = $requestedCaptureHelper
            $captureHelperSha = $requestedCaptureHelperSha
            $captureBinary = Get-Item -LiteralPath $captureHelper -Force
            if ($captureBinary.PSIsContainer -or $captureBinary.LinkType -or $captureBinary.Length -le 0 -or
                ($captureBinary.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
                (Get-FileHash -LiteralPath $captureHelper).Hash -cne $captureHelperSha) { return }
            $captureBmp = Join-Path $temp ('child-downloads-' + $ExpectedCaptureKey + '.bmp')
            $capturePng = Join-Path $run ('child-downloads-' + $ExpectedCaptureKey + '.png')
            if ((Test-Path -LiteralPath $captureBmp) -or (Test-Path -LiteralPath $capturePng)) { return }
            $captureArguments = '{0} {1} "{2}" "{3}"' -f $captureOwner.ToInt64(),$browserPid,$exe,$captureBmp
            $captureStart = [Diagnostics.ProcessStartInfo]::new($captureHelper,$captureArguments)
            $captureStart.UseShellExecute = $false
            $captureStart.CreateNoWindow = $true
            $captureProcess = [Diagnostics.Process]::Start($captureStart)
            try {
                if (!$captureProcess.WaitForExit(2500) -or $captureProcess.ExitCode -ne 0) { return }
            } finally {
                if (!$captureProcess.HasExited) { $captureProcess.Kill(); $null=$captureProcess.WaitForExit(1000) }
                $captureProcess.Dispose()
            }
            $captureAgain = Child2Dl-Read $captureActionLabel -RequireButton
            if (!(Child2Dl-Foreground) -or !$captureAgain -or $captureAgain.id -cne $PausedCaptureAction.id -or
                $captureAgain.owner -ne $captureOwner -or !(Child2Dl-Read 'Paused') -or
                !([Windows.Automation.AutomationElement]::FromHandle($captureOwner).Current.BoundingRectangle).Equals($captureFrame)) { return }
            $captureFile = Get-Item -LiteralPath $captureBmp -Force
            if ($captureFile.PSIsContainer -or $captureFile.LinkType -or
                ($captureFile.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return }
            $captureImage = [Drawing.Bitmap]::new($captureBmp)
            try {
                if ($captureImage.Width -lt $captureFrame.Width-64 -or $captureImage.Width -gt $captureFrame.Width+2 -or
                    $captureImage.Height -lt $captureFrame.Height-64 -or $captureImage.Height -gt $captureFrame.Height+2) { return }
                $captureStream = [IO.File]::Open($capturePng,[IO.FileMode]::CreateNew)
                try { $captureImage.Save($captureStream,[Drawing.Imaging.ImageFormat]::Png) } finally { $captureStream.Dispose() }
                $proof.downloads.capture = [ordered]@{ status='exact_owned_live_row_captured'; profile=$ExpectedCaptureKey
                    hwnd=$captureOwner.ToInt64(); owner=$browserPid; action_id=$captureAgain.id
                    helper_sha256=$captureHelperSha; artifact=(Split-Path -Leaf $capturePng)
                    png_sha256=(Get-FileHash -LiteralPath $capturePng).Hash; width=$captureImage.Width; height=$captureImage.Height
                    kind='Windows Graphics Capture, exact HWND' }
            } finally { $captureImage.Dispose() }
        } catch { $proof.downloads.capture.error_type = $_.Exception.GetBaseException().GetType().Name }
    }

    # One native close from an owned Downloads popup, genuine Cancel, trusted typing, then Leave.
    function Invoke-Child2CloseVeto {
        $proof.phase = 'child_popup_close_veto'
        $proof.downloads = [ordered]@{ actions=[Collections.Generic.List[object]]::new() }
        $proof.close_veto = [ordered]@{ work_draft_cleared_before_trial=$false; request_count=0 }
        $null = Footer-Click $spaceNames.work
        Wait-For 'same child Work before clearing only the synthetic hidden veto source' { Footer-Selected 'work' } | Out-Null
        $workFocus = Focus-ChildEdit 'work'
        $workInput = [Windows.Automation.AutomationElement]::FocusedElement
        if (!$workInput -or ($workInput.GetRuntimeId() -join ',') -cne $workFocus.runtime_id) {
            throw 'The exact child Work Edit changed before synthetic draft teardown.'
        }
        $workInput.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('')
        Wait-For 'only the child Work synthetic draft is empty' { $field=Read-ChildEdit 'work'; $field -and $field.value -ceq '' } | Out-Null
        $proof.close_veto.work_draft_cleared_before_trial = $true
        $null = Footer-Click $spaceNames.personal
        Wait-For 'original child Personal selected for its dirty native close' { Footer-Selected 'personal' } | Out-Null
        $originalFocus = Focus-ChildEdit 'personal'
        Child2-AssertOriginal
        $before = Saved-Workspace -Digest
        Child2Dl-Open 'Downloads'
        Wait-For 'an actual empty child Downloads popup before native close' { Child2Dl-Read 'No recent downloads' } | Out-Null
        $popup = Child2Dl-Read 'Close Downloads' -RequireButton
        $proof.close_veto.popup = [ordered]@{ id=$popup.id; owner=$popup.owner.ToInt64() }
        if (!(Child2Dl-Foreground) -or ![AvenPinnedInput]::PostMessage($child, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'The exact child lost its popup/input owner before native WM_CLOSE.'
        }
        $proof.close_veto.request_count++
        $originalWindow = $script:window
        $focusClock = [Diagnostics.Stopwatch]::StartNew()
        try {
            $script:window = [Windows.Automation.AutomationElement]::FromHandle($child)
            Unload-Prompt personal Cancel { Assert-PrimarySelection } -DisplayedSpace personal
        } finally {
            $script:window = $originalWindow
            $proof.close_veto.after_cancel = Observe-ChildEdit 'personal' $proof.documents.personal.field
        }
        $returned = Wait-For 'Cancel restores the exact original child renderer and Edit without an extra focus click' {
            $focus = Read-TabFocus $child -ObserveTransition
            if ($focus -and $focus.surface -ceq 'page' -and $focus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                $focus.runtime_id -ceq $originalFocus.runtime_id -and $focus.focus_hwnd -eq $originalFocus.focus_hwnd -and
                $focus.native_child_hwnd -eq $originalFocus.native_child_hwnd) { $focus }
        }
        if ((Saved-Workspace -Digest) -cne $before -or (Child2Dl-Read 'Close Downloads' -RequireButton)) {
            throw 'Cancel changed Workspace bytes or left the retiring Downloads popup open.'
        }
        Child2-AssertOriginal
        $state = Fixture-State
        foreach ($key in @('personal','work')) {
            $doc = $proof.documents[$key]
            if ($state.events -ccontains "/event/retired/child-$key/$($doc.doc)/") { throw 'A veto retired an original child document.' }
        }
        [AvenPinnedInput]::PressLowercase($child, $browserPid, [IntPtr]$returned.focus_hwnd, 'x')
        Wait-For 'trusted x reaches the same child draft after Cancel' {
            $actual = Read-ChildEdit 'personal'
            if (!$actual -or $actual.id -cne $proof.documents.personal.field.id -or
                $actual.viewport -ne $proof.documents.personal.field.viewport) { return }
            for ($offset=0; $offset -lt $actual.value.Length; $offset++) {
                if ($actual.value[$offset] -ceq 'x' -and $actual.value.Remove($offset,1) -ceq $proof.documents.personal.field.value) { return $true }
            }
        } | Out-Null
        [AvenPinnedInput]::PressBackspace($child, $browserPid, [IntPtr]$returned.focus_hwnd)
        Wait-For 'trusted Backspace restores the original child draft before Leave' {
            $actual = Read-ChildEdit 'personal'
            $actual -and $actual.id -ceq $proof.documents.personal.field.id -and $actual.value -ceq $proof.documents.personal.field.value
        } | Out-Null
        $proof.close_veto.native_focus_and_trusted_typing_after_cancel = $true
        if (!(Exact-Child) -or ![AvenPinnedInput]::PostMessage($child, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'The exact second dirty child native close changed before WM_CLOSE.'
        }
        $proof.close_veto.request_count++
        try {
            $script:window = [Windows.Automation.AutomationElement]::FromHandle($child)
            Unload-Prompt personal Leave { Assert-PrimarySelection } -DisplayedSpace personal
        } finally { $script:window = $originalWindow }
        $proof.close_veto.leave_approved = $true
    }

    $childRoutes = @{ personal = '/child-personal'; work = '/child-work' }
    $proof.switches = [Collections.Generic.List[object]]::new()
    $proof.documents = [ordered]@{}
    $proof.edit_clicks = [Collections.Generic.List[object]]::new()
    $primaryId = $script:seed.spaces.personal.id
    $primaryTab = $script:seed.spaces.personal.selectedTabID
    $child = [IntPtr]::Zero

    function Exact-Child {
        $handles = @([AvenPinnedInput]::VisibleRegularChildren($browserPid))
        if ($handles.Count -gt 1) { throw 'More than one regular child exists.' }
        if ($handles.Count -ne 1) { return }
        $candidate = $handles[0]
        $owner = 0
        if ($candidate -eq $primary -or ($child -ne [IntPtr]::Zero -and $candidate -ne $child) -or
            [AvenPinnedInput]::GetWindowThreadProcessId($candidate, [ref]$owner) -ne $thread -or $owner -ne $browserPid) {
            throw 'The exact regular child identity changed.'
        }
        if ([AvenPinnedInput]::IsProbeChild($candidate, $browserPid) -and
            [AvenPinnedInput]::ProbeInputIdle($candidate, $browserPid)) { $candidate }
    }

    function Footer-Control([string]$Name, [switch]$DuringDownloads) {
        if ($DuringDownloads) {
            if (!(Child2Dl-Foreground)) { return }
        } elseif (!(Exact-Child)) { return }
        $root = [Windows.Automation.AutomationElement]::FromHandle($child)
        $frame = [AvenPinnedInput]::ProbeChildFrame($child, $browserPid)
        $dpi = [AvenPinnedInput]::GetDpiForWindow($child)
        if (!$root -or $root.Current.ProcessId -ne $browserPid -or !$dpi -or $frame.IsEmpty) { return }
        $nameCondition=Property ([Windows.Automation.AutomationElement]::NameProperty) $Name
        if($Name -ceq 'New Tab') {
            $nameCondition=[Windows.Automation.OrCondition]::new($nameCondition,
                (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Create New'))
        }
        $condition = [Windows.Automation.AndCondition]::new(
            $nameCondition,
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $button))
        $rows = @(foreach ($item in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition)) {
            $r = $item.Current.BoundingRectangle
            if ($item.Current.ProcessId -eq $browserPid -and !$item.Current.IsOffscreen -and $item.Current.IsEnabled -and
                !$r.IsEmpty -and $r.Width -ge 8 -and $r.Height -ge 8 -and
                $r.Top -ge ($frame.Bottom - 76 * $dpi / 96) -and $r.Bottom -le $frame.Bottom -and
                $r.Left -ge $frame.Left -and $r.Right -le $frame.Right) {
                $cx = [int][Math]::Floor($r.Left + $r.Width / 2)
                if (($Dock -ceq 'left' -and $cx -lt ($frame.Left + $frame.Width / 2)) -or
                    ($Dock -ceq 'right' -and $cx -gt ($frame.Left + $frame.Width / 2))) {
                    [pscustomobject]@{ id = $item.GetRuntimeId() -join ','; bounds = $r; status = $item.Current.ItemStatus; actual_name=$item.Current.Name }
                }
            }
        })
        if ($rows.Count -gt 1) { throw "Duplicate eligible footer button $Name." }
        if ($rows.Count -eq 1) { $rows[0] }
    }

    function Footer-Selected([string]$Expected) {
        $p = Footer-Control $spaceNames.personal
        $w = Footer-Control $spaceNames.work
        if (!$p -or !$w) { return }
        if (($p.status -ceq 'Selected') -ne ($Expected -ceq 'personal') -or
            ($w.status -ceq 'Selected') -ne ($Expected -ceq 'work')) { return }
        $downloadControl = Footer-Control 'Downloads'
        if (!$downloadControl) { $downloadControl = Footer-Control 'Downloads, 1 in progress' }
        $plusControl = Footer-Control 'New Tab'
        if (!$downloadControl -or !$plusControl) { return }
        if (($Dock -ceq 'left' -and ($downloadControl.bounds.Right -gt [Math]::Min($p.bounds.Left,$w.bounds.Left) -or
                $plusControl.bounds.Left -lt [Math]::Max($p.bounds.Right,$w.bounds.Right))) -or
            ($Dock -ceq 'right' -and ($downloadControl.bounds.Left -lt [Math]::Max($p.bounds.Right,$w.bounds.Right) -or
                $plusControl.bounds.Right -gt [Math]::Min($p.bounds.Left,$w.bounds.Left)))) {
            throw 'Child Downloads and New Tab are not on opposite correct footer edges.'
        }
        [pscustomobject]@{ personal = $p; work = $w }
    }

    function Read-ChildFooterHitRefusal([string]$RefusedFooterLabel,$CapturedFooter,$FreshFooter,[IntPtr]$RefusedSite,[int]$RefusedX,[int]$RefusedY) {
        $sample=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');phase=$proof.phase;expected_label=$RefusedFooterLabel
            x=$RefusedX;y=$RefusedY;captured_id=$CapturedFooter.id;captured_bounds=$CapturedFooter.bounds
            fresh_present=[bool]$FreshFooter;input_was_withheld=$true}
        try {
            if($FreshFooter){$sample.fresh_id=$FreshFooter.id;$sample.fresh_bounds=$FreshFooter.bounds
                $sample.same_provider=$FreshFooter.id -ceq $CapturedFooter.id
                $sample.same_bounds=$FreshFooter.bounds.Equals($CapturedFooter.bounds)}
            $raw=[AvenPinnedInput]::PhysicalHitWindow($RefusedX,$RefusedY)
            $sample.raw_hit=Focus-WindowIdentity $raw
            $sample.original_site=Focus-WindowIdentity $RefusedSite
            $sample.current_island_hit=Focus-WindowIdentity ([AvenPinnedInput]::IslandHit($child,$browserPid,$RefusedX,$RefusedY))
            $sample.foreground=Focus-WindowIdentity ([AvenPinnedInput]::GetForegroundWindow())
            $sample.native_focus=Focus-WindowIdentity ([AvenPinnedInput]::FocusedWindow($child))
            $gui=[AvenPinnedInput]::ProbeGuiState($child)
            if($gui.Length -eq 7){$sample.gui=[ordered]@{flags=$gui[1];capture=($gui[4] -ne 0);menu=($gui[5] -ne 0);move_size=($gui[6] -ne 0)}}
            $again=Footer-Control $RefusedFooterLabel
            $sample.after_refusal_provider=$(if($again){$again.id}else{$null})
            $sample.after_refusal_bounds=$(if($again){$again.bounds}else{$null})
            if($sample.raw_hit.owned -and [AvenPinnedInput]::GetAncestor($raw,3) -eq $child) {
                $pointNode=[Windows.Automation.AutomationElement]::FromPoint([System.Windows.Point]::new($RefusedX,$RefusedY))
                if($pointNode -and $pointNode.Current.ProcessId -eq $browserPid){
                    $pointData=$pointNode.Current
                    $sample.point_uia=[ordered]@{runtime_id=($pointNode.GetRuntimeId() -join ',');class=$pointData.ClassName
                        type=$pointData.ControlType.ProgrammaticName;enabled=$pointData.IsEnabled;offscreen=$pointData.IsOffscreen
                        focused=$pointData.HasKeyboardFocus;bounds=$pointData.BoundingRectangle
                        name_matches_expected=$pointData.Name -ceq $RefusedFooterLabel
                        same_provider=($pointNode.GetRuntimeId() -join ',') -ceq $CapturedFooter.id}
                }
            }
            $ownedPopups=@([AvenPinnedInput]::ChildFooterPopupWindows($child,$browserPid))
            $sample.owned_popup_count=$ownedPopups.Count;$sample.popup_inventory_truncated=$ownedPopups.Count -gt 4
            $sample.owned_popups=@(foreach($ownedPopup in ($ownedPopups | Select-Object -First 4)) {
                $popupState=Focus-WindowIdentity $ownedPopup
                $popupState.bounds=[AvenPinnedInput]::ProbeFooterPopupFrame($child,$browserPid,$ownedPopup)
                $popupState.is_exact_hit=$ownedPopup -eq $raw
                try {
                    $popupRoot=[Windows.Automation.AutomationElement]::FromHandle($ownedPopup)
                    if($popupRoot -and $popupRoot.Current.ProcessId -eq $browserPid) {
                        $tooltipCondition=Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::ToolTip)
                        $tooltips=@($popupRoot.FindAll([Windows.Automation.TreeScope]::Descendants,$tooltipCondition))
                        $popupState.tooltip_count=$tooltips.Count
                        $popupState.tooltips=@(foreach($tooltipNode in ($tooltips | Select-Object -First 4)){
                            $tooltipData=$tooltipNode.Current
                            if($tooltipData.ProcessId -eq $browserPid){[ordered]@{runtime_id=($tooltipNode.GetRuntimeId() -join ',')
                                bounds=$tooltipData.BoundingRectangle;enabled=$tooltipData.IsEnabled;offscreen=$tooltipData.IsOffscreen
                                name_matches_expected=$tooltipData.Name -ceq $RefusedFooterLabel}}
                        })
                    }
                } catch {$popupState.uia_observation_error=$_.Exception.GetBaseException().GetType().Name}
                $popupState
            })
        } catch {$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
        $sample
    }

    function Footer-Click([string]$Name) {
        $item = Wait-For "one exact child footer $Name button" { Footer-Control $Name }
        $b = $item.bounds
        $x = [int][Math]::Floor($b.Left + $b.Width / 2)
        $y = [int][Math]::Floor($b.Top + $b.Height / 2)
        $site = [AvenPinnedInput]::IslandHit($child, $browserPid, $x, $y)
        $current = Footer-Control $Name
        if (!$site -or [AvenPinnedInput]::GetParent($site) -ne $child -or !$current -or
            $current.id -cne $item.id -or !$current.bounds.Equals($b) -or
            ![AvenPinnedInput]::ProbeInputIdle($child, $browserPid) -or
            [AvenPinnedInput]::IslandHit($child, $browserPid, $x, $y) -ne $site) {
            $proof.footer_hit_refusal = Read-ChildFooterHitRefusal -RefusedFooterLabel $Name -CapturedFooter $item -FreshFooter $current -RefusedSite $site -RefusedX $x -RefusedY $y
            throw 'The exact child WinUI footer hit changed before input.'
        }
        [AvenPinnedInput]::ClickIsland($child, $browserPid, $site, $x, $y)
        $entry=[ordered]@{ name=$Name; actual_name=$item.actual_name; id=$item.id; x=$x; y=$y; site=$site.ToInt64() }
        if($Name -ceq 'New Tab' -and $item.actual_name -ceq 'Create New') {
            $menuTarget=Wait-For 'one exact child Create New popup and New Tab item' {
                $matchedItems=@(foreach($popup in [AvenPinnedInput]::ChildFooterPopupWindows($child,$browserPid)) {
                    $root=[Windows.Automation.AutomationElement]::FromHandle($popup)
                    $menuItem=Find-Named $root 'New Tab' ([Windows.Automation.ControlType]::MenuItem)
                    if($menuItem -and $menuItem.Current.ProcessId -eq $browserPid -and $menuItem.Current.IsEnabled -and
                        !$menuItem.Current.IsOffscreen -and !$menuItem.Current.BoundingRectangle.IsEmpty) {
                        [pscustomobject]@{popup=$popup;node=$menuItem;id=($menuItem.GetRuntimeId() -join ',')}
                    }
                })
                if($matchedItems.Count -gt 1){throw 'The child New Tab menu item is ambiguous.'}
                if($matchedItems.Count -eq 1){$matchedItems[0]}
            }
            $bounds=$menuTarget.node.Current.BoundingRectangle
            $mx=[int][Math]::Floor($bounds.Left+$bounds.Width/2)
            $my=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
            if(($menuTarget.node.GetRuntimeId() -join ',') -cne $menuTarget.id -or
                !$menuTarget.node.Current.BoundingRectangle.Equals($bounds)) {throw 'The exact child menu item changed before activation.'}
            [AvenPinnedInput]::ClickExactMenu($child,$browserPid,$menuTarget.popup,$mx,$my)
            $entry.menu_item=$menuTarget.id
            $entry.menu_popup=$menuTarget.popup.ToInt64()
        }
        $entry
    }

    function Assert-PrimarySelection {
        $saved = Saved-Workspace
        $row = @($saved.spaces | Where-Object { $_.id -ceq $primaryId })
        $live = Fixture-State
        if ($saved.selectedSpaceID -cne $primaryId -or $row.Count -ne 1 -or $row[0].selectedTabID -cne $primaryTab -or
            ($live.loads.personal -join ',') -cne $proof.original.document -or
            $live.events -ccontains "/event/retired/personal/$($proof.original.document)/") {
            throw 'The child changed the original primary selection or document.'
        }
    }

    function Read-ChildEdit([string]$Key) {
        if (!(Exact-Child)) { return }
        $matchedItems = @(foreach ($native in [AvenPinnedInput]::ChromiumChildren($child, $browserPid)) {
            if ([AvenPinnedInput]::GetParent($native) -ne $child) { continue }
            $root = [Windows.Automation.AutomationElement]::FromHandle($native)
            $field = Find-Named $root $childFields[$Key] $edit
            if (!$field -or $field.Current.IsOffscreen -or !$field.Current.IsEnabled) { continue }
            $rect = $field.Current.BoundingRectangle
            if ($rect.IsEmpty -or $rect.Width -lt 8 -or $rect.Height -lt 8) { continue }
            $x = [int][Math]::Floor($rect.Left + $rect.Width / 2)
            $y = [int][Math]::Floor($rect.Top + $rect.Height / 2)
            if ([AvenPinnedInput]::PageHit($child, $browserPid, $x, $y) -eq $native) {
                [pscustomobject]@{ id = $field.GetRuntimeId() -join ','; value = Field-Value $field
                    x = $x; y = $y; viewport = $native.ToInt64() }
            }
        })
        if ($matchedItems.Count -gt 1) { throw 'Multiple matching child renderer fields appeared.' }
        if ($matchedItems.Count -eq 1) { $matchedItems[0] }
    }

    function Focus-WindowIdentity([IntPtr]$Handle) {
        $owned = $Handle -ne [IntPtr]::Zero -and [AvenPinnedInput]::Owner($Handle) -eq $browserPid
        $identity = [ordered]@{ present = $Handle -ne [IntPtr]::Zero; owned = $owned }
        if ($owned) {
            $identity.hwnd = $Handle.ToInt64()
            $identity.class = [AvenPinnedInput]::ClassName($Handle)
            $identity.visible = [AvenPinnedInput]::IsWindowVisible($Handle)
            $identity.parent = [AvenPinnedInput]::GetParent($Handle).ToInt64()
            $identity.root = [AvenPinnedInput]::GetAncestor($Handle, 2).ToInt64()
            $identity.root_owner = [AvenPinnedInput]::GetAncestor($Handle, 3).ToInt64()
        }
        $identity
    }

    function Focus-AutomationIdentity($Element, [string]$ExpectedName) {
        if (!$Element) { return }
        $current = $Element.Current
        $sameBrowser = $current.ProcessId -eq $browserPid
        $identity = [ordered]@{ same_browser = $sameBrowser }
        if ($sameBrowser) {
            $identity.runtime_id = $Element.GetRuntimeId() -join ','
            $identity.hwnd = $current.NativeWindowHandle
            $identity.control_type = $current.ControlType.ProgrammaticName
            $identity.has_keyboard_focus = $current.HasKeyboardFocus
            $identity.offscreen = $current.IsOffscreen
            $identity.enabled = $current.IsEnabled
            if ($current.Name -cin @($ExpectedName, 'Search or Enter URL', 'Open URL')) {
                $identity.fixture_name = $current.Name
            }
        }
        $identity
    }

    function Observe-ChildEdit([string]$Key, $Field) {
        $sample = [ordered]@{ elapsed_ms = $focusClock.ElapsedMilliseconds }
        try {
            $viewport = [IntPtr]$Field.viewport
            $foreground = [AvenPinnedInput]::GetForegroundWindow()
            $native = [AvenPinnedInput]::FocusedWindow($child)
            $sample.foreground = Focus-WindowIdentity $foreground
            $sample.child_focus = Focus-WindowIdentity $native
            $sample.native_direct_child = Focus-WindowIdentity ([AvenPinnedInput]::DirectChild($child, $native))
            $sample.exact_viewport = Focus-WindowIdentity $viewport
            $gui = [AvenPinnedInput]::ProbeGuiState($child)
            if ($gui.Length -eq 7) {
                $sample.child_gui = [ordered]@{ flags = $gui[1]; active = Focus-WindowIdentity ([IntPtr]$gui[2])
                    capture = Focus-WindowIdentity ([IntPtr]$gui[4]); menu = Focus-WindowIdentity ([IntPtr]$gui[5])
                    move_size = Focus-WindowIdentity ([IntPtr]$gui[6]) }
            }
            $sample.physical_hit = Focus-WindowIdentity ([AvenPinnedInput]::PhysicalHitWindow($Field.x, $Field.y))
            $sample.eligible_page_hit = [AvenPinnedInput]::PageHit($child, $browserPid, $Field.x, $Field.y).ToInt64()
            $name = $childFields[$Key]
            $sample.uia_global = Focus-AutomationIdentity ([Windows.Automation.AutomationElement]::FocusedElement) $name
            if ([AvenPinnedInput]::Owner($viewport) -eq $browserPid -and [AvenPinnedInput]::GetParent($viewport) -eq $child) {
                $local = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($viewport)) $name $edit
                $sample.uia_local = Focus-AutomationIdentity $local $name
                if ($sample.uia_local.same_browser) { $sample.local_value_unchanged = (Field-Value $local) -ceq $Field.value }
            }
            $sample.focus_consistent = [AvenPinnedInput]::GetForegroundWindow() -eq $foreground -and
                [AvenPinnedInput]::FocusedWindow($child) -eq $native
        } catch { $sample.read_error = $_.Exception.GetBaseException().GetType().Name }
        $sample
    }

    function Observe-ChildIsolation([string]$Key) {
        $route = $childRoutes[$Key]
        $space = $script:seed.spaces.$Key
        $saved = Saved-Workspace
        $state = Fixture-State
        $primaryRow = @($saved.spaces | Where-Object { $_.id -ceq $primaryId })
        $childRow = @($saved.spaces | Where-Object { $_.id -ceq $space.id -and $_.profileID -ceq $space.profileID })
        $prefix = '^/event/child-footer-edit-[^/]+/child-' + $Key + '/'
        $sample = [ordered]@{
            expected_child_space = $space.id; expected_child_profile = $space.profileID
            matching_child_space_profile = $childRow.Count -eq 1
            child_route_saved_tabs = @($childRow.tabs | Where-Object { $_.url -ceq ($script:seed.origin + $route) }).Count
            route_requests = @($state.requests | Where-Object { $_ -ceq $route }).Count
            renderer_documents = @($state.loads.("child-" + $Key))
            child_edit_events = @($state.events | Where-Object { $_ -cmatch $prefix } | Select-Object -First 16)
            primary_selected_space_matches = $saved.selectedSpaceID -ceq $primaryId
            primary_selected_tab_matches = $primaryRow.Count -eq 1 -and $primaryRow[0].selectedTabID -ceq $primaryTab
            primary_profile_matches = $primaryRow.Count -eq 1 -and $primaryRow[0].profileID -ceq $script:seed.spaces.personal.profileID
            primary_document_matches = ($state.loads.personal -join ',') -ceq $proof.original.document
            primary_unretired = $state.events -cnotcontains "/event/retired/personal/$($proof.original.document)/"
        }
        $viewport = [IntPtr]$primaryPage.viewport_hwnd
        if ([AvenPinnedInput]::Owner($viewport) -eq $browserPid -and [AvenPinnedInput]::GetParent($viewport) -eq $primary) {
            try {
                $original = Find-Named ([Windows.Automation.AutomationElement]::FromHandle($viewport)) $personal $edit
                if ($original -and $original.Current.ProcessId -eq $browserPid) {
                    $sample.primary_field_matches = ($original.GetRuntimeId() -join ',') -ceq $primaryPage.runtime_id
                    $sample.primary_draft_matches = (Field-Value $original) -ceq $primaryPage.value
                }
            } catch { $sample.primary_ax_error = $_.Exception.GetBaseException().GetType().Name }
        }
        $sample
    }

    function Focus-ChildEdit([string]$Key) {
        $field = Wait-For "unique visible $Key child renderer Edit" { Read-ChildEdit $Key }
        $focusClock = [Diagnostics.Stopwatch]::StartNew()
        $click = [ordered]@{
            child_hwnd = $child.ToInt64(); phase = $proof.phase; key = $Key; click_sent = $false
            expected_runtime_id = $field.id; expected_viewport = $field.viewport; x = $field.x; y = $field.y
            before = Observe-ChildEdit $Key $field
        }
        $proof.edit_clicks.Add($click)
        $current = Read-ChildEdit $Key
        if (!$current -or $current.id -cne $field.id -or $current.viewport -ne $field.viewport -or
            $current.x -ne $field.x -or $current.y -ne $field.y -or ![AvenPinnedInput]::ProbeInputIdle($child, $browserPid)) {
            throw 'The child field changed before its physical input.'
        }
        try {
            [AvenPinnedInput]::ClickPage($child, $browserPid, [IntPtr]$field.viewport, $field.x, $field.y)
            $click.click_sent = $true
            $click.after_click = Observe-ChildEdit $Key $field
            Wait-For "exact native focus on the same $Key child renderer Edit" {
                $focus = Read-TabFocus $child -ObserveTransition
                if ($focus -and $focus.surface -ceq 'page' -and $focus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                    $focus.runtime_id -ceq $field.id -and $focus.native_child_hwnd -eq $field.viewport) {
                    $click.exact_focus_observed = $true
                    $focus
                }
            }
        } finally {
            $click.at_finish = Observe-ChildEdit $Key $field
            try { $click.isolation = Observe-ChildIsolation $Key }
            catch { $click.isolation_read_error = $_.Exception.GetBaseException().GetType().Name }
        }
    }

    function Assert-Child2AutomaticSubmitFocus {
        $autoField = Wait-For 'same Personal document before any child page pointer input' { Read-ChildEdit 'personal' }
        $autoClock = [Diagnostics.Stopwatch]::StartNew()
        $focusClock = $autoClock
        $autoProof = [ordered]@{ phase = 'before_first_child_page_pointer'; native_renderer = $false
            exact_edit_after_one_tab = $false; trusted_keys = $false; tab_sent = $false
            expected_runtime_id = $autoField.id; expected_viewport = $autoField.viewport }
        $proof.automatic_submit_focus = $autoProof
        try {
            $autoProof.before = Observe-ChildEdit 'personal' $autoField
            $autoNative = Wait-For 'automatic exact child native renderer focus after committed URL and before pointer' {
                $autoCurrent = Read-ChildEdit 'personal'
                $autoFocus = Read-TabFocus $child -ObserveTransition
                if ($autoCurrent -and $autoCurrent.id -ceq $autoField.id -and
                    $autoCurrent.viewport -eq $autoField.viewport -and $autoCurrent.value -ceq '' -and
                    $autoFocus -and $autoFocus.surface -ceq 'page' -and
                    $autoFocus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                    $autoFocus.native_child_hwnd -eq $autoField.viewport -and
                    [AvenPinnedInput]::PageHit($child,$browserPid,$autoField.x,$autoField.y).ToInt64() -eq $autoField.viewport) {
                    $autoFocus
                }
            }
            $autoProof.native_renderer = $true
            $autoProof.native_before_tab = $autoNative
            $autoState = Fixture-State
            $autoDocs = @($autoState.loads.'child-personal')
            if ($autoDocs.Count -ne 1 -or @($autoState.requests | Where-Object { $_ -ceq '/child-personal' }).Count -ne 1 -or
                @($autoState.events | Where-Object { $_ -cmatch '^/event/child-footer-edit-(pointerdown|pointerup|click)/child-personal/' }).Count) {
                throw 'Automatic submit proof requires one original document with no prior page pointer events.'
            }
            [AvenPinnedInput]::PressTab($child,$browserPid,[IntPtr]$autoNative.focus_hwnd,$false)
            $autoProof.tab_sent = $true
            $autoEditFocus = Wait-For 'one trusted Tab reaches the same original child Edit after automatic submit' {
                $autoFocus = Read-TabFocus $child -ObserveTransition
                if ($autoFocus -and $autoFocus.surface -ceq 'page' -and
                    $autoFocus.focus_class -ceq 'Chrome_RenderWidgetHostHWND' -and
                    $autoFocus.native_child_hwnd -eq $autoField.viewport -and $autoFocus.runtime_id -ceq $autoField.id) { $autoFocus }
            }
            $autoProof.exact_edit_after_one_tab = $true
            $autoPrefix = '/event/child-command-return-key/child-personal/' + $autoDocs[0] + '/'
            $autoBeforeKeys = @((Fixture-State).events | Where-Object { $_.StartsWith($autoPrefix,[StringComparison]::Ordinal) })
            [AvenPinnedInput]::PressLowercase($child,$browserPid,[IntPtr]$autoEditFocus.focus_hwnd,'x')
            Wait-For 'trusted x in original blank Edit after automatic commit focus' {
                $autoCurrent = Read-ChildEdit 'personal'
                $autoKeys = @((Fixture-State).events | Where-Object { $_.StartsWith($autoPrefix,[StringComparison]::Ordinal) })
                if ($autoCurrent -and $autoCurrent.id -ceq $autoField.id -and $autoCurrent.value -ceq 'x' -and
                    $autoKeys.Count -eq $autoBeforeKeys.Count+1 -and $autoKeys[-1] -ceq ($autoPrefix+'x')) { $true }
            } | Out-Null
            [AvenPinnedInput]::PressBackspace($child,$browserPid,[IntPtr]$autoEditFocus.focus_hwnd)
            Wait-For 'trusted Backspace restores blank original Edit after automatic commit focus' {
                $autoCurrent = Read-ChildEdit 'personal'
                $autoFocus = Read-TabFocus $child -ObserveTransition
                $autoKeys = @((Fixture-State).events | Where-Object { $_.StartsWith($autoPrefix,[StringComparison]::Ordinal) })
                if ($autoCurrent -and $autoCurrent.id -ceq $autoField.id -and $autoCurrent.value -ceq '' -and
                    $autoFocus -and $autoFocus.runtime_id -ceq $autoField.id -and
                    $autoFocus.focus_hwnd -eq $autoEditFocus.focus_hwnd -and
                    $autoKeys.Count -eq $autoBeforeKeys.Count+2 -and
                    $autoKeys[-2] -ceq ($autoPrefix+'x') -and $autoKeys[-1] -ceq ($autoPrefix+'Backspace')) { $true }
            } | Out-Null
            $autoProof.trusted_keys = $true
            $autoProof.events = @(($autoPrefix+'x'),($autoPrefix+'Backspace'))
            $autoProof.document = $autoDocs[0]
        } finally {
            $autoProof.elapsed_ms = $autoClock.ElapsedMilliseconds
            $autoProof.after = Observe-ChildEdit 'personal' $autoField
        }
    }

    function Open-ChildDocument([string]$Key, [string]$Draft) {
        $route = $childRoutes[$Key]
        $target = $script:seed.origin + $route
        if ((Fixture-State).requests -ccontains $route -or (Read-ChildEdit $Key)) { throw 'The blank child route is already loaded.' }
        $p = Footer-Control 'New Tab'
        $s = Footer-Control $spaceNames[$Key]
        if (!$p -or !$s -or
            ($Dock -ceq 'left' -and $p.bounds.Left -lt $s.bounds.Right) -or
            ($Dock -ceq 'right' -and $p.bounds.Right -gt $s.bounds.Left)) {
            throw 'The blank plus is not the page-facing footer control.'
        }
        $clicked = Footer-Click 'New Tab'
        $command = Wait-For 'owned blank child Command Bar after footer plus' {
            $focus = Read-TabFocus $child -ObserveTransition
            if ($focus -and $focus.surface -ceq 'chrome' -and $focus.name -ceq 'Search or Enter URL' -and
                $focus.control_type -ceq 'ControlType.Edit' -and $focus.uia_pid -eq $browserPid) { $focus }
        }
        $inputField = [Windows.Automation.AutomationElement]::FocusedElement
        if (!$inputField -or ($inputField.GetRuntimeId() -join ',') -cne $command.runtime_id -or
            (Field-Value $inputField) -cne '') { throw 'The same child Edit is not blank before entering its exact URL.' }
        $inputField.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue($target)
        Wait-For 'same child Edit and enabled Open URL row' {
            $focus = Read-TabFocus $child -ObserveTransition
            if (!$focus -or $focus.runtime_id -cne $command.runtime_id -or $focus.focus_hwnd -ne $command.focus_hwnd -or
                (Field-Value $inputField) -cne $target) { return }
            $root = [Windows.Automation.AutomationElement]::FromHandle($child)
            $open = Find-Named $root 'Open URL' $button
            if ($open -and $open.Current.ProcessId -eq $browserPid -and !$open.Current.IsOffscreen -and $open.Current.IsEnabled) { $true }
        } | Out-Null
        if (!(Exact-Child) -or (Fixture-State).requests -ccontains $route) { throw 'The child URL submit guard changed.' }
        [AvenPinnedInput]::PressEnter($child, $browserPid, [IntPtr]$command.focus_hwnd)
        if ($PinnedCase -ceq 'Strong' -and $Key -ceq 'personal') { Assert-Child2AutomaticSubmitFocus }
        $fieldFocus = Focus-ChildEdit $Key
        foreach ($letter in $Draft.ToCharArray()) { [AvenPinnedInput]::PressLowercase($child, $browserPid, [IntPtr]$fieldFocus.focus_hwnd, $letter) }
        $field = Wait-For "$Key child trusted draft" { $value = Read-ChildEdit $Key; if ($value -and $value.value -ceq $Draft) { $value } }
        $newKey = 'child-' + $Key
        $state = Fixture-State
        $urls = @($state.requests | Where-Object { $_ -ceq $route })
        $docs = @($state.loads.$newKey)
        if ($urls.Count -ne 1 -or $docs.Count -ne 1 -or !(Footer-Control 'New Tab')) {
            throw 'Expected one child navigation, one live document, and the enabled mounted-page plus.'
        }
        $saved = Wait-For "one saved $Key child tab in its initiating Space and profile" {
            $ws = Saved-Workspace
            $seed = $script:seed.spaces.$Key
            $space = @($ws.spaces | Where-Object { $_.id -ceq $seed.id -and $_.profileID -ceq $seed.profileID })
            if ($space.Count -ne 1) { return }
            $row = @($space[0].tabs | Where-Object { $_.url -ceq $target })
            if ($row.Count -eq 1 -and $row[0].id) { [pscustomobject]@{ tab = $row[0].id; profile = $space[0].profileID } }
        }
        Assert-PrimarySelection
        [ordered]@{ doc = $docs[0]; path = $route; field = $field; tab = $saved.tab; profile = $saved.profile; plus = $clicked }
    }

    function Keyboard-Space([string]$Key) {
        $buttonState = Wait-For 'exact child Space target for keyboard' { Footer-Control $spaceNames[$Key] }
        $focus = Wait-For 'owned native child focus before Tab' { Read-TabFocus $child -ObserveTransition }
        $stops = [Collections.Generic.List[string]]::new()
        for ($step = 0; $step -lt 24 -and $focus.runtime_id -cne $buttonState.id; $step++) {
            if (!(Exact-Child) -or $stops.Contains($focus.runtime_id)) { throw 'Child traversal did not reach the exact footer Space.' }
            $old = $focus.runtime_id
            $stops.Add($old)
            [AvenPinnedInput]::PressTab($child, $browserPid, [IntPtr]$focus.focus_hwnd, $false)
            $focus = Wait-For 'one native child Tab advance' {
                $next = Read-TabFocus $child -ObserveTransition
                if ($next -and $next.runtime_id -cne $old) { $next }
            }
        }
        $current = Footer-Control $spaceNames[$Key]
        if (!(Exact-Child) -or !$current -or $current.id -cne $buttonState.id -or $focus.runtime_id -cne $current.id -or
            $focus.surface -cne 'chrome' -or $focus.control_type -cne 'ControlType.Button') {
            throw 'The original footer Space did not own native child keyboard focus.'
        }
        [AvenPinnedInput]::PressSpace($child, $browserPid, [IntPtr]$focus.focus_hwnd)
        [ordered]@{ key = 'Space'; target_id = $current.id; native_focus = $focus.focus_hwnd; tab_stops = @($stops.ToArray()) }
    }

    function Retained-ChildDocument([string]$Key) {
        $expected = $proof.documents[$Key]
        $field = Wait-For "retained $Key child renderer field" { Read-ChildEdit $Key }
        $state = Fixture-State
        $load = 'child-' + $Key
        if ($field.value -cne $expected.field.value -or $field.id -cne $expected.field.id -or
            $field.viewport -ne $expected.field.viewport -or ($state.loads.$load -join ',') -cne $expected.doc -or
            @($state.requests | Where-Object { $_ -ceq $expected.path }).Count -ne 1 -or
            $state.events -ccontains "/event/retired/$load/$($expected.doc)/" -or !(Footer-Control 'New Tab')) {
            throw 'Switching remounted the child document, changed its draft, or lost the mounted-page plus.'
        }
        $field
    }

    Edit $personal 'original child footer draft'
    $primaryFocus = Wait-SidebarPageFocus $primary $personal
    $primaryPage = Read-SidebarPage $primary $personal
    $initial = Fixture-State
    if (@($initial.loads.personal).Count -ne 1 -or
        (@($initial.requests | Where-Object { $_ -cne '/favicon.ico' }) -join ',') -cne '/personal' -or
        $primaryFocus.runtime_id -cne $primaryPage.runtime_id) { throw 'Expected one exact Personal primary document.' }
    $initialDigest = Saved-Workspace -Digest
    $proof.original = [ordered]@{ hwnd = $primary.ToInt64(); draft = $primaryPage; focus = $primaryFocus
        document = $initial.loads.personal[0]; workspace_sha256 = $initialDigest }
    $proof.phase = 'blank_footer'
    [AvenPinnedInput]::PressControlN($primary, $browserPid, [IntPtr]$primaryFocus.focus_hwnd)
    $child = Wait-For 'a single owned foreground regular child from Ctrl+N' { Exact-Child }
    $blankCommand = Wait-For 'initial child blank Command Bar' {
        $focus = Read-TabFocus $child -ObserveTransition
        if ($focus -and $focus.surface -ceq 'chrome' -and $focus.name -ceq 'Search or Enter URL') { $focus }
    }
    [AvenPinnedInput]::PressEscape($child, $browserPid, [IntPtr]$blankCommand.focus_hwnd)
    $proof.blank = Wait-For 'blank child selected Personal with exact bottom controls' { Footer-Selected 'personal' }
    if ((Saved-Workspace -Digest) -cne $initialDigest) { throw 'Opening the child changed primary Workspace bytes.' }
    $proof.phase = 'load_personal'
    $proof.documents.personal = Open-ChildDocument 'personal' 'personalchilddraft'
    Invoke-Child2MountedProof
    $beforeSwitch = Saved-Workspace -Digest
    $proof.phase = 'pointer_switch_work'
    $proof.switches.Add((Footer-Click $spaceNames.work))
    Wait-For 'pointer-selected Work in the original child' { Footer-Selected 'work' } | Out-Null
    if ((Saved-Workspace -Digest) -cne $beforeSwitch) { throw 'A pure child pointer switch wrote Workspace bytes.' }
    Assert-PrimarySelection
    $proof.phase = 'keyboard_switch_from_blank_work'
    $proof.switches.Add((Keyboard-Space 'personal'))
    Wait-For 'keyboard-selected Personal in the original child' { Footer-Selected 'personal' } | Out-Null
    $proof.keyboard_returned_personal = Retained-ChildDocument 'personal'
    if ((Saved-Workspace -Digest) -cne $beforeSwitch) { throw 'A pure child keyboard switch wrote Workspace bytes.' }
    $proof.switches.Add((Footer-Click $spaceNames.work))
    Wait-For 'pointer returned to the blank child Work' { Footer-Selected 'work' } | Out-Null
    if ((Saved-Workspace -Digest) -cne $beforeSwitch) { throw 'A repeated blank Work switch wrote Workspace bytes.' }
    $proof.phase = 'load_work'
    $proof.documents.work = Open-ChildDocument 'work' 'workchilddraft'
    if ($PinnedCase -ceq 'Strong') { Invoke-Child2WorkCommandModeRoundTrip }
    if ($proof.documents.personal.profile -ceq $proof.documents.work.profile) { throw 'The two saved child tabs used the same profile.' }
    $settled = Saved-Workspace -Digest
    $proof.phase = 'return_existing_documents'
    $proof.switches.Add((Footer-Click $spaceNames.personal))
    Wait-For 'reselected original child Personal' { Footer-Selected 'personal' } | Out-Null
    $proof.returned_personal = Retained-ChildDocument 'personal'
    if ((Saved-Workspace -Digest) -cne $settled) { throw 'Reselecting Personal wrote Workspace bytes.' }
    $proof.switches.Add((Footer-Click $spaceNames.work))
    Wait-For 'reselected original child Work' { Footer-Selected 'work' } | Out-Null
    $proof.returned_work = Retained-ChildDocument 'work'
    if ((Saved-Workspace -Digest) -cne $settled) { throw 'Reselecting Work wrote Workspace bytes.' }
    Assert-PrimarySelection

    if ($PinnedCase -ceq 'Downloads') {
        Invoke-Child2DownloadsProof
        $proof.downloads.cleanup_restore_work = Footer-Click $spaceNames.work
        Wait-For 'original Work selected for synthetic-draft teardown' { Footer-Selected 'work' } | Out-Null
        $proof.downloads.cleanup_retained_work = Retained-ChildDocument 'work'
    }
    if ($PinnedCase -ceq 'CloseVeto') {
        Invoke-Child2CloseVeto
    } else {
        $proof.phase = 'close_child'
        # Clear only the two already-proven synthetic drafts before requesting normal child close.
        foreach ($key in @('work', 'personal')) {
            if ($key -ceq 'personal') {
                $null = Footer-Click $spaceNames.personal
                Wait-For 'final return to the original child Personal before close' { Footer-Selected 'personal' } | Out-Null
            }
            $focus = Focus-ChildEdit $key
            $clear = [Windows.Automation.AutomationElement]::FocusedElement
            if (!$clear -or ($clear.GetRuntimeId() -join ',') -cne $focus.runtime_id -or !(Exact-Child)) {
                throw 'The exact child field changed during synthetic draft teardown.'
            }
            $clear.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern).SetValue('')
            Wait-For "$key synthetic child draft cleared before native close" {
                $field = Read-ChildEdit $key
                if ($field -and $field.value -ceq '') { $true }
            } | Out-Null
        }
        if (!(Exact-Child) -or ![AvenPinnedInput]::PostMessage($child, 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) {
            throw 'Could not request native close on the exact child.'
        }
    }
    Wait-For 'child retirement and original primary native foreground' {
        ![AvenPinnedInput]::IsWindow($child) -and [AvenPinnedInput]::ProbeInputIdle($primary, $browserPid)
    } | Out-Null
    $returned = Wait-SidebarPageFocus $primary $personal
    $field = Read-SidebarPage $primary $personal
    if ($field.runtime_id -cne $primaryPage.runtime_id -or $field.viewport_hwnd -ne $primaryPage.viewport_hwnd -or
        $field.value -cne $primaryPage.value -or $returned.runtime_id -cne $primaryFocus.runtime_id -or
        $returned.focus_hwnd -ne $primaryFocus.focus_hwnd) { throw 'Child retirement changed the primary renderer or original draft.' }
    [AvenPinnedInput]::PressLowercase($primary, $browserPid, [IntPtr]$returned.focus_hwnd, 'x')
    Wait-For 'trusted primary post-close x in the same Edit' {
        $actual = Read-SidebarPage $primary $personal
        if ($actual.runtime_id -cne $primaryPage.runtime_id -or $actual.viewport_hwnd -ne $primaryPage.viewport_hwnd) {
            throw 'The primary pulse changed its original field or viewport.'
        }
        $value = $actual.value
        for ($offset = 0; $offset -lt $value.Length; $offset++) {
            if ($value[$offset] -ceq 'x' -and $value.Remove($offset,1) -ceq $primaryPage.value) { return $actual }
        }
    } | Out-Null
    [AvenPinnedInput]::PressBackspace($primary, $browserPid, [IntPtr]$returned.focus_hwnd)
    $proof.primary_pulse = Wait-For 'trusted primary Backspace restored the original draft' {
        $actual = Read-SidebarPage $primary $personal
        if ($actual.runtime_id -ceq $primaryPage.runtime_id -and $actual.viewport_hwnd -eq $primaryPage.viewport_hwnd -and
            $actual.value -ceq $primaryPage.value) { $actual }
    }
    Assert-PrimarySelection
    $proof.phase = 'regular_close'
    $report.processes = @(Process-Roles)
    Request-Close
    Unload-Prompt personal Leave { Assert-PrimarySelection } -DisplayedSpace personal
    if (!$script:browser.WaitForExit(15000) -or $script:browser.ExitCode -ne 0) { throw 'The regular browser did not exit normally.' }
    foreach ($proc in $report.processes) {
        $remaining = Get-CimInstance Win32_Process -Filter "ProcessId = $($proc.pid)"
        if ($remaining -and $remaining.CreationDate -eq $proc.created) { throw "Fixture process $($proc.pid) remained." }
    }
    $proof.approved_exit = $script:browser.ExitCode
    $proof.phase = 'passed'
}
