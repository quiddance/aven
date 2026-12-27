# Check the integrated caption in a disposable pinned Windows Settings window.
# The calling fixture supplies the verified browser, owned window and inputs.
function Test-PinnedSettingsHeader {
    param([int]$BrowserPid, [IntPtr]$Primary, [IntPtr]$Settings)

    if (!$BrowserPid -or !$Primary -or !$Settings -or
        [AvenPinnedInput]::Owner($Settings) -ne $BrowserPid -or
        [AvenPinnedInput]::Owner($Primary) -ne $BrowserPid -or
        [AvenPinnedInput]::ModalOwner($Settings) -ne $Primary -or
        [AvenPinnedInput]::GetForegroundWindow() -ne $Settings) {
        throw 'The disposable Settings window lost ownership or focus.'
    }

    $window = [Windows.Automation.AutomationElement]::FromHandle($Settings)
    $all = $window.FindAll(
        [Windows.Automation.TreeScope]::Descendants,
        [Windows.Automation.Condition]::TrueCondition)
    function Get-HeaderControl($role, $name, $id = '') {
        $found = @($all | Where-Object {
            $_.Current.ProcessId -eq $BrowserPid -and !$_.Current.IsOffscreen -and
                $_.Current.ControlType.ProgrammaticName -ceq ('ControlType.' + $role) -and
                (!$name -or $_.Current.Name -ceq $name) -and (!$id -or $_.Current.AutomationId -ceq $id)
        })
        if ($found.Count -ne 1 -or $found[0].Current.BoundingRectangle.IsEmpty) {
            throw "Expected one visible $role for $name $id."
        }
        $found[0].Current.BoundingRectangle
    }

    $back = Get-HeaderControl Button Back
    $label = Get-HeaderControl Text Settings
    $search = Get-HeaderControl Edit 'Find a setting'
    $minimize = Get-HeaderControl -role Button -name '' -id Minimize
    $close = Get-HeaderControl -role Button -name '' -id Close
    $heading = Get-HeaderControl -role Text -name '' -id SettingsSectionTitle
    $middle = @($all | Where-Object {
        $_.Current.ProcessId -eq $BrowserPid -and !$_.Current.IsOffscreen -and
            $_.Current.ControlType -eq [Windows.Automation.ControlType]::Button -and
            $_.Current.AutomationId -in @('Maximize', 'Restore')
    })
    if ($middle.Count -ne 1) { throw 'Missing maximize or restore button.' }
    foreach ($button in @($minimize, $middle[0].Current.BoundingRectangle, $close)) {
        if ($button.IsEmpty -or $button.Height -gt $search.Height + 1 -or
            [Math]::Abs($button.Top - $close.Top) -gt 1) {
            throw 'Settings caption buttons must stay compact and aligned at the top.'
        }
    }
    if ($back.Right -gt $label.Left -or $label.Right -gt $search.Left -or
        $search.Right -gt $minimize.Left -or $minimize.Right -gt $close.Left -or
        $heading.Top -lt $close.Bottom -or $heading.Top -lt $search.Bottom) {
        throw 'Settings controls overlap or the heading intrudes into the caption.'
    }
    foreach ($rect in @($back, $label, $search, $minimize)) {
        if ($rect.Bottom -le $close.Top -or $rect.Top -ge $close.Bottom) {
            throw 'Settings has an extra title row.'
        }
    }
    $duplicates = @($all | Where-Object {
        $_.Current.ControlType -eq [Windows.Automation.ControlType]::Text -and
            $_.Current.Name -ceq 'Aven Settings' -and !$_.Current.IsOffscreen
    })
    if ($duplicates.Count) { throw 'Found a duplicate Settings heading.' }
}

# The fixture supplies the held-pointer gesture for its isolated browser.
function Test-PinnedSettingsDrag {
    param(
        [int]$BrowserPid,
        [IntPtr]$Primary,
        [IntPtr]$Settings,
        [ValidateSet('label', 'gap', 'right', 'lower')][string]$Area,
        [scriptblock]$Drag
    )

    Test-PinnedSettingsHeader -BrowserPid $BrowserPid -Primary $Primary -Settings $Settings
    $window = [Windows.Automation.AutomationElement]::FromHandle($Settings)
    $before = $window.Current.BoundingRectangle
    $motion = & $Drag $Area
    $after = $window.Current.BoundingRectangle
    if ([AvenPinnedInput]::Owner($Settings) -ne $BrowserPid -or
        [AvenPinnedInput]::ModalOwner($Settings) -ne $Primary -or
        !$motion.moving -or !$motion.expected -or
        [Math]::Abs($after.Left - $before.Left - $motion.expected) -gt 1 -or
        $after.Size -ne $before.Size) {
        throw "Dragging the Settings header at $Area failed to move the same window intact."
    }
}
