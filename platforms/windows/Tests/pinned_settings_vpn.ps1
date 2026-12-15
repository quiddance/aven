# Run in an owned, disposable Settings fixture with Advanced expanded and
# the window short enough to require scrolling. Pass the actual UIA controls.
function Test-PinnedVPNEditorScroll {
    param(
        [int]$BrowserPid,
        [IntPtr]$Settings,
        $NameField,
        $LastSwitch,
        [array]$Actions
    )

    function Confirm-EditorOwner {
        if (!$BrowserPid -or !$Settings -or
            [AvenPinnedInput]::Owner($Settings) -ne $BrowserPid -or
            [AvenPinnedInput]::GetForegroundWindow() -ne $Settings) {
            throw 'The disposable Settings window lost ownership or focus.'
        }
    }

    Confirm-EditorOwner
    $walker = [Windows.Automation.TreeWalker]::RawViewWalker
    $scroll = $null
    $node = $LastSwitch
    while ($node -and $node.Current.ProcessId -eq $BrowserPid) {
        if ($node.Current.NativeWindowHandle -eq $Settings.ToInt64()) { break }
        $pattern = $null
        if ($node.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern, [ref]$pattern) -and
            $pattern.Current.VerticallyScrollable) {
            $scroll = $pattern
        }
        $node = $walker.GetParent($node)
    }
    if (!$node -or $node.Current.NativeWindowHandle -ne $Settings.ToInt64() -or !$scroll) {
        throw 'The last VPN switch has no scrollable ancestor in this Settings window.'
    }
    $bounds = @($Actions | ForEach-Object { $_.Current.BoundingRectangle })
    if ($bounds.Count -lt 2) { throw 'Expected the editor footer actions.' }
    foreach ($percent in @(0, 100, 0)) {
        Confirm-EditorOwner
        $field = if ($percent -eq 0) { $NameField } else { $LastSwitch }
        $scroll.SetScrollPercent(-1, $percent)
        $limit = [DateTime]::UtcNow.AddSeconds(3)
        do {
            Start-Sleep -Milliseconds 150
            # WinUI can reserve a small inset for keyboard focus at the ends.
            $reached = [Math]::Abs($scroll.Current.VerticalScrollPercent - $percent) -lt 2 -and
                !$field.Current.IsOffscreen -and !$field.Current.BoundingRectangle.IsEmpty
        } until ($reached -or [DateTime]::UtcNow -ge $limit)
        if (!$reached) { throw "VPN form did not expose $($field.Current.Name) at $percent percent (offset $($scroll.Current.VerticalScrollPercent))." }

        $rect = $field.Current.BoundingRectangle
        if ($field.Current.ProcessId -ne $BrowserPid -or $field.Current.IsOffscreen -or
            $rect.IsEmpty -or $rect.Height -le 0) {
            throw "VPN field is hidden at $percent percent."
        }
        for ($i = 0; $i -lt $Actions.Count; ++$i) {
            $action = $Actions[$i].Current
            if ($action.ProcessId -ne $BrowserPid -or $action.IsOffscreen -or
                !$bounds[$i].Equals($action.BoundingRectangle) -or
                $rect.Bottom -gt $action.BoundingRectangle.Top) {
                throw 'The VPN footer moved, disappeared or overlapped the form.'
            }
        }
    }
}
