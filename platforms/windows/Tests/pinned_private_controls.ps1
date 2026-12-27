function Read-PrivateNavigation([IntPtr]$Target,[ValidateSet('Reload','Stop Loading')][string]$Label) {
    if (!(OwnsProcess $Target) -or [PrivateNative]::GetForegroundWindow() -ne $Target -or
        [PrivateNative]::GetWindow($Target,4) -ne $main -or ![AvenPinnedInput]::IsDefaultInputDesktop()) { return }
    $frame = [PrivateNative]::PhysicalFrame($Target)
    $viewport = BrowserChild $Target
    if (!$viewport -or $frame.IsEmpty) { return }
    $box = [AvenPinnedInput]::ViewportBounds($Target,$process.Id,$viewport)
    if ($box.IsEmpty) { return }
    $inside = { param($b) $b.Left -ge $frame.Left -and $b.Top -ge $frame.Top -and $b.Bottom -le $box.Top }
    $other = if ($Label -ceq 'Reload') { 'Stop Loading' } else { 'Reload' }
    $button = TitleFooter-Button -Target $Target -Label $Label -Admission $inside
    if ($button -and $button.enabled -and $button.id -and !(TitleFooter-Button -Target $Target -Label $other -Admission $inside)) { $button }
}

function Click-PrivateNavigation([IntPtr]$Target,[ValidateSet('Reload','Stop Loading')][string]$Label) {
    Wait-Result "selected private $Label control" { Read-PrivateNavigation $Target $Label } | Out-Null
    $frame = TitleFooter-Frame $Target
    $viewport = BrowserChild $Target
    $box = [AvenPinnedInput]::ViewportBounds($Target,$process.Id,$viewport)
    if ($box.IsEmpty) { throw 'The private navigation viewport changed before input.' }
    $inside = { param($b) $b.Left -ge $frame.Left -and $b.Top -ge $frame.Top -and $b.Bottom -le $box.Top }
    TitleFooter-Click -Target $Target -Label $Label -Admission $inside -RequireTitleSite
}

function Read-PrivateLoadingDocument([IntPtr]$Target,$Route,[int]$Requests) {
    if (!(OwnsProcess $Target) -or [PrivateNative]::GetForegroundWindow() -ne $Target -or
        [PrivateNative]::GetWindow($Target,4) -ne $main -or $fixture.Count($Route.path) -ne $Requests) { return }
    $viewport = BrowserChild $Target
    if (!$viewport -or ![PrivateNative]::IsWindowVisible($viewport)) { return }
    $token = $fixture.Data('/state' + $Route.path + '-document')
    if ($token -cnotmatch '^[a-f0-9]{32}$' -or !(Element $viewport ('Private document ' + $token))) { return }
    $edit = Element $viewport $Route.edit -TextInput
    if (!$edit -or !$edit.Current.IsEnabled -or !(Read-PrivateSidebarButton $Target ($Route.title + ', selected'))) { return }
    [pscustomobject]@{ token=$token; viewport=$viewport; edit=$edit; id=($edit.GetRuntimeId() -join ',')
        value=[string]$edit.GetCurrentPattern($vp).Current.Value }
}

function Focus-PrivateLoadingDraft([IntPtr]$Target,$Route,[int]$Requests) {
    $page = Wait-Result 'exact selected loading-test document' { Read-PrivateLoadingDocument -Target $Target -Route $Route -Requests $Requests }
    $bounds = $page.edit.Current.BoundingRectangle
    if ($bounds.IsEmpty -or $bounds.Width -lt 12 -or $bounds.Height -lt 8) { throw 'The exact draft has no safe page point.' }
    $x = [int][Math]::Floor($bounds.Left + $bounds.Width / 2)
    $y = [int][Math]::Floor($bounds.Top + $bounds.Height / 2)
    $hit = [PrivateNative]::PhysicalHit($x,$y)
    $current = Read-PrivateLoadingDocument -Target $Target -Route $Route -Requests $Requests
    if (!$current -or $current.token -cne $page.token -or $current.id -cne $page.id -or
        !$current.edit.Current.BoundingRectangle.Equals($bounds) -or ![AvenPinnedInput]::IsDefaultInputDesktop() -or
        ![PrivateNative]::Owned($hit,$process.Id) -or [PrivateNative]::GetParent($hit) -ne $page.viewport -or
        [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y) -ne $page.viewport -or
        [PrivateNative]::PhysicalHit($x,$y) -ne $hit) { throw 'The exact private draft point changed before input.' }
    [AvenPinnedInput]::ClickPage($Target,$process.Id,$page.viewport,$x,$y)
    Wait-Result 'trusted focus in the original private draft' {
        $current = Read-PrivateLoadingDocument -Target $Target -Route $Route -Requests $Requests
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        if ($current -and $current.token -ceq $page.token -and $current.id -ceq $page.id -and $focused -and
            $focused.Current.ProcessId -eq $process.Id -and $focused.Current.HasKeyboardFocus -and
            ($focused.GetRuntimeId() -join ',') -ceq $page.id -and
            $fixture.Data('/state' + $Route.path + '-focus-probe-focusin') -ceq ($page.token+'|true|true|true|true')) { $current }
    }
}

function Invoke-PrivateLoadingControls {
    $proof = [ordered]@{ status='running'; dock=$Dock; observations=[Collections.Generic.List[object]]::new() }
    $report.private_loading = $proof
    $alpha = @{ path='/private-loading-a'; title='Private Loading Alpha fixture'; edit='Private Loading Alpha draft' }
    $bravo = @{ path='/private-loading-b'; title='Private Loading Bravo fixture'; edit='Private Loading Bravo draft' }
    try {
        $fixture.HoldLoading($alpha.path)
        $target = Open-Private $true
        $viewport = Load-Private $target $alpha.path
        $first = Focus-PrivateLoadingDraft -Target $target -Route $alpha -Requests 1
        Send-OwnedKeys $target 's'
        Wait-Result 'trusted protected draft while the response is held' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 1
            $page -and $page.token -ceq $first.token -and $page.value -ceq 's' -and
                $fixture.Data('/state' + $alpha.path + '-input') -ceq ($first.token+'|s|true')
        } | Out-Null
        Click-PrivateNavigation $target 'Stop Loading'
        Wait-Result 'Stop retains the exact private document and draft without another request' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 1
            $page -and $page.token -ceq $first.token -and $page.id -ceq $first.id -and $page.value -ceq 's' -and
                (Read-PrivateNavigation $target 'Reload')
        } | Out-Null
        $fixture.ReleaseLoading($alpha.path)
        $page = Focus-PrivateLoadingDraft -Target $target -Route $alpha -Requests 1
        if ($page.token -cne $first.token -or $page.id -cne $first.id -or $page.value -cne 's') {
            throw 'Releasing the stopped response replaced the original draft.'
        }
        Send-OwnedKeys $target '^a{BACKSPACE}'
        Wait-Result 'cleared draft no longer protects the reload' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 1
            $page -and $page.value -ceq '' -and $fixture.Data('/state' + $alpha.path + '-input') -ceq ($first.token+'||true')
        } | Out-Null
        Click-PrivateNavigation $target 'Reload'
        $second = Wait-Result 'idle Reload requests exactly one fresh private document' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 2
            if ($page -and $page.token -cne $first.token -and $page.value -ceq '' -and
                (Read-PrivateNavigation $target 'Reload')) { $page }
        }
        $proof.observations.Add([ordered]@{ action='physical_Stop_then_idle_Reload'; owner=$target.ToInt64()
            stopped_token=$first.token; fresh_token=$second.token; stopped_draft='s'; requests=2 })
        $fixture.HoldLoading($alpha.path)
        Click-PrivateNavigation $target 'Reload'
        $third = Wait-Result 'fresh held Alpha response' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 3
            if ($page -and $page.token -cne $second.token -and $page.value -ceq '' -and
                (Read-PrivateNavigation $target 'Stop Loading')) { $page }
        }
        $fixture.HoldLoading($bravo.path)
        $null = Load-Private $target $bravo.path
        $background = Wait-Result 'held Bravo response in the same private window' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $bravo -Requests 1
            if ($page -and $page.value -ceq '' -and (Read-PrivateNavigation $target 'Stop Loading')) { $page }
        }
        Click-PrivateSidebar $target $alpha.title
        Wait-Result 'Alpha selection recomputes its held loading state' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 3
            $page -and $page.token -ceq $third.token -and (Read-PrivateNavigation $target 'Stop Loading')
        } | Out-Null
        $fixture.ReleaseLoading($bravo.path)
        Wait-Result 'background Bravo load completes without changing selected Alpha Stop' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 3
            $page -and $page.token -ceq $third.token -and
                $fixture.Data('/state' + $bravo.path + '-loaded') -ceq $background.token -and
                (Read-PrivateNavigation $target 'Stop Loading')
        } | Out-Null
        Click-PrivateSidebar $target $bravo.title
        Wait-Result 'background Bravo completion presents Reload when selected' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $bravo -Requests 1
            $page -and $page.token -ceq $background.token -and (Read-PrivateNavigation $target 'Reload')
        } | Out-Null
        Click-PrivateSidebar $target $alpha.title
        $page = Focus-PrivateLoadingDraft -Target $target -Route $alpha -Requests 3
        if ($page.token -cne $third.token -or !(Read-PrivateNavigation $target 'Stop Loading')) {
            throw 'Background completion changed the selected Alpha loading action.'
        }
        Send-OwnedKeys $target '^r'
        $fourth = Wait-Result 'renderer Ctrl+R reloads the selected held Alpha into exactly one fresh document' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 4
            if ($page -and $page.token -cne $third.token -and $page.value -ceq '' -and
                $fixture.Count($bravo.path) -eq 1 -and (Read-PrivateNavigation $target 'Stop Loading')) { $page }
        }
        $fixture.ReleaseLoading($alpha.path)
        Wait-Result 'the explicit reload response completes with the fresh document retained' {
            $page = Read-PrivateLoadingDocument -Target $target -Route $alpha -Requests 4
            $page -and $page.token -ceq $fourth.token -and $page.id -ceq $fourth.id -and
                $fixture.Data('/state' + $alpha.path + '-loaded') -ceq $fourth.token -and
                (Read-PrivateNavigation $target 'Reload')
        } | Out-Null
        $proof.observations.Add([ordered]@{ action='background_completion_selection_and_renderer_CtrlR_Reload'
            previous_token=$third.token; fresh_token=$fourth.token; background_token=$background.token
            alpha_requests=4; bravo_requests=1; stopped_draft_retained=$true })
        Invoke-PrivateRecentTabsControls -Target $target -Source $alpha -SourceCount 4 -Other $bravo -OtherCount 1
        PrivateClose $target
        Wait-Result 'loading-test private window retires normally' {
            ![PrivateNative]::IsWindow($target) -and [PrivateNative]::GetForegroundWindow() -eq $main
        } | Out-Null
        if ($fixture.Count($alpha.path) -ne 4 -or $fixture.Count($bravo.path) -ne 1) {
            throw 'Closing the loading-test private window caused an unexpected document request.'
        }
        Assert-RegularDownloadIsolation
        $proof.status='passed'
        $report.checks.Add('private_selected_button_Stop_explicit_Reload_and_background_loading')
    } finally { $fixture.ReleaseLoading() }
}

function TitleFooter-Frame([IntPtr]$Target) {
    if (!(OwnsProcess $Target) -or [PrivateNative]::GetForegroundWindow() -ne $Target -or
        ![AvenPinnedInput]::IsDefaultInputDesktop() -or [PrivateNative]::IsIconic($Target)) {
        throw 'Expected the exact foreground Aven frame and ordinary input desktop.'
    }
    $frame = [PrivateNative]::PhysicalFrame($Target)
    if ($frame.IsEmpty) { throw 'The exact Aven frame has no physical bounds.' }
    $frame
}

function TitleFooter-Button([IntPtr]$Target,[string]$Label,$Admission) {
    if (!(OwnsProcess $Target)) { return }
    $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
    $condition = [Windows.Automation.AndCondition]::new(
        [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Label),
        [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,
            [Windows.Automation.ControlType]::Button))
    $matchedItems = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,$condition) | Where-Object {
        $_.Current.ProcessId -eq $process.Id -and !$_.Current.IsOffscreen -and
            !$_.Current.BoundingRectangle.IsEmpty -and (& $Admission $_.Current.BoundingRectangle)
    })
    if ($matchedItems.Count -eq 1) {
        $n = $matchedItems[0]
        [pscustomobject]@{ item=$n; id=($n.GetRuntimeId() -join ','); bounds=$n.Current.BoundingRectangle
            enabled=$n.Current.IsEnabled; status=$n.Current.ItemStatus }
    }
}

function Read-TitleFooterControlHit([IntPtr]$Target,$Button,[string]$Role) {
    $x = [int][Math]::Floor($Button.bounds.Left + $Button.bounds.Width / 2)
    $y = [int][Math]::Floor($Button.bounds.Top + $Button.bounds.Height / 2)
    $rootHit = if ([PrivateNative]::Owned($Target,$process.Id) -and
        [AvenPinnedInput]::IsDefaultInputDesktop()) { [PrivateNative]::ReadRootHit($Target,$x,$y) }
    $site = (Read-FixtureIslandHit $Target $x $y)
    $leaf = [PrivateNative]::PhysicalHit($x,$y)
    $page = [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y)
    $exactSite = $site -ne [IntPtr]::Zero -and [PrivateNative]::GetParent($site) -eq $Target -and
        [PrivateNative]::IsWindowVisible($site) -and [PrivateNative]::IsWindowEnabled($site) -and
        [PrivateNative]::Owned($leaf,$process.Id) -and [PrivateNative]::GetAncestor($leaf,2) -eq $Target -and
        (Read-FixtureIslandHit $Target $x $y) -eq $site -and
        [PrivateNative]::PhysicalHit($x,$y) -eq $leaf
    $label = $Button.item.Current.Name
    $proof = if ($exactSite -and $page -eq [IntPtr]::Zero) { Test-SidebarPoint $Target $label $Button $x $y $site }
    $captionConflict = $rootHit -eq 2 -and $exactSite -and $leaf -eq $site -and [bool]$proof
    $rootDisposition = if ($captionConflict) { 'synthetic_caption_vs_exact_owned_client' }
                       elseif ($null -ne $rootHit -and $rootHit -in @(-1,0,1)) { 'client_or_passthrough' }
                       else { 'rejected_or_unavailable' }
    [ordered]@{
        role=$Role; root_hit=$rootHit; native_root_hit_available=$null -ne $rootHit
        root_disposition=$rootDisposition
        x=$x; y=$y; runtime_id=$Button.id; enabled=$Button.enabled
        site=$(if ($exactSite) { $site.ToInt64() }); exact_owned_site=$exactSite
        leaf_is_site=($exactSite -and $leaf -eq $site); leaf_class=$(if ($exactSite) { [PrivateNative]::ClassName($leaf) })
        chromium_page_hit=($page -ne [IntPtr]::Zero); uia_proof=$proof
        safe_client=($rootDisposition -cne 'rejected_or_unavailable' -and
            $exactSite -and $page -eq [IntPtr]::Zero -and [bool]$proof -and $Button.enabled -and [bool]$Button.id)
    }
}

function TitleFooter-Click([IntPtr]$Target,[string]$Label,$Admission,[switch]$RequireTitleSite) {
    $frame = TitleFooter-Frame $Target
    $item = Wait-Result "one owned $Label in the required geometry" { TitleFooter-Button -Target $Target -Label $Label -Admission $Admission }
    if (!$item.enabled -or !$item.id) { throw 'The selected exact native Button is unavailable.' }
    $x = [int][Math]::Floor($item.bounds.Left + $item.bounds.Width / 2)
    $y = [int][Math]::Floor($item.bounds.Top + $item.bounds.Height / 2)
    $site = (Read-FixtureIslandHit $Target $x $y)
    $hit = [PrivateNative]::NonClientHit($Target,$x,$y)
    $fresh = TitleFooter-Button -Target $Target -Label $Label -Admission $Admission
    $proof = Test-SidebarPoint $Target $Label $item $x $y $site
    if ($site -eq [IntPtr]::Zero -or [PrivateNative]::GetParent($site) -ne $Target -or
        [AvenPinnedInput]::PageHit($Target,$process.Id,$x,$y) -ne [IntPtr]::Zero -or !$proof -or
        !$fresh -or $fresh.id -cne $item.id -or !$fresh.bounds.Equals($item.bounds) -or
        !(TitleFooter-Frame $Target).Equals($frame) -or
        (Read-FixtureIslandHit $Target $x $y) -ne $site) {
        throw 'Exact owned title or footer hit changed before input.'
    }
    $step = [ordered]@{ owner=$Target.ToInt64(); name=$Label; id=$item.id; x=$x; y=$y; hit=$hit
        native_site=$site.ToInt64(); proof=$proof; sent=$false }
    $report.title_footer.input.Add($step)
    if ($RequireTitleSite) {
        $step.title_hit = Read-TitleFooterControlHit -Target $Target -Button $fresh -Role $Label
        if (!$step.title_hit.safe_client -or $step.title_hit.site -ne $site.ToInt64() -or
            !(TitleFooter-Frame $Target).Equals($frame)) {
            throw "The exact title Button has no proven owned client site: $Label"
        }
    }
    Click-FixtureIsland $Target $site $x $y
    $step.sent = $true
}

function TitleFooter-BlankCommand([IntPtr]$Target,[string]$ExpectedText = '') {
    $control = Wait-Result 'owned focused Command Bar Edit with expected text' {
        $field = CommandField $Target
        if ($field -and $field.Current.ProcessId -eq $process.Id -and $field.Current.HasKeyboardFocus -and
            (OwnsForeground $Target) -and $field.GetCurrentPattern($vp).Current.Value -ceq $ExpectedText) { $field }
    }
    $commandId = $control.GetRuntimeId() -join ','
    $focus = [PrivateNative]::Focus($Target)
    if ($focus -eq [IntPtr]::Zero -or [PrivateNative]::GetForegroundWindow() -ne $Target) {
        throw 'The command has no exact native keyboard owner.'
    }
    [AvenPinnedInput]::PressEscape($Target,$process.Id,$focus)
    Wait-Result 'closed exact Command Bar and original owner' {
        [PrivateNative]::GetForegroundWindow() -eq $Target -and !(CommandField $Target)
    } | Out-Null
    $report.title_footer.command_ids.Add($commandId)
}

# Only passive layout polling can wait for the exact window/frame to settle.
function TitleFooter-PrivateLayout([IntPtr]$Target,[bool]$SidebarShown,[string]$Phase) {
    $probe = $report.title_footer.layout_poll[$Phase]
    $probe.attempts++
    $gates = [ordered]@{
        owned=[bool](OwnsProcess $Target)
        foreground=[PrivateNative]::GetForegroundWindow() -eq $Target
        default_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
        not_minimized=![PrivateNative]::IsIconic($Target)
        frame=$false; viewport=$false; viewport_bounds=$false
        title_controls=$false; caption=$false; drag_gap=$false; client_controls=$false
        actionable_client_sites=$false
        sidebar=$false; stable=$false
    }
    $probe.last = $gates
    if (!$gates.owned -or !$gates.foreground -or !$gates.default_desktop -or !$gates.not_minimized) {
        $probe.frame_admission_misses++
        $probe.last_frame_miss = $gates
        return
    }
    $frame = [PrivateNative]::PhysicalFrame($Target)
    $gates.frame = !$frame.IsEmpty
    if (!$gates.frame) {
        $probe.frame_admission_misses++
        $probe.last_frame_miss = $gates
        return
    }
    $viewport = BrowserChild $Target
    $gates.viewport = $null -ne $viewport -and $viewport -ne [IntPtr]::Zero
    if (!$gates.viewport) { return }
    $box = [AvenPinnedInput]::ViewportBounds($Target,$process.Id,$viewport)
    $gates.viewport_bounds = !$box.IsEmpty
    if (!$gates.viewport_bounds) { return }
    $insideTitle = { param($b) $b.Left -ge $frame.Left -and $b.Top -ge $frame.Top -and $b.Bottom -le $box.Top }
    $logo = TitleFooter-Button -Target $Target -Label 'Aven Menu' -Admission $insideTitle
    $toggle = TitleFooter-Button -Target $Target -Label 'Toggle Sidebar' -Admission $insideTitle
    $back = TitleFooter-Button -Target $Target -Label 'Back' -Admission $insideTitle
    $forward = TitleFooter-Button -Target $Target -Label 'Forward' -Admission $insideTitle
    $reload = TitleFooter-Button -Target $Target -Label 'Reload' -Admission $insideTitle
    $copy = TitleFooter-Button -Target $Target -Label 'Copy Link' -Admission $insideTitle
    $address = TitleFooter-Button -Target $Target -Label 'Not secure, 127.0.0.1' -Admission $insideTitle
    $actions = TitleFooter-Button -Target $Target -Label 'Page Actions' -Admission $insideTitle
    $root = [Windows.Automation.AutomationElement]::FromHandle($Target)
    $named = [Windows.Automation.PropertyCondition]::new(
        [Windows.Automation.AutomationElement]::NameProperty,'Private Browsing')
    $identity = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,$named) | Where-Object {
        $_.Current.ProcessId -eq $process.Id -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and
            !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty -and
            (& $insideTitle $_.Current.BoundingRectangle)
    })
    if (!$logo -or !$toggle -or !$toggle.enabled -or !$toggle.id -or !$back -or !$forward -or !$reload -or
        !$copy -or !$address -or !$actions -or $identity.Count -ne 0 -or
        $logo.bounds.Right -gt $toggle.bounds.Left -or $back.bounds.Left -lt $toggle.bounds.Right -or
        $forward.bounds.Left -lt $back.bounds.Right -or $reload.bounds.Left -lt $forward.bounds.Right -or
        $address.bounds.Left -lt $reload.bounds.Right -or $copy.bounds.Left -lt $address.bounds.Right -or
        $actions.bounds.Left -lt $copy.bounds.Right) { return }
    $dpi = [PrivateNative]::GetDpiForWindow($Target)
    if (!$dpi -or $logo.bounds.Left -gt $frame.Left + [Math]::Ceiling(48 * $dpi / 96)) { return }
    $gates.title_controls = $true
    $caption = [ordered]@{}
    foreach ($name in 'Minimize','Maximize','Close') {
        $button = TitleFooter-Button -Target $Target -Label $name -Admission $insideTitle
        if (!$button) { return }
        $x = [int][Math]::Floor($button.bounds.Left + $button.bounds.Width / 2)
        $y = [int][Math]::Floor($button.bounds.Top + $button.bounds.Height / 2)
        $caption[$name] = [PrivateNative]::NonClientHit($Target,$x,$y)
    }
    if ($caption.Minimize -ne 8 -or $caption.Maximize -ne 9 -or $caption.Close -ne 20) { return }
    $gates.caption = $true
    $start = [int][Math]::Ceiling($toggle.bounds.Right)
    $stop = [int][Math]::Floor($back.bounds.Left)
    $gap = $null
    for ($x=$start+1; $x -lt $stop; $x+=[Math]::Max(1,[int]($dpi/96))) {
        $y = [int][Math]::Floor($toggle.bounds.Top + $toggle.bounds.Height / 2)
        if ([PrivateNative]::NonClientHit($Target,$x,$y) -eq 2) { $gap=@($x,$y); break }
    }
    if (!$gap) { return }
    $gates.drag_gap = $true
    $controls = @($logo,$toggle,$back,$forward,$reload,$address)
    $roles = @('logo','sidebar_toggle','back','forward','reload','address')
    $probe.title_hits = @(for ($i=0; $i -lt $controls.Count; $i++) {
        Read-TitleFooterControlHit -Target $Target -Button $controls[$i] -Role $roles[$i]
    })
    $client_hits = @($probe.title_hits | ForEach-Object { $_.root_hit })
    $gates.client_controls = @($probe.title_hits | Where-Object { $_.root_hit -ne 1 }).Count -eq 0
    $gates.actionable_client_sites = $probe.title_hits[0].safe_client -and
        $probe.title_hits[1].safe_client -and $probe.title_hits[5].safe_client
    if (!$gates.actionable_client_sites) { return }
    $peekFooter = Read-PrivateSidebarButton $Target 'New Tab'
    if ($SidebarShown -ne [bool]$peekFooter -or
        ($SidebarShown -and ($frame.Bottom - $peekFooter.bounds.Top) -gt [Math]::Ceiling(70 * $dpi / 96))) { return }
    if ($SidebarShown -and (($Dock -ceq 'left' -and $peekFooter.bounds.Right -gt $box.Left) -or
        ($Dock -ceq 'right' -and $peekFooter.bounds.Left -lt $box.Right))) { return }
    $peekDownloads = Read-PrivateSidebarButton $Target 'Downloads'
    if ($SidebarShown -ne [bool]$peekDownloads -or
        ($SidebarShown -and ($frame.Bottom - $peekDownloads.bounds.Top) -gt [Math]::Ceiling(70 * $dpi / 96))) { return }
    if ($SidebarShown -and (($Dock -ceq 'left' -and $peekDownloads.bounds.Right -gt $box.Left) -or
        ($Dock -ceq 'right' -and $peekDownloads.bounds.Left -lt $box.Right))) { return }
    $buttons = [Windows.Automation.PropertyCondition]::new(
        [Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button)
    $footerSpaces = @($root.FindAll([Windows.Automation.TreeScope]::Descendants,$buttons) | Where-Object {
        $state=$_.Current
        $state.ProcessId -eq $process.Id -and !$state.IsOffscreen -and !$state.BoundingRectangle.IsEmpty -and
            $state.BoundingRectangle.Top -ge $frame.Bottom - [Math]::Ceiling(70 * $dpi / 96) -and
            ($state.Name -clike 'Space *' -or $state.Name -clike 'Switch Space. Current Space: *')
    })
    if ($footerSpaces.Count) { return }
    if (!$SidebarShown -and ($box.Width -lt $frame.Width - [Math]::Ceiling(35 * $dpi / 96))) { return }
    $gates.sidebar = $true
    $gates.stable = [PrivateNative]::Owned($Target,$process.Id) -and
        [PrivateNative]::GetForegroundWindow() -eq $Target -and [AvenPinnedInput]::IsDefaultInputDesktop() -and
        ![PrivateNative]::IsIconic($Target) -and ([PrivateNative]::PhysicalFrame($Target)).Equals($frame) -and
        (BrowserChild $Target) -eq $viewport -and ([AvenPinnedInput]::ViewportBounds($Target,$process.Id,$viewport)).Equals($box)
    if (!$gates.stable) { return }
    [ordered]@{ owner=$Target.ToInt64(); dpi=$dpi; frame=$frame; viewport=$viewport.ToInt64()
        viewport_bounds=$box; caption=$caption; caption_gap=$gap; client_hits=$client_hits
        logo=$logo.bounds; toggle=$toggle.bounds; toggle_id=$toggle.id; toggle_name=$toggle.item.Current.Name
        address=$address.bounds; address_name=$address.item.Current.Name
        copy_link=$copy.bounds; page_actions=$actions.bounds; identity_count=$identity.Count
        footer_visible=$SidebarShown
        footer_bounds=$(if ($peekFooter) { $peekFooter.bounds })
        footer_downloads_bounds=$(if ($peekDownloads) { $peekDownloads.bounds })
        footer_downloads_id=$(if ($peekDownloads) { $peekDownloads.id }); footer_space_count=$footerSpaces.Count }
}

function Read-TitleFooterWorkspaceText {
    try {
        [IO.File]::ReadAllText($workspace)
    } catch {
        $cause = $_.Exception.GetBaseException()
        # HRESULT_FROM_WIN32(ERROR_SHARING_VIOLATION or ERROR_LOCK_VIOLATION).
        if ($cause -is [IO.IOException] -and $cause.HResult -in @(-2147024864,-2147024863)) { return }
        throw
    }
}

function TitleFooter-Capture([IntPtr]$Target,[IntPtr]$Viewport,[ValidateSet('regular','private')][string]$Kind) {
    $helper = $CaptureHelper
    $helperSha = $CaptureHelperSha256
    $binary = Get-Item -LiteralPath $helper -Force
    if ($binary.PSIsContainer -or $binary.LinkType -or
        ($binary.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
        (Get-FileHash -LiteralPath $helper).Hash -ine $helperSha) { throw 'The exact verified WGC helper changed.' }
    $frame = TitleFooter-Frame $Target
    $viewportBounds = [AvenPinnedInput]::ViewportBounds($Target,$process.Id,$Viewport)
    if ($Viewport -eq [IntPtr]::Zero -or (BrowserChild $Target) -ne $Viewport -or $viewportBounds.IsEmpty) {
        throw 'The exact live owned Chromium viewport is unavailable before capture.'
    }
    $bmp = Join-Path $fixtureProfileRoot "title-footer-$Kind.bmp"
    $png = Join-Path $run "aven-$Kind-title-footer.png"
    if ((Test-Path -LiteralPath $bmp) -or (Test-Path -LiteralPath $png)) { throw 'Expected fresh screenshot paths.' }
    $arg = '{0} {1} "{2}" "{3}"' -f $Target.ToInt64(),$process.Id,$exe,$bmp
    $start = [Diagnostics.ProcessStartInfo]::new($helper,$arg)
    $start.UseShellExecute=$false
    $start.CreateNoWindow=$true
    $capture = [Diagnostics.Process]::Start($start)
    try {
        if (!$capture.WaitForExit(10000) -or $capture.ExitCode -ne 0 -or
            !(TitleFooter-Frame $Target).Equals($frame) -or (BrowserChild $Target) -ne $Viewport -or
            !([AvenPinnedInput]::ViewportBounds($Target,$process.Id,$Viewport)).Equals($viewportBounds)) {
            throw 'Owned WGC capture lost its exact window or Chromium viewport.'
        }
    } finally {
        if (!$capture.HasExited) { $capture.Kill(); $null=$capture.WaitForExit(1000) }
        $capture.Dispose()
    }
    $visual = Get-Item -LiteralPath $bmp -Force
    if ($visual.PSIsContainer -or $visual.LinkType -or
        ($visual.Attributes -band [IO.FileAttributes]::ReparsePoint)) { throw 'Unexpected screenshot file.' }
    $image = [Drawing.Bitmap]::new($bmp)
    try {
        if ($image.Width -lt $frame.Width-64 -or $image.Width -gt $frame.Width+2 -or
            $image.Height -lt $frame.Height-64 -or $image.Height -gt $frame.Height+2) { throw 'WGC frame does not match the owned Aven window.' }
        $light = 0
        $dark = 0
        for ($y=8; $y -lt $image.Height-8; $y+=16) {
            for ($x=8; $x -lt $image.Width-8; $x+=16) {
                $pixel = $image.GetPixel($x,$y)
                if (($pixel.ToArgb() -band 0xffffff) -eq 0xeef1f7) { $light++ }
                if ($pixel.R -lt 65 -and $pixel.G -lt 65 -and $pixel.B -lt 65) { $dark++ }
            }
        }
        $paintVerified = $light -ge 24 -and ($Kind -ceq 'regular' -or $dark -ge 24)
        $stream = [IO.File]::Open($png,[IO.FileMode]::CreateNew)
        try { $image.Save($stream,[Drawing.Imaging.ImageFormat]::Png) } finally { $stream.Dispose() }
        $field = if ($Kind -ceq 'private') { 'screenshot' } else { 'regular_screenshot' }
        $report.title_footer[$field] = [ordered]@{ hwnd=$Target.ToInt64(); owner=$process.Id; width=$image.Width
            height=$image.Height; helper_sha256=$helperSha; png_sha256=(Get-FileHash -LiteralPath $png).Hash
            viewport=$Viewport.ToInt64(); viewport_bounds=$viewportBounds; artifact=(Split-Path -Leaf $png)
            dark_samples=$dark; light_samples=$light; paint_verified=$paintVerified
            kind='Windows Graphics Capture, exact HWND' }
        if (!$paintVerified) {
            throw 'The saved owned WGC frame did not show the expected live fixture paint and, for private, dark chrome.'
        }
    } finally { $image.Dispose() }
}

function Read-PrivateSaveAs([IntPtr]$Target, [IntPtr]$Viewport) {
    if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target, 4) -ne $main -or
        ![AvenPinnedInput]::IsDefaultInputDesktop() -or [PrivateNative]::IsWindowEnabled($Target) -or
        ![PrivateNative]::IsWindowVisible($Target) -or (BrowserChild $Target) -ne $Viewport -or
        [PrivateNative]::GetParent($Viewport) -ne $Target) { return }
    $chooser = [PrivateNative]::GetForegroundWindow()
    if ($chooser -eq [IntPtr]::Zero -or [PrivateNative]::GetAncestor($chooser, 2) -ne $chooser -or
        [PrivateNative]::GetWindow($chooser, 4) -ne $Target -or ![PrivateNative]::IsWindowVisible($chooser) -or
        ![PrivateNative]::IsWindowEnabled($chooser) -or [PrivateNative]::ClassName($chooser) -cne '#32770' -or
        [PrivateNative]::Title($chooser) -cne 'Save As') { return }
    $utilityPid = [AvenPinnedInput]::Owner($chooser)
    if ($utilityPid -le 0 -or $utilityPid -eq $process.Id) { return }
    $utility = Get-CimInstance -ClassName Win32_Process -Filter "ProcessId=$utilityPid"
    if (!$utility -or $utility.ParentProcessId -ne $process.Id -or $utility.ExecutablePath -ine $exe -or
        $utility.CommandLine -notmatch '(?:^|\s)--type=utility(?:\s|$)' -or
        $utility.CommandLine -notmatch '(?:^|\s)--utility-sub-type=chrome\.mojom\.UtilWin(?:\s|$)') { return }
    $root = [Windows.Automation.AutomationElement]::FromHandle($chooser)
    if (!$root -or $root.Current.ProcessId -ne $utilityPid -or
        [IntPtr]$root.Current.NativeWindowHandle -ne $chooser) { return }
    [pscustomobject]@{ hwnd=$chooser; root=$root; pid=$utilityPid; owner=$Target; viewport=$Viewport }
}

function Read-PrivateSaveAsControl($Dialog, [ValidateSet('File name:', 'Save', 'Cancel')][string]$Label) {
    $nameCondition = [Windows.Automation.PropertyCondition]::new(
        [Windows.Automation.AutomationElement]::NameProperty, $Label)
    $field = $Label -ceq 'File name:'
    $type = if ($field) { [Windows.Automation.ControlType]::Edit } else { [Windows.Automation.ControlType]::Button }
    $patternType = if ($field) { [Windows.Automation.ValuePattern]::Pattern } else { [Windows.Automation.InvokePattern]::Pattern }
    $matched = @(foreach ($node in $Dialog.root.FindAll([Windows.Automation.TreeScope]::Descendants, $nameCondition)) {
        $state = $node.Current
        $pattern = $null
        if ($state.ProcessId -eq $Dialog.pid -and $state.Name -ceq $Label -and $state.ControlType -eq $type -and
            $state.IsEnabled -and !$state.IsOffscreen -and !$state.BoundingRectangle.IsEmpty -and
            $node.TryGetCurrentPattern($patternType, [ref]$pattern)) {
            $id = $node.GetRuntimeId() -join ','
            if ($id -and (!$field -or !$pattern.Current.IsReadOnly)) {
                [pscustomobject]@{ id=$id; pattern=$pattern; bounds=$state.BoundingRectangle }
            }
        }
    })
    if ($matched.Count -eq 1) { $matched[0] }
}

function Read-PrivateSaveAsControlLedger([IntPtr]$Target, [IntPtr]$Viewport, $Dialog) {
    $ledger = [ordered]@{ status='not_admitted'; controls=@(); inspected=0; truncated=$false
        recorded_utc=[DateTime]::UtcNow.ToString('o'); stopwatch_ticks=[Diagnostics.Stopwatch]::GetTimestamp()
        value_text_read=$false; directory_or_file_list_read=$false }
    try {
        $current = Read-PrivateSaveAs $Target $Viewport
        if (!$current -or $current.hwnd -ne $Dialog.hwnd -or $current.pid -ne $Dialog.pid) { return $ledger }
        $ledger.chooser = $current.hwnd.ToInt64()
        $ledger.utility_process = $current.pid
        $ledger.owner = $Target.ToInt64()
        $ledger.viewport = $Viewport.ToInt64()
        $types = [Windows.Automation.OrCondition]::new([Windows.Automation.Condition[]]@(
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,
                [Windows.Automation.ControlType]::Edit),
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,
                [Windows.Automation.ControlType]::ComboBox),
            [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,
                [Windows.Automation.ControlType]::Button)))
        $nodes = $current.root.FindAll([Windows.Automation.TreeScope]::Descendants, $types)
        $rows = [Collections.Generic.List[object]]::new()
        foreach ($node in $nodes) {
            if ($ledger.inspected -ge 256 -or $rows.Count -ge 40) { $ledger.truncated=$true; break }
            $ledger.inspected++
            $state = $node.Current
            $label = $state.Name
            $normalized = ($label -replace '&','').Trim()
            if ($state.ControlType -eq [Windows.Automation.ControlType]::Button -and
                $normalized -cnotin @('Save','Cancel') -and $state.AutomationId -cnotin @('1','2')) { continue }
            # Only fixed chooser labels are retained; provider names can contain directory or file text.
            $safeLabel = $normalized -cin @('File name:','File name','Save as type:','Save as type','Save','Cancel','Address','Search')
            $safeAutomationId = $state.AutomationId -cmatch '^[A-Za-z0-9_.-]{0,80}$'
            $valuePattern = $invokePattern = $expandPattern = $selectionPattern = $textPattern = $null
            $hasValue = $node.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$valuePattern)
            $hasInvoke = $node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invokePattern)
            $hasExpand = $node.TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$expandPattern)
            $hasSelection = $node.TryGetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern,[ref]$selectionPattern)
            $hasText = $node.TryGetCurrentPattern([Windows.Automation.TextPattern]::Pattern,[ref]$textPattern)
            $bounds = $state.BoundingRectangle
            $rows.Add([ordered]@{
                runtime_id=($node.GetRuntimeId() -join ','); process=$state.ProcessId
                exact_utility=($state.ProcessId -eq $current.pid); native_hwnd=$state.NativeWindowHandle
                control_type=$state.ControlType.ProgrammaticName; class_name=$state.ClassName; framework=$state.FrameworkId
                name=$(if ($safeLabel) { $label } else { '<redacted non-static label>' })
                name_length=$label.Length; name_redacted=(!$safeLabel)
                exact_file_name_label=($label -ceq 'File name:'); normalized_file_name_label=($normalized -ceq 'File name:')
                automation_id=$(if ($safeAutomationId) { $state.AutomationId } else { '<redacted non-static id>' })
                automation_id_redacted=(!$safeAutomationId); enabled=$state.IsEnabled; offscreen=$state.IsOffscreen
                keyboard_focusable=$state.IsKeyboardFocusable; has_keyboard_focus=$state.HasKeyboardFocus
                bounds_empty=$bounds.IsEmpty
                bounds=$(if (!$bounds.IsEmpty) { [ordered]@{ x=$bounds.X; y=$bounds.Y; width=$bounds.Width; height=$bounds.Height } })
                patterns=[ordered]@{ value=$hasValue; invoke=$hasInvoke; expand_collapse=$hasExpand; selection=$hasSelection; text=$hasText }
                read_only=$(if ($hasValue) { $valuePattern.Current.IsReadOnly })
            })
        }
        $ledger.controls = @($rows.ToArray())
        $after = Read-PrivateSaveAs $Target $Viewport
        $ledger.owner_unchanged_after = [bool]($after -and $after.hwnd -eq $Dialog.hwnd -and $after.pid -eq $Dialog.pid)
        $ledger.status = if ($ledger.owner_unchanged_after) { 'owned_read_only_snapshot' } else { 'owner_changed_during_snapshot' }
    } catch {
        $ledger.status = 'uia_snapshot_failed'
        $ledger.failure_type = $_.Exception.GetType().Name
    }
    return $ledger
}

function Read-PrivateSaveAsProviderAssemblies {
    @([AppDomain]::CurrentDomain.GetAssemblies() | Where-Object {
        $_.GetName().Name -in @('UIAutomationClient','UIAutomationTypes','UIAutomationClientsideProviders')
    } | ForEach-Object {
        $identity = $_.GetName()
        [ordered]@{ name=$identity.Name; version=$identity.Version.ToString(); global_assembly_cache=$_.GlobalAssemblyCache }
    })
}

function Read-PrivateSaveAsHwndSummary($Node) {
    $state = $Node.Current
    $label = $state.Name
    $normalized = ($label -replace '&','').Trim()
    $safeLabel = $normalized -cin @('File name:','File name','Save as type:','Save as type','Save','Cancel','Address','Search','Save As')
    $safeAutomationId = $state.AutomationId -cmatch '^[A-Za-z0-9_.-]{0,80}$'
    $valuePattern = $invokePattern = $expandPattern = $null
    $hasValue = $Node.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$valuePattern)
    $hasInvoke = $Node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern,[ref]$invokePattern)
    $hasExpand = $Node.TryGetCurrentPattern([Windows.Automation.ExpandCollapsePattern]::Pattern,[ref]$expandPattern)
    $bounds = $state.BoundingRectangle
    [ordered]@{
        runtime_id=($Node.GetRuntimeId() -join ','); process=$state.ProcessId; native_hwnd=$state.NativeWindowHandle
        control_type=$state.ControlType.ProgrammaticName; class_name=$state.ClassName; framework=$state.FrameworkId
        name=$(if ($safeLabel) { $label } else { '<redacted non-static label>' })
        name_length=$label.Length; name_redacted=(!$safeLabel)
        exact_file_name_label=($label -ceq 'File name:'); normalized_file_name_label=($normalized -ceq 'File name:')
        automation_id=$(if ($safeAutomationId) { $state.AutomationId } else { '<redacted non-static id>' })
        automation_id_redacted=(!$safeAutomationId); enabled=$state.IsEnabled; offscreen=$state.IsOffscreen
        keyboard_focusable=$state.IsKeyboardFocusable; has_keyboard_focus=$state.HasKeyboardFocus
        bounds_empty=$bounds.IsEmpty
        bounds=$(if (!$bounds.IsEmpty) { [ordered]@{ x=$bounds.X; y=$bounds.Y; width=$bounds.Width; height=$bounds.Height } })
        patterns=[ordered]@{ value=$hasValue; invoke=$hasInvoke; expand_collapse=$hasExpand }
        read_only=$(if ($hasValue) { $valuePattern.Current.IsReadOnly })
    }
}

function Read-PrivateSaveAsNativeLedger([IntPtr]$Target, [IntPtr]$Viewport, $Dialog) {
    $ledger = [ordered]@{ status='not_admitted'; children=@(); truncated=$false
        recorded_utc=[DateTime]::UtcNow.ToString('o'); stopwatch_ticks=[Diagnostics.Stopwatch]::GetTimestamp()
        value_text_read=$false; directory_or_file_list_read=$false; provider_registration_changed=$false }
    try {
        $current = Read-PrivateSaveAs $Target $Viewport
        if (!$current -or $current.hwnd -ne $Dialog.hwnd -or $current.pid -ne $Dialog.pid) { return $ledger }
        $ledger.chooser = $current.hwnd.ToInt64()
        $ledger.utility_process = $current.pid
        $ledger.owner = $Target.ToInt64()
        $ledger.viewport = $Viewport.ToInt64()
        $ledger.provider_assemblies_before = @(Read-PrivateSaveAsProviderAssemblies)
        $ledger.dialog_uia = Read-PrivateSaveAsHwndSummary $current.root
        $rows = [Collections.Generic.List[object]]::new()
        $truncated = $false
        $handles = [PrivateNative]::DialogChildren($current.hwnd,[ref]$truncated)
        $ledger.truncated = $truncated
        foreach ($handle in $handles) {
            if ([PrivateNative]::GetForegroundWindow() -ne $Dialog.hwnd -or
                ![PrivateNative]::IsWindow($handle) -or [PrivateNative]::GetAncestor($handle,2) -ne $Dialog.hwnd) {
                $ledger.status='native_owner_changed_during_snapshot'; break
            }
            $childOwnerPid = [AvenPinnedInput]::Owner($handle)
            $parent = [PrivateNative]::GetParent($handle)
            $className = [PrivateNative]::ClassName($handle)
            $bounds = [PrivateNative]::PhysicalFrame($handle)
            $row = [ordered]@{
                hwnd=$handle.ToInt64(); parent=$parent.ToInt64(); root_exact=$true
                direct_child=($parent -eq $Dialog.hwnd); process=$childOwnerPid; exact_utility=($childOwnerPid -eq $Dialog.pid)
                class_name=$className; control_id=[PrivateNative]::GetDlgCtrlID($handle)
                enabled=[PrivateNative]::IsWindowEnabled($handle); visible=[PrivateNative]::IsWindowVisible($handle)
                bounds_empty=$bounds.IsEmpty
                bounds=$(if (!$bounds.IsEmpty) { [ordered]@{ x=$bounds.X; y=$bounds.Y; width=$bounds.Width; height=$bounds.Height } })
            }
            # Inspect only standard-control handles in the admitted utility; never read their Win32 text.
            if ($childOwnerPid -eq $Dialog.pid -and $className -cin @('Edit','ComboBox','ComboBoxEx32','Button','Static')) {
                try {
                    $element = [Windows.Automation.AutomationElement]::FromHandle($handle)
                    if ($element) {
                        $row.uia = Read-PrivateSaveAsHwndSummary $element
                        $row.uia_exact_utility = $row.uia.process -eq $Dialog.pid
                        $row.uia_exact_native_handle = [IntPtr]$row.uia.native_hwnd -eq $handle
                    } else { $row.uia_unavailable=$true }
                } catch { $row.uia_failure_type=$_.Exception.GetType().Name }
            }
            $rows.Add($row)
        }
        $ledger.children = @($rows.ToArray())
        $ledger.provider_assemblies_after = @(Read-PrivateSaveAsProviderAssemblies)
        $after = Read-PrivateSaveAs $Target $Viewport
        $ledger.owner_unchanged_after = [bool]($after -and $after.hwnd -eq $Dialog.hwnd -and $after.pid -eq $Dialog.pid)
        if ($ledger.status -ceq 'not_admitted') {
            $ledger.status = if ($ledger.owner_unchanged_after) { 'owned_native_read_only_snapshot' } else { 'owner_changed_during_snapshot' }
        }
    } catch {
        $ledger.status='native_snapshot_failed'
        $ledger.failure_type=$_.Exception.GetType().Name
    }
    return $ledger
}

function Read-PrivateSaveAsTypedProof($Snapshot) {
    $filename = @($Snapshot.children | Where-Object {
        $_.class_name -ceq 'Edit' -and $_.control_id -eq 1001 -and $_.root_exact -and $_.exact_utility -and
            $_.enabled -and $_.visible -and $_.uia_exact_utility -and $_.uia_exact_native_handle -and
            $_.uia.control_type -ceq 'ControlType.Edit' -and $_.uia.patterns.value -and
            $_.uia.read_only -eq $false -and $_.uia.enabled -and !$_.uia.offscreen -and !$_.uia.bounds_empty
    })
    $save = @($Snapshot.children | Where-Object {
        $_.class_name -ceq 'Button' -and $_.control_id -eq 1 -and $_.direct_child -and $_.root_exact -and
            $_.exact_utility -and $_.enabled -and $_.visible -and $_.uia_exact_utility -and $_.uia_exact_native_handle -and
            $_.uia.control_type -ceq 'ControlType.Button' -and $_.uia.name -ceq 'Save' -and $_.uia.patterns.invoke -and
            $_.uia.enabled -and !$_.uia.offscreen -and !$_.uia.bounds_empty
    })
    $cancel = @($Snapshot.children | Where-Object {
        $_.class_name -ceq 'Button' -and $_.control_id -eq 2 -and $_.direct_child -and $_.root_exact -and
            $_.exact_utility -and $_.enabled -and $_.visible -and $_.uia_exact_utility -and $_.uia_exact_native_handle -and
            $_.uia.control_type -ceq 'ControlType.Button' -and $_.uia.name -ceq 'Cancel' -and $_.uia.patterns.invoke -and
            $_.uia.enabled -and !$_.uia.offscreen -and !$_.uia.bounds_empty
    })
    [ordered]@{
        filename_count=$filename.Count; save_count=$save.Count; cancel_count=$cancel.Count
        qualified=($Snapshot.status -ceq 'owned_native_read_only_snapshot' -and $Snapshot.owner_unchanged_after -and
            !$Snapshot.truncated -and $filename.Count -eq 1 -and $save.Count -eq 1 -and $cancel.Count -eq 1)
    }
}

function Initialize-PrivateSaveAsStandardProxies([IntPtr]$Target, [IntPtr]$Viewport, $Dialog, $Observation) {
    $initialization = [ordered]@{ status='pending'; process_local=$true; global_registration_changed=$false }
    $Observation.standard_proxy_initialization = $initialization
    $readiness = [ordered]@{ attempts=0; first_status=$null; last_status=$null; owner_unchanged_after=$false; retired=$false }
    $initialization.before_readiness = $readiness
    try {
        $initialization.before = Wait-Result 'stable exact private Save As owner before client proxy initialization' {
            $readiness.attempts++
            if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
                ![PrivateNative]::IsWindow($Dialog.hwnd) -or [AvenPinnedInput]::Owner($Dialog.hwnd) -ne $Dialog.pid -or
                [PrivateNative]::GetWindow($Dialog.hwnd,4) -ne $Target -or
                (BrowserChild $Target) -ne $Viewport -or [PrivateNative]::GetParent($Viewport) -ne $Target) {
                $readiness.retired=$true
                $readiness.last_status='bound_native_identity_retired'
                if ($readiness.attempts -eq 1) { $readiness.first_status=$readiness.last_status }
                throw 'The admitted private Save As owner or chooser retired before initialization.'
            }
            $snapshot = Read-PrivateSaveAsNativeLedger -Target $Target -Viewport $Viewport -Dialog $Dialog
            $initialization.before = $snapshot
            if ($readiness.attempts -eq 1) { $readiness.first_status = $snapshot.status }
            $readiness.last_status = $snapshot.status
            $readiness.owner_unchanged_after = [bool]$snapshot.owner_unchanged_after
            if ($snapshot.status -ceq 'owned_native_read_only_snapshot' -and $snapshot.owner_unchanged_after) {
                $snapshot
            }
        }
    } catch {
        $initialization.before_typed = Read-PrivateSaveAsTypedProof $initialization.before
        $initialization.status='owner_not_admitted_before_initialization'
        throw 'Exact private Save As owner unavailable before client proxy initialization.'
    }
    $initialization.before_typed = Read-PrivateSaveAsTypedProof $initialization.before
    if ($initialization.before.status -cne 'owned_native_read_only_snapshot' -or
        !$initialization.before.owner_unchanged_after) {
        $initialization.status='owner_not_admitted_before_initialization'
        throw 'Exact private Save As owner unavailable before client proxy initialization.'
    }
    try {
        $clientAssembly = [Windows.Automation.AutomationElement].Assembly
        $clientIdentity = $clientAssembly.GetName()
        $clientToken = [BitConverter]::ToString($clientIdentity.GetPublicKeyToken()).Replace('-','')
        if (!$clientAssembly.GlobalAssemblyCache -or $clientIdentity.Name -cne 'UIAutomationClient' -or
            $clientIdentity.Version.ToString() -cne '4.0.0.0' -or !$clientToken) {
            throw 'The observed Microsoft Framework UIA client identity changed.'
        }
        $providerIdentity = [Reflection.AssemblyName]::new($clientIdentity.FullName)
        $providerIdentity.Name = 'UIAutomationClientsideProviders'
        $initialization.requested_assembly = $providerIdentity.FullName
        $providerAssembly = [Reflection.Assembly]::Load($providerIdentity)
        $actualIdentity = $providerAssembly.GetName()
        $actualToken = [BitConverter]::ToString($actualIdentity.GetPublicKeyToken()).Replace('-','')
        $windowsRoot = [IO.Path]::GetFullPath($env:WINDIR).TrimEnd('\') + '\'
        $providerFile = Get-Item -LiteralPath $providerAssembly.Location -Force
        if (!$providerAssembly.GlobalAssemblyCache -or $actualIdentity.FullName -ine $providerIdentity.FullName -or
            $actualToken -cne $clientToken -or $providerFile.PSIsContainer -or
            ($providerFile.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            !$providerFile.FullName.StartsWith($windowsRoot,[StringComparison]::OrdinalIgnoreCase)) {
            throw 'No exact installed standard Microsoft UIA provider assembly.'
        }
        $initialization.assembly = [ordered]@{
            requested=$providerIdentity.FullName; actual=$actualIdentity.FullName; global_assembly_cache=$true
            under_windows=$true; filename=$providerFile.Name; bytes=$providerFile.Length
            sha256=(Get-FileHash -LiteralPath $providerFile.FullName).Hash
        }
        if (!$script:privateSaveAsStandardProxyRegistered) {
            [Windows.Automation.ClientSettings]::RegisterClientSideProviderAssembly($actualIdentity)
            $script:privateSaveAsStandardProxyRegistered = $true
            $initialization.status='standard_provider_registered_in_fixture_process'
        } else { $initialization.status='standard_provider_already_registered_in_fixture_process' }
    } catch {
        $initialization.status='standard_provider_initialization_failed'
        $initialization.failure_type=$_.Exception.GetType().Name
        if ($_.Exception.InnerException) { $initialization.inner_failure_type=$_.Exception.InnerException.GetType().Name }
        $initialization.after = Read-PrivateSaveAsNativeLedger -Target $Target -Viewport $Viewport -Dialog $Dialog
        $initialization.after_typed = Read-PrivateSaveAsTypedProof $initialization.after
        throw 'Process-local standard Win32 UIA provider initialization failed; no chooser input attempted.'
    }
    $initialization.after = Read-PrivateSaveAsNativeLedger -Target $Target -Viewport $Viewport -Dialog $Dialog
    $initialization.after_typed = Read-PrivateSaveAsTypedProof $initialization.after
    if (!$initialization.after_typed.qualified) {
        $initialization.status='standard_provider_typed_control_proof_failed'
        throw 'Standard UIA proxies did not expose the exact owned typed filename and action controls.'
    }
}

function Read-PrivateSaveAsSemanticParent($Dialog, [IntPtr]$Edit, [string]$Expected) {
    $summary = [ordered]@{ available=$false }
    $parent = [PrivateNative]::GetParent($Edit)
    if ([PrivateNative]::GetAncestor($parent,2) -ne $Dialog.hwnd -or
        [AvenPinnedInput]::Owner($parent) -ne $Dialog.pid -or [PrivateNative]::ClassName($parent) -cne 'ComboBox') { return $summary }
    $node = [Windows.Automation.AutomationElement]::FromHandle($parent)
    $state = $node.Current
    $value = $null
    $summary.hwnd=$parent.ToInt64()
    $summary.control_type=$state.ControlType.ProgrammaticName
    if ($state.ProcessId -eq $Dialog.pid -and [IntPtr]$state.NativeWindowHandle -eq $parent -and
        $state.Name -ceq 'File name:' -and $state.IsEnabled -and !$state.IsOffscreen -and
        $node.TryGetCurrentPattern([Windows.Automation.ValuePattern]::Pattern,[ref]$value) -and !$value.Current.IsReadOnly) {
        $summary.available=$true
        $summary.runtime_id=$node.GetRuntimeId() -join ','
        $summary.matches_expected=$value.Current.Value -ceq $Expected
    }
    return $summary
}

function Use-PrivateSaveAs([IntPtr]$Target, [IntPtr]$Viewport,
                           [ValidateSet('Save', 'Cancel', 'Close')][string]$Action,
                           [string]$OwnedDirectory, [ValidateSet('complete','slow','png','wav')][string]$Kind = 'complete') {
    $observation = [ordered]@{ action=$Action; before=(Read-PrivateSaveAsDiagnostic $Target $Viewport) }
    $report.downloads.chooser_observations.Add($observation)
    try {
        $dialog = Wait-Result 'exact foreground Chromium UtilWin Save As and its private owner' { Read-PrivateSaveAs $Target $Viewport }
    } catch {
        $observation.timeout = Read-PrivateSaveAsDiagnostic $Target $Viewport
        throw
    }
    $observation.admitted = [ordered]@{ chooser=$dialog.hwnd.ToInt64(); utility_process=$dialog.pid
        owner=$Target.ToInt64(); viewport=$Viewport.ToInt64(); private_disabled=$true }
    Initialize-PrivateSaveAsStandardProxies -Target $Target -Viewport $Viewport -Dialog $dialog -Observation $observation
    if ($Action -ceq 'Save') {
        $dir = Get-Item -LiteralPath $OwnedDirectory -Force
        $profileDir = Get-Item -LiteralPath $fixtureProfileRoot -Force
        $privateRoot = Get-Item -LiteralPath (Join-Path $fixtureProfileRoot 'Private Save') -Force
        if (!$dir.PSIsContainer -or ($dir.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            $dir.FullName -ine (Join-Path (Join-Path $fixtureProfileRoot 'Private Save') $Kind) -or
            ($profileDir.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            !$privateRoot.PSIsContainer -or ($privateRoot.Attributes -band [IO.FileAttributes]::ReparsePoint) -or
            @(Get-ChildItem -LiteralPath $dir.FullName -Force).Count) { throw 'Private Save As requires an empty, exact disposable directory.' }
        $filename = @{complete='aven-private.txt';slow='aven-private-slow.bin';png='aven-private.png';wav='aven-private.wav'}[$Kind]
        $destination = Join-Path $dir.FullName $filename
        $observation.owned_destination = $destination
        $observation.owned_directory_empty_before = $true
        $observation.controls_before = Read-PrivateSaveAsControlLedger -Target $Target -Viewport $Viewport -Dialog $dialog
        try {
            $firstField = Wait-Result 'exact owned native File name Edit' {
                $current = Read-PrivateSaveAs $Target $Viewport
                if ($current -and $current.hwnd -eq $dialog.hwnd -and $current.pid -eq $dialog.pid) {
                    Read-PrivateSaveAsControl $current 'File name:'
                }
            }
        } catch {
            $observation.controls_timeout = Read-PrivateSaveAsControlLedger -Target $Target -Viewport $Viewport -Dialog $dialog
            $observation.timeout = Read-PrivateSaveAsDiagnostic $Target $Viewport
            $observation.native_controls_timeout = Read-PrivateSaveAsNativeLedger -Target $Target -Viewport $Viewport -Dialog $dialog
            throw
        }
        $current = Read-PrivateSaveAs $Target $Viewport
        if (!$current -or $current.hwnd -ne $dialog.hwnd -or $current.pid -ne $dialog.pid) { throw 'Save As owner changed before file name input.' }
        $edit = Read-PrivateSaveAsControl $current 'File name:'
        if (!$edit -or $edit.id -cne $firstField.id -or !$edit.bounds.Equals($firstField.bounds)) {
            throw 'Save As filename Edit changed before input.'
        }
        $focused = [Windows.Automation.AutomationElement]::FocusedElement
        $nativeEdit = [PrivateNative]::Focus($dialog.hwnd)
        if (!$focused -or ($focused.GetRuntimeId() -join ',') -cne $edit.id -or
            $focused.Current.ProcessId -ne $dialog.pid -or !$focused.Current.HasKeyboardFocus -or
            $focused.Current.ControlType -ne [Windows.Automation.ControlType]::Edit -or
            [IntPtr]$focused.Current.NativeWindowHandle -ne $nativeEdit -or
            [PrivateNative]::GetDlgCtrlID($nativeEdit) -ne 1001) {
            throw 'The exact filename Edit does not already own native and global UIA focus.'
        }
        $keyEscapes='[+^%~(){}\[\]]'
        if ([regex]::Replace('+^%~(){}[]',$keyEscapes,'{$&}') -cne '{+}{^}{%}{~}{(}{)}{{}{}}{[}{]}') {
            throw 'The literal filename SendKeys escaping check failed.'
        }
        if ([regex]::IsMatch($destination,'\p{Cc}')) { throw 'The owned filename contains a control character.' }
        $literalDestination=[regex]::Replace($destination,$keyEscapes,'{$&}')
        $entry = [ordered]@{ method='owned SendKeys select-all and escaped literal filename (route experiment)'; runtime_id=$edit.id
            native_edit=$nativeEdit.ToInt64(); characters=$destination.Length; set_value_calls=0; send_wait_calls=0
            semantic_before=(Read-PrivateSaveAsSemanticParent -Dialog $dialog -Edit $nativeEdit -Expected $destination)
            started_utc=[DateTime]::UtcNow.ToString('o'); started_ticks=[Diagnostics.Stopwatch]::GetTimestamp() }
        $observation.filename_value_entry=$entry
        foreach ($filenameKeys in @('^a',$literalDestination)) {
            $keyboardDialog=Read-PrivateSaveAs $Target $Viewport
            $keyboardEdit=if ($keyboardDialog) { Read-PrivateSaveAsControl $keyboardDialog 'File name:' }
            $keyboardFocus=[Windows.Automation.AutomationElement]::FocusedElement
            $nativeBefore=[AvenPinnedInput]::ObserveOwnedSavePath($dialog.hwnd,$dialog.pid,$nativeEdit,
                $Target,$process.Id,$Viewport)
            if (!$keyboardDialog -or $keyboardDialog.hwnd -ne $dialog.hwnd -or $keyboardDialog.pid -ne $dialog.pid -or
                !$keyboardEdit -or $keyboardEdit.id -cne $edit.id -or !$keyboardEdit.bounds.Equals($edit.bounds) -or
                !$keyboardFocus -or ($keyboardFocus.GetRuntimeId() -join ',') -cne $edit.id -or
                $keyboardFocus.Current.ProcessId -ne $dialog.pid -or !$keyboardFocus.Current.HasKeyboardFocus -or
                $keyboardFocus.Current.ControlType -ne [Windows.Automation.ControlType]::Edit -or
                [IntPtr]$keyboardFocus.Current.NativeWindowHandle -ne $nativeEdit -or
                [PrivateNative]::GetDlgCtrlID($nativeEdit) -ne 1001 -or $nativeBefore[0] -cne 'observed') {
                throw 'Save As native owner or filename focus changed before keyboard entry.'
            }
            [AvenPinnedInput]::RequireIdleMouse($false)
            [Windows.Forms.SendKeys]::SendWait($filenameKeys)
            $entry.send_wait_calls++
        }
        $entry.finished_utc=[DateTime]::UtcNow.ToString('o')
        $entry.finished_ticks=[Diagnostics.Stopwatch]::GetTimestamp()
        try {
        $null = Wait-Result 'exact UIA, native filename and semantic parent readback' {
            $current = Read-PrivateSaveAs $Target $Viewport
            $privateTypedFocus = [PrivateNative]::Focus($dialog.hwnd)
            $entry.last_value_readback = [ordered]@{
                same_dialog=([bool]$current -and $current.hwnd -eq $dialog.hwnd -and $current.pid -eq $dialog.pid)
                same_native_focus=($privateTypedFocus -eq $nativeEdit); field_admitted=$false }
            if (!$entry.last_value_readback.same_dialog -or !$entry.last_value_readback.same_native_focus) { return }
            $typed = Read-PrivateSaveAsControl $current 'File name:'
            $entry.last_value_readback.field_admitted = [bool]$typed
            if (!$typed) { return }
            [string]$privateTypedActual = $typed.pattern.Current.Value
            $entry.last_value_readback.same_runtime_id = $typed.id -ceq $edit.id
            $entry.last_value_readback.same_bounds = $typed.bounds.Equals($edit.bounds)
            $entry.last_value_readback.value_equal = $privateTypedActual -ceq $destination
            $entry.last_value_readback.value_length = $privateTypedActual.Length
            $privateTypedHash = [Security.Cryptography.SHA256]::Create()
            try { $entry.last_value_readback.value_sha256 = [BitConverter]::ToString(
                $privateTypedHash.ComputeHash([Text.Encoding]::UTF8.GetBytes($privateTypedActual))).Replace('-','') }
            finally { $privateTypedHash.Dispose() }
            if (!$entry.last_value_readback.same_runtime_id -or !$entry.last_value_readback.same_bounds -or
                !$entry.last_value_readback.value_equal) { return }
            $nativeValue=[AvenPinnedInput]::ObserveOwnedSavePath($dialog.hwnd,$dialog.pid,$nativeEdit,
                $Target,$process.Id,$Viewport)
            $entry.native_readback=[ordered]@{status=$nativeValue[0];matches_expected=($nativeValue[0] -ceq 'observed' -and $nativeValue[2] -ceq $destination)}
            if (!$entry.native_readback.matches_expected) { return }
            $entry.semantic_after=Read-PrivateSaveAsSemanticParent -Dialog $current -Edit $nativeEdit -Expected $destination
            if ($entry.semantic_after.available -and $entry.semantic_after.matches_expected) { return $true }
        }
        } catch {
            $nativeText = [AvenPinnedInput]::ObserveOwnedSavePath($dialog.hwnd,$dialog.pid,$nativeEdit,
                $Target,$process.Id,$Viewport)
            $entry.native_text_after_value_timeout = [ordered]@{ status=$nativeText[0] }
            if ($nativeText[0] -ceq 'observed') {
                $entry.native_text_after_value_timeout.reported_length = [int]$nativeText[1]
                $entry.native_text_after_value_timeout.copied_length = $nativeText[2].Length
                $entry.native_text_after_value_timeout.matches_expected = $nativeText[2] -ceq $destination
                $nativeTextHash = [Security.Cryptography.SHA256]::Create()
                try { $entry.native_text_after_value_timeout.sha256 = [BitConverter]::ToString(
                    $nativeTextHash.ComputeHash([Text.Encoding]::UTF8.GetBytes($nativeText[2]))).Replace('-','') }
                finally { $nativeTextHash.Dispose() }
            }
            $entry.controls_after_value_timeout = Read-PrivateSaveAsControlLedger -Target $Target -Viewport $Viewport -Dialog $dialog
            throw
        }
    }
    $current = Read-PrivateSaveAs $Target $Viewport
    if (!$current -or $current.hwnd -ne $dialog.hwnd -or $current.pid -ne $dialog.pid) { throw 'Save As owner changed before confirmation.' }
    if ($Action -ceq 'Save') {
        $edit = Read-PrivateSaveAsControl $current 'File name:'
        if (!$edit -or $edit.id -cne $firstField.id -or $edit.pattern.Current.Value -cne $destination) {
            throw 'Save As filename did not read back as the exact private fixture path.'
        }
        $nativeFinal=[AvenPinnedInput]::ObserveOwnedSavePath($dialog.hwnd,$dialog.pid,$nativeEdit,
            $Target,$process.Id,$Viewport)
        if ($nativeFinal[0] -cne 'observed' -or $nativeFinal[2] -cne $destination) {
            throw 'Save As native filename changed before confirmation.'
        }
        $observation.filename_readback_exact = $true
        $observation.filename_native_readback_exact = $true
        $observation.filename_runtime_id = $edit.id
    }
    if ($Action -ceq 'Close') {
        $windowPattern = $null
        if (!$current.root.TryGetCurrentPattern([Windows.Automation.WindowPattern]::Pattern,[ref]$windowPattern) -or
            [PrivateNative]::GetForegroundWindow() -ne $dialog.hwnd) {
            throw 'The exact native chooser has no owned WindowPattern close action.'
        }
        $report.downloads.actions.Add([ordered]@{ action='Close'; method='owned UIA WindowPattern.Close'
            chooser=$dialog.hwnd.ToInt64(); utility_process=$dialog.pid; private_owner=$Target.ToInt64()
            viewport=$Viewport.ToInt64() })
        $windowPattern.Close()
    } else {
    $button = Read-PrivateSaveAsControl $current $Action
    if (!$button -or [PrivateNative]::GetForegroundWindow() -ne $dialog.hwnd -or
        [PrivateNative]::GetWindow($dialog.hwnd, 4) -ne $Target -or ![AvenPinnedInput]::IsDefaultInputDesktop()) {
        throw 'No exact available Save As action in the verified native dialog.'
    }
    $report.downloads.actions.Add([ordered]@{ action=$Action
        method=$(if ($Action -ceq 'Save') { 'owned filename Enter (route experiment)' } else { 'owned UIA InvokePattern' })
        chooser=$dialog.hwnd.ToInt64(); utility_process=$dialog.pid; private_owner=$Target.ToInt64()
        viewport=$Viewport.ToInt64(); button_id=$button.id })
    if ($Action -ceq 'Save') { [AvenPinnedInput]::PressEnter($dialog.hwnd,$dialog.pid,$nativeEdit) }
    else { $button.pattern.Invoke() }
    }
    Wait-Result 'exact Save As retired and private owner reenabled' {
        ![PrivateNative]::IsWindow($dialog.hwnd) -and [PrivateNative]::IsWindowEnabled($Target) -and
            [PrivateNative]::GetForegroundWindow() -eq $Target -and (BrowserChild $Target) -eq $Viewport
    } | Out-Null
    $observation.retirement_admitted = [ordered]@{ chooser_retired=$true; private_enabled=$true
        foreground_private=$true; original_viewport=$true; utc=[DateTime]::UtcNow.ToString('o')
        ticks=[Diagnostics.Stopwatch]::GetTimestamp() }
}

function Read-PrivateSaveAsDiagnostic([IntPtr]$Target,[IntPtr]$Viewport) {
    $foreground = [PrivateNative]::GetForegroundWindow()
    $utilityOwnerPid = [AvenPinnedInput]::Owner($foreground)
    $record = if ($utilityOwnerPid -gt 0) { Get-CimInstance Win32_Process -Filter "ProcessId=$utilityOwnerPid" }
    $utility = $record -and $record.ParentProcessId -eq $process.Id -and
        $record.ExecutablePath -ieq $exe -and
        $record.CommandLine -match '(?:^|\s)--type=utility(?:\s|$)' -and
        $record.CommandLine -match '(?:^|\s)--utility-sub-type=chrome\.mojom\.UtilWin(?:\s|$)'
    $qualified = $utility -and [PrivateNative]::GetWindow($foreground,4) -eq $Target
    [ordered]@{
        private_owner=$Target.ToInt64(); private_alive=(OwnsProcess $Target)
        private_enabled=[PrivateNative]::IsWindowEnabled($Target)
        private_visible=[PrivateNative]::IsWindowVisible($Target)
        original_viewport=((BrowserChild $Target) -eq $Viewport)
        viewport_parent_exact=([PrivateNative]::GetParent($Viewport) -eq $Target)
        foreground_is_private=($foreground -eq $Target)
        foreground_is_exact_utility=[bool]$utility; foreground_owner_exact=[bool]$qualified
        chooser=$(if ($qualified) { $foreground.ToInt64() })
        chooser_class=$(if ($qualified) { [PrivateNative]::ClassName($foreground) })
        save_as_title=$(if ($qualified) { [PrivateNative]::Title($foreground) -ceq 'Save As' })
    }
}

# Private WinUI popups have the private HWND as GW_OWNER. GA_ROOTOWNER may
# legitimately walk further to the main Aven window, so do not use that test.
function Read-PrivateDownloadControl([IntPtr]$Target, [string]$Label, [switch]$Button, [switch]$WaitForNativeProvider, [switch]$RequireCompletedQuery, [switch]$Invokable, [switch]$MenuItem) {
    $providerReadinessControl=($Button -and $Label -cin @('Close Downloads','Back to Browser','Media')) -or
        (!$Button -and $Label -ceq 'Search Downloads')
    if (($RequireCompletedQuery -and (!$WaitForNativeProvider -or $Label -cne 'Open Downloads Library' -or $Button)) -or
        ($WaitForNativeProvider -and !$RequireCompletedQuery -and !$providerReadinessControl)) {
        throw 'Provider readiness requires the exact positive popup or completed Library query.'
    }
    if (!(OwnsProcess $Target) -or [PrivateNative]::GetWindow($Target,4) -ne $main -or
        ![PrivateNative]::IsWindowEnabled($Target) -or ![AvenPinnedInput]::IsDefaultInputDesktop()) { return }
    $popups = @([PrivateNative]::OwnedWindows($process.Id) | Where-Object {
        [PrivateNative]::GetWindow($_,4) -eq $Target -and [PrivateNative]::IsWindowVisible($_) -and
        [PrivateNative]::IsWindowEnabled($_) -and [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'
    })
    $foreground = [PrivateNative]::GetForegroundWindow()
    if ($foreground -ne $Target -and $foreground -notin $popups) { return }
    $condition = [Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty, $Label)
    $nodes = @{}
    foreach ($hwnd in (@($Target) + $popups)) {
        try { $root = [Windows.Automation.AutomationElement]::FromHandle($hwnd) }
        catch {
            $privateProviderCause = $_.Exception
            for ($privateProviderDepth=0; $privateProviderDepth -lt 6 -and $privateProviderCause.InnerException; $privateProviderDepth++) {
                $privateProviderCause = $privateProviderCause.InnerException
            }
            $privateProviderKnown = $privateProviderCause -is [Windows.Automation.ElementNotAvailableException] -or
                ($privateProviderCause -is [Runtime.InteropServices.COMException] -and $privateProviderCause.HResult -eq -2147467259) -or
                ($privateProviderCause -is [InvalidOperationException] -and $privateProviderCause.Message -ceq 'Unrecognized error.')
            if (!$WaitForNativeProvider) { throw }
            if (!$privateProviderKnown) {
                $downloads.private_provider_unhandled = [ordered]@{
                    type=$privateProviderCause.GetType().FullName; hresult=$privateProviderCause.HResult }
                throw
            }
            $privateProviderOwner = (OwnsProcess $Target) -and [PrivateNative]::GetWindow($Target,4) -eq $main -and
                [PrivateNative]::IsWindowVisible($Target) -and [PrivateNative]::IsWindowEnabled($Target) -and
                [PrivateNative]::ClassName($Target) -ceq 'WinUIDesktopWin32WindowClass'
            $privateProviderReceiver = [PrivateNative]::Owned($hwnd,$process.Id) -and
                [PrivateNative]::IsWindowVisible($hwnd) -and [PrivateNative]::IsWindowEnabled($hwnd) -and
                ($hwnd -eq $Target -or ([PrivateNative]::GetWindow($hwnd,4) -eq $Target -and
                    [PrivateNative]::ClassName($hwnd) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'))
            $privateProviderForeground = [PrivateNative]::GetForegroundWindow()
            $privateProviderActive = $privateProviderForeground -eq $Target -or
                ([PrivateNative]::Owned($privateProviderForeground,$process.Id) -and
                 [PrivateNative]::GetWindow($privateProviderForeground,4) -eq $Target -and
                 [PrivateNative]::IsWindowVisible($privateProviderForeground) -and
                 [PrivateNative]::IsWindowEnabled($privateProviderForeground) -and
                 [PrivateNative]::ClassName($privateProviderForeground) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge')
            if (!$downloads.private_provider_readiness) {
                $downloads.private_provider_readiness = [ordered]@{ failures=0 }
            }
            $downloads.private_provider_readiness.failures++
            $downloads.private_provider_readiness.last = [ordered]@{
                type=$privateProviderCause.GetType().FullName; hresult=$privateProviderCause.HResult
                outer_type=$_.Exception.GetType().FullName; outer_hresult=$_.Exception.HResult
                receiver=$hwnd.ToInt64(); receiver_is_private=($hwnd -eq $Target)
                owner_eligible=$privateProviderOwner; receiver_eligible=$privateProviderReceiver
                foreground_eligible=$privateProviderActive }
            if (!$privateProviderOwner -or !$privateProviderReceiver -or !$privateProviderActive) { throw }
            return
        }
        foreach ($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants, $condition)) {
            $state = $node.Current
            $invoke = $null
            if ($state.ProcessId -ne $process.Id -or $state.Name -cne $Label -or !$state.IsEnabled -or $state.IsOffscreen) { continue }
            if ($WaitForNativeProvider -and $Label -ceq 'Search Downloads' -and
                $state.ControlType -ne [Windows.Automation.ControlType]::Edit) { continue }
            if ($Button -and ($state.ControlType -ne [Windows.Automation.ControlType]::Button -or
                !$node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$invoke))) { continue }
            if ($MenuItem -and $state.ControlType -ne [Windows.Automation.ControlType]::MenuItem) { continue }
            if ($Invokable -and !$node.TryGetCurrentPattern([Windows.Automation.InvokePattern]::Pattern, [ref]$invoke)) { continue }
            $id = $node.GetRuntimeId() -join ','
            if ($id) { $nodes[$id] = [pscustomobject]@{ id=$id; invoke=$invoke; owner=$hwnd; item=$node } }
        }
    }
    if ($RequireCompletedQuery) {
        return [pscustomobject]@{ completed=$true; control_count=$nodes.Count }
    }
    if ($nodes.Count -eq 1) { $nodes.Values | Select-Object -First 1 }
}

function Save-PrivateCompletedCapture($Session) {
    $capture = [ordered]@{ status='unavailable'; phase='after_save_and_completed_panel_retired'
        kind='exact owned private Aven root; not a chooser or desktop capture' }
    $downloads.private_completed_capture = $capture
    $png = Join-Path $run 'aven-private-title-footer.png'
    try {
        Assert-PrivateDownloadDocument $Session
        if ([PrivateNative]::GetForegroundWindow() -ne $Session.target -or
            ![PrivateNative]::IsWindowVisible($Session.target) -or
            ![PrivateNative]::IsWindowEnabled($Session.target) -or
            ![AvenPinnedInput]::IsDefaultInputDesktop()) { throw 'Exact private capture state unavailable.' }
        if (Test-Path -LiteralPath $png) { throw 'Capture path was not fresh.' }
        $capture.owned_png_path_was_absent = $true
        TitleFooter-Capture -Target $Session.target -Viewport $Session.viewport -Kind 'private'
        $image = $report.title_footer.screenshot
        if (!$image -or !$image.paint_verified) { throw 'Owned private frame paint was not verified.' }
        Assert-PrivateDownloadDocument $Session
        $capture.status = 'exact_owned_private_window_captured'
        $capture.image = $image
    } catch {
        $capture.error_type = $_.Exception.GetBaseException().GetType().Name
        if ($capture.owned_png_path_was_absent -and (Test-Path -LiteralPath $png)) {
            $file = Get-Item -LiteralPath $png -Force
            if (!$file.PSIsContainer -and !$file.LinkType -and
                !($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $file.FullName -ieq $png) {
                $capture.discarded_png_sha256 = (Get-FileHash -LiteralPath $png).Hash
                Remove-Item -LiteralPath $png -Force
                $capture.unverified_png_retired = !(Test-Path -LiteralPath $png)
            }
        }
    }
}

function Read-PrivatePointerWindow([IntPtr]$Handle) {
    $owned = $Handle -ne [IntPtr]::Zero -and [PrivateNative]::Owned($Handle,$process.Id)
    $row = [ordered]@{ hwnd=$Handle.ToInt64(); same_pid=$owned }
    if ($owned) {
        $row.class=[PrivateNative]::ClassName($Handle)
        $row.parent=[PrivateNative]::GetParent($Handle).ToInt64()
        $row.root=[PrivateNative]::GetAncestor($Handle,2).ToInt64()
        $row.root_owner=[PrivateNative]::GetAncestor($Handle,3).ToInt64()
        $row.visible=[PrivateNative]::IsWindowVisible($Handle)
        $row.enabled=[PrivateNative]::IsWindowEnabled($Handle)
    }
    return $row
}

function Read-PrivatePointerElement($Item) {
    if (!$Item -or $Item.Current.ProcessId -ne $process.Id) { return }
    $state=$Item.Current
    $known=$state.Name -cin @('Private download fixture','Private Alpha draft','Downloads','Close Downloads')
    [ordered]@{ id=($Item.GetRuntimeId() -join ','); type=$state.ControlType.ProgrammaticName
        name=$(if ($known) { $state.Name } else { '<other owned control>' })
        hwnd=[long]$state.NativeWindowHandle; focused=$state.HasKeyboardFocus
        enabled=$state.IsEnabled; offscreen=$state.IsOffscreen; bounds=$state.BoundingRectangle }
}

function Add-PrivateLinkPointerSample($Session,[string]$Phase) {
    $witness=$downloads.private_link_pointer
    if (!$witness -or $witness.samples.Count -ge 8) { return }
    $sample=[ordered]@{ phase=$Phase; utc=[DateTime]::UtcNow.ToString('o')
        ticks=[Diagnostics.Stopwatch]::GetTimestamp(); elapsed_ms=$script:privateLinkObservationClock.ElapsedMilliseconds
        token_unchanged=($fixture.Data('/state'+$Session.route+'-document') -ceq $Session.token)
        document_requests=$fixture.Count($Session.route); attachment_requests=$fixture.Count('/attachment-private')
        regular_documents=$fixture.Count('/regular-fixture'); default_desktop=[AvenPinnedInput]::IsDefaultInputDesktop() }
    try {
        $sample.foreground=Read-PrivatePointerWindow ([PrivateNative]::GetForegroundWindow())
        if (![PrivateNative]::Owned($Session.target,$process.Id) -or
            [PrivateNative]::GetWindow($Session.target,4) -ne $main) {
            $sample.status='original_private_owner_unavailable'
            return
        }
        $sample.private=Read-PrivatePointerWindow $Session.target
        $sample.viewport=Read-PrivatePointerWindow $Session.viewport
        $sample.same_selected_viewport=(BrowserChild $Session.target) -eq $Session.viewport
        $sample.frame=[PrivateNative]::PhysicalFrame($Session.target)
        $sample.viewport_frame=[PrivateNative]::PhysicalFrame($Session.viewport)
        $sample.viewport_client=[PrivateNative]::PhysicalClient($Session.viewport)
        $sample.guarded_viewport_bounds=[AvenPinnedInput]::ViewportBounds($Session.target,$process.Id,$Session.viewport)
        $sample.dpi=[PrivateNative]::GetDpiForWindow($Session.target)
        $sample.cursor=[PrivateNative]::PhysicalCursor()
        [uint32]$thread=0; [uint32]$ownerPid=0
        $gui=New-Object -TypeName 'PrivateNative+Gui'
        $sample.gui_read=[PrivateNative]::ReadGui($Session.target,[ref]$thread,[ref]$ownerPid,[ref]$gui)
        if ($sample.gui_read -and $ownerPid -eq $process.Id) {
            $sample.gui=[ordered]@{ thread=$thread; owner=$ownerPid; flags=$gui.flags
                active=(Read-PrivatePointerWindow $gui.active); focus=(Read-PrivatePointerWindow $gui.focus)
                capture=(Read-PrivatePointerWindow $gui.capture); menu=(Read-PrivatePointerWindow $gui.menu)
                move=(Read-PrivatePointerWindow $gui.move) }
        }
        $sample.hit=Read-PrivatePointerWindow ([PrivateNative]::PhysicalHit($witness.x,$witness.y))
        $sample.page_hit=Read-PrivatePointerWindow ([AvenPinnedInput]::PageHit($Session.target,$process.Id,$witness.x,$witness.y))
        $sample.island_hit=Read-PrivatePointerWindow ((Read-FixtureIslandHit $Session.target $witness.x $witness.y))
        $sample.root_hit=[PrivateNative]::ReadRootHit($Session.target,$witness.x,$witness.y)
        $sample.viewport_hit=[PrivateNative]::ReadRootHit($Session.viewport,$witness.x,$witness.y)
        $global=[Windows.Automation.AutomationElement]::FocusedElement
        $sample.global_same_pid=$null -ne $global -and $global.Current.ProcessId -eq $process.Id
        if ($sample.global_same_pid) { $sample.global_focus=Read-PrivatePointerElement $global }
        $sample.edit=Read-PrivatePointerElement (Element $Session.viewport $Session.label -TextInput)
        $link=Read-DownloadLink $Session.target $Session.viewport 'Private download fixture'
        $sample.original_link_visible=[bool]$link
        if ($link) { $sample.link=[ordered]@{ id=$link.id; bounds=$link.bounds; same_id=$link.id -ceq $witness.id } }
        $point=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($witness.x,$witness.y))
        $walker=[Windows.Automation.TreeWalker]::RawViewWalker
        $sample.uia_point=@(for ($index=0; $index -lt 5 -and $point; $index++) {
            if ($point.Current.ProcessId -ne $process.Id) { break }
            Read-PrivatePointerElement $point
            $point=$walker.GetParent($point)
        })
        $sample.status='read_only_owned_private_snapshot'
    } catch { $sample.status='observation_unavailable'; $sample.failure_type=$_.Exception.GetType().Name }
    finally {
        $sample.dom=[ordered]@{}
        foreach ($eventKind in @('geometry','pointerdown','pointerup','click')) {
            $path='/state'+$Session.route+'-pointer-'+$eventKind
            $sample.dom[$eventKind]=[ordered]@{ count=$fixture.Count($path); last=$fixture.Data($path) }
        }
        $witness.samples.Add($sample)
    }
}

function Save-PrivateLinkPointerCapture($Session,[ValidateSet('before','failure')][string]$Phase) {
    $record=[ordered]@{ phase=$Phase; status='unavailable'; utc=[DateTime]::UtcNow.ToString('o')
        kind='Windows Graphics Capture of exact owned private root, no chooser or desktop' }
    $downloads.private_link_pointer.captures.Add($record)
    $outerRun=$run
    $run=Join-Path $outerRun ('private-link-'+$Phase)
    $png=Join-Path $run 'aven-private-title-footer.png'
    $bmp=Join-Path $fixtureProfileRoot 'title-footer-private.bmp'
    $bmpWasAbsent=!(Test-Path -LiteralPath $bmp)
    $hadImage=$report.title_footer.Contains('screenshot')
    $oldImage=$report.title_footer.screenshot
    try {
        Assert-PrivateDownloadDocument $Session
        if ([PrivateNative]::GetForegroundWindow() -ne $Session.target -or
            ![PrivateNative]::IsWindowVisible($Session.target) -or ![PrivateNative]::IsWindowEnabled($Session.target) -or
            ![AvenPinnedInput]::IsDefaultInputDesktop() -or (Test-Path -LiteralPath $run) -or
            !$bmpWasAbsent) { throw 'Exact private capture admission unavailable.' }
        New-Item -ItemType Directory -Path $run | Out-Null
        $record.fresh_owned_paths=$true
        TitleFooter-Capture -Target $Session.target -Viewport $Session.viewport -Kind 'private'
        Assert-PrivateDownloadDocument $Session
        $image=$report.title_footer.screenshot
        if (!$image -or !$image.paint_verified) { throw 'Exact live private frame was not verified.' }
        $record.image=$image
        $record.image.artifact='private-link-'+$Phase+'/'+$image.artifact
        $record.status='exact_owned_private_window_captured'
    } catch {
        $record.failure_type=$_.Exception.GetType().Name
        if ($record.fresh_owned_paths -and (Test-Path -LiteralPath $png)) {
            $file=Get-Item -LiteralPath $png -Force
            if (!$file.PSIsContainer -and !$file.LinkType -and
                !($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $file.FullName -ieq $png) {
                $record.discarded_png_sha256=(Get-FileHash -LiteralPath $png).Hash
                Remove-Item -LiteralPath $png -Force
                $record.unverified_png_retired=!(Test-Path -LiteralPath $png)
            }
        }
    } finally {
        if ($bmpWasAbsent -and (Test-Path -LiteralPath $bmp)) {
            $file=Get-Item -LiteralPath $bmp -Force
            if (!$file.PSIsContainer -and !$file.LinkType -and
                !($file.Attributes -band [IO.FileAttributes]::ReparsePoint) -and $file.FullName -ieq $bmp) {
                $record.owned_bmp_sha256=(Get-FileHash -LiteralPath $bmp).Hash
                Remove-Item -LiteralPath $bmp -Force
                $record.owned_bmp_retired=!(Test-Path -LiteralPath $bmp)
            }
        }
        if ($hadImage) { $report.title_footer.screenshot=$oldImage }
        else { $report.title_footer.Remove('screenshot') }
    }
}

function Start-PrivateLinkPointerObservation($Session,$Link,[int]$X,[int]$Y) {
    $downloads.private_link_pointer=[ordered]@{ token=$Session.token; route=$Session.route
        id=$Link.id; original_bounds=$Link.bounds; x=$X; y=$Y
        single_dispatch_implementation_unchanged=$true; point_selection_corrected=$true; wait_sample=0
        captures=[Collections.Generic.List[object]]::new(); samples=[Collections.Generic.List[object]]::new() }
    $script:privateLinkObservationClock=[Diagnostics.Stopwatch]::StartNew()
    Add-PrivateLinkPointerSample $Session 'before_original_final_input_guards'
}

function Observe-PrivateLinkPointerWait($Session) {
    $witness=$downloads.private_link_pointer
    $thresholds=@(250,1000,3000,7000,14000)
    if ($witness -and $witness.wait_sample -lt $thresholds.Count -and
        $script:privateLinkObservationClock.ElapsedMilliseconds -ge $thresholds[$witness.wait_sample]) {
        $witness.wait_sample++
        Add-PrivateLinkPointerSample $Session 'original_attachment_wait'
    }
}

function Read-PrivateDownloadClickablePoint($Session,$Link,[string]$Role) {
    $raw=$fixture.Data('/state'+$Session.route+'-pointer-geometry')
    $downloads.private_point_probe=[ordered]@{ role=$Role; link_id=$Link.id; geometry=$raw
        stage='exact_geometry_read'; no_input_from_this_probe=$true }
    $probe=$downloads.private_point_probe
    if (!$raw -or $raw.Length -gt 8192) { return }
    $geometry=$raw | ConvertFrom-Json
    if ($geometry.token -cne $Session.token -or $Role -cnotin @('attachment','attachmentSlow','attachmentPng','attachmentAudio') -or
        $geometry.dpr -le 0 -or $geometry.dpr -gt 4 -or
        [Math]::Abs($geometry.dpr-([PrivateNative]::GetDpiForWindow($Session.target)/96.0)) -gt 0.01) { return }
    $candidate=$geometry.links.$Role
    $probe.candidate_role=$candidate.role; $probe.candidate_point_present=$null -ne $candidate.point
    $probe.stage='exact_fragment_candidate'
    if (!$candidate -or $candidate.role -cne $Role -or !$candidate.point -or
        $candidate.rects.Count -gt 8 -or $candidate.rects.Count -lt 1) { return }
    $cx=[double]$candidate.point.x; $cy=[double]$candidate.point.y
    if ([double]::IsNaN($cx) -or [double]::IsInfinity($cx) -or
        [double]::IsNaN($cy) -or [double]::IsInfinity($cy) -or
        $cx -le 0 -or $cy -le 0 -or $cx -ge $geometry.innerWidth -or $cy -ge $geometry.innerHeight) { return }
    $fragments=@($candidate.rects | Where-Object {
        $_.width -ge 8 -and $_.height -ge 8 -and
            [Math]::Abs(($_.x+$_.width/2)-$cx) -lt 0.01 -and
            [Math]::Abs(($_.y+$_.height/2)-$cy) -lt 0.01
    })
    if ($fragments.Count -ne 1) { return }
    $client=[PrivateNative]::PhysicalClient($Session.viewport)
    $probe.native_client=$client; $probe.stage='native_client_mapping'
    if ($client.IsEmpty -or (BrowserChild $Session.target) -ne $Session.viewport -or
        [Math]::Abs($client.Width-$geometry.innerWidth*$geometry.dpr) -gt 2 -or
        [Math]::Abs($client.Height-$geometry.innerHeight*$geometry.dpr) -gt 2) { return }
    $x=[int][Math]::Floor($client.Left+$cx*$geometry.dpr)
    $y=[int][Math]::Floor($client.Top+$cy*$geometry.dpr)
    if (!$client.Contains($x,$y) -or !$Link.bounds.Contains([double]$x,[double]$y)) { return }
    $probe.point=[ordered]@{ x=$x; y=$y }; $probe.stage='uia_semantic_point'
    $point=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($x,$y))
    $walker=[Windows.Automation.TreeWalker]::RawViewWalker
    $matched=$false
    for ($index=0; $index -lt 5 -and $point; $index++) {
        if ($point.Current.ProcessId -ne $process.Id -or $point.Current.IsOffscreen -or !$point.Current.IsEnabled) { return }
        if (($point.GetRuntimeId() -join ',') -ceq $Link.id -and
            $point.Current.ControlType -eq [Windows.Automation.ControlType]::Hyperlink) { $matched=$true; break }
        if ($point.Current.ControlType -in @([Windows.Automation.ControlType]::Button,[Windows.Automation.ControlType]::Edit,
                [Windows.Automation.ControlType]::Hyperlink)) { return }
        $point=$walker.GetParent($point)
    }
    if (!$matched -or $fixture.Data('/state'+$Session.route+'-pointer-geometry') -cne $raw) { return }
    $probe.stage='exact_point_admitted'
    [pscustomobject]@{ x=$x; y=$y; role=$Role; token=$Session.token; client_x=$cx; client_y=$cy
        dpr=$geometry.dpr; native_client=$client; fragment=$fragments[0]; geometry=$raw
        method='exact anchor getClientRects center with elementFromPoint and UIA identity' }
}

function Test-PrivateDownloadPointerTarget($Session,[string]$Role) {
    $action = $downloads.private_pointer_action
    if (!$action -or !$action.sent -or !$action.pointer_events_before -or
        $action.viewport -ne $Session.viewport.ToInt64() -or
        $action.clickable_point.token -cne $Session.token -or $action.clickable_point.role -cne $Role) { return $false }
    foreach ($eventKind in @('pointerdown','pointerup','click')) {
        if (!$action.pointer_events_before.Contains($eventKind)) { return $false }
        $path='/state'+$Session.route+'-pointer-'+$eventKind
        $text=$fixture.Data($path)
        if ($fixture.Count($path) -ne ($action.pointer_events_before[$eventKind]+1) -or !$text) { return $false }
        $row=$text | ConvertFrom-Json
        if ($row.token -cne $Session.token -or $row.type -cne $eventKind -or $row.trusted -ne $true -or $row.target -cne $Role) {
            return $false
        }
    }
    return $true
}

function Invoke-PrivateRecentTabsControls([IntPtr]$Target,$Source,[int]$SourceCount,$Other,[int]$OtherCount) {
    $proof=[ordered]@{status='checking';observations=[Collections.Generic.List[object]]::new()};$report.private_recent_tabs=$proof
    $null=Browser-Identity
    $code='import json,runpy,sys;m=runpy.run_path(sys.argv[1]);print(json.dumps({"core":m["cross_owner_core_pair"](sys.argv[2],sys.argv[3],recent_tabs=True),"ui":m["cross_owner_core_pair"](sys.argv[4],sys.argv[5],recent_ui=True)}))'
    $cap=@(& $Python -I -B -c $code (Join-Path $PSScriptRoot 'pinned_child_fixture.py') (Join-Path $stage 'AvenCoreDesktopBridge.dll') $report.stage_before.binaries.'AvenCoreDesktopBridge.dll' (Join-Path $stage 'AvenWinUI.dll') $report.stage_before.binaries.'AvenWinUI.dll')
    if($LASTEXITCODE -ne 0 -or $cap.Count -ne 1){throw 'The private Recent file-only capability check failed.'}
    $proof.capability=$cap[0]|ConvertFrom-Json
    if(!$proof.capability.core.complete -or !$proof.capability.ui.complete) {
        if(@($proof.capability.core.missing).Count+@($proof.capability.ui.missing).Count -le 0){throw 'Private Recent refusal is not an explicit missing optional capability.'}
        $proof.status='unavailable_missing_optional_scoped_recent_capability';return
    }
    function Read-PrivateRecentPanel {
        if(!(OwnsForeground $Target) -or ![AvenPinnedInput]::IsDefaultInputDesktop()){return}
        $lists=@{}
        foreach($window in @($Target)+@([PrivateNative]::OwnedWindows($process.Id)|Where-Object {
            [PrivateNative]::GetWindow($_,4) -eq $Target -and [PrivateNative]::IsWindowVisible($_) -and
            [PrivateNative]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'})) {
            $root=[Windows.Automation.AutomationElement]::FromHandle($window)
            $query=[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::NameProperty,'Recent Tabs choices')
            foreach($list in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$query)) {
                if($list.Current.ProcessId -eq $process.Id -and !$list.Current.IsOffscreen){$lists[$list.GetRuntimeId()-join ',']=$list}
            }
        }
        if($lists.Count -ne 1){return}
        $list=@($lists.Values)[0]
        $buttons=@($list.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.PropertyCondition]::new([Windows.Automation.AutomationElement]::ControlTypeProperty,[Windows.Automation.ControlType]::Button))|Where-Object {$_.Current.ProcessId -eq $process.Id -and !$_.Current.IsOffscreen})
        if($buttons.Count -ne 2 -or @($buttons|Where-Object {$_.Current.Name -notin @($Source.title+', Private Browsing',$Other.title+', Private Browsing')}).Count){return}
        $selected=@($buttons|Where-Object {$_.Current.ItemStatus -ceq 'Selected'})
        $focus=[Windows.Automation.AutomationElement]::FocusedElement;$front=[PrivateNative]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($front)
        if($selected.Count -ne 1 -or !$focus -or !$focus.Current.HasKeyboardFocus -or $focus.Current.ProcessId -ne $process.Id -or
            ($focus.GetRuntimeId()-join ',') -cne ($selected[0].GetRuntimeId()-join ',') -or ![PrivateNative]::Owned($native,$process.Id)){return}
        [pscustomobject]@{names=@($buttons|ForEach-Object {$_.Current.Name});selected=$selected[0].Current.Name;front=$front;native=$native}
    }
    $page=Focus-PrivateLoadingDraft -Target $Target -Route $Source -Requests $SourceCount
    Send-OwnedKeys $Target 't'
    $original=Wait-Result 'the trusted retained private draft before Recent' {$p=Read-PrivateLoadingDocument -Target $Target -Route $Source -Requests $SourceCount;if($p -and $p.value -ceq 't'){$p}}
    $regularDigest=(Get-FileHash -LiteralPath $workspace).Hash
    foreach($finish in @('cancel','release')) {
        try {
            $entryFocus=[AvenPinnedInput]::FocusedWindow($Target)
            if([PrivateNative]::GetParent($entryFocus) -ne $original.viewport -or
                [PrivateNative]::ClassName($entryFocus) -cne 'Chrome_RenderWidgetHostHWND'){throw 'Private Recent entry lost its exact renderer focus.'}
            [AvenPinnedInput]::BeginRecentTabs($Target,$process.Id,$entryFocus,$false,[Func[bool]]{(Read-PrivateLoadingDocument -Target $Target -Route $Source -Requests $SourceCount).id -ceq $original.id -and (OwnsForeground $Target)})
            $first=Wait-Result 'two private-only Recent choices with owned native/AX focus' {Read-PrivateRecentPanel}
            [AvenPinnedInput]::AdvanceRecentTabs($Target,$process.Id,$first.front,$first.native,$true,[Func[bool]]{[bool](Read-PrivateRecentPanel)})
            $back=Wait-Result 'private reverse highlights the same source without selecting another document' {$p=Read-PrivateRecentPanel;if($p -and $p.selected -ceq ($Source.title+', Private Browsing')){$p}}
            if(($first.names -join '|') -cne ($back.names -join '|') -or (Get-FileHash -LiteralPath $workspace).Hash -cne $regularDigest){throw 'Private Recent reordered held choices or wrote regular state.'}
            if($finish -ceq 'cancel'){[AvenPinnedInput]::CancelRecentTabs($Target,$process.Id,$back.front,$back.native,[Func[bool]]{[bool](Read-PrivateRecentPanel)})}
        } finally {[AvenPinnedInput]::ReleaseRecentTabsControl()}
        $after=Wait-Result 'private Recent returns to the exact retained document, Edit and trusted draft' {
            $p=Read-PrivateLoadingDocument -Target $Target -Route $Source -Requests $SourceCount
            $native=[AvenPinnedInput]::FocusedWindow($Target);$focused=[Windows.Automation.AutomationElement]::FocusedElement
            if($p -and $focused -and $focused.Current.ProcessId -eq $process.Id -and $focused.Current.HasKeyboardFocus -and
                $p.token -ceq $original.token -and $p.id -ceq $original.id -and $p.value -ceq 't' -and
                [PrivateNative]::GetParent($native) -eq $original.viewport -and
                [PrivateNative]::ClassName($native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                $p.edit.Current.HasKeyboardFocus -and ($focused.GetRuntimeId()-join ',') -ceq $original.id -and
                !(Read-PrivateRecentPanel)){$p}
        }
        if($fixture.Count($Source.path) -ne $SourceCount -or $fixture.Count($Other.path) -ne $OtherCount -or
            (Get-FileHash -LiteralPath $workspace).Hash -cne $regularDigest){throw 'Private Recent fetched a retained page or changed regular Workspace bytes.'}
        $proof.observations.Add(@{finish=$finish;token=$after.token;edit_id=$after.id;private_choices_only=$true;regular_bytes_unchanged=$true})
    }
    Send-OwnedKeys $Target '^a{BACKSPACE}'
    Wait-Result 'private Recent disposable draft is cleared before the existing close phase' {$p=Read-PrivateLoadingDocument -Target $Target -Route $Source -Requests $SourceCount;$p -and $p.token -ceq $original.token -and $p.value -ceq ''}|Out-Null
    $proof.status='browser_private_held_reverse_escape_and_release_same_document_verified'
}
