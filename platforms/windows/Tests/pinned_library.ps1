# Dot-sourced only by the direct versioned -PinnedCase Library entry, reusing its native guards and cleanup.
function Test-MediaExplorer($Original, [string]$FixtureRoot, [switch]$PrivateWindow) {
    $marker=Join-Path $FixtureRoot '.aven-media-fixture'
    Feature-Require (([IO.File]::ReadAllText($marker)) -ceq "aven-owned-media-fixture`n") 'Media test requires the exact owned synthetic provider marker.'
    $media=[ordered]@{private=[bool]$PrivateWindow;synthetic_provider=$true;global_clipboard_written=$false;bounds=[Collections.Generic.List[object]]::new();checks=[Collections.Generic.List[string]]::new()}
    $report.media_explorer=$media
    $initialBounds=[AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)
    $media.pre_entry=[ordered]@{initial_bounds=@($initialBounds.X,$initialBounds.Y,$initialBounds.Width,$initialBounds.Height);samples=[Collections.Generic.List[object]]::new()}
    $null=Wait-For 'previous Media presentation fully retired before entry' {if(!(Feature-One 'Search Media & Clipboard' $featureEdit)){$true}}
    Feature-Click $Original.field $Original.viewport
    $focus=Wait-For 'exact owned page focus before Media shortcut' {$f=Feature-Focus;if($f -and $f.id -ceq $Original.id){$f}}
    $stableEntry=[ordered]@{bounds=$null;clock=[Diagnostics.Stopwatch]::StartNew()}
    $before=Wait-For 'stable closed Media viewport and exact page focus before entry' {
        $entryBounds=[AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)
        $entryFocus=Feature-Focus
        $entryMedia=[bool](Feature-One 'Search Media & Clipboard' $featureEdit)
        $media.pre_entry.samples.Add([ordered]@{bounds=@($entryBounds.X,$entryBounds.Y,$entryBounds.Width,$entryBounds.Height);focus_id=if($entryFocus){$entryFocus.id}else{''};media_present=$entryMedia;stable_ms=$stableEntry.clock.ElapsedMilliseconds})
        if($entryMedia -or !$entryFocus -or $entryFocus.id -cne $Original.id) {
            $stableEntry.bounds=$null;$stableEntry.clock.Restart();return
        }
        if(!$stableEntry.bounds -or !$entryBounds.Equals($stableEntry.bounds)) {
            $stableEntry.bounds=$entryBounds;$stableEntry.clock.Restart();return
        }
        if($stableEntry.clock.ElapsedMilliseconds -ge 100){$entryBounds}
    }
    $focus=Feature-Focus
    Feature-Require ($focus -and $focus.id -ceq $Original.id) 'The exact page focus changed after the entry baseline.'
    $draftNative=$focus.native
    Feature-Require ($focus.front -eq $featureOwner -and [AvenPinnedInput]::GetParent($draftNative) -eq $Original.viewport -and
        [AvenPinnedInput]::ClassName($draftNative) -ceq 'Chrome_RenderWidgetHostHWND') 'The draft must own the native renderer before entry.'
    function Media-VerifyDraft([string]$Suffix) {
        $null=Feature-Retained $Original
        $null=Wait-For 'the original draft and its native renderer both own keyboard focus' {
            $current=Feature-Focus
            if($current -and $current.front -eq $featureOwner -and $current.id -ceq $Original.id -and
                $current.native -eq $draftNative -and [AvenPinnedInput]::GetParent($current.native) -eq $Original.viewport){$true}
        }
        Feature-Type $Original.field ($Original.value+$Suffix) -Replace
        Feature-Type $Original.field $Original.value -Replace
        $null=Feature-Retained $Original
    }
    $media.pre_entry.accepted_bounds=@($before.X,$before.Y,$before.Width,$before.Height)
    $media.pre_entry.focus_id=$focus.id
    # The thin runner adds only this fixed chord to the existing guarded input class.
    [AvenPinnedInput]::PressControlShiftM($focus.front,$featurePid,$focus.native)
    $clock=[Diagnostics.Stopwatch]::StartNew()
    do {
        $bounds=[AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)
        $media.bounds.Add([ordered]@{phase='open';ms=$clock.ElapsedMilliseconds;x=$bounds.X;width=$bounds.Width})
        Start-Sleep -Milliseconds 15
    } while($clock.ElapsedMilliseconds -lt 600)
    $opening=@($media.bounds|Where-Object {$_['phase'] -ceq 'open'})
    foreach($axis in @('x','width')) {
        $start=if($axis -ceq 'x'){$before.X}else{$before.Width}
        $direction=[Math]::Sign($opening[-1][$axis]-$start)
        $previous=$start
        foreach($sample in $opening) {
            if($direction -ne 0){Feature-Require (($sample[$axis]-$previous)*$direction -ge -1) 'Media entry jumped to its target and reversed before the live width animation.'}
            $previous=$sample[$axis]
        }
    }
    $media.entry_no_reversal=$true
    $search=Wait-For 'Media shared native search editor' {Feature-One 'Search Media & Clipboard' $featureEdit}
    $searchId=$search.GetRuntimeId()-join ','
    $null=Feature-Retained $Original
    Feature-Require ([AvenPinnedInput]::IsWindowEnabled($Original.viewport)) 'Media disabled the live Chromium viewport.'
    foreach($name in @('media-image.png','media-audio.wav','media-video.mp4')) {
        $null=Wait-For ('synthetic Media tile '+$name) {Feature-One ('Preview '+$name) $featureButton}
    }
    $media.checks.Add('synthetic-Pictures-Music-Videos-and-live-retained-page')
    $range=Feature-One 'Media Panel Width' ([Windows.Automation.ControlType]::Slider)
    Feature-Require ([bool]$range) 'Media range handle is missing.'
    $rangePattern=$range.GetCurrentPattern([Windows.Automation.RangeValuePattern]::Pattern)
    Feature-Require ($rangePattern.Current.Minimum -eq 280 -and $rangePattern.Current.Maximum -eq 560 -and $rangePattern.Current.SmallChange -eq 20) 'Media width range/step differs from its requested contract.'
    $handle=$range.Current.BoundingRectangle
    $x=[int]($handle.Left+$handle.Width/2);$y=[int]($handle.Top+$handle.Height/2)
    $island=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$x,$y)
    $media.resize_before=[ordered]@{range_value=$rangePattern.Current.Value;handle=@($handle.X,$handle.Y,$handle.Width,$handle.Height);viewport=@($before.X,$before.Y,$before.Width,$before.Height);point=@($x,$y);island=$island.ToInt64();hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y).ToInt64();hit_class=[AvenPinnedInput]::ClassName([AvenPinnedInput]::PhysicalHitWindow($x,$y));gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)}
    [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$x,$y,$false)
    try {
        [AvenPinnedInput]::BeginSidebarDrag($featureOwner,$featurePid,$island,$x,$y)
        $media.resize_press_samples=[Collections.Generic.List[object]]::new()
        $pressClock=[Diagnostics.Stopwatch]::StartNew()
        do {
            $ownerGui=[AvenPinnedInput]::ProbeGuiState($featureOwner)
            $islandGui=[AvenPinnedInput]::ProbeGuiState($island)
            $media.resize_press_samples.Add([ordered]@{ms=$pressClock.ElapsedMilliseconds;owner_gui=$ownerGui;island_gui=$islandGui;range_value=$rangePattern.Current.Value})
            $captured=($ownerGui.Length -eq 7 -and $ownerGui[4] -ne 0) -or ($islandGui.Length -eq 7 -and $islandGui[4] -ne 0)
            if(-not $captured){Start-Sleep -Milliseconds 10}
        } while(-not $captured -and $pressClock.ElapsedMilliseconds -lt 250)
        $media.resize_pressed_gui=$ownerGui
        foreach($delta in @(12,24,36,48,60)) {
            [AvenPinnedInput]::MoveMediaDividerPointer($featureOwner,$featurePid,($x+$delta),$y)
            Start-Sleep -Milliseconds 30
            $bounds=[AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)
            $handleNow=$range.Current.BoundingRectangle
            $hit=[AvenPinnedInput]::PhysicalHitWindow(($x+$delta),$y)
            $media.bounds.Add([ordered]@{phase='held-resize';delta=$delta;x=$bounds.X;width=$bounds.Width;range_value=$rangePattern.Current.Value;handle=@($handleNow.X,$handleNow.Y,$handleNow.Width,$handleNow.Height);point=@(($x+$delta),$y);hit=$hit.ToInt64();hit_class=[AvenPinnedInput]::ClassName($hit);island=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,($x+$delta),$y).ToInt64();page=[AvenPinnedInput]::PageHit($featureOwner,$featurePid,($x+$delta),$y).ToInt64();gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)})
        }
    } finally {[AvenPinnedInput]::ReleaseSidebarDrag()}
    Feature-Require (@($media.bounds|Where-Object {$_['phase'] -ceq 'held-resize'}|ForEach-Object {$_['width']}|Select-Object -Unique).Count -ge 3) 'Media page bounds did not update continuously while the resize pointer was held.'
    $rangePattern.SetValue(420)
    $null=Feature-Retained $Original
    $media.checks.Add('continuous-held-divider-resize-and-native-20-unit-range')
    Feature-Click (Feature-One 'Preview media-image.png' $featureButton)
    $close=Wait-For 'owned Media preview close action' {Feature-One 'Close Media Preview' $featureButton}
    $null=Wait-For 'decoded Media image' {Feature-One 'Media Preview' ([Windows.Automation.ControlType]::Image)}
    $previewStable=[ordered]@{bounds=$null;clock=[Diagnostics.Stopwatch]::StartNew()}
    $media.preview_baseline_samples=[Collections.Generic.List[object]]::new()
    $closeId=$close.GetRuntimeId()-join ','
    $close=Wait-For 'same decoded preview Close bounds settled before owner layout checks' {
        $candidate=Feature-One 'Close Media Preview' $featureButton
        if(!$candidate -or ($candidate.GetRuntimeId()-join ',') -cne $closeId){return}
        $candidateBounds=$candidate.Current.BoundingRectangle
        $media.preview_baseline_samples.Add([ordered]@{close_bounds=@($candidateBounds.X,$candidateBounds.Y,$candidateBounds.Width,$candidateBounds.Height);stable_ms=$previewStable.clock.ElapsedMilliseconds})
        if(!$previewStable.bounds -or !$candidateBounds.Equals($previewStable.bounds)) {
            $previewStable.bounds=$candidateBounds;$previewStable.clock.Restart();return
        }
        if($previewStable.clock.ElapsedMilliseconds -ge 100){$candidate}
    }
    $ownerElement=[Windows.Automation.AutomationElement]::FromHandle($featureOwner)
    $transform=$ownerElement.GetCurrentPattern([Windows.Automation.TransformPattern]::Pattern)
    Feature-Require ($transform.Current.CanResize -and $transform.Current.CanMove) 'Owned Media preview fixture needs its native movable/resizable window.'
    $originalFrame=[PrivateNative]::PhysicalFrame($featureOwner)
    $originalClient=[PrivateNative]::PhysicalClient($featureOwner)
    $originalClose=$close.Current.BoundingRectangle
    $closeId=$close.GetRuntimeId()-join ','
    $dimmers=@([AvenPinnedInput]::NormalOwnedWindows($featurePid)|Where-Object {
        [AvenPinnedInput]::ClassName($_) -ceq 'AvenCommandScrim' -and [AvenPinnedInput]::IsWindowVisible($_) -and [AvenPinnedInput]::ModalOwner($_) -eq $featureOwner
    })
    Feature-Require ($dimmers.Count -eq 1) 'Preview needs one exact owned native dimmer.'
    $dimmer=$dimmers[0];$originalDimmer=[PrivateNative]::PhysicalFrame($dimmer)
    $scale=[AvenPinnedInput]::GetDpiForWindow($featureOwner)/96.0
    $targetWidth=[Math]::Max(560*$scale,$originalFrame.Width-80*$scale)
    $targetHeight=[Math]::Max(520*$scale,$originalFrame.Height-20*$scale)
    Feature-Require ($targetWidth -ne $originalFrame.Width -or $targetHeight -ne $originalFrame.Height) 'Preview resize fixture needs room above the minimum size.'
    try {
        $transform.Resize($targetWidth,$targetHeight)
        $resized=Wait-For 'open preview follows the resized owner without reopening' {
            $client=[PrivateNative]::PhysicalClient($featureOwner)
            $current=Feature-One 'Close Media Preview' $featureButton
            if($current -and ($current.GetRuntimeId()-join ',') -ceq $closeId) {
                $bounds=$current.Current.BoundingRectangle
                $dim=[PrivateNative]::PhysicalFrame($dimmer)
                $expectedX=$originalClose.Left-$originalClient.Left+0.125*($client.Width-$originalClient.Width)
                $expectedY=$originalClose.Top-$originalClient.Top+0.025*($client.Height-$originalClient.Height)
                if([Math]::Abs($bounds.Left-$client.Left-$expectedX) -le 3*$scale -and [Math]::Abs($bounds.Top-$client.Top-$expectedY) -le 3*$scale -and
                    [Math]::Abs($dim.Width-$originalDimmer.Width-($client.Width-$originalClient.Width)) -le 2 -and
                    [Math]::Abs($dim.Height-$originalDimmer.Height-($client.Height-$originalClient.Height)) -le 2) {
                    [pscustomobject]@{client=$client;close=$bounds;dimmer=$dim;frame=[PrivateNative]::PhysicalFrame($featureOwner)}
                }
            }
        }
        $work=[AvenPinnedInput]::WorkArea($featureOwner)
        $delta=[Math]::Min(12*$scale,$work.Right-$resized.frame.Right)
        Feature-Require ($delta -gt 0) 'Preview move fixture needs an owned in-work-area path.'
        $transform.Move(($resized.frame.Left+$delta),$resized.frame.Top)
        $moved=Wait-For 'open preview and scrim follow owner movement' {
            $frame=[PrivateNative]::PhysicalFrame($featureOwner)
            $current=Feature-One 'Close Media Preview' $featureButton
            if($current -and ($current.GetRuntimeId()-join ',') -ceq $closeId) {
                $bounds=$current.Current.BoundingRectangle
                $dim=[PrivateNative]::PhysicalFrame($dimmer)
                if([Math]::Abs($frame.Left-$resized.frame.Left-$delta) -le 1 -and [Math]::Abs($bounds.Left-$resized.close.Left-$delta) -le 2 -and
                    [Math]::Abs($dim.Left-$resized.dimmer.Left-$delta) -le 2) {
                    [pscustomobject]@{frame=$frame;close=$bounds}
                }
            }
        }
        $media.preview_owner_layout=[ordered]@{same_close_id=$closeId;resized_width=$resized.client.Width;resized_height=$resized.client.Height;move_x=$delta;passed=$true}
    } finally {
        $transform.Resize($originalFrame.Width,$originalFrame.Height)
        $transform.Move($originalFrame.Left,$originalFrame.Top)
        $null=Wait-For 'preview owner frame restored' {if(([PrivateNative]::PhysicalFrame($featureOwner)).Equals($originalFrame)){$true}}
    }
    Feature-Key ControlW $closeId
    $null=Wait-For 'Ctrl+W closes preview before Media' {if(!(Feature-One 'Close Media Preview' $featureButton) -and (Feature-One 'Search Media & Clipboard' $featureEdit)){$true}}
    $null=Feature-Retained $Original
    $null=Wait-For 'preview Ctrl+W automatically returns native page focus before a click' {$focus=Feature-Focus;if($focus -and $focus.id -ceq $Original.id){$focus}}
    Feature-Click (Feature-One 'Preview media-image.png' $featureButton)
    $close=Wait-For 'Media image preview reopened for Escape' {Feature-One 'Close Media Preview' $featureButton}
    Feature-Key Escape ($close.GetRuntimeId()-join ',')
    $null=Wait-For 'Media popup retired' {if(!(Feature-One 'Close Media Preview' $featureButton)){$true}}
    $null=Feature-Retained $Original
    $null=Wait-For 'preview Escape automatically returns native page focus before a click' {$focus=Feature-Focus;if($focus -and $focus.id -ceq $Original.id){$focus}}
    Feature-Click $Original.field $Original.viewport
    Feature-Type $Original.field ($Original.value+'media-preview-input') -Replace
    Feature-Type $Original.field $Original.value -Replace
    $null=Feature-Retained $Original
    $media.checks.Add('decoded-preview-owner-move-resize-CtrlW-Escape-and-real-page-input-after-close')
    $search=Feature-One 'Search Media & Clipboard' $featureEdit
    $intervention=[ordered]@{search_id=($search.GetRuntimeId()-join ',');samples=[Collections.Generic.List[object]]::new();actual_native_click=$false}
    $media.preview_focus_intervention=$intervention
    $searchBounds=$search.Current.BoundingRectangle
    $searchX=[int]($searchBounds.Left+$searchBounds.Width/2);$searchY=[int]($searchBounds.Top+$searchBounds.Height/2)
    $searchSite=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$searchX,$searchY)
    Feature-Require ([bool]$searchSite) 'The saved Media search point is outside its exact owned WinUI site.'
    $intervention.search_bounds=@($searchBounds.X,$searchBounds.Y,$searchBounds.Width,$searchBounds.Height)
    Feature-Click (Feature-One 'Preview media-image.png' $featureButton)
    $close=Wait-For 'Media preview for real-input focus intervention' {Feature-One 'Close Media Preview' $featureButton}
    $null=Wait-For 'decoded Media image for focus intervention' {Feature-One 'Media Preview' ([Windows.Automation.ControlType]::Image)}
    $closeFocus=Wait-For 'exact preview close focus before intervention' {$f=Feature-Focus;if($f -and $f.id -ceq ($close.GetRuntimeId()-join ',')){$f}}
    $previewPopups=@([AvenPinnedInput]::NormalOwnedWindows($featurePid)|Where-Object {
        [AvenPinnedInput]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and [AvenPinnedInput]::IsWindowVisible($_) -and [AvenPinnedInput]::ModalOwner($_) -eq $featureOwner
    })
    Feature-Require ($previewPopups.Count -eq 1) 'Focus intervention requires one exact owned preview popup.'
    $previewPopup=$previewPopups[0]
    Feature-Require (($search.GetRuntimeId()-join ',') -ceq $intervention.search_id -and $search.Current.BoundingRectangle.Equals($searchBounds)) 'Media search moved before the real-input intervention.'
    $exitClock=[Diagnostics.Stopwatch]::StartNew()
    [AvenPinnedInput]::PressEscape($closeFocus.front,$featurePid,$closeFocus.native)
    try {
        do {
            $pointSite=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$searchX,$searchY)
            if($pointSite -eq $searchSite){break}
            Start-Sleep -Milliseconds 1
        } while($exitClock.ElapsedMilliseconds -lt 200)
        Feature-Require ($pointSite -eq $searchSite -and [AvenPinnedInput]::IsWindowVisible($previewPopup)) 'The exact Media search point did not become clickable during preview exit.'
        [AvenPinnedInput]::ClickIsland($featureOwner,$featurePid,$searchSite,$searchX,$searchY)
        $intervention.actual_native_click=$true
        $intervention.click_ms=$exitClock.ElapsedMilliseconds
    } catch {$intervention.dispatch_error=$_.Exception.Message;$intervention.dispatch_ms=$exitClock.ElapsedMilliseconds;throw}
    do {
        $interventionFocus=Feature-Focus
        $intervention.samples.Add([ordered]@{ms=$exitClock.ElapsedMilliseconds;focus_id=if($interventionFocus){$interventionFocus.id}else{''};popup_visible=[AvenPinnedInput]::IsWindowVisible($previewPopup)})
        if($interventionFocus -and $interventionFocus.id -ceq $intervention.search_id){break}
        Start-Sleep -Milliseconds 1
    } while($exitClock.ElapsedMilliseconds -lt 240)
    Feature-Require ($interventionFocus -and $interventionFocus.id -ceq $intervention.search_id -and $exitClock.ElapsedMilliseconds -lt 240) 'Actual input did not focus Media search within the outgoing preview interval.'
    $intervention.search_focused_ms=$exitClock.ElapsedMilliseconds
    $null=Wait-For 'preview retirement preserves the user-focused Media search' {
        $f=Feature-Focus
        $intervention.samples.Add([ordered]@{ms=$exitClock.ElapsedMilliseconds;focus_id=if($f){$f.id}else{''};popup_visible=[AvenPinnedInput]::IsWindowVisible($previewPopup)})
        Feature-Require ($f -and $f.id -ceq $intervention.search_id) 'Preview retirement stole focus from the user-focused Media search.'
        if(![AvenPinnedInput]::IsWindowVisible($previewPopup)){$true}
    }
    $postRetired=[Diagnostics.Stopwatch]::StartNew()
    do {
        $f=Feature-Focus
        $intervention.samples.Add([ordered]@{ms=$exitClock.ElapsedMilliseconds;focus_id=if($f){$f.id}else{''};popup_visible=[AvenPinnedInput]::IsWindowVisible($previewPopup)})
        Feature-Require ($f -and $f.id -ceq $intervention.search_id) 'Completed preview focus return overrode later user input.'
        Start-Sleep -Milliseconds 15
    } while($postRetired.ElapsedMilliseconds -lt 150)
    $intervention.passed=$true
    $media.checks.Add('real-user-search-focus-during-preview-exit-is-retained')
    $null=Feature-Retained $Original
    Feature-Click $search
    Feature-Type $search 'media-image-tall.png' -Replace
    Feature-Click (Wait-For 'tall synthetic Media image' {Feature-One 'Preview media-image-tall.png' $featureButton})
    $close=Wait-For 'tall image preview close control' {Feature-One 'Close Media Preview' $featureButton}
    $image=Wait-For 'decoded tall Media image' {Feature-One 'Media Preview' ([Windows.Automation.ControlType]::Image)}
    $client=[PrivateNative]::PhysicalClient($featureOwner)
    $imageBounds=$image.Current.BoundingRectangle
    Feature-Require ($imageBounds.Height -le $client.Height*0.95-80*$scale+3*$scale -and $imageBounds.Width -le $client.Width*0.75-32*$scale+3*$scale) 'Tall Media image exceeds its bounded padded preview.'
    $ancestor=$image
    for($depth=0;$ancestor -and $depth -lt 8;++$depth) {
        $scrollPattern=$null
        if($ancestor.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$scrollPattern)) {
            Feature-Require (!$scrollPattern.Current.VerticallyScrollable) 'Media image preview scrolls instead of fitting both axes.'
        }
        $ancestor=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($ancestor)
        if($ancestor -and $ancestor.Current.ProcessId -ne $featurePid){break}
    }
    Feature-Key Escape ($close.GetRuntimeId()-join ',')
    $null=Wait-For 'tall image preview retired' {if(!(Feature-One 'Close Media Preview' $featureButton)){$true}}
    Feature-Click $search
    Feature-Type $search 'media-image.png' -Replace
    $source=Wait-For 'synthetic PNG drag source' {Feature-One 'Preview media-image.png' $featureButton}
    $pageRoot=[Windows.Automation.AutomationElement]::FromHandle($Original.viewport)
    $secure=Find-Named $pageRoot 'Media secure drop context' $featureEdit
    Feature-Require ($secure -and (Field-Value $secure) -ceq 'true') 'Trusted drop digest requires the owned loopback secure context with WebCrypto.'
    $drop=Find-Named $pageRoot 'Media file drop zone' $featureButton
    Feature-Require ([bool]$drop) 'Owned page has no trusted Media file-drop target.'
    if($drop.Current.IsOffscreen){$drop.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()}
    $drop=Wait-For 'visible owned file-drop target' {Feature-One 'Media file drop zone' $featureButton}
    $sourceBounds=$source.Current.BoundingRectangle;$dropBounds=$drop.Current.BoundingRectangle
    $sx=[int]($sourceBounds.Left+$sourceBounds.Width/2);$sy=[int]($sourceBounds.Top+$sourceBounds.Height/2)
    $dx=[int]($dropBounds.Left+$dropBounds.Width/2);$dy=[int]($dropBounds.Top+$dropBounds.Height/2)
    Feature-Require ([AvenPinnedInput]::PageHit($featureOwner,$featurePid,$dx,$dy) -eq $Original.viewport) 'File-drop target is outside the exact retained page.'
    $site=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$sx,$sy)
    $nativeDragLog=Join-Path $FixtureRoot 'chrome_debug.log'
    Feature-Require (Test-Path -LiteralPath $nativeDragLog) 'Canceled-drag witness requires the owned native INFO log.'
    $dragReturnsBefore=@(Select-String -LiteralPath $nativeDragLog -SimpleMatch 'AvenMediaDrag stage=6 ').Count
    [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$sx,$sy,$false)
    try {
        [AvenPinnedInput]::BeginSidebarDrag($featureOwner,$featurePid,$site,$sx,$sy)
        [AvenPinnedInput]::MoveMediaDividerPointer($featureOwner,$featurePid,($sx+[int][Math]::Ceiling(6*$scale)),$sy)
        $dragFocus=[AvenPinnedInput]::FocusedWindow($featureOwner)
        [AvenPinnedInput]::PressEscape($featureOwner,$featurePid,$dragFocus)
    } finally {[AvenPinnedInput]::ReleaseSidebarDrag()}
    $cancelReturned=Wait-For 'owned native drag returns after Escape cancellation' {
        $lines=@(Select-String -LiteralPath $nativeDragLog -SimpleMatch 'AvenMediaDrag stage=6 ')
        if($lines.Count -gt $dragReturnsBefore){$lines[-1]}
    }
    $media.canceled_drag_trace=$cancelReturned.Line
    # DRAGDROP_S_CANCEL (0x40101) and DROPEFFECT_NONE.
    Feature-Require ($cancelReturned.Line -match ' hr=262401 effect=0(?:\s|$)') 'OLE returned without confirming Escape cancellation.'
    Feature-Require (!(Feature-One 'Close Media Preview' $featureButton)) 'Canceling a Media drag opened its source preview.'
    $source.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
    $close=Wait-For 'AX invocation works after canceled Media drag' {Feature-One 'Close Media Preview' $featureButton}
    $null=Wait-For 'decoded source after canceled drag AX invocation' {Feature-One 'Media Preview' ([Windows.Automation.ControlType]::Image)}
    Feature-Key Escape ($close.GetRuntimeId()-join ',')
    $null=Wait-For 'canceled-drag AX preview returns the exact native page focus' {$f=Feature-Focus;if($f -and $f.id -ceq $Original.id){$f}}
    $media.checks.Add('canceled-drag-suppresses-click-and-preserves-source-AX-invocation')
    [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$sx,$sy,$false)
    try {
        [AvenPinnedInput]::BeginSidebarDrag($featureOwner,$featurePid,$site,$sx,$sy)
        foreach($fraction in @(0.1,0.3,0.6,1.0)) {
            [AvenPinnedInput]::MoveMediaDividerPointer($featureOwner,$featurePid,[int]($sx+($dx-$sx)*$fraction),[int]($sy+($dy-$sy)*$fraction))
            Start-Sleep -Milliseconds 80
        }
    } finally {[AvenPinnedInput]::ReleaseSidebarDrag()}
    $png=Join-Path (Join-Path $FixtureRoot 'Pictures') 'media-image.png'
    $expectedHash=(Get-FileHash -LiteralPath $png).Hash.ToLowerInvariant()
    $expectedBytes=[string]([IO.FileInfo]::new($png).Length)
    $received=Wait-For 'trusted Chromium file-input change after OLE drop with exact bytes' {
        $values=@{}
        foreach($fieldName in @('Media dropped file name','Media dropped file type','Media dropped file bytes','Media dropped file SHA256','Media trusted drop')) {
            $field=Find-Named $pageRoot $fieldName $featureEdit
            if($field){$values[$fieldName]=Field-Value $field}
        }
        if($values['Media dropped file name'] -ceq 'media-image.png' -and $values['Media dropped file type'] -ceq 'image/png' -and
            $values['Media dropped file bytes'] -ceq $expectedBytes -and $values['Media dropped file SHA256'] -ceq $expectedHash -and $values['Media trusted drop'] -ceq 'true'){$values}
    }
    $media.file_drop=$received
    if($Original.field.Current.IsOffscreen){$Original.field.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()}
    Feature-Click $search
    Feature-Type $search '' -Replace
    $null=Feature-Retained $Original
    $media.checks.Add('tall-image-fit-and-trusted-Chromium-OLE-PNG-name-type-exact-byte-drop')
    if($PrivateWindow) {
        $null=Wait-For 'private Clipboard policy notice' {Feature-One 'Clipboard history is unavailable in private windows.' ([Windows.Automation.ControlType]::Text)}
        $options=Feature-One 'Clipboard History Options' $featureButton
        Feature-Require ($options -and !$options.Current.IsEnabled) 'Private history controls remained available.'
        foreach($root in Feature-Roots) {
            $query=Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton
            $clips=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query)|Where-Object {$_.Current.ProcessId -eq $featurePid -and $_.Current.Name.StartsWith('Paste ',[StringComparison]::Ordinal)})
            Feature-Require ($clips.Count -eq 0) 'Private Media exposed clipboard text.'
        }
        $media.checks.Add('private-history-suppression')
    } else {
        $sequence=[uint32]([IO.File]::ReadAllText((Join-Path $FixtureRoot 'clipboard.sequence')))
        $copy={param([string]$text)
            Feature-Require (([IO.File]::ReadAllText($marker)) -ceq "aven-owned-media-fixture`n") 'Synthetic provider marker changed.'
            foreach($leaf in @('clipboard.png','clipboard.files')) {
                $path=Join-Path $FixtureRoot $leaf
                if(Test-Path -LiteralPath $path){Remove-Item -LiteralPath $path -Force}
            }
            [IO.File]::WriteAllText((Join-Path $FixtureRoot 'clipboard.txt'),$text,[Text.UTF8Encoding]::new($false))
            [IO.File]::WriteAllText((Join-Path $FixtureRoot 'clipboard.sequence'),[string](++$script:mediaFixtureSequence),[Text.Encoding]::ASCII)
        }
        $script:mediaFixtureSequence=$sequence
        & $copy 'aven media clipboard fixture'
        $clip=Wait-For 'synthetic clipboard text row' {Feature-One 'Paste aven media clipboard fixture' $featureButton}
        Feature-Click $Original.field $Original.viewport
        Feature-Click $clip
        $null=Feature-Retained $Original
        if (!('AvenFixture.AvenMediaSequence' -as [type])) {
            Add-Type -Name AvenMediaSequence -Namespace AvenFixture -MemberDefinition @'
[System.Runtime.InteropServices.DllImport("user32.dll")]
public static extern uint GetClipboardSequenceNumber();
'@
        }
        function Assert-MediaInsertion([uint32]$Sequence) {
            $expected = $Original.value+'aven media clipboard fixture'
            $null = Wait-For 'one clipboard insertion into the retained page' {
                $page = Feature-Page
                if ($page -and $page.token -ceq $Original.token -and $page.id -ceq $Original.id -and $page.value -ceq $expected) { $page }
            }
            # A second delayed activation must not be hidden by resetting the input.
            Start-Sleep -Milliseconds 250
            $page = Feature-Page
            Feature-Require ($page -and $page.token -ceq $Original.token -and $page.id -ceq $Original.id -and $page.value -ceq $expected) 'The retained input changed after insertion.'
            Feature-Require ($Sequence -ne 0 -and [AvenFixture.AvenMediaSequence]::GetClipboardSequenceNumber() -eq $Sequence) 'The global clipboard sequence was unavailable or changed during insertion.'
        }
        $sequenceBefore = [AvenFixture.AvenMediaSequence]::GetClipboardSequenceNumber()
        Feature-Key Enter ($clip.GetRuntimeId()-join ',')
        Assert-MediaInsertion $sequenceBefore
        Feature-Type $Original.field $Original.value -Replace
        $clipBounds=$clip.Current.BoundingRectangle
        $clipX=[int]($clipBounds.Left+$clipBounds.Width/2);$clipY=[int]($clipBounds.Top+$clipBounds.Height/2)
        $clipSite=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$clipX,$clipY)
        Feature-Require ([bool]$clipSite) 'Clipboard double-click point is outside its exact owned WinUI site.'
        $sequenceBefore = [AvenFixture.AvenMediaSequence]::GetClipboardSequenceNumber()
        $doubleClick=[Diagnostics.Stopwatch]::StartNew()
        [AvenPinnedInput]::ClickIsland($featureOwner,$featurePid,$clipSite,$clipX,$clipY)
        [AvenPinnedInput]::ClickIsland($featureOwner,$featurePid,$clipSite,$clipX,$clipY)
        $media.clipboard_double_click_ms=$doubleClick.ElapsedMilliseconds
        Feature-Require ($doubleClick.ElapsedMilliseconds -lt [Windows.Forms.SystemInformation]::DoubleClickTime) 'Native clipboard clicks exceeded the system double-click interval.'
        Assert-MediaInsertion $sequenceBefore
        Feature-Type $Original.field $Original.value -Replace
        $media.checks.Add('native-clipboard-double-click-inserts-once-without-clipboard-write')
        Feature-Click (Feature-One 'Clipboard History Options' $featureButton)
        Feature-Click (Wait-For 'Pause Clipboard History option' {Feature-One 'Pause Clipboard History' $featureMenuItem})
        & $copy 'aven paused clipboard fixture'
        $pause=[Diagnostics.Stopwatch]::StartNew()
        do {
            Start-Sleep -Milliseconds 100
            Feature-Require (!(Feature-One 'Paste aven paused clipboard fixture' $featureButton)) 'Paused history collected a synthetic copy.'
        } while($pause.ElapsedMilliseconds -lt 2000)
        Feature-Click (Feature-One 'Clipboard History Options' $featureButton)
        Feature-Click (Wait-For 'Resume through Pause Clipboard History option' {Feature-One 'Pause Clipboard History' $featureMenuItem})
        & $copy 'aven resumed clipboard fixture'
        $resumed=Wait-For 'history resumed with a new sequence' {Feature-One 'Paste aven resumed clipboard fixture' $featureButton}
        $first=Feature-One 'Paste aven media clipboard fixture' $featureButton
        $clipBounds=@($first.Current.BoundingRectangle,$resumed.Current.BoundingRectangle)|Sort-Object Top
        Feature-Require ($clipBounds.Count -eq 2 -and [Math]::Abs($clipBounds[1].Top-$clipBounds[0].Bottom-10*$scale) -le 1) 'Clipboard cards lost their 10-DIP vertical gap.'
        $search=Feature-One 'Search Media & Clipboard' $featureEdit
        Feature-Click $search
        Feature-Type $search 'aven no media matches fixture' -Replace
        $null=Wait-For 'empty filtered clipboard' {Feature-One 'No clipboard matches' ([Windows.Automation.ControlType]::Text)}
        Feature-Click (Feature-One 'Clipboard History Options' $featureButton)
        $clear=Wait-For 'Clear Clipboard History remains enabled with filtered-empty results' {Feature-One 'Clear Clipboard History' $featureMenuItem}
        Feature-Require $clear.Current.IsEnabled 'Filtered results disabled Clear for nonempty session history.'
        Feature-Click $clear
        Feature-Click $search
        Feature-Type $search '' -Replace
        $null=Wait-For 'session history cleared' {Feature-One 'Copy text, images or files' ([Windows.Automation.ControlType]::Text)}
        Feature-Require (($search.GetRuntimeId()-join ',') -ceq $searchId) 'Media refresh replaced the native search editor.'
        $media.checks.Add('native-text-insertion-pause-resume-query-and-unfiltered-clear')

    }
    $search=Feature-One 'Search Media & Clipboard' $featureEdit
    Feature-Click $search
    Feature-Type $search 'media-image' -Replace
    Feature-Key ControlA $searchId
    $sections=if($PrivateWindow){@('Downloads','Media')}else{@('Downloads','Archived Tabs','Media')}
    foreach($section in $sections) {
        Feature-Button $section
        $name=if($section -ceq 'Downloads'){'Search Downloads'}elseif($section -ceq 'Media'){'Search Media & Clipboard'}else{'Search Archived Tabs'}
        $field=Wait-For 'same shared search editor through section handoff' {$candidate=Feature-One $name $featureEdit;$focus=Feature-Focus;if($candidate -and $focus -and $focus.id -ceq ($candidate.GetRuntimeId()-join ',')){$candidate}}
        Feature-Require (($field.GetRuntimeId()-join ',') -ceq $searchId -and (Field-Value $field) -ceq 'media-image') 'Section handoff replaced the search editor or its query.'
        $selection=$field.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern).GetSelection()
        Feature-Require ($selection.Count -eq 1 -and $selection[0].GetText(-1) -ceq 'media-image') 'Section handoff changed the native text selection.'
        if($section -cne 'Media') {
            $null=Wait-For 'takeover withdraws the original page editor from accessibility and hit testing' {
                $viewportRoot=[Windows.Automation.AutomationElement]::FromHandle($Original.viewport)
                if(!(Find-Named $viewportRoot 'Feature draft' $featureEdit) -and !(Feature-Page)){$true}
            }
        } else {
            $null=Feature-Retained $Original
        }
    }
    Feature-Type $field '' -Replace
    $media.checks.Add('shared-query-editor-selection-handoff-including-private-Media-Downloads')
    if($PrivateWindow) {
        Feature-Click $Original.field $Original.viewport
        Media-VerifyDraft 'media-live'
        Feature-Require ((Field-Value $field) -ceq '') 'Typing in the live page changed the private Media query.'
        $media.checks.Add('one-click-from-private-Media-search-to-the-live-draft')
        Feature-Click $field
        $null=Wait-For 'private Media search focused before Back' {
            $current=Feature-Focus
            if($current -and $current.id -ceq $searchId){$true}
        }
    }
    Feature-Button 'Back to Browser'
    $clock=[Diagnostics.Stopwatch]::StartNew()
    do {
        $bounds=[AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)
        $media.bounds.Add([ordered]@{phase='close';ms=$clock.ElapsedMilliseconds;x=$bounds.X;width=$bounds.Width})
        Start-Sleep -Milliseconds 15
    } while($clock.ElapsedMilliseconds -lt 600)
    $null=Wait-For 'Media closes and original viewport dimensions return' {
        if(!(Feature-One 'Search Media & Clipboard' $featureEdit) -and ([AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)).Equals($before)){$true}
    }
    Media-VerifyDraft 'media-return'
    $media.checks.Add('trusted-typing-in-original-draft-without-click-after-Back')
    $focus=Feature-Focus
    Feature-Require ($focus -and $focus.id -ceq $Original.id) 'Back did not leave the original draft focused.'
    [AvenPinnedInput]::PressControlShiftM($focus.front,$featurePid,$focus.native)
    $field=Wait-For 'focused Media editor on shortcut reentry' {
        $candidate=Feature-One 'Search Media & Clipboard' $featureEdit
        $current=Feature-Focus
        if($candidate -and $current -and $current.id -ceq ($candidate.GetRuntimeId()-join ',')){$candidate}
    }
    Feature-Key Escape ($field.GetRuntimeId()-join ',')
    $null=Wait-For 'Escape returns the original viewport' {
        if(!(Feature-One 'Search Media & Clipboard' $featureEdit) -and ([AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)).Equals($before)){$true}
    }
    Media-VerifyDraft 'media-escape'
    $media.checks.Add('trusted-typing-in-original-draft-without-click-after-Escape')
    if($PrivateWindow) {
        Feature-Button 'Downloads'
        $downloads=Wait-For 'private Downloads owns search and shields the draft' {
            $candidate=Feature-One 'Search Downloads' $featureEdit
            $current=Feature-Focus
            if($candidate -and $current -and $current.id -ceq ($candidate.GetRuntimeId()-join ',') -and
                ![AvenPinnedInput]::IsWindowEnabled($Original.viewport) -and !(Feature-Page)){$candidate}
        }
        Feature-Key Escape ($downloads.GetRuntimeId()-join ',')
        $null=Wait-For 'private Downloads closes and returns the original viewport' {
            if(!(Feature-One 'Search Downloads' $featureEdit) -and [AvenPinnedInput]::IsWindowEnabled($Original.viewport) -and
                ([AvenPinnedInput]::ViewportBounds($featureOwner,$featurePid,$Original.viewport)).Equals($before)){$true}
        }
        Media-VerifyDraft 'downloads-escape'
        $media.checks.Add('trusted-typing-in-original-draft-without-click-after-private-Downloads-Escape')
    }
    $state=Fixture-State
    Feature-Require (@($state.loads.'/feature-page'|Where-Object {$_ -ceq $Original.token}).Count -eq 1) 'Media reloaded the retained page.'
    $media.passed=$true
}

# Imported by the owned Library runner; the default suite is unchanged.
function Test-SpacesManager($Original, [switch]$PrivateWindow) {
    $manager=[ordered]@{basis='pending actual pinned Windows execution';checks=[Collections.Generic.List[string]]::new();columns=@()}
    $report.spaces_manager=$manager
    Feature-Button 'Downloads'
    $downloads=Wait-For 'Downloads owns keyboard focus before Spaces' {
        $candidate=Feature-One 'Search Downloads' $featureEdit
        $current=Feature-Focus
        if($candidate -and $current -and $current.id -ceq ($candidate.GetRuntimeId()-join ',')){$candidate}
    }
    if($PrivateWindow) {
        Feature-Require (!(Feature-One 'Spaces' $featureButton)) 'Private browsing exposes the Spaces manager.'
        Feature-Type $downloads 'private-search' -Replace
        Feature-Type $downloads '' -Replace
        Feature-Button 'Back to Browser'
        $null=Feature-Retained $Original
        $manager.checks.Add('private-window-has-no-Spaces-rail')
        $manager.passed=$true
        return
    }
    $initialWorkspace=Saved-Workspace
    $selected=$initialWorkspace.selectedSpaceID
    $personal=@($initialWorkspace.spaces|Where-Object {$_.id -ceq $selected})
    Feature-Require ($personal.Count -eq 1 -and $personal[0].name -ceq 'Personal') 'Spaces witness requires its owned Personal selection.'
    $work=@($initialWorkspace.spaces|Where-Object {$_.name -ceq 'Work'})
    Feature-Require ($work.Count -eq 1) 'Spaces witness requires its owned inactive Work Space.'
    Feature-Type $downloads 'spaces-query-retained' -Replace
    $queryId=$downloads.GetRuntimeId()-join ','
    Feature-Button 'Spaces'
    $root=Wait-For 'owned horizontal Spaces manager' {Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group)}
    Feature-Require (!(Feature-One 'Search Downloads' $featureEdit) -and !(Feature-One 'Search Media & Clipboard' $featureEdit) -and !(Feature-One 'Search Archived Tabs' $featureEdit)) 'Spaces exposes a search editor.'
    $null=Wait-For 'Spaces focuses Edit for the selected Personal column' {
        $edit=Feature-One 'Edit Personal' $featureButton
        $current=Feature-Focus
        if($edit -and $current -and $current.id -ceq ($edit.GetRuntimeId()-join ',')){$true}
    }
    $scale=[AvenPinnedInput]::GetDpiForWindow($featureOwner)/96.0
    foreach($name in @('Personal','Work')) {
        $column=Wait-For ('owned manager column '+$name) {Feature-One ('Space '+$name) ([Windows.Automation.ControlType]::Group)}
        $bounds=$column.Current.BoundingRectangle
        Feature-Require ([Math]::Abs($bounds.Width/ $scale-268) -le 1) 'A manager column does not use its Mac-source268-DIP width.'
        $manager.columns+=@{name=$name;bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height);dpi_scale=$scale}
        $newTabs=$column.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) 'New Tab'))
        Feature-Require ($newTabs.Count -eq 0) 'A manager column contains the normal sidebar New Tab row.'
    }
    $manager.checks.Add('regular-only-rail-no-search-268-DIP-columns-no-NewTab')
    Feature-Button 'Downloads'
    $downloads=Wait-For 'same Downloads query editor after Spaces' {Feature-One 'Search Downloads' $featureEdit}
    Feature-Require (($downloads.GetRuntimeId()-join ',') -ceq $queryId -and (Field-Value $downloads) -ceq 'spaces-query-retained') 'Spaces discarded the shared query or recreated its editor.'
    Feature-Button 'Spaces'
    $null=Wait-For 'Spaces reentry remains interactive' {Feature-One 'Edit Work' $featureButton}
    $manager.checks.Add('search-query-native-editor-and-Spaces-reentry-preserved')
    $focus=Feature-Focus
    Feature-Require ([bool]$focus) 'Spaces has no owned focus for its Media shortcut.'
    [AvenPinnedInput]::PressControlShiftM($focus.front,$featurePid,$focus.native)
    $media=Wait-For 'Spaces Media shortcut retains the shared query editor' {Feature-One 'Search Media & Clipboard' $featureEdit}
    $manager.media_shortcut_observations=[Collections.Generic.List[object]]::new()
    $settleClock=[Diagnostics.Stopwatch]::StartNew()
    $null=Wait-For 'Media shared editor, query and outgoing Spaces fully settled' {
        $current=Feature-One 'Search Media & Clipboard' $featureEdit
        $spacesVisible=[bool](Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group))
        $id=if($current){$current.GetRuntimeId()-join ','}else{''}
        $value=if($current){Field-Value $current}else{''}
        $manager.media_shortcut_observations.Add(@{ms=$settleClock.ElapsedMilliseconds;expected_id=$queryId;id=$id;value=$value;Spaces_visible=$spacesVisible})
        if($current -and $id -ceq $queryId -and $value -ceq 'spaces-query-retained' -and !$spacesVisible){$true}
    }
    $media=Feature-One 'Search Media & Clipboard' $featureEdit
    Feature-Require (($media.GetRuntimeId()-join ',') -ceq $queryId -and
        (Field-Value $media) -ceq 'spaces-query-retained' -and
        !(Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group))) 'Spaces Media shortcut lost the shared query or left parallel Spaces visible.'
    $null=Feature-Retained $Original
    $focus=Feature-Focus
    Feature-Require ([bool]$focus) 'Media has no owned focus for its close shortcut.'
    [AvenPinnedInput]::PressControlShiftM($focus.front,$featurePid,$focus.native)
    $null=Wait-For 'Media shortcut closes to the same live page' {
        if(!(Feature-One 'Search Media & Clipboard' $featureEdit)){Feature-Retained $Original}
    }
    Feature-Button 'Downloads';Feature-Button 'Spaces'
    $null=Wait-For 'Spaces reentry after the Media shortcut remains interactive' {Feature-One 'Edit Work' $featureButton}
    $manager.checks.Add('Spaces-Media-shortcut-query-live-page-and-close-roundtrip')
    Feature-Button 'Edit Work'
    $name=Wait-For 'inactive Space editor Name' {Feature-One 'Name' $featureEdit}
    Feature-Click $name
    Feature-Type $name 'Work Manager' -Replace
    Feature-Require (!(Feature-One 'Save' $featureButton)) 'Manager Edit exposes a manual Save action.'
    Feature-Key Escape ($name.GetRuntimeId()-join ',')
    $null=Wait-For 'inactive Space dismissal persisted without selecting it' {
        $saved=Saved-Workspace
        $target=@($saved.spaces|Where-Object {$_.id -ceq $work[0].id})
        Feature-Require ($saved.selectedSpaceID -ceq $selected) 'Editing an inactive column selected it.'
        if($target.Count -eq 1 -and $target[0].name -ceq 'Work Manager' -and
            !(Feature-One 'Name' $featureEdit) -and
            (Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group))){$target[0]}
    }
    $manager.checks.Add('inactive-column-edit-does-not-select-or-reload')
    $column=Wait-For 'renamed inactive Work column' {Feature-One 'Space Work Manager' ([Windows.Automation.ControlType]::Group)}
    $settings=Find-Named $column 'Space Settings' $featureButton
    Feature-Require ([bool]$settings) 'The inactive column has no settings button.'
    Feature-Click $settings
    $folder=Wait-For 'column-qualified New Folder command' {Feature-One ('New Folder'+[char]0x2026) $featureMenuItem}
    Feature-Click $folder
    $name=Wait-For 'new inactive folder Name' {Feature-One 'Name' $featureEdit}
    Feature-Type $name 'Manager Folder'
    Feature-Button 'Create'
    $null=Wait-For 'folder created only in the inactive target Space' {
        $saved=Saved-Workspace
        Feature-Require ($saved.selectedSpaceID -ceq $selected) 'Inactive folder creation selected its Space.'
        $target=@($saved.spaces|Where-Object {$_.id -ceq $work[0].id})
        if(@($target[0].folders|Where-Object {$_.name -ceq 'Manager Folder'}).Count -eq 1){$true}
    }
    $null=Wait-For 'new inactive folder rendered' {Feature-One 'Manager Folder' $featureButton}
    $manager.checks.Add('inactive-folder-creation-renders-without-selection-change')
    $null=Wait-For 'inactive folder form and owned popup fully retired before footer action' {
        $popups=@([AvenPinnedInput]::NormalOwnedWindows($featurePid)|Where-Object {[AvenPinnedInput]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and [AvenPinnedInput]::ModalOwner($_) -eq $featureOwner -and [AvenPinnedInput]::IsWindowVisible($_)})
        if(!$popups.Count -and !(Feature-One 'Name' $featureEdit)){$true}
    }
    $manager.reorder=@{before=@((Saved-Workspace).spaces.id);orders=[Collections.Generic.List[object]]::new();readiness=[Collections.Generic.List[object]]::new();click_attempts=0;
        point_provider_limit='v61 exposes only the owned native bridge at this settled WinUI button; point ancestry is recorded, not claimed as leaf proof'}
    function Manager-ReorderSample([string]$Phase) {
        $current=Feature-One 'Move Personal Right' $featureButton
        $sample=[ordered]@{phase=$Phase;id='';enabled=$false;offscreen=$true;bounds=@();at_point=$false;
            point_chain=@();hit=0;hit_pid=0;island=0;foreground=0;popups=@();name_present=$true;observation_error=''}
        $bounds=$null
        try {
            $sample.foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64()
            $sample.gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)
            $sample.cursor=@([PrivateNative]::PhysicalCursor())
            $focus=Feature-Focus
            $sample.focus=if($focus){@{id=$focus.id;native=$focus.native.ToInt64();front=$focus.front.ToInt64()}}else{$null}
            $sample.popups=@([AvenPinnedInput]::NormalOwnedWindows($featurePid)|Where-Object {
                [AvenPinnedInput]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                    [AvenPinnedInput]::ModalOwner($_) -eq $featureOwner -and [AvenPinnedInput]::IsWindowVisible($_)
            }|ForEach-Object {$_.ToInt64()})
            $sample.name_present=[bool](Feature-One 'Name' $featureEdit)
            if($current){
                $bounds=$current.Current.BoundingRectangle
                $sample.id=$current.GetRuntimeId()-join ','
                $sample.enabled=$current.Current.IsEnabled;$sample.offscreen=$current.Current.IsOffscreen
                $sample.bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height)
                if(!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4){
                    $x=[int]($bounds.X+$bounds.Width/2);$y=[int]($bounds.Y+$bounds.Height/2)
                    $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
                    $sample.point=@($x,$y);$sample.hit=$hit.ToInt64();$sample.hit_pid=[AvenPinnedInput]::Owner($hit)
                    $sample.hit_class=[AvenPinnedInput]::ClassName($hit)
                    $sample.hit_root=[AvenPinnedInput]::GetAncestor($hit,2).ToInt64()
                    $sample.hit_owner=[AvenPinnedInput]::ModalOwner($hit).ToInt64()
                    $sample.hit_root_owner=[AvenPinnedInput]::GetAncestor($hit,3).ToInt64()
                    $sample.island=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$x,$y).ToInt64()
                    $node=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($x,$y))
                    for($depth=0;$node -and $depth -lt 12;$depth++){
                        if($node.Current.ProcessId -ne $featurePid){break}
                        $id=$node.GetRuntimeId()-join ','
                        $sample.point_chain+=@{id=$id;name=$node.Current.Name;type=$node.Current.ControlType.ProgrammaticName;class=$node.Current.ClassName;native=$node.Current.NativeWindowHandle}
                        if($id -ceq $sample.id){$sample.at_point=$true;break}
                        $node=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($node)
                    }
                }
            }
        } catch {$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
        $manager.reorder.readiness.Add($sample)
        [pscustomobject]@{control=$current;bounds=$bounds;sample=$sample}
    }
    $stable=@{id='';bounds=$null;clock=[Diagnostics.Stopwatch]::StartNew()}
    $arrow=Wait-For 'same enabled Personal reorder footer native target settles after folder close' {
        $observation=Manager-ReorderSample 'before-click';$sample=$observation.sample
        $same=($stable.id -ceq $sample.id -and $stable.bounds -and $stable.bounds.Equals($observation.bounds))
        $ready=(!$sample.observation_error -and $sample.id -and $sample.enabled -and !$sample.offscreen -and
            !$sample.popups.Count -and !$sample.name_present -and $sample.island -ne 0 -and
            $sample.hit_pid -eq $featurePid -and $sample.foreground -eq $featureOwner.ToInt64())
        if(!$ready -or !$same){$stable.id=$sample.id;$stable.bounds=$observation.bounds;$stable.clock.Restart();return}
        if($stable.clock.ElapsedMilliseconds -ge 100){$observation.control}
    }
    $r=$arrow.Current.BoundingRectangle;$arrowId=$arrow.GetRuntimeId()-join ','
    $manager.reorder.rect=@($r.X,$r.Y,$r.Width,$r.Height);$manager.reorder.id=$arrowId
    $manager.reorder.click_attempts=1
    Feature-Click $arrow
    $null=Manager-ReorderSample 'click-returned'
    $cursor=[PrivateNative]::PhysicalCursor();$hit=[AvenPinnedInput]::PhysicalHitWindow($cursor[0],$cursor[1]);$focused=[Windows.Automation.AutomationElement]::FocusedElement
    $manager.reorder.completed_input=@{cursor=@($cursor[0],$cursor[1]);hit=$hit.ToInt64();class=[AvenPinnedInput]::ClassName($hit);pid=[AvenPinnedInput]::Owner($hit)}
    if($focused -and $focused.Current.ProcessId -eq $featurePid){$manager.reorder.focus=@{id=($focused.GetRuntimeId()-join ',');type=$focused.Current.ControlType.ProgrammaticName;name=$focused.Current.Name}}

    try {
        $null=Wait-For 'column order changed without selection change' {
            $saved=Saved-Workspace
            $manager.reorder.orders.Add(@{order=@($saved.spaces.id);selected=$saved.selectedSpaceID})
            Feature-Require ($saved.selectedSpaceID -ceq $selected) 'Reordering columns changed selection.'
            if($saved.spaces[1].id -ceq $selected){$true}
        }
        $manager.reorder.physical_passed=$true
    } catch {
        $physicalFailure=$_
        $manager.reorder.physical_passed=$false
        if($physicalFailure.Exception.Message -cne 'Timed out waiting for column order changed without selection change.'){throw}
        $diagnostic=[ordered]@{basis='one semantic Invoke only after physical failure; original failure remains';phase='guard';attempted=$false;changed=$false;error=''}
        $manager.reorder.semantic_diagnostic=$diagnostic
        try {
            $observation=Manager-ReorderSample 'diagnostic-before-invoke';$sample=$observation.sample
            $focus=Feature-Focus
            Feature-Require (!$sample.observation_error -and $observation.control -and
                $sample.id -ceq $arrowId -and $sample.enabled -and !$sample.offscreen -and
                $observation.bounds.Equals($r) -and !$sample.popups.Count -and !$sample.name_present -and
                $sample.island -ne 0 -and $sample.hit_pid -eq $featurePid -and
                $sample.foreground -eq $featureOwner.ToInt64() -and $focus -and $focus.id -ceq $arrowId) 'Diagnostic Invoke lost its exact owned reorder target.'
            $invoke=$observation.control.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern)
            $diagnostic.phase='invoke'
            $diagnostic.attempted=$true
            $invoke.Invoke()
            $diagnostic.phase='wait-outcome'
            $null=Wait-For 'diagnostic semantic reorder outcome' {
                $saved=Saved-Workspace
                $diagnostic.order=@($saved.spaces.id);$diagnostic.selected=$saved.selectedSpaceID
                if($saved.selectedSpaceID -ceq $selected -and $saved.spaces[1].id -ceq $selected){$diagnostic.changed=$true;$true}
            }
            $diagnostic.phase='observed'
        } catch {$diagnostic.error=$_.Exception.GetBaseException().GetType().Name}
        try {$null=Manager-ReorderSample 'diagnostic-returned'}
        catch {$diagnostic.observation_error=$_.Exception.GetBaseException().GetType().Name}
        throw $physicalFailure
    }
    Feature-Button 'Move Personal Left'
    $null=Wait-For 'column order restored' {if((Saved-Workspace).spaces[0].id -ceq $selected){$true}}
    $manager.checks.Add('column-reorder-preserves-selection-and-restores-order')
    Feature-Button 'New Space'
    $name=Wait-For 'new Space default Name focus' {
        $field=Feature-One 'Name' $featureEdit;$focus=Feature-Focus
        if($field -and $focus -and $focus.id -ceq ($field.GetRuntimeId()-join ',')){$field}
    }
    Feature-Require (!(Feature-One 'Create' $featureButton).Current.IsEnabled) 'Empty new-Space name enabled Create.'
    Feature-Type $name ([string][char]0x200B)
    Feature-Require (!(Feature-One 'Create' $featureButton).Current.IsEnabled) 'Unicode whitespace enabled Create.'
    Feature-Type $name 'Owned Uncommitted Space' -Replace
    $profiles=Feature-One 'Profile' ([Windows.Automation.ControlType]::ComboBox)
    $profileSelection=@($profiles.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection())
    Feature-Require ($profileSelection.Count -eq 1 -and $profileSelection[0].Current.Name -ceq 'Personal') 'New Space did not default to the selected column profile.'
    Feature-Require ([bool](Feature-One 'Private Space' ([Windows.Automation.ControlType]::CheckBox))) 'New Space has no private-Space option.'
    Feature-Button 'Cancel'
    Feature-Require (@((Saved-Workspace).spaces|Where-Object {$_.name -ceq 'Owned Uncommitted Space'}).Count -eq 0) 'Cancel created a Space.'
    $manager.checks.Add('selected-profile-default-Core-name-validation-private-option-and-cancel')
    Feature-Button 'Back to Browser'
    $null=Wait-For 'manager and its outgoing presentation retired' {if(!(Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group))){$true}}
    $null=Feature-Retained $Original
    Feature-Click $Original.field $Original.viewport
    Feature-Type $Original.field ($Original.value+'spaces-input') -Replace
    Feature-Type $Original.field $Original.value -Replace
    $state=Fixture-State
    Feature-Require (@($state.loads.'/feature-page'|Where-Object {$_ -ceq $Original.token}).Count -eq 1) 'Spaces reloaded the retained page.'
    $manager.checks.Add('takeover-close-retains-page-draft-load-count-and-interactivity')
    $manager.passed=$true
}

# Run each case in a fresh owned Library fixture. The normal Library witness
# does not invoke this function or change its seed.
function Test-SpacesProtection($Original, [string]$FixtureRoot,
    [ValidateSet('Create','Existing','ReservedStartup','ProviderExit')][string]$Case = 'Existing') {
    $marker=Join-Path $FixtureRoot '.aven-media-fixture'
    $ownedProfile=Join-Path $FixtureRoot 'profile'
    Feature-Require ([IO.Path]::GetFullPath($FixtureRoot) -ieq [IO.Path]::GetFullPath($temp)) 'Protection requires the exact disposable case root.'
    Feature-Require ([IO.Path]::GetFullPath($ownedProfile) -ieq [IO.Path]::GetFullPath($data)) 'Protection requires the fixture-scoped native credential provider.'
    Feature-Require (([IO.File]::ReadAllText($marker)) -ceq ('aven-owned-media-fixture'+[char]10)) 'Protection requires the exact synthetic provider marker.'
    $origin=[Uri]$script:seed.origin
    Feature-Require ($origin.Scheme -ceq 'http' -and $origin.Host -ceq '127.0.0.1' -and $origin.Port -gt 0) 'Protection requires the owned loopback fixture.'
    $proof=[ordered]@{case=$Case;basis='prepared; actual paired Windows execution pending';synthetic_credential_store=$true;global_clipboard_written=$false;
        checks=[Collections.Generic.List[string]]::new();pending=@('real Windows Hello','pending-KDF cancel race','private Quick View parked during inactive editing','loading/relock and two-owner auxiliary surfaces')}
    $report.spaces_protection=$proof
    $textType=[Windows.Automation.ControlType]::Text
    $paneType=[Windows.Automation.ControlType]::Pane
    $secret='Aven owned fixture 4826'

    function Protection-Text([string]$Fragment) {
        foreach($root in Feature-Roots) {
            foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $textType))) {
                if($node.Current.ProcessId -eq $featurePid -and !$node.Current.IsOffscreen -and
                    $node.Current.Name.Contains($Fragment)){$node;return}
            }
        }
    }
    function Protection-Named([string]$Name,$Container=$null) {
        $seen=@{};$matchedItems=@(foreach($root in $(if($Container){$Container}else{Feature-Roots})) {
            foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name))) {
                $id=$node.GetRuntimeId()-join ','
                if($node.Current.ProcessId -eq $featurePid -and !$node.Current.IsOffscreen -and !$seen.ContainsKey($id)) {
                    $seen[$id]=$true;$node
                }
            }
        })
        Feature-Require ($matchedItems.Count -le 1) 'Ambiguous owned protection surface.'
        if($matchedItems.Count -eq 1){$matchedItems[0]}
    }
    function Protection-OpenManager {
        if(!(Protection-Named 'Spaces Manager')) {
            if(!(Feature-One 'Spaces' $featureButton)){Feature-Button 'Downloads'}
            Feature-Button 'Spaces'
        }
        $null=Wait-For 'owned Spaces manager for protection' {Protection-Named 'Spaces Manager'}
    }
    function Protection-Menu([string]$Name,[string]$Command) {
        Protection-OpenManager
        $column=Wait-For ('exact protection column '+$Name) {Protection-Named ('Space '+$Name) (Protection-Named 'Spaces Manager')}
        $settings=Find-Named $column 'Space Settings' $featureButton
        Feature-Require ([bool]$settings) 'The exact Space has no settings control.'
        Feature-Click $settings
        if($null -eq $proof.menu_readiness){$proof.menu_readiness=[Collections.Generic.List[object]]::new();$proof.menu_clicks=[Collections.Generic.List[object]]::new()}
        $stable=@{id='';bounds=$null;clock=[Diagnostics.Stopwatch]::StartNew()}
        $item=Wait-For ('settled exact owned protection command '+$Command) {
            $current=Feature-One $Command $featureMenuItem
            if(!$current -or !$current.Current.IsEnabled){$stable.clock.Restart();return}
            $bounds=$current.Current.BoundingRectangle;$id=$current.GetRuntimeId()-join ','
            $x=[int]($bounds.X+$bounds.Width/2);$y=[int]($bounds.Y+$bounds.Height/2)
            $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y);$popup=[AvenPinnedInput]::GetAncestor($hit,2)
            $owned=([AvenPinnedInput]::Owner($hit) -eq $featurePid -and [AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and [AvenPinnedInput]::GetAncestor($popup,3) -eq $featureOwner -and [AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::IsWindowEnabled($popup))
            $node=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($x,$y));$atPoint=$false
            # The observed WinUI popup point provider may expose only its exact PopupHost root.
            $popupRootOnly=($node -and $node.Current.ProcessId -eq $featurePid -and $node.Current.NativeWindowHandle -eq $popup.ToInt64() -and $node.Current.ClassName -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and $node.Current.BoundingRectangle.Contains($x,$y))
            for($depth=0;$node -and $depth -lt 12;$depth++){
                if($node.Current.ProcessId -ne $featurePid){break}
                if(($node.GetRuntimeId()-join ',') -ceq $id){$atPoint=$true;break}
                $node=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($node)
            }
            $same=($stable.id -ceq $id -and $stable.bounds -and $stable.bounds.Equals($bounds))
            $proof.menu_readiness.Add(@{command=$Command;id=$id;bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height);popup=$popup.ToInt64();owned=$owned;item_at_point=$atPoint;popup_root_only=$popupRootOnly;stable=$same})
            if(!$owned -or !($atPoint -or $popupRootOnly) -or !$same){$stable.id=$id;$stable.bounds=$bounds;$stable.clock.Restart();return}
            if($stable.clock.ElapsedMilliseconds -ge 100){$current}
        }
        Feature-Click $item
        $cursor=[PrivateNative]::PhysicalCursor();$hit=[AvenPinnedInput]::PhysicalHitWindow($cursor[0],$cursor[1]);$focus=Feature-Focus
        $proof.menu_clicks.Add(@{command=$Command;id=$stable.id;cursor=@($cursor[0],$cursor[1]);hit=$hit.ToInt64();hit_class=[AvenPinnedInput]::ClassName($hit);hit_pid=[AvenPinnedInput]::Owner($hit);native_focus=if($focus){$focus.native.ToInt64()}else{0}})

    }
    function Protection-PasswordMethod {
        foreach($label in 'New password or passcode','Confirm password or passcode') {
            $field=Wait-For 'device-bound password controls' {Feature-One $label $featureEdit}
            Feature-Require ($field.Current.ProcessId -eq $featurePid -and $field.Current.IsPassword -and $field.Current.IsEnabled) 'The device-bound password field is unavailable.'
        }
        Feature-Require (!(Feature-One 'Protection' ([Windows.Automation.ControlType]::ComboBox))) 'Setup offered an unsupported protection picker.'
        $null=Wait-For 'device-local password guidance' {Protection-Text 'Use an Aven password or passcode with this PC'}
        $null=Wait-For 'unavailable Hello setup guidance' {Protection-Text ('Windows Hello isn'+[char]0x2019+'t available for setup.')}
    }
    function Protection-TypeSecret([string]$Name,[string]$Value,[switch]$Replace) {
        $field=Wait-For ('owned secure input '+$Name) {Feature-One $Name $featureEdit}
        Feature-Require $field.Current.IsPassword 'The protection secret is not a secure editor.'
        Feature-Click $field
        $id=$field.GetRuntimeId()-join ','
        $focus=Wait-For 'same secure editor focused before owned Unicode input' {
            $current=Feature-Focus
            if($current -and $current.id -ceq $id -and $field.Current.IsEnabled -and $field.Current.IsPassword){$current}
        }
        if($Replace){Feature-Key ControlA $id}
        $null=[AvenPinnedInput]::TypeOwnedText($focus.front,$featurePid,$focus.native,$Value,[Func[bool]]{
            $current=Feature-Focus
            $current -and $current.id -ceq $id -and $current.native -eq $focus.native -and
                $field.Current.IsEnabled -and $field.Current.IsPassword
        })
        # PasswordBox deliberately exposes no plaintext ValuePattern. Primary
        # button validity and the real authentication result are the witnesses.
    }
    function Protection-CancelForm {
        Feature-Button 'Cancel'
        $null=Wait-For 'canceled owned protection form and popup fully retired' {
            $popups=@([AvenPinnedInput]::NormalOwnedWindows($featurePid)|Where-Object {
                [AvenPinnedInput]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                    [AvenPinnedInput]::ModalOwner($_) -eq $featureOwner -and
                    [AvenPinnedInput]::IsWindowVisible($_) -and [AvenPinnedInput]::IsWindowEnabled($_)
            })
            if(!$popups.Count -and !(Feature-One 'Name' $featureEdit) -and
                !(Feature-One 'New password or passcode' $featureEdit) -and
                !(Feature-One 'Password or passcode' $featureEdit)){$true}
        }
    }
    function Protection-NewSpaceAfterCancel {
        $stable=@{id='';bounds='';site=0;clock=[Diagnostics.Stopwatch]::StartNew()}
        $button=Wait-For 'same enabled New Space settles after Cancel before one click' {
            $current=Feature-One 'New Space' $featureButton
            if(!$current -or !$current.Current.IsEnabled){$stable.clock.Restart();return}
            $r=$current.Current.BoundingRectangle;$id=$current.GetRuntimeId()-join ','
            $bounds=@($r.X,$r.Y,$r.Width,$r.Height)-join ','
            $site=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,[int]($r.X+$r.Width/2),[int]($r.Y+$r.Height/2))
            if(!$site -or (Feature-One 'Name' $featureEdit) -or (Feature-One 'New password or passcode' $featureEdit)){$stable.clock.Restart();return}
            if($stable.id -cne $id -or $stable.bounds -cne $bounds -or $stable.site -ne $site.ToInt64()){
                $stable.id=$id;$stable.bounds=$bounds;$stable.site=$site.ToInt64();$stable.clock.Restart();return
            }
            if($stable.clock.ElapsedMilliseconds -ge 100){$current}
        }
        Feature-Click $button
    }
    function Protection-FreshDocumentAfterForm($BeforeTokens) {
        # Public form disappearance and the owned ready beacon qualify this wait;
        # the fixture does not observe the Closed event directly.
        $stable=@{token='';clock=[Diagnostics.Stopwatch]::StartNew()}
        Wait-For 'protection form retired and fresh protected fixture ready before Back' {
            $state=Fixture-State;$fresh=@($state.loads.'/feature-page'|Where-Object {$_ -notin $BeforeTokens})
            Feature-Require ($fresh.Count -le 1) 'Protection recreated more than one current fixture document.'
            $dialogs=@(foreach($root in Feature-Roots){$root.FindAll([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::ClassNameProperty) 'ContentDialog'))})
            $popups=@([AvenPinnedInput]::NormalOwnedWindows($featurePid)|Where-Object {
                [AvenPinnedInput]::ModalOwner($_) -eq $featureOwner -and [AvenPinnedInput]::IsWindowVisible($_) -and
                [AvenPinnedInput]::IsWindowEnabled($_) -and [AvenPinnedInput]::ClassName($_) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge'})
            $ready=$fresh.Count -eq 1 -and @($state.events|Where-Object {
                $_.StartsWith('/event/feature/'+$fresh[0]+'/ready/',[StringComparison]::Ordinal)}).Count -eq 1
            if(!$ready -or $dialogs.Count -or $popups.Count -or (Feature-One 'New password or passcode' $featureEdit) -or
                (Feature-One 'Confirm password or passcode' $featureEdit) -or (Feature-One 'Protect Space' $featureButton) -or
                (Feature-One 'Cancel' $featureButton)){$stable.clock.Restart();return}
            if($stable.token -cne $fresh[0]){$stable.token=$fresh[0];$stable.clock.Restart();return}
            if($stable.clock.ElapsedMilliseconds -ge 100){$fresh[0]}
        }
    }
    function Protection-FreshPageFocus($Page) {
        $stable=@{key='';clock=[Diagnostics.Stopwatch]::StartNew()}
        $null=Wait-For 'same fresh renderer native focus after full manager exit before one click' {
            $current=Feature-Page;$focus=Feature-Focus
            $valid=$current -and $current.token -ceq $Page.token -and $current.id -ceq $Page.id -and
                $current.viewport -eq $Page.viewport -and $focus -and
                [AvenPinnedInput]::ClassName($focus.native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                [AvenPinnedInput]::DirectChild($featureOwner,$focus.native) -eq $Page.viewport -and
                !(Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group))
            $key=if($valid){$current.token+':'+$current.id+':'+$focus.native.ToInt64()}else{''}
            if(!$key -or $stable.key -cne $key){$stable.key=$key;$stable.clock.Restart();return}
            if($stable.clock.ElapsedMilliseconds -ge 100){$true}
        }
    }
    function Protection-NewSecret([string]$Primary) {
        Protection-PasswordMethod
        Protection-TypeSecret 'New password or passcode' '123'
        Protection-TypeSecret 'Confirm password or passcode' '123'
        Feature-Require (!(Feature-One $Primary $featureButton).Current.IsEnabled) 'An invalid confirmed secret enabled submission.'
        Protection-TypeSecret 'New password or passcode' $secret -Replace
        Feature-Require (!(Feature-One $Primary $featureButton).Current.IsEnabled) 'Mismatched confirmation enabled submission.'
        Protection-TypeSecret 'Confirm password or passcode' $secret -Replace
        $null=Wait-For 'Core-valid confirmed password enables submission' {
            $button=Feature-One $Primary $featureButton;if($button -and $button.Current.IsEnabled){$button}
        }
    }
    function Protection-Record($Space) {
        Feature-Require ($Space.protection -and $Space.protection.method -ceq 'password') 'The Space was not protected with the explicitly chosen method.'
        $path=Join-Path (Join-Path $FixtureRoot 'credentials') ([Guid]$Space.protection.credentialID).ToString()
        $null=Wait-For 'exact newly enrolled case-local credential record' {
            if(Test-Path -LiteralPath $path){$item=Get-Item -LiteralPath $path;if($item.Length -eq 120){$item}}
        }
        $path
    }
    function Protection-Exclusive($Before,$After,$Space) {
        Feature-Require (@($Before.profiles|Where-Object {$_.id -ceq $Space.profileID}).Count -eq 0) 'Protection reused an existing profile.'
        Feature-Require ($After.profiles.Count -eq $Before.profiles.Count+1) 'Protection did not create exactly one fresh profile.'
        Feature-Require (@($After.spaces|Where-Object {$_.profileID -ceq $Space.profileID}).Count -eq 1) 'The new protected profile is not exclusive.'
        Feature-Require (@($After.profiles|Where-Object {$_.id -ceq $Space.profileID}).Count -eq 1) 'The protected profile is missing.'
    }
    function Protection-Lock([string]$Name) {
        Protection-Menu $Name 'Lock Private Space'
        $column=Wait-For 'locked manager identity without content rows' {Protection-Named ('Space '+$Name) (Protection-Named 'Spaces Manager')}
        $null=Wait-For 'locked manager notice' {Find-Named $column 'Private Space Locked' $textType}
        Feature-Require (!(Find-Named $column 'Feature Original' $featureButton)) 'The locked manager retained its private tab row.'
        Feature-Button 'Back to Browser'
        $null=Wait-For 'normal selected-Space unlock surface' {Protection-Named 'Locked private Space'}
        Feature-Require (!(Feature-Page)) 'The locked private page remains exposed to accessibility.'
    }
    function Protection-Unlock {
        Protection-TypeSecret 'Password or passcode' $secret
        Feature-Button 'Unlock Space'
        $null=Wait-For 'normal unlock surface retired after real password proof' {if(!(Protection-Named 'Locked private Space')){$true}}
    }

    if($Case -ceq 'ReservedStartup') {
        $saved=Saved-Workspace
        Feature-Require ($saved.spaces.Count -eq 1 -and $saved.profiles.Count -eq 1 -and
            $saved.spaces[0].protection.method -ceq 'password' -and
            $saved.spaces[0].profileID -ceq $saved.profiles[0].id) 'Reserved startup needs only the copied owned private Space/profile.'
        $proof.credential_record=Protection-Record $saved.spaces[0]
        $profilePath=Join-Path $ownedProfile ('Profile '+$saved.profiles[0].id)
        Feature-Require (!(Test-Path -LiteralPath $profilePath)) 'Locked startup initialized the reserved Chromium profile before proof.'
        $null=Wait-For 'all-reserved startup presents its real normal lock view' {Protection-Named 'Locked private Space'}
        Feature-Require (!(Feature-Page)) 'All-reserved startup exposed a browsing page.'
        Feature-Button 'Aven Menu'
        $private=Wait-For 'New Private Window capability while every profile is reserved' {Feature-One 'New Private Window' $featureMenuItem}
        Feature-Require (!$private.Current.IsEnabled) 'All-reserved startup enabled New Private Window.'
        Feature-Key Escape
        Protection-Unlock
        $after=Saved-Workspace
        Feature-Require ($after.spaces.Count -eq 1 -and $after.profiles.Count -eq 1 -and
            $after.selectedSpaceID -ceq $saved.selectedSpaceID) 'Unlock silently created a regular Space/profile or changed selection.'
        $null=Wait-For 'reserved Chromium profile initializes only after real native password proof' {if(Test-Path -LiteralPath $profilePath){$true}}
        $proof.checks.Add('all-reserved-startup-lock-view-no-profile-before-proof-no-private-window-no-durable-fallback')
        $proof.passed=$true
        return
    }

    Feature-Navigate ($script:seed.origin+'/feature-page?spaces-protection=1')
    $Original=Wait-For 'owned protection document before setup' {Feature-Page}
    Feature-Click $Original.field $Original.viewport
    Feature-Type $Original.field 'owned protection draft'
    $Original=Feature-Page
    $before=Saved-Workspace
    $personal=@($before.spaces|Where-Object {$_.name -ceq 'Personal'})
    Feature-Require ($personal.Count -eq 1 -and !$personal[0].protection) 'Protection needs one initially ordinary Personal Space.'
    $personalId=$personal[0].id

    if($Case -ceq 'ProviderExit') {
        $proof.pending=@('real Windows Hello','native divergent-RAM fault injection','other encrypted storage acceptance cases')
        # This branch requires the real bundled provider and an otherwise fresh
        # owned fixture. It never enumerates or kills a personal browser/provider.
        $engine=Join-Path $stage 'PrivateStorage\AvenVaultProvider.exe'
        $package=Get-Content -Raw -LiteralPath (Join-Path $stage 'PrivateStorage\manifest.json')|ConvertFrom-Json
        Feature-Require ((Get-FileHash -LiteralPath $engine).Hash -ieq $package.files.'AvenVaultProvider.exe') 'The bundled provider differs from its admitted package.'
        $beforeProviders=@(Get-CimInstance Win32_Process -Filter ("ParentProcessId="+$featurePid)|Where-Object {$_.ExecutablePath -ieq $engine})
        $fixtureProcess=Get-CimInstance Win32_Process -Filter ("ProcessId="+$featurePid)
        Feature-Require ($beforeProviders.Count -eq 0 -and $featurePid -eq $script:browser.Id -and
            $fixtureProcess.ExecutablePath -ieq $exe -and $fixtureProcess.CommandLine.Contains(('--user-data-dir="'+$data+'"'))) 'Provider-exit requires the exact fresh disposable browser without other mounted Spaces.'
        Protection-OpenManager
        Feature-Button 'New Space'
        $name=Wait-For 'provider-exit private Space Name' {Feature-One 'Name' $featureEdit}
        Feature-Click $name;Feature-Type $name 'Owned Provider Exit Space'
        Feature-Click (Feature-One 'Private Space' ([Windows.Automation.ControlType]::CheckBox))
        Protection-NewSecret 'Create Private Space'
        Feature-Button 'Create Private Space'
        $created=Wait-For 'one genuinely encrypted provider-exit enrollment' {
            $spaces=@((Saved-Workspace).spaces|Where-Object {$_.id -notin @($before.spaces.id) -and $_.protection.storageVersion -eq 1})
            if($spaces.Count -eq 1){$spaces[0]}
        }
        Protection-Exclusive -Before $before -After (Saved-Workspace) -Space $created
        Feature-Button 'Back to Browser'
        $privateURL=$script:seed.origin+'/feature-page?owned-provider-exit-private-marker=1'
        Feature-Navigate $privateURL
        $privatePage=Wait-For 'real private document before owned provider exit' {Feature-Page}
        $provider=Wait-For 'one exact new provider child of the disposable browser' {
            $found=@(Get-CimInstance Win32_Process -Filter ("ParentProcessId="+$featurePid)|Where-Object {$_.ExecutablePath -ieq $engine})
            if($found.Count -eq 1){$found[0]}
        }
        $victim=[Diagnostics.Process]::GetProcessById([int]$provider.ProcessId)
        try {
            $null=$victim.Handle
            $birth=$victim.StartTime.ToUniversalTime().Ticks
            $again=Get-CimInstance Win32_Process -Filter ("ProcessId="+$victim.Id)
            Feature-Require (!$victim.HasExited -and $again.ParentProcessId -eq $featurePid -and
                $again.ExecutablePath -ieq $engine -and $victim.StartTime.ToUniversalTime().Ticks -eq $birth -and
                $victim.Id -ne $featurePid -and
                (Get-FileHash -LiteralPath $engine).Hash -ieq $package.files.'AvenVaultProvider.exe') 'Owned provider identity changed before the exact fault injection.'
            $victim.Kill()
            Feature-Require ($victim.WaitForExit(10000)) 'The exact owned provider did not exit.'
            $proof.provider_exit=@{pid=$victim.Id;birth_ticks=$birth.ToString();parent=$featurePid;engine_sha256=$package.files.'AvenVaultProvider.exe'}
        } finally {$victim.Dispose()}
        $null=Wait-For 'private access revoked after owned provider exit' {Protection-Named 'Locked private Space'}
        Feature-Require (!(Feature-Page) -and !$script:browser.HasExited) 'Provider exit exposed the retired private document or killed ordinary browsing.'
        Feature-Space 'Personal'
        Feature-Key ControlT
        $ordinaryURL=$script:seed.origin+'/feature-page?owned-provider-exit-ordinary-save=1'
        Feature-Navigate $ordinaryURL
        $null=Wait-For 'ordinary navigation remains interactive after provider exit' {Feature-Page}
        $null=Wait-For 'ordinary new-tab/navigation mutation persists after provider exit' {
            $saved=Saved-Workspace
            if(@($saved.spaces|Where-Object {$_.id -ceq $personalId}).tabs.url -contains $ordinaryURL){$true}
        }
        Feature-Require (!([IO.File]::ReadAllText((Join-Path $data 'Default\Workspace.json'))).Contains('owned-provider-exit-private-marker')) 'The public Workspace leaked the retained private payload.'
        Feature-Exit
        $reopened=Feature-Relaunch
        $featurePid=$reopened.pid;$featureOwner=$reopened.owner;$featurePrimary=$featureOwner
        Feature-Require ((Saved-Workspace).selectedSpaceID -ceq $personalId) 'Normal quit lost the persisted ordinary selection.'
        Feature-Space 'Private Space'
        $null=Wait-For 'reopened private Space stays locked until fresh proof' {Protection-Named 'Locked private Space'}
        Feature-Require (!(Feature-Page)) 'Reopen exposed private content before proof.'
        Protection-Unlock
        $restored=Wait-For 'private saved document recovers on a new mount' {Feature-Page}
        Feature-Require ($restored.token -cne $privatePage.token) 'Recovery reused the retired private renderer.'
        $null=Wait-For 'same private URL reloaded from encrypted authority after normal restart' {
            if(@((Fixture-State).requests|Where-Object {$_ -ceq '/feature-page?owned-provider-exit-private-marker=1'}).Count -ge 2){$true}
        }
        Feature-Exit
        $proof.checks.Add('real-owned-provider-exit-locks-private-and-allows-ordinary-newtab-navigation-save-normalquit')
        $proof.checks.Add('normal-restart-keeps-private-locked-until-fresh-proof-and-restores-encrypted-document')
        $proof.basis='actual owned Windows provider-exit browser execution'
        $proof.passed=$true
        return
    }

    if($Case -ceq 'Create') {
        Protection-OpenManager
        Feature-Button 'New Space'
        $name=Wait-For 'private creation Name' {Feature-One 'Name' $featureEdit}
        Feature-Click $name;Feature-Type $name 'Owned Private Space'
        Feature-Click (Feature-One 'Private Space' ([Windows.Automation.ControlType]::CheckBox))
        $null=Wait-For 'fresh exclusive profile setup explanation' {Protection-Text 'A new profile will be created exclusively for this Space'}
        Protection-NewSecret 'Create Private Space'
        Protection-CancelForm
        Feature-Require (@((Saved-Workspace).spaces|Where-Object {$_.name -ceq 'Owned Private Space'}).Count -eq 0) 'Cancel created a private Space.'
        Feature-Require ((Saved-Workspace).profiles.Count -eq $before.profiles.Count) 'Canceled setup added a profile.'
        Protection-NewSpaceAfterCancel
        $name=Wait-For 'new private creation Name' {Feature-One 'Name' $featureEdit}
        Feature-Click $name;Feature-Type $name 'Owned Private Space'
        Feature-Click (Feature-One 'Private Space' ([Windows.Automation.ControlType]::CheckBox))
        Protection-NewSecret 'Create Private Space'
        Feature-Button 'Create Private Space'
        $created=Wait-For 'durable private Space after confirmed setup' {
            $saved=Saved-Workspace;$space=@($saved.spaces|Where-Object {$_.name -ceq 'Owned Private Space' -and $_.protection})
            if($space.Count -eq 1){$space[0]}
        }
        Protection-Exclusive -Before $before -After (Saved-Workspace) -Space $created
        $proof.credential_record=Protection-Record $created
        $null=Wait-For 'successful private creation form retired' {if(!(Feature-One 'New password or passcode' $featureEdit)){$true}}
        Protection-Lock 'Owned Private Space'
        Protection-Unlock
        Feature-Space 'Personal'
        $null=Feature-Retained $Original
        $createdProfile=@((Saved-Workspace).profiles|Where-Object {$_.id -ceq $created.profileID})
        Feature-Require ($createdProfile.Count -eq 1 -and @($created.tabs).Count -eq 0) 'Created private fixture is not an empty exact enrollment.'
        $packet=[ordered]@{kind='aven-owned-created-private-space';space=$created;profile=$createdProfile[0]}
        $packetPath=Join-Path $FixtureRoot 'spaces-protection-seed.json'
        Feature-Require (!(Test-Path -LiteralPath $packetPath)) 'Owned protection seed export already exists.'
        [IO.File]::WriteAllText($packetPath,($packet|ConvertTo-Json -Depth 30),[Text.UTF8Encoding]::new($false))
        $proof.reserved_startup_metadata=$packetPath
        $proof.checks.Add('private-create-guidance-confirmation-cancel-fresh-exclusive-profile-and-case-record')
        $proof.checks.Add('empty-private-Space-lock-unlock-and-original-Personal-document-retained')
    } else {
        Protection-Menu 'Personal' ('Make Space Private'+[char]0x2026)
        $null=Wait-For 'existing Space fresh sign-in warning' {Protection-Text 'need to sign in everywhere again'}
        $null=Wait-For 'existing profile data remains intact warning' {Protection-Text 'Nothing is deleted from it'}
        Protection-CancelForm
        $canceled=Saved-Workspace
        Feature-Require (!$canceled.spaces[0].protection -and $canceled.spaces[0].profileID -ceq $personal[0].profileID -and
            $canceled.profiles.Count -eq $before.profiles.Count) 'Cancel changed existing protection or profile ownership.'
        Protection-Menu 'Personal' ('Make Space Private'+[char]0x2026)
        Protection-NewSecret 'Protect Space'
        $beforeProtectionTokens=@((Fixture-State).loads.'/feature-page')
        Feature-Button 'Protect Space'
        $protected=Wait-For 'existing Space committed with password protection' {
            $saved=Saved-Workspace;$space=@($saved.spaces|Where-Object {$_.id -ceq $personalId -and $_.protection})
            if($space.Count -eq 1){$space[0]}
        }
        Protection-Exclusive -Before $before -After (Saved-Workspace) -Space $protected
        $credential=Protection-Record $protected
        $proof.credential_record=$credential
        Feature-Require (@($protected.tabs).Count -eq @($personal[0].tabs).Count -and
            @($protected.tabs|Where-Object {$_.url -ceq $personal[0].tabs[0].url}).Count -eq 1) 'Protection lost the existing tab URL.'
        $freshToken=Protection-FreshDocumentAfterForm $beforeProtectionTokens
        Feature-Button 'Back to Browser'
        $live=Wait-For 'reopened page in its fresh protected profile' {Feature-Page}
        Feature-Require ($live.token -ceq $freshToken) 'Back exposed a different document from the ready protected renderer.'
        Protection-FreshPageFocus $live
        Feature-Click $live.field $live.viewport;Feature-Type $live.field 'retained protected draft'
        $live=Feature-Page
        $beforeLock=Feature-DomWitness $live
        $lockedTarget=$live.field.Current.BoundingRectangle
        $proof.checks.Add('existing-setup-warnings-cancel-confirmation-fresh-profile-and-tabs-preserved')
        Feature-Button 'Downloads';Feature-Button 'Media'
        $sequence=[uint32]([IO.File]::ReadAllText((Join-Path $FixtureRoot 'clipboard.sequence')))
        Feature-Require ($sequence -lt [uint32]::MaxValue) 'The synthetic provider sequence exhausted.'
        [IO.File]::WriteAllText((Join-Path $FixtureRoot 'clipboard.txt'),'owned protected history 4826',[Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText((Join-Path $FixtureRoot 'clipboard.sequence'),[string]($sequence+1),[Text.Encoding]::ASCII)
        $null=Wait-For 'protected-profile synthetic clipboard row' {Feature-One 'Paste owned protected history 4826' $featureButton}
        Protection-Lock 'Personal'
        Feature-Require ([AvenPinnedInput]::IsWindow($live.viewport) -and [AvenPinnedInput]::Owner($live.viewport) -eq $featurePid) 'Lock destroyed the retained page viewport.'
        # AX is intentionally disconnected while locked; use the earlier
        # owned rectangle rather than querying its retired element.
        $bounds=$lockedTarget
        if(!$bounds.IsEmpty) {
            Feature-Require ([AvenPinnedInput]::PageHit($featureOwner,$featurePid,[int]($bounds.Left+$bounds.Width/2),[int]($bounds.Top+$bounds.Height/2)) -ne $live.viewport) 'Locked content still owns the former physical page target.'
        }
        $focus=Feature-Focus
        Feature-Require ([bool]$focus) 'Locked Space has no owned focus for global Media.'
        [AvenPinnedInput]::PressControlShiftM($focus.front,$featurePid,$focus.native)
        $null=Wait-For 'locked owner-only Media has its shared editor' {Feature-One 'Search Media & Clipboard' $featureEdit}
        $null=Wait-For 'locked-profile synthetic history removed from Media' {if(!(Feature-One 'Paste owned protected history 4826' $featureButton)){$true}}
        $null=Wait-For 'unscoped synthetic Pictures remains available' {Feature-One 'Preview media-image.png' $featureButton}
        $sequence=[uint32]([IO.File]::ReadAllText((Join-Path $FixtureRoot 'clipboard.sequence')))
        Feature-Require ($sequence -lt [uint32]::MaxValue) 'The synthetic provider sequence exhausted.'
        [IO.File]::WriteAllText((Join-Path $FixtureRoot 'clipboard.txt'),'owned locked history 4826',[Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText((Join-Path $FixtureRoot 'clipboard.sequence'),[string]($sequence+1),[Text.Encoding]::ASCII)
        Protection-OpenManager
        Feature-Button 'Edit Work'
        $name=Wait-For 'inactive ordinary editor with private source locked' {Feature-One 'Name' $featureEdit}
        Feature-Click $name;Feature-Type $name 'Work Protection Witness' -Replace
        Feature-Require (!(Feature-One 'Save' $featureButton)) 'Manager Edit exposes a manual Save action.'
        Feature-Key Escape ($name.GetRuntimeId()-join ',')
        $null=Wait-For 'dismissed inactive ordinary edit persists with locked selection' {
            $saved=Saved-Workspace
            Feature-Require ($saved.selectedSpaceID -ceq $personalId) 'Inactive edit selected its Space.'
            if(@($saved.spaces|Where-Object {$_.name -ceq 'Work Protection Witness'}).Count -eq 1 -and
                !(Feature-One 'Name' $featureEdit) -and
                (Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group))){$true}
        }
        Feature-Button 'Back to Browser'
        Protection-TypeSecret 'Password or passcode' 'Wrong owned fixture 4826'
        Feature-Button 'Unlock Space'
        $null=Wait-For 'real wrong-password result stays locked' {Protection-Text 'password or passcode is incorrect'}
        Feature-Require (!(Feature-Page) -and (Test-Path -LiteralPath $credential)) 'Wrong password exposed the page or removed its credential.'
        Protection-Unlock
        $null=Feature-Retained $live
        Feature-Button 'Downloads';Feature-Button 'Media'
        $null=Wait-For 'global Pictures still available after unlock' {Feature-One 'Preview media-image.png' $featureButton}
        $captureWindow=[Diagnostics.Stopwatch]::StartNew()
        $null=Wait-For 'locked synthetic sequence remains skipped after unlock' {
            Feature-Require (!(Feature-One 'Paste owned locked history 4826' $featureButton)) 'Unlock imported text copied while the profile was locked.'
            if($captureWindow.ElapsedMilliseconds -ge 1600){$true}
        }
        Feature-Button 'Back to Browser'
        $null=Feature-Retained $live
        $proof.checks.Add('synthetic-clipboard-sequence-advanced-while-locked-never-imported-on-unlock')
        $afterUnlock=Feature-DomWitness $live
        Feature-Require ($afterUnlock.pointer_count -eq $beforeLock.pointer_count -and $afterUnlock.trusted_input -ceq $beforeLock.trusted_input) 'Private content received input while locked.'
        Feature-Click $live.field $live.viewport;Feature-Type $live.field 'retained protected draft after unlock' -Replace
        $live=Feature-Page
        $root=[Windows.Automation.AutomationElement]::FromHandle($live.viewport)
        $end=Find-Named $root 'Protection scroll end' $featureButton
        Feature-Require ([bool]$end) 'The owned page has no scroll witness.'
        $end.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
        $null=Wait-For 'real same-document scroll after unlock' {
            if(@((Fixture-State).events|Where-Object {$_.StartsWith('/event/feature/'+$live.token+'/protection-scroll/',[StringComparison]::Ordinal)}).Count){$true}
        }
        $live.field.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
        $null=Feature-Retained $live
        Feature-Require (@((Fixture-State).loads.'/feature-page'|Where-Object {$_ -ceq $live.token}).Count -eq 1) 'Lock/unlock reloaded the protected document.'
        $proof.checks.Add('lock-redacts-manager-Media-and-AX-private-page-unroutable-global-files-kept')
        $proof.checks.Add('wrong-password-refused-correct-unlock-same-live-document-and-real-input-scroll')
        Invoke-SpacesAuxiliaryOwners $live $FixtureRoot
        $protectedBeforeRemoval=@((Saved-Workspace).spaces|Where-Object {$_.id -ceq $personalId})[0]
        Protection-Menu 'Personal' ('Remove Protection'+[char]0x2026)
        $null=Wait-For 'fresh remove-protection password proof even while unlocked' {Feature-One 'Password or passcode' $featureEdit}
        Feature-Require (!(Feature-One 'Remove Protection' $featureButton).Current.IsEnabled) 'Remove Protection did not require fresh proof.'
        Protection-CancelForm
        Feature-Require ([bool](@((Saved-Workspace).spaces|Where-Object {$_.id -ceq $personalId})[0].protection)) 'Cancel removed protection.'
        Protection-Menu 'Personal' ('Remove Protection'+[char]0x2026)
        Protection-TypeSecret 'Password or passcode' $secret
        Feature-Button 'Remove Protection'
        $removed=Wait-For 'protection removed only after fresh password proof' {
            $space=@((Saved-Workspace).spaces|Where-Object {$_.id -ceq $personalId})[0]
            if(!$space.protection){$space}
        }
        Feature-Require ($removed.profileID -ceq $protectedBeforeRemoval.profileID -and
            (($removed.tabs.id|ConvertTo-Json -Compress) -ceq ($protectedBeforeRemoval.tabs.id|ConvertTo-Json -Compress))) 'Remove Protection changed the profile or tab identity.'
        $null=Wait-For 'exact owned verifier cleaned after durable remove' {if(!(Test-Path -LiteralPath $credential)){$true}}
        Feature-Button 'Back to Browser'
        $null=Feature-Retained $live
        $proof.checks.Add('inactive-edit-without-live-source-and-remove-protection-fresh-proof-cancel-data-preserved')
    }
    $proof.passed=$true
}

# Four-owner protection regression; called only by the owned Existing protection case.
function Invoke-SpacesAuxiliaryOwners($Original, [string]$FixtureRoot) {
    Feature-Require ($featureOwner -eq $featurePrimary -and
        [IO.Path]::GetFullPath($FixtureRoot) -ieq [IO.Path]::GetFullPath($temp) -and
        [IO.Path]::GetFullPath($data) -ieq [IO.Path]::GetFullPath((Join-Path $FixtureRoot 'profile')) -and
        [IO.File]::ReadAllText((Join-Path $FixtureRoot '.aven-media-fixture')) -ceq "aven-owned-media-fixture`n") 'Auxiliary witness requires its exact owned primary/profile/fixture.'
    $saved=Saved-Workspace
    $private=@($saved.spaces|Where-Object {$_.id -ceq $saved.selectedSpaceID -and $_.protection})
    $ordinary=@($saved.spaces|Where-Object {!$_.protection})
    Feature-Require ($private.Count -eq 1 -and $ordinary.Count -ge 1) 'Auxiliary witness needs an already-unlocked private Space and an ordinary Space.'
    $primary=$featurePrimary;$privateName=$private[0].name;$privateID=$private[0].id
    $ownerPID=0;$ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($primary,[ref]$ownerPID)
    Feature-Require ($ownerPID -eq $featurePid -and $ownerThread) 'The owned primary thread changed.'
    $ordinaryID=$ordinary[0].id;$ordinaryName=$ordinary[0].name
    $proof=[ordered]@{phase='setup';passed=$false;owners=@();checks=[Collections.Generic.List[string]]::new();
        pending=@('real Windows Hello','DevTools/PiP/permission/password surfaces','loading-to-lock transition','multiple simultaneous Quick Views (existing one-per-window limit)')}
    $report.spaces_auxiliary=$proof
    $known=[Collections.Generic.List[IntPtr]]::new();$known.Add($primary)
    $pages=[ordered]@{};$pages.primary=Feature-Retained $Original

    function Aux-Activate([IntPtr]$Owner) {
        Feature-Require ($known.Contains($Owner) -and [AvenPinnedInput]::IsWindow($Owner) -and
            [AvenPinnedInput]::Owner($Owner) -eq $featurePid -and [AvenPinnedInput]::IsWindowVisible($Owner) -and
            [AvenPinnedInput]::IsWindowEnabled($Owner)) 'Auxiliary activation lost its exact owned visible window.'
        $front=[AvenPinnedInput]::GetForegroundWindow()
        Feature-Require ([AvenPinnedInput]::Owner($front) -eq $featurePid -and
            ($known.Contains($front) -or $known.Contains([AvenPinnedInput]::ModalOwner($front)))) 'Activation source is outside this owned case.'
        Feature-Require ([AvenPinnedInput]::SetForegroundWindow($Owner)) 'Could not explicitly activate the known owned window.'
        $null=Wait-For 'exact owned activation' {if([AvenPinnedInput]::GetForegroundWindow() -eq $Owner){$true}}
    }
    function Aux-Page([IntPtr]$Owner) {
        $featureOwner=$Owner
        Wait-For 'one actual owned auxiliary fixture page' {Feature-Page}
    }
    function Aux-QuickClickDraft($Page) {
        $bounds=$Page.field.Current.BoundingRectangle
        Feature-Require (!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4) 'Quick View draft has no physical target.'
        $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
        $hit=[AvenPinnedInput]::QuickViewPageHit($primary,$quick,$featurePid,$Page.viewport,$x,$y)
        Feature-Require ($hit -ne [IntPtr]::Zero) 'The exact Quick View draft is not its native page target.'
        [AvenPinnedInput]::ClickQuickViewPage($primary,$quick,$featurePid,$Page.viewport,$hit,$x,$y,[Func[bool]]{
            $now=Feature-Page
            $now -and $now.id -ceq $Page.id -and $now.token -ceq $Page.token -and
                $now.viewport -eq $Page.viewport -and $now.field.Current.BoundingRectangle.Equals($bounds)
        })
        $null=Wait-For 'one Quick View draft click focuses its exact field and renderer' {
            $focus=Feature-Focus
            if($focus -and $focus.front -eq $quick -and $focus.id -ceq $Page.id -and
                [AvenPinnedInput]::ClassName($focus.native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                [AvenPinnedInput]::GetParent($focus.native) -eq $Page.viewport){$true}
        }
    }
    function Aux-CloseQuick {
        $close=Wait-For 'one enabled owned Close Quick View action' {Feature-One 'Close Quick View' $featureButton}
        Feature-Require $close.Current.IsEnabled 'Quick View close action is disabled.'
        $id=$close.GetRuntimeId()-join ',';$bounds=$close.Current.BoundingRectangle
        Feature-Require (!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4) 'Quick View close action has no physical rectangle.'
        $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
        $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y);$site=[AvenPinnedInput]::DirectChild($quick,$hit)
        Feature-Require ($hit -ne [IntPtr]::Zero -and
            [AvenPinnedInput]::QuickViewIslandHit($primary,$quick,$featurePid,$site,$x,$y) -eq $hit) 'Quick View close lost its exact owned XAML target.'
        [AvenPinnedInput]::ClickQuickViewIsland($primary,$quick,$featurePid,$site,$hit,$x,$y,[Func[bool]]{
            $now=Feature-One 'Close Quick View' $featureButton;$page=Feature-Page
            $now -and $page -and ($now.GetRuntimeId()-join ',') -ceq $id -and
                $now.Current.IsEnabled -and $now.Current.BoundingRectangle.Equals($bounds) -and
                $page.id -ceq $pages.quick.id -and $page.token -ceq $pages.quick.token
        })
    }
    function Aux-PrivateSpace([ValidateSet('unlocked','locked')][string]$Access) {
        $selectionOwner=$featureOwner
        Feature-Require ($selectionOwner -in @($primary,$child) -and $known.Contains($selectionOwner) -and
            [AvenPinnedInput]::Owner($selectionOwner) -eq $featurePid) 'Private selection lost its exact regular owner.'
        $label='Space '+$privateName+', '+$Access+' private Space'
        Feature-Button $label
        $null=Wait-For 'exact protected footer selection after one physical click' {
            if($featureOwner -ne $selectionOwner){return}
            $button=Feature-One $label $featureButton
            if(!$button){return}
            if($selectionOwner -ne $featurePrimary) {
                if($button.Current.ItemStatus -ceq 'Selected'){$true}
            } else {
                $state=Saved-Workspace
                $selected=@($state.spaces|Where-Object {$_.id -ceq $state.selectedSpaceID})
                if($selected.Count -eq 1 -and $selected[0].id -ceq $privateID -and
                    $selected[0].name -ceq $privateName){$true}
            }
        }
    }
    function Aux-TrustedCounts {
        $events=@((Fixture-State).events);$counts=[ordered]@{}
        foreach($key in $pages.Keys) {
            $prefix='/event/feature/'+$pages[$key].token+'/'
            $counts[$key]=@($events|Where-Object {$_.StartsWith($prefix+'input/',[StringComparison]::Ordinal) -or
                $_.StartsWith($prefix+'page-pointer/',[StringComparison]::Ordinal)}).Count
        }
        $counts|ConvertTo-Json -Compress
    }

    # The child is created AFTER the private profile is already unlocked.
    Feature-Click $pages.primary.field $pages.primary.viewport
    Feature-Key ControlN
    $child=Wait-For 'one newly opened regular owner from the unlocked private Space' {
        $items=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));if($items.Count -eq 1){$items[0]}
    }
    Feature-Require ([AvenPinnedInput]::ClassName($child) -ceq 'AvenRegularChildIslandWindow' -and
        [AvenPinnedInput]::GetAncestor($child,2) -eq $child) 'The second owner is not the expected regular child.'
    $ownerPID=0
    Feature-Require ([AvenPinnedInput]::GetWindowThreadProcessId($child,[ref]$ownerPID) -eq $ownerThread -and $ownerPID -eq $featurePid) 'The regular child belongs to another thread/process.'
    $known.Add($child);$featureOwner=$child
    $null=Feature-Command;Feature-Key Escape
    Aux-PrivateSpace unlocked
    Feature-Navigate ($script:seed.origin+'/feature-page?spaces-protection=1&aux=child')
    $pages.child=Aux-Page $child
    Feature-Click $pages.child.field $pages.child.viewport
    Feature-Type $pages.child.field 'owned protected child draft' -Replace
    $pages.child=Feature-Page
    Feature-Require ($pages.child.token -cne $pages.primary.token) 'Child navigation replaced the primary document.'
    $proof.checks.Add('second-regular-owner-opened-after-private-unlock')

    $proof.glance_action=[ordered]@{click_attempts=0;readiness=[Collections.Generic.List[object]]::new()}
    $glanceAction=$proof.glance_action
    $glanceBefore=@([AvenPinnedInput]::CompleteOwnedWindows($featurePid))
    Feature-Button 'Aven Menu'
    $glanceStable=@{id='';bounds=$null;popup=0;clock=[Diagnostics.Stopwatch]::StartNew()}
    $item=Wait-For 'settled exact owned New Glance command before one click' {
        $current=Feature-One 'New Glance' $featureMenuItem
        if(!$current -or !$current.Current.IsEnabled){$glanceStable.clock.Restart();return}
        $bounds=$current.Current.BoundingRectangle;$id=$current.GetRuntimeId()-join ','
        if($bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4){$glanceStable.clock.Restart();return}
        $x=[int][Math]::Floor($bounds.X+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Y+$bounds.Height/2)
        $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y);$popup=[AvenPinnedInput]::GetAncestor($hit,2)
        $owned=([AvenPinnedInput]::Owner($hit) -eq $featurePid -and
            [AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
            [AvenPinnedInput]::ModalOwner($popup) -eq $featureOwner -and
            [AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::IsWindowEnabled($popup))
        $node=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($x,$y));$atPoint=$false
        $popupRootOnly=($node -and $node.Current.ProcessId -eq $featurePid -and
            $node.Current.NativeWindowHandle -eq $popup.ToInt64() -and
            $node.Current.ClassName -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
            $node.Current.BoundingRectangle.Contains($x,$y))
        for($depth=0;$node -and $depth -lt 12;$depth++){
            if($node.Current.ProcessId -ne $featurePid){break}
            if(($node.GetRuntimeId()-join ',') -ceq $id){$atPoint=$true;break}
            $node=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($node)
        }
        $same=($glanceStable.id -ceq $id -and $glanceStable.bounds -and
            $glanceStable.bounds.Equals($bounds) -and $glanceStable.popup -eq $popup.ToInt64())
        $glanceAction.readiness.Add(@{id=$id;
            bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height);point=@($x,$y);
            hit=$hit.ToInt64();hit_class=[AvenPinnedInput]::ClassName($hit);popup=$popup.ToInt64();
            owner=$featureOwner.ToInt64();owned=$owned;item_at_point=$atPoint;popup_root_only=$popupRootOnly;
            stable=$same})
        if(!$owned -or !($atPoint -or $popupRootOnly) -or !$same){
            $glanceStable.id=$id;$glanceStable.bounds=$bounds;$glanceStable.popup=$popup.ToInt64();$glanceStable.clock.Restart();return
        }
        if($glanceStable.clock.ElapsedMilliseconds -ge 100){$current}
    }
    Feature-Require (($item.GetRuntimeId()-join ',') -ceq $glanceStable.id -and
        $item.Current.BoundingRectangle.Equals($glanceStable.bounds)) 'New Glance changed before its one click.'
    $glanceAction.click_attempts=1
    Feature-Click $item
    $glance=Wait-For 'one new independent owned Glance' {
        $items=@([AvenPinnedInput]::CompleteOwnedWindows($featurePid)|Where-Object {
            $_ -notin $glanceBefore -and [AvenPinnedInput]::WindowTitle($_) -ceq ('Glance '+[char]0x2014+' Aven') -and
            [AvenPinnedInput]::IsWindowVisible($_) -and [AvenPinnedInput]::IsWindowEnabled($_) -and
            [AvenPinnedInput]::GetAncestor($_,2) -eq $_ -and [AvenPinnedInput]::ModalOwner($_) -eq [IntPtr]::Zero
        });if($items.Count -eq 1){$items[0]}
    }
    $ownerPID=0
    Feature-Require ([AvenPinnedInput]::GetWindowThreadProcessId($glance,[ref]$ownerPID) -eq $ownerThread -and
        $ownerPID -eq $featurePid) 'Glance belongs to another thread/process.'
    $known.Add($glance)
    if([AvenPinnedInput]::GetForegroundWindow() -ne $glance){Aux-Activate $glance}
    $featureOwner=$glance
    $address=Wait-For 'owned Glance address' {Feature-One 'Glance address' $featureEdit}
    Feature-Click $address
    Feature-Type $address ($script:seed.origin+'/feature-page?spaces-protection=1&aux=glance') -Replace
    Feature-Key Enter ($address.GetRuntimeId()-join ',')
    $pages.glance=Aux-Page $glance
    $proof.glance_page_activation=[ordered]@{click_attempts=0;readiness=[Collections.Generic.List[object]]::new()}
    $activation=$proof.glance_page_activation
    $glancePageStable=@{key='';clock=[Diagnostics.Stopwatch]::StartNew()}
    $null=Wait-For 'same Glance document ready and settled before its one field click' {
        $current=Feature-Page;$state=Fixture-State
        if(!$current -or $current.token -cne $pages.glance.token -or $current.id -cne $pages.glance.id -or $current.viewport -ne $pages.glance.viewport){$glancePageStable.clock.Restart();return}
        $r=$current.field.Current.BoundingRectangle
        $ready=@($state.events|Where-Object {$_.StartsWith('/event/feature/'+$current.token+'/ready/',[StringComparison]::Ordinal)}).Count -eq 1
        $loading=[bool](Feature-One ('Loading'+[char]0x2026) ([Windows.Automation.ControlType]::Text))
        $addressVisible=[bool](Feature-One 'Glance address' $featureEdit)
        $key=$current.token+':'+$current.id+':'+$current.viewport.ToInt64()+':'+(@($r.X,$r.Y,$r.Width,$r.Height)-join ',')
        $same=$glancePageStable.key -ceq $key
        $activation.readiness.Add(@{token=$current.token;id=$current.id;viewport=$current.viewport.ToInt64();bounds=@($r.X,$r.Y,$r.Width,$r.Height);ready_beacon=$ready;loading=$loading;address_visible=$addressVisible;same=$same;stable_ms=$glancePageStable.clock.ElapsedMilliseconds})
        if(!$ready -or $loading -or $addressVisible -or !$same){$glancePageStable.key=$key;$glancePageStable.clock.Restart();return}
        if($glancePageStable.clock.ElapsedMilliseconds -ge 100){$true}
    }
    $activation.first_click_pointer_before=(Feature-DomWitness $pages.glance).pointer_count
    $activation.click_attempts=1
    Feature-Click $pages.glance.field $pages.glance.viewport
    $null=Wait-For 'one Glance page click increments trusted pointer and focuses its exact field and renderer' {
        $current=Feature-Page;$focus=Feature-Focus
        if(!$current -or $current.token -cne $pages.glance.token -or $current.id -cne $pages.glance.id -or
            $current.viewport -ne $pages.glance.viewport -or !$focus -or $focus.id -cne $pages.glance.id -or
            [AvenPinnedInput]::ClassName($focus.native) -cne 'Chrome_RenderWidgetHostHWND' -or
            [AvenPinnedInput]::GetParent($focus.native) -ne $pages.glance.viewport){return}
        $dom=Feature-DomWitness $current
        if($dom.pointer_count -gt $activation.first_click_pointer_before){$activation.first_click_pointer_after=$dom.pointer_count;$true}
    }
    Feature-Type $pages.glance.field 'owned protected Glance draft' -Replace
    $null=Wait-For 'same Glance document records trusted typed input' {
        if((Feature-DomWitness $pages.glance).trusted_input -ceq 'owned protected Glance draft'){$true}
    }
    $pages.glance=Feature-Page

    Aux-Activate $primary;$featureOwner=$primary
    $null=Feature-Retained $pages.primary
    Feature-Require (@([AvenPinnedInput]::CompleteOwnedWindows($featurePid)|Where-Object {
        [AvenPinnedInput]::ClassName($_) -ceq 'AvenQuickView'}).Count -eq 0) 'This witness requires the existing single Quick View slot to be empty.'
    $root=[Windows.Automation.AutomationElement]::FromHandle($pages.primary.viewport)
    $link=Find-Named $root 'Preview protection fixture' ([Windows.Automation.ControlType]::Hyperlink)
    Feature-Require ([bool]$link) 'The opted-in protection preview link is missing.'
    $link.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
    $proof.quick_view_open=[ordered]@{shift_click_attempts=0;readiness=[Collections.Generic.List[object]]::new()}
    $quickLinkStable=@{id='';bounds=$null;clock=[Diagnostics.Stopwatch]::StartNew()}
    $link=Wait-For 'same source and Quick View hyperlink settle after scrolling before one Shift-click' {
        $currentRoot=[Windows.Automation.AutomationElement]::FromHandle($pages.primary.viewport)
        $document=Find-Named $currentRoot ('Feature document '+$pages.primary.token) ([Windows.Automation.ControlType]::Text)
        $currentField=Find-Named $currentRoot 'Feature draft' $featureEdit
        $candidate=Find-Named $currentRoot 'Preview protection fixture' ([Windows.Automation.ControlType]::Hyperlink)
        $fieldID=if($currentField){$currentField.GetRuntimeId()-join ','}else{''}
        $oldFieldID=$pages.primary.field.GetRuntimeId()-join ','
        $linkIDNow=if($candidate){$candidate.GetRuntimeId()-join ','}else{''}
        $rect=if($candidate){$candidate.Current.BoundingRectangle}else{[Windows.Rect]::Empty}
        $visible=$candidate -and !$candidate.Current.IsOffscreen -and $candidate.Current.IsEnabled -and $candidate.Current.ProcessId -eq $featurePid -and !$rect.IsEmpty -and $rect.Width -ge 4 -and $rect.Height -ge 4
        $hit=[IntPtr]::Zero
        if($visible){$hit=[AvenPinnedInput]::PageHit($primary,$featurePid,[int][Math]::Floor($rect.Left+$rect.Width/2),[int][Math]::Floor($rect.Top+$rect.Height/2))}
        $sourceSame=$document -and $fieldID -ceq $pages.primary.id -and $oldFieldID -ceq $pages.primary.id -and [AvenPinnedInput]::GetParent($pages.primary.viewport) -eq $primary
        $same=$linkIDNow -ceq $quickLinkStable.id -and $quickLinkStable.bounds -and $quickLinkStable.bounds.Equals($rect)
        $proof.quick_view_open.readiness.Add(@{document_present=[bool]$document;expected_field_id=$pages.primary.id;field_id=$fieldID;old_field_id=$oldFieldID;link_id=$linkIDNow;bounds=@($rect.X,$rect.Y,$rect.Width,$rect.Height);visible=[bool]$visible;page_hit=$hit.ToInt64();viewport=$pages.primary.viewport.ToInt64();source_same=[bool]$sourceSame;stable=[bool]$same;stable_ms=$quickLinkStable.clock.ElapsedMilliseconds;foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64()})
        if(!$sourceSame -or !$visible -or $hit -ne $pages.primary.viewport -or !$same -or [AvenPinnedInput]::GetForegroundWindow() -ne $primary){$quickLinkStable.id=$linkIDNow;$quickLinkStable.bounds=$rect;$quickLinkStable.clock.Restart();return}
        if($quickLinkStable.clock.ElapsedMilliseconds -ge 100){$candidate}
    }
    $bounds=$link.Current.BoundingRectangle;$linkID=$link.GetRuntimeId()-join ','
    $sx=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$sy=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
    $proof.quick_view_open.shift_click_attempts=1
    [AvenPinnedInput]::ShiftClickPage($primary,$featurePid,$pages.primary.viewport,$sx,$sy,[Func[bool]]{
        $current=[Windows.Automation.AutomationElement]::FromHandle($pages.primary.viewport)
        (Find-Named $current ('Feature document '+$pages.primary.token) ([Windows.Automation.ControlType]::Text)) -and
            ($pages.primary.field.GetRuntimeId()-join ',') -ceq $pages.primary.id -and
            ($link.GetRuntimeId()-join ',') -ceq $linkID -and $link.Current.BoundingRectangle.Equals($bounds)
    })
    $quick=Wait-For 'one exact owned Quick View' {
        $items=@([AvenPinnedInput]::CompleteOwnedWindows($featurePid)|Where-Object {
            [AvenPinnedInput]::ClassName($_) -ceq 'AvenQuickView' -and [AvenPinnedInput]::ModalOwner($_) -eq $primary -and
            [AvenPinnedInput]::IsWindowVisible($_) -and [AvenPinnedInput]::IsWindowEnabled($_)
        });if($items.Count -eq 1){$items[0]}
    }
    $ownerPID=0
    Feature-Require ([AvenPinnedInput]::GetWindowThreadProcessId($quick,[ref]$ownerPID) -eq $ownerThread -and $ownerPID -eq $featurePid) 'The Quick View belongs to another thread/process.'
    $known.Add($quick);Aux-Activate $quick;$featureOwner=$quick
    $pages.quick=Aux-Page $quick
    Aux-QuickClickDraft $pages.quick
    Feature-Type $pages.quick.field 'owned protected Quick View draft' -Replace
    $pages.quick=Feature-Page
    $proof.owners=@(@{kind='primary';hwnd=$primary.ToInt64()},@{kind='child';hwnd=$child.ToInt64()},
        @{kind='glance';hwnd=$glance.ToInt64()},@{kind='quick';hwnd=$quick.ToInt64()})
    $stability=@{last='';clock=[Diagnostics.Stopwatch]::StartNew()}
    $baseline=Wait-For 'owned trusted-input events settled before lock' {
        $now=Aux-TrustedCounts
        if($now -cne $stability.last){$stability.last=$now;$stability.clock.Restart()}
        if($stability.clock.ElapsedMilliseconds -ge 360){$now}
    }

    Aux-Activate $child;$featureOwner=$child
    Protection-Lock $privateName
    foreach($owner in @($primary,$child)) {
        Aux-Activate $owner;$featureOwner=$owner
        Feature-Require (!(Feature-Page)) 'A locked regular owner still exposes its private page.'
    }
    foreach($key in $pages.Keys) {
        $page=$pages[$key]
        Feature-Require ([AvenPinnedInput]::IsWindow($page.viewport) -and
            [AvenPinnedInput]::Owner($page.viewport) -eq $featurePid -and
            ![AvenPinnedInput]::IsWindowVisible($page.viewport)) 'A protected retained viewport was destroyed or remains visible.'
    }
    Feature-Require (![AvenPinnedInput]::IsWindowVisible($quick) -and
        ![AvenPinnedInput]::IsWindowVisible($glance)) 'A protected auxiliary surface was not parked.'
    foreach($owner in @($primary,$child,$glance,$quick)) {
        try {$exposed=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($owner)) 'Feature draft' $featureEdit}
        catch [Windows.Automation.ElementNotAvailableException] { $exposed = $null }
        Feature-Require (!$exposed) 'A locked owner still exposes its private draft through a fresh accessibility tree.'
    }

    # Edit an ordinary inactive column while the child still selects locked Personal.
    Aux-Activate $child;$featureOwner=$child
    $focus=Feature-Focus
    Feature-Require ([bool]$focus) 'Locked child has no owned focus for global Media.'
    [AvenPinnedInput]::PressControlShiftM($focus.front,$featurePid,$focus.native)
    $null=Wait-For 'locked child owner-only Media has its shared editor' {Feature-One 'Search Media & Clipboard' $featureEdit}
    Protection-OpenManager
    Feature-Button ('Edit '+$ordinaryName)
    $name=Wait-For 'ordinary editor while private previews are parked' {Feature-One 'Name' $featureEdit}
    $ordinaryName+=' Auxiliary'
    Feature-Click $name;Feature-Type $name $ordinaryName -Replace
    Feature-Require (!(Feature-One 'Save' $featureButton)) 'Manager Edit exposes a manual Save action.'
    Feature-Key Escape ($name.GetRuntimeId()-join ',')
    $null=Wait-For 'inactive ordinary dismissal persisted without changing primary selection' {
        $state=Saved-Workspace
        Feature-Require ($state.selectedSpaceID -ceq $privateID) 'Inactive auxiliary edit changed primary selection.'
        if(@($state.spaces|Where-Object {$_.id -ceq $ordinaryID -and $_.name -ceq $ordinaryName}).Count -eq 1 -and
            !(Feature-One 'Name' $featureEdit) -and
            (Feature-One 'Spaces Manager' ([Windows.Automation.ControlType]::Group))){$true}
    }
    Feature-Button 'Back to Browser'
    Feature-Space $ordinaryName
    Feature-Navigate ($script:seed.origin+'/feature-page?spaces-protection=1&aux=ordinary')
    $ordinaryPage=Aux-Page $child
    Feature-Click $ordinaryPage.field $ordinaryPage.viewport
    Feature-Type $ordinaryPage.field 'ordinary input while private previews parked' -Replace
    Feature-Require (![AvenPinnedInput]::IsWindowVisible($quick) -and
        ![AvenPinnedInput]::IsWindowVisible($glance)) 'Ordinary browsing exposed a parked private preview.'
    Aux-PrivateSpace locked
    Protection-Unlock
    Feature-Require ((Aux-TrustedCounts) -ceq $baseline) 'Private pages received trusted pointer/input events during the locked interval.'
    foreach($key in $pages.Keys) {
        Feature-Require (@((Fixture-State).loads.'/feature-page'|Where-Object {$_ -ceq $pages[$key].token}).Count -eq 1) 'A retained protected document reloaded.'
    }

    # Activate each restored surface explicitly. Unlock must not require another grant.
    Aux-Activate $primary
    $null=Wait-For 'same Quick View surface restored after grant' {
        if([AvenPinnedInput]::IsWindowVisible($quick)){$true}
    }
    Aux-Activate $quick;$featureOwner=$quick
    $null=Feature-Retained $pages.quick
    Aux-QuickClickDraft $pages.quick
    Feature-Type $pages.quick.field 'restored Quick View input' -Replace
    Aux-CloseQuick
    $null=Wait-For 'owned Quick View retired normally' {if(![AvenPinnedInput]::IsWindow($quick)){$true}}
    Aux-Activate $primary;$featureOwner=$primary
    $pages.primary.field.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern).ScrollIntoView()
    $null=Feature-Retained $pages.primary
    Feature-Click $pages.primary.field $pages.primary.viewport
    Feature-Type $pages.primary.field 'restored primary input' -Replace
    Feature-Type $pages.primary.field $pages.primary.value -Replace
    $null=Feature-Retained $pages.primary
    $null=Wait-For 'same independent Glance restored after grant' {if([AvenPinnedInput]::IsWindowVisible($glance)){$true}}
    Aux-Activate $glance;$featureOwner=$glance
    $null=Feature-Retained $pages.glance
    Feature-Click $pages.glance.field $pages.glance.viewport
    Feature-Type $pages.glance.field 'restored Glance input' -Replace
    Feature-Key ControlW
    $null=Wait-For 'independent owned Glance retired normally' {if(![AvenPinnedInput]::IsWindow($glance)){$true}}
    Aux-Activate $child;$featureOwner=$child
    $null=Feature-Retained $pages.child
    $proof.child_page_activation=[ordered]@{click_attempts=0;readiness_samples=0}
    $childActivation=$proof.child_page_activation
    $childStable=@{key='';clock=[Diagnostics.Stopwatch]::StartNew()}
    $childTarget=Wait-For 'same restored child document and native target settled before its one field click' {
        $current=Feature-Page
        if(!$current -or $current.token -cne $pages.child.token -or $current.id -cne $pages.child.id -or
            $current.viewport -ne $pages.child.viewport -or $current.value -cne $pages.child.value){$childStable.clock.Restart();return}
        $r=$current.field.Current.BoundingRectangle
        $v=[AvenPinnedInput]::ViewportBounds($child,$featurePid,$current.viewport)
        $x=[int][Math]::Floor($r.Left+$r.Width/2);$y=[int][Math]::Floor($r.Top+$r.Height/2)
        $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
        $ready=@((Fixture-State).events|Where-Object {$_.StartsWith('/event/feature/'+$current.token+'/ready/',[StringComparison]::Ordinal)}).Count -eq 1
        $target=$ready -and [AvenPinnedInput]::GetForegroundWindow() -eq $child -and
            [AvenPinnedInput]::IsWindowVisible($current.viewport) -and [AvenPinnedInput]::IsWindowEnabled($current.viewport) -and
            [AvenPinnedInput]::Owner($hit) -eq $featurePid -and [AvenPinnedInput]::IsWindowVisible($hit) -and
            [AvenPinnedInput]::IsWindowEnabled($hit) -and [AvenPinnedInput]::GetParent($hit) -eq $current.viewport -and
            [AvenPinnedInput]::ClassName($hit) -ceq 'Chrome_RenderWidgetHostHWND' -and
            [AvenPinnedInput]::PageHit($child,$featurePid,$x,$y) -eq $current.viewport
        $key=$current.token+':'+$current.id+':'+$current.viewport.ToInt64()+':'+$hit.ToInt64()+':'+(@($r.X,$r.Y,$r.Width,$r.Height,$v.X,$v.Y,$v.Width,$v.Height)-join ',')
        $childActivation.readiness_samples++
        $childActivation.readiness=@{token=$current.token;id=$current.id;viewport=$current.viewport.ToInt64();
            field_bounds=@($r.X,$r.Y,$r.Width,$r.Height);viewport_bounds=@($v.X,$v.Y,$v.Width,$v.Height);
            hit=$hit.ToInt64();ready_beacon=$ready;target_ready=$target;stable_ms=$childStable.clock.ElapsedMilliseconds}
        if(!$target -or $childStable.key -cne $key){$childStable.key=$key;$childStable.clock.Restart();return}
        if($childStable.clock.ElapsedMilliseconds -ge 100){[pscustomobject]@{x=$x;y=$y;hit=$hit}}
    }
    $x=$childTarget.x;$y=$childTarget.y;$hit=$childTarget.hit
    $childNative=[AvenPinnedInput]::FocusedWindow($child)
    $childActivation.before=@{dom=(Feature-DomWitness $pages.child);foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();
        native=$childNative.ToInt64();native_class=[AvenPinnedInput]::ClassName($childNative);gui=[AvenPinnedInput]::ProbeGuiState($child);
        hit=$hit.ToInt64();hit_parent=[AvenPinnedInput]::GetParent($hit).ToInt64();hit_root=[AvenPinnedInput]::GetAncestor($hit,2).ToInt64()}
    $childGlobal=[Windows.Automation.AutomationElement]::FocusedElement
    if($childGlobal -and $childGlobal.Current.ProcessId -eq $featurePid){$childActivation.before.global=@{
        id=($childGlobal.GetRuntimeId()-join ',');type=$childGlobal.Current.ControlType.ProgrammaticName;focused=$childGlobal.Current.HasKeyboardFocus}}
    try {
        $childActivation.click_attempts=1
        Feature-Click $pages.child.field $pages.child.viewport
        Feature-Type $pages.child.field 'restored child input' -Replace
    } finally {
        try {
            $childNative=[AvenPinnedInput]::FocusedWindow($child)
            $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
            $childActivation.after=@{dom=(Feature-DomWitness $pages.child);foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();
                native=$childNative.ToInt64();native_class=[AvenPinnedInput]::ClassName($childNative);gui=[AvenPinnedInput]::ProbeGuiState($child);
                hit=$hit.ToInt64();hit_parent=[AvenPinnedInput]::GetParent($hit).ToInt64();hit_root=[AvenPinnedInput]::GetAncestor($hit,2).ToInt64()}
            $childGlobal=[Windows.Automation.AutomationElement]::FocusedElement
            if($childGlobal -and $childGlobal.Current.ProcessId -eq $featurePid){$childActivation.after.global=@{
                id=($childGlobal.GetRuntimeId()-join ',');type=$childGlobal.Current.ControlType.ProgrammaticName;focused=$childGlobal.Current.HasKeyboardFocus}}
        } catch {$childActivation.observation_error=$_.Exception.GetBaseException().GetType().Name}
    }
    Feature-Require ([AvenPinnedInput]::PostMessage($child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request exact normal child retirement.'
    $null=Wait-For 'second regular owner retired normally' {if(![AvenPinnedInput]::IsWindow($child)){$true}}
    Aux-Activate $primary;$featureOwner=$primary
    $null=Feature-Retained $pages.primary
    $proof.checks.Add('two-regular-owners-and-independent-Glance-QuickView-hide-on-shared-lock')
    $proof.checks.Add('ordinary-inactive-edit-and-real-input-while-private-previews-parked')
    $proof.checks.Add('one-proof-retains-four-document-identities-and-restores-real-input')
    $proof.passed=$true;$proof.phase='normal-owned-retirement'
}

function Invoke-PinnedLibraryWitness($Original) {
    $library = [ordered]@{ basis='pending actual pinned Windows execution'; dock=$Dock; owners=[Collections.Generic.List[object]]::new(); checks=[Collections.Generic.List[string]]::new() }
    $feature.library=$library
    $linkType=[Windows.Automation.ControlType]::Hyperlink
    $textType=[Windows.Automation.ControlType]::Text
    function Library-Search([ValidateSet('Archive','Downloads','Media')][string]$Section) {
        $name=if($Section -ceq 'Archive'){'Search Archived Tabs'}elseif($Section -ceq 'Media'){'Search Media & Clipboard'}else{'Search Downloads'}
        $searchOwner=$featureOwner; $searchPid=$featurePid; $sourceViewport=$Original.viewport
        try {
            Wait-For "focused owned $Section Library search" {
                $field=Feature-One $name $featureEdit; $focus=Feature-Focus
                if($field -and $focus -and $focus.front -eq $featureOwner -and
                    $focus.id -ceq ($field.GetRuntimeId()-join ',')){$field}
            }
        } catch {
            if($_.Exception.Message -cne "Timed out waiting for focused owned $Section Library search."){throw}
            $searchFailure=$_
            $sample=[ordered]@{section=$Section;owner=$searchOwner.ToInt64();pid=$searchPid;search_count=0;search=@();search_complete=$false}
            $library.search_timeout=$sample
            try {
                $front=[AvenPinnedInput]::GetForegroundWindow();$gui=[AvenPinnedInput]::ProbeGuiState($searchOwner)
                $native=[AvenPinnedInput]::FocusedWindow($searchOwner)
                $sample.owner_state=@{exists=[AvenPinnedInput]::IsWindow($searchOwner);pid=[AvenPinnedInput]::Owner($searchOwner);
                    class=[AvenPinnedInput]::ClassName($searchOwner);visible=[AvenPinnedInput]::IsWindowVisible($searchOwner);enabled=[AvenPinnedInput]::IsWindowEnabled($searchOwner)}
                $sample.foreground=@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front);
                    owner=[AvenPinnedInput]::ModalOwner($front).ToInt64();root_owner=[AvenPinnedInput]::GetAncestor($front,3).ToInt64()}
                $sample.native=@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);class=[AvenPinnedInput]::ClassName($native);
                    parent=[AvenPinnedInput]::GetParent($native).ToInt64();root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64()}
                $sample.gui=$gui
                if($gui.Count -eq 7){$menu=[IntPtr]$gui[5];$sample.menu_owner=@{hwnd=$menu.ToInt64();pid=[AvenPinnedInput]::Owner($menu);class=[AvenPinnedInput]::ClassName($menu)}}
                $sample.original_viewport=@{hwnd=$sourceViewport.ToInt64();pid=[AvenPinnedInput]::Owner($sourceViewport);
                    parent=[AvenPinnedInput]::GetParent($sourceViewport).ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($sourceViewport);enabled=[AvenPinnedInput]::IsWindowEnabled($sourceViewport)}
                $sample.popups=@(foreach($popup in [AvenPinnedInput]::NormalOwnedWindows($searchPid)) {
                    if([AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::ModalOwner($popup) -eq $searchOwner){
                        @{hwnd=$popup.ToInt64();pid=[AvenPinnedInput]::Owner($popup);class=[AvenPinnedInput]::ClassName($popup);
                            owner=[AvenPinnedInput]::ModalOwner($popup).ToInt64();root_owner=[AvenPinnedInput]::GetAncestor($popup,3).ToInt64();enabled=[AvenPinnedInput]::IsWindowEnabled($popup)}
                    }
                })
            } catch {$sample.native_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                $focus=Feature-Focus;$sample.feature_focus=@{found=[bool]$focus}
                if($focus){$sample.feature_focus=@{found=$true;front=$focus.front.ToInt64();native=$focus.native.ToInt64();id=$focus.id}}
                $global=[Windows.Automation.AutomationElement]::FocusedElement
                if($global){$sample.global=@{id=($global.GetRuntimeId()-join ',');name=$global.Current.Name;type=$global.Current.ControlType.ProgrammaticName;
                    pid=$global.Current.ProcessId;focused=$global.Current.HasKeyboardFocus;offscreen=$global.Current.IsOffscreen}}
            } catch {$sample.focus_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                Feature-Require ($featureOwner -eq $searchOwner -and $featurePid -eq $searchPid -and
                    [AvenPinnedInput]::Owner($searchOwner) -eq $searchPid) 'The original Library observation owner retired.'
                $query=[Windows.Automation.AndCondition]::new((Property ([Windows.Automation.AutomationElement]::NameProperty) $name),
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit))
                foreach($root in Feature-Roots){
                    $matchedItems=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query));$sample.search_count+=$matchedItems.Count
                    foreach($field in ($matchedItems|Select-Object -First 4)){
                        $bounds=$field.Current.BoundingRectangle
                        $sample.search+=@{root_id=($root.GetRuntimeId()-join ',');id=($field.GetRuntimeId()-join ',');pid=$field.Current.ProcessId;enabled=$field.Current.IsEnabled;
                            offscreen=$field.Current.IsOffscreen;focused=$field.Current.HasKeyboardFocus;empty=((Field-Value $field) -ceq '');
                            bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)}
                    }
                }
                $sample.search_complete=$true
            } catch {$sample.search_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                $image=Feature-OwnedFailureCapture $searchOwner $searchPid 'library-search-failure'
                if($image){$sample.failure_capture=$image}
            } catch {$sample.capture_error=$_.Exception.GetBaseException().GetType().Name}
            throw $searchFailure
        }
    }
    function Library-RememberEntryFocus {
        $page=Feature-Page;$focus=Feature-Focus
        Feature-Require ($focus -and $focus.front -eq $featureOwner -and
            [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner -and
            [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid -and
            [AvenPinnedInput]::IsDefaultInputDesktop()) 'Library entry lost its exact owned focus.'
        $child=[AvenPinnedInput]::DirectChild($featureOwner,$focus.native)
        $fromRenderer=$page -and $child -eq $page.viewport -and
            [AvenPinnedInput]::ClassName($focus.native) -ceq 'Chrome_RenderWidgetHostHWND'
        if($page){
            Feature-Require ([AvenPinnedInput]::GetParent($page.viewport) -eq $featureOwner -and
                [AvenPinnedInput]::Owner($page.viewport) -eq $featurePid) 'Library entry lost its exact retained viewport.'
            if(!$fromRenderer){
                Feature-Require ($child -ne [IntPtr]::Zero -and [AvenPinnedInput]::GetParent($child) -eq $featureOwner -and
                    [AvenPinnedInput]::GetAncestor($focus.native,2) -eq $featureOwner -and
                    [AvenPinnedInput]::Owner($child) -eq $featurePid -and [AvenPinnedInput]::Owner($focus.native) -eq $featurePid -and
                    [AvenPinnedInput]::ClassName($child) -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge' -and
                    [AvenPinnedInput]::ClassName($focus.native) -ceq 'InputSiteWindowClass') 'Library entry needs exact owned renderer or WinUI focus.'
            }
        }
        if(!$library.entry_focus){$library.entry_focus=@{}}
        $key=[string]$featurePid+':'+$featureOwner.ToInt64()
        $library.entry_focus[$key]=[ordered]@{owner=$featureOwner.ToInt64();pid=$featurePid;focus_id=$focus.id;native=$focus.native.ToInt64();
            from_renderer=[bool]$fromRenderer;blank=(!$page);viewport=$(if($page){$page.viewport.ToInt64()}else{0});document=$(if($page){$page.token}else{$null});edit_id=$(if($page){$page.id}else{$null})}
    }
    function Library-OpenArchive {
        Library-RememberEntryFocus
        Feature-Button 'Aven Menu'
        if(!$library.Contains('archive_menu_clicks')){$library.archive_menu_clicks=[Collections.Generic.List[object]]::new()}
        $observation=[ordered]@{section='Archive'}
        $library.archive_menu_clicks.Add($observation)
        Feature-Click (Wait-For 'real Archived Tabs Aven-menu item' {Feature-One 'Archived Tabs' $featureMenuItem}) -CreateMenuObservation $observation
        Library-Search Archive
    }
    function Library-OpenDownloads {
        $downloads=Wait-For 'one actual footer Downloads control' {
            $matchedItems=@(foreach($root in Feature-Roots){
                foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton))){
                    if($node.Current.ProcessId -eq $featurePid -and !$node.Current.IsOffscreen -and
                        $node.Current.IsEnabled -and $node.Current.Name -cmatch '^Downloads(?:, [0-9]+ in progress)?$'){$node}
                }
            })
            if($matchedItems.Count -gt 1){throw 'Ambiguous footer Downloads control.'}
            if($matchedItems.Count -eq 1){$matchedItems[0]}
        }
        Library-RememberEntryFocus
        Feature-Click $downloads
        Library-Search Downloads
    }
    function Library-Hidden($Before) {
        Feature-Require ([AvenPinnedInput]::Owner($Before.viewport) -eq $featurePid -and
            [AvenPinnedInput]::GetParent($Before.viewport) -eq $featureOwner -and
            [AvenPinnedInput]::IsWindowVisible($Before.viewport) -and
            ![AvenPinnedInput]::IsWindowEnabled($Before.viewport) -and !(Feature-Page)) 'Library did not retain the exact visible, disabled mounted Chromium viewport with its accessible fixture page retired.'
    }
    function Library-Return($Before, [ValidateSet('Escape','ControlW','Back')][string]$Exit='Escape') {
        $key=[string]$featurePid+':'+$featureOwner.ToInt64();$entry=$library.entry_focus[$key]
        Feature-Require ($entry -and !$entry.blank -and $entry.owner -eq $featureOwner.ToInt64() -and $entry.pid -eq $featurePid -and
            $entry.viewport -eq $Before.viewport.ToInt64() -and $entry.document -ceq $Before.token -and $entry.edit_id -ceq $Before.id) 'Library exit lost the exact entry document/owner focus record.'
        $return=[ordered]@{exit=$Exit;expected_owner=$featureOwner.ToInt64();expected_pid=$featurePid;expected_runtime_id=$(if($entry.from_renderer){$entry.focus_id}else{$null});expected_native_focus=$(if($entry.from_renderer){$entry.native}else{$null});original_document_id=$Before.id;from_renderer=$entry.from_renderer;before_input_gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)}
        if(!$library.return_observations){$library.return_observations=[Collections.Generic.List[object]]::new()}
        $library.return_observations.Add($return)
        if($Exit -ceq 'Back'){Feature-Button 'Back to Browser'}else{Feature-Key $Exit}
        $return.after_input_gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)
        Wait-For 'Library retired through its actual exit' {
            !(Feature-One 'Search Downloads' $featureEdit) -and !(Feature-One 'Search Media & Clipboard' $featureEdit) -and !(Feature-One 'Search Archived Tabs' $featureEdit)
        } | Out-Null
        $page=Feature-Retained $Before
        try {
            $focus=Wait-For 'exact original document keyboard focus after Library' {
                $current=Feature-Focus
                if($current -and $current.front -eq $featureOwner){
                    if($entry.from_renderer){
                        if($current.id -ceq $entry.focus_id -and $current.native.ToInt64() -eq $entry.native){$current}
                    }elseif([AvenPinnedInput]::DirectChild($featureOwner,$current.native) -eq $Before.viewport -and
                        [AvenPinnedInput]::ClassName($current.native) -ceq 'Chrome_RenderWidgetHostHWND'){$current}
                }
            }
        } catch {
            $failure=$_
            try {
                $front=[AvenPinnedInput]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($featureOwner)
                $return.failure_utc=[DateTime]::UtcNow.ToString('o')
                $return.foreground=@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front);exact_owner=($front -eq $featureOwner)}
                $return.native_focus=@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);class=[AvenPinnedInput]::ClassName($native)}
                $gui=[AvenPinnedInput]::ProbeGuiState($featureOwner);$return.failure_gui=$gui
                if($gui.Length -eq 7){$capture=[IntPtr]$gui[4];$return.capture=@{hwnd=$capture.ToInt64();pid=[AvenPinnedInput]::Owner($capture);class=[AvenPinnedInput]::ClassName($capture)}}
                $return.default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
                $item=[Windows.Automation.AutomationElement]::FocusedElement
                if($item){$state=$item.Current;$return.uia_focus=@{pid=$state.ProcessId;type=$state.ControlType.ProgrammaticName}
                    if($state.ProcessId -eq $featurePid){$return.uia_focus.id=$item.GetRuntimeId()-join ',';$return.uia_focus.name=$state.Name;$return.uia_focus.has_keyboard_focus=$state.HasKeyboardFocus}}
                if($front -eq $featureOwner){$return.image=Feature-OwnedFailureCapture $featureOwner $featurePid ('library-return-focus-'+$library.return_observations.Count)}
            } catch {$return.observation_error=$_.Exception.GetBaseException().GetType().Name}
            throw $failure
        }
        Feature-Require ($focus.item.Current.ProcessId -eq $featurePid -and $page.value -ceq $Before.value) 'Library changed its source draft or focus owner.'
        $library.entry_focus.Remove($key)
    }
    function Library-Query($Field,[string]$Text) {
        Feature-Click $Field
        Feature-Type $Field $Text -Replace
    }
    function Library-Section([ValidateSet('Archived Tabs','Downloads','Media')][string]$Name) {
        Feature-Button $Name
        if($Name -ceq 'Downloads'){Library-Search Downloads}elseif($Name -ceq 'Media'){Library-Search Media}else{Library-Search Archive}
    }
    function Library-DownloadRow([string]$Name,[switch]$Any) {
        $prefix=$Name+', ';$seen=@{}
        $matchedItems=@(foreach($root in Feature-Roots){
            $query=Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton
            foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$query)){
                $state=$node.Current;$id=$node.GetRuntimeId()-join ',';$bounds=$state.BoundingRectangle
                if($state.ProcessId -eq $featurePid -and $state.IsEnabled -and
                    $state.Name.StartsWith($prefix,[StringComparison]::Ordinal) -and $state.Name.Length -gt $prefix.Length -and
                    ($Any -or (!$state.IsOffscreen -and !$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4)) -and
                    !$seen.ContainsKey($id)){$seen[$id]=$true;$node}
            }
        })
        Feature-Require ($matchedItems.Count -le 1) "Ambiguous owned Library row: $Name"
        if($matchedItems.Count -eq 1){$matchedItems[0]}
    }
    function Library-OwnedNamed([string]$Name) {
        $matchedItems=@(foreach($root in Feature-Roots){
            $query=Property ([Windows.Automation.AutomationElement]::NameProperty) $Name
            foreach($node in $root.FindAll([Windows.Automation.TreeScope]::Descendants,$query)){
                if($node.Current.ProcessId -eq $featurePid -and !$node.Current.IsOffscreen -and
                    $node.Current.BoundingRectangle.Width -ge 4 -and $node.Current.BoundingRectangle.Height -ge 4){$node}
            }
        })
        Feature-Require ($matchedItems.Count -le 1) "Ambiguous owned Library control: $Name"
        if($matchedItems.Count -eq 1){$matchedItems[0]}
    }
    function Library-Capture([string]$Label) {
        if (!$CaptureHelper) { return }
        $frame=([Windows.Automation.AutomationElement]::FromHandle($featureOwner)).Current.BoundingRectangle
        Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner) 'Library capture requires its exact foreground owner.'
        $image=Feature-OwnedFailureCapture $featureOwner $featurePid $Label
        Feature-Require ($image -and [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner -and
            ([Windows.Automation.AutomationElement]::FromHandle($featureOwner)).Current.BoundingRectangle.Equals($frame)) 'Library capture lost its exact owned frame.'
        $image
    }
    function Library-ScrollBottom {
        $scroll=Wait-For 'owned native Download results scroll pattern' {
            foreach($root in Feature-Roots){
                $node=Find-Named $root 'Download results'
                if($node -and $node.Current.ProcessId -eq $featurePid -and !$node.Current.IsOffscreen){
                    $pattern=$null
                    if($node.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$pattern)){
                        [pscustomobject]@{node=$node;pattern=$pattern;id=($node.GetRuntimeId()-join ',')}
                    }
                }
            }
        }
        Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner -and
            ($scroll.node.GetRuntimeId()-join ',') -ceq $scroll.id) 'The Library scroll owner changed.'
        $scroll.pattern.SetScrollPercent(-1,100)
    }
    function Library-Download([string]$ProfileKey,[switch]$Held,[ValidateSet('txt','png','pdf','wav','mp4')][string]$Kind='txt') {
        $page=Feature-Page
        $label=if($Held){'Start held Library download'}elseif($Kind -ceq 'png'){'Download Library PNG'}elseif($Kind -ceq 'pdf'){'Download Library PDF'}elseif($Kind -ceq 'wav'){'Download Library Audio'}elseif($Kind -ceq 'mp4'){'Download Library Video'}else{'Download Library fixture'}
        $root=[Windows.Automation.AutomationElement]::FromHandle($page.viewport)
        $link=Find-Named $root $label $linkType
        Feature-Require ([bool]$link) 'The actual loopback page has no download link.'
        $before=@((Fixture-State).downloads).Count
        Feature-Click $link $page.viewport
        Wait-For 'one trusted Chromium attachment request' {
            $rows=@((Fixture-State).downloads)
            if($rows.Count -eq $before+1){
                $row=$rows[-1]
                Feature-Require ($row.profile -ceq $ProfileKey -and $row.cookie_matches) 'The real download used the wrong regular cookie/profile context.'
                $row
            }
        }
    }
    function Library-File($Row) {
        $profileIdentifier=$script:seed.spaces.($Row.profile).profileID
        $folder=[IO.Path]::GetFullPath((Join-Path (Join-Path $temp 'downloads') $profileIdentifier))
        $path=Join-Path $folder $Row.name
        Wait-For 'the exact real Chromium completion file and payload' {
            if(!(Test-Path -LiteralPath $path -PathType Leaf)){return}
            $file=Get-Item -LiteralPath $path -Force
            Feature-Require ($file.Directory.FullName -ieq $folder -and
                !($file.Attributes -band [IO.FileAttributes]::ReparsePoint)) 'The completion escaped its disposable profile directory.'
            if((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ieq $Row.sha256){$path}
        }
    }
    function Library-Filter([string]$Group,[string]$Choice) {
        Feature-Button 'Filter Downloads'
        if($Group){
            $groupItem=Wait-For "actual Library $Group filter submenu" {Feature-One $Group $featureMenuItem}
            Feature-Click $groupItem
        }
        $choiceItem=Wait-For "actual Library filter choice $Choice" {Feature-One $Choice $featureMenuItem}
        Feature-Click $choiceItem
    }
    function Library-CreateArchive([string]$ProfileKey) {
        $before=Saved-Workspace
        Feature-Key ControlT
        $field=Feature-Command
        $url=$script:seed.origin+'/library-archive-'+$ProfileKey
        Feature-Type $field $url -Replace; Feature-Key Enter
        $document=Wait-For 'real newly loaded archive candidate document in its exact owned viewport' {
            $pages=@(foreach($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
                if([AvenPinnedInput]::GetParent($viewport) -ne $featureOwner -or
                    [AvenPinnedInput]::Owner($viewport) -ne $featurePid -or
                    [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1'){continue}
                $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
                $query=[Windows.Automation.AndCondition]::new(
                    (Property ([Windows.Automation.AutomationElement]::NameProperty) 'Archive candidate draft'),
                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit))
                $drafts=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query) | Where-Object {
                    $_.Current.ProcessId -eq $featurePid -and !$_.Current.IsOffscreen -and $_.Current.IsEnabled
                })
                Feature-Require ($drafts.Count -le 1) 'The archive candidate has ambiguous draft fields.'
                if($drafts.Count -eq 1){[pscustomobject]@{viewport=$viewport;field=$drafts[0]}}
            })
            Feature-Require ($pages.Count -le 1) 'More than one owned archive candidate document is exposed.'
            if($pages.Count -eq 1){$pages[0]}
        }
        $draft=$document.field
        Feature-Click $draft $document.viewport
        Feature-Type $draft ('archive-'+$ProfileKey)
        $current=Saved-Workspace
        $created=@($current.spaces.tabs | Where-Object {$_.url -ceq $url})
        Feature-Require ($created.Count -eq 1) 'The real candidate has no unique Swift tab identity.'
        Feature-Key ControlW
        Wait-For 'actual UI close committed a shared archive row' {
            $rows=@((Saved-Workspace).archivedTabs | Where-Object {$_.tab.id -ceq $created[0].id})
            if($rows.Count -eq 1){$rows[0]}
        }
    }
    function Library-ExplorerHandles {
        $shell=New-Object -ComObject Shell.Application
        try{@($shell.Windows() | ForEach-Object {[long]$_.HWND})}
        finally{[Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) | Out-Null}
    }
    function Library-NoShell($Before,[string]$Reason) {
        $watch=[Diagnostics.Stopwatch]::StartNew()
        Wait-For $Reason {
            Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner) 'A refused Library action moved foreground.'
            $after=@(Library-ExplorerHandles)
            Feature-Require (@($after | Where-Object {$_ -notin $Before}).Count -eq 0) 'A refused Library action opened a File Explorer window.'
            $watch.ElapsedMilliseconds -ge 600
        } | Out-Null
    }
    function Library-RevealRefusals($Source,$Row) {
        $path=Library-File $Row
        $field=Library-OpenDownloads
        Library-Query $field $Row.name
        $reveal=Wait-For 'one real current reveal button' {Feature-One ('Show '+$Row.name+' in File Explorer') $featureButton}
        $before=@(Library-ExplorerHandles)
        $hold=$null
        try{
            $hold=[IO.File]::Open($path,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None)
            Feature-Click $reveal
            Wait-For 'temporary real file-inspection refusal' {Feature-One 'Could not show this download in File Explorer. Try again.' $textType} | Out-Null
            Library-NoShell $before 'locked file never reaches Shell'
        }finally{if($hold){$hold.Dispose()}}
        $stale=Wait-For 'same verified row after temporary refusal' {Feature-One ('Show '+$Row.name+' in File Explorer') $featureButton}
        Library-Query (Library-Search Downloads) 'nothing-matches-library-stale'
        try {
            $stale.GetCurrentPattern([Windows.Automation.InvokePattern]::Pattern).Invoke()
            $staleDisposition='stale-native-invoke-refused'
        } catch [Windows.Automation.ElementNotAvailableException], [InvalidOperationException] {
            $staleDisposition='native-control-retired'
        }
        Library-NoShell $before 'stale native control/token never reaches Shell'
        Feature-Require ((Field-Value (Library-Search Downloads)) -ceq 'nothing-matches-library-stale') 'A stale control changed the active search.'
        $library.stale_reveal=$staleDisposition
        Library-Return $Source ControlW
        $field=Library-OpenDownloads; Library-Query $field $Row.name
        $reveal=Wait-For 'verified current row before file identity replacement' {Feature-One ('Show '+$Row.name+' in File Explorer') $featureButton}
        $saved=$path+'.fixture-original'
        Feature-Require (!(Test-Path -LiteralPath $saved)) 'The owned replacement backup already exists.'
        $payload=[IO.File]::ReadAllBytes($path)
        try{
            [IO.File]::Move($path,$saved)
            [IO.File]::WriteAllBytes($path,$payload)
            Feature-Click $reveal
            Wait-For 'actual changed file identity refused and row removed' {Feature-One 'This download is unavailable.' $textType} | Out-Null
            Library-NoShell $before 'changed file never reaches Shell'
            Feature-Require (([Convert]::ToBase64String([IO.File]::ReadAllBytes($saved))) -ceq [Convert]::ToBase64String($payload)) 'The Library changed the original completion bytes.'
        }finally{
            if(Test-Path -LiteralPath $saved){if(Test-Path -LiteralPath $path){[IO.File]::Delete($path)};[IO.File]::Move($saved,$path)}
        }
        Library-Return $Source Back
    }
    function Library-MissingRefusal($Source,$Row) {
        $path=Library-File $Row; $before=@(Library-ExplorerHandles)
        $field=Library-OpenDownloads;Library-Query $field $Row.name
        $reveal=Wait-For 'verified current row before its file disappears' {Feature-One ('Show '+$Row.name+' in File Explorer') $featureButton}
        $saved=$path+'.fixture-missing'
        Feature-Require (!(Test-Path -LiteralPath $saved)) 'The disposable missing-file backup already exists.'
        try{
            [IO.File]::Move($path,$saved)
            Feature-Click $reveal
            Wait-For 'real missing completion refused and removed' {Feature-One 'This download is unavailable.' $textType} | Out-Null
            Library-NoShell $before 'missing file never reaches Shell'
            Feature-Require (!(Test-Path -LiteralPath $path) -and (Test-Path -LiteralPath $saved)) 'The Library recreated or removed the missing fixture file.'
        }finally{if(Test-Path -LiteralPath $saved){[IO.File]::Move($saved,$path)}}
        Library-Return $Source Escape
    }
    function Library-Reveal($Source,$Row) {
        $path=Library-File $Row; $before=@(Library-ExplorerHandles)
        $field=Library-OpenDownloads; Library-Query $field $Row.name
        Feature-Button ('Show '+$Row.name+' in File Explorer')
        $selected=Wait-For 'actual File Explorer selected the exact completed fixture file' {
            $foreground=[AvenPinnedInput]::GetForegroundWindow()
            if([AvenPinnedInput]::ClassName($foreground) -cne 'CabinetWClass'){return}
            $shell=New-Object -ComObject Shell.Application
            try{
                foreach($item in $shell.Windows()){
                    if([long]$item.HWND -ne $foreground.ToInt64()){continue}
                    $folder=[string]$item.Document.Folder.Self.Path
                    if($folder -ine [IO.Path]::GetDirectoryName($path)){continue}
                    $selection=@($item.Document.SelectedItems())
                    if($selection.Count -eq 1 -and [string]$selection[0].Path -ieq $path){
                        [pscustomobject]@{hwnd=$foreground;path=$path;created=($foreground.ToInt64() -notin $before)}
                    }
                }
            }finally{[Runtime.InteropServices.Marshal]::FinalReleaseComObject($shell) | Out-Null}
        }
        Wait-For 'Downloads cancelled without stealing Explorer foreground' {
            Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $selected.hwnd) 'Aven stole File Explorer foreground.'
            !(Feature-One 'Search Downloads' $featureEdit)
        } | Out-Null
        $library.explorer=@{hwnd=$selected.hwnd.ToInt64();path=$selected.path;new_window=$selected.created}
        if($selected.created){
            Feature-Require ([AvenPinnedInput]::PostMessage($selected.hwnd,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not close the exact new fixture Explorer window.'
            Wait-For 'only the new fixture Explorer window retired' {![AvenPinnedInput]::IsWindow($selected.hwnd)} | Out-Null
        }
        Feature-Require ([AvenPinnedInput]::SetForegroundWindow($featureOwner)) 'Could not return explicitly to the owned Aven window.'
        $null=Feature-Retained $Source
    }

    $feature.phase='library_primary_empty'
    $library.direct_downloads_media=[ordered]@{status='running';entry='footer Downloads';previews=[ordered]@{}}
    $null=Library-OpenDownloads; Library-Hidden $Original
    Wait-For 'real empty durable Downloads' {Feature-One 'No Downloads Yet' $textType} | Out-Null
    Library-Return $Original ControlW
    $feature.phase='library_live_completion'
    $held=Library-Download personal -Held
    $field=Library-OpenDownloads; Library-Hidden $Original
    Wait-For 'actual running transfer appears in full Downloads Library' {Library-DownloadRow $held.name -Any} | Out-Null
    Feature-Click (Library-DownloadRow $held.name)
    Wait-For 'running selection shows progress instead of decoding an incomplete file' {Feature-One 'Download in progress' $textType} | Out-Null
    $query=Field-Value $field
    $null=Invoke-WebRequest -UseBasicParsing -Method Post -Uri ($script:seed.origin+'/library-release/'+$held.key) -TimeoutSec 2
    Wait-For 'open Library refreshed from actual committed completion without a search or reopen' {
        $row=Library-DownloadRow $held.name
        $reveal=Feature-One ('Show '+$held.name+' in File Explorer') $featureButton
        if($row -and $reveal -and !(Feature-One 'Download in progress' $textType)){$row}
    } | Out-Null
    Feature-Require ((Field-Value (Feature-One 'Search Downloads' $featureEdit)) -ceq $query) 'Completion refresh replaced the active query.'
    Library-Return $Original Back
    $null=Library-File $held
    $feature.phase='library_renamed_completion'
    $renameRow=Library-Download personal
    $oldPath=Library-File $renameRow
    $newName='renamed-'+$renameRow.name
    $newPath=Join-Path ([IO.Path]::GetDirectoryName($oldPath)) $newName
    $field=Library-OpenDownloads
    $target=Wait-For 'owned completion before a rename' {Library-DownloadRow $renameRow.name}
    Feature-Click $target
    $reveal=Wait-For 'original reveal control' {Feature-One ('Show '+$renameRow.name+' in File Explorer') $featureButton}
    $before=@(Library-ExplorerHandles)
    [IO.File]::Move($oldPath,$newPath)
    $replacement=[IO.File]::Open($oldPath,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write)
    try{$replacement.WriteByte(42)}finally{$replacement.Dispose()}
    Feature-Click $reveal
    Wait-For 'rename refreshes the current row' {Library-DownloadRow $newName} | Out-Null
    Library-NoShell $before 'a stale filename must not dispatch a Shell command'
    Library-Query $field $newName
    Wait-For 'new filename is searchable' {Library-DownloadRow $newName} | Out-Null
    Feature-Button ('Actions for '+$newName)
    $hide=Wait-For 'renamed completion can be hidden' {Feature-One 'Hide from Aven' $featureMenuItem}
    Feature-Require ([bool](Feature-One 'Copy File' $featureMenuItem)) 'The regular completed file has no Copy action.'
    Feature-Click $hide
    Wait-For 'Hide removes the result from this exact search' {Feature-One 'No Matches' $textType} | Out-Null
    Feature-Require ((Get-FileHash -LiteralPath $newPath -Algorithm SHA256).Hash -ieq $renameRow.sha256 -and
        [Convert]::ToBase64String([IO.File]::ReadAllBytes($oldPath)) -ceq 'Kg==') 'Hide changed a fixture file.'
    Library-Return $Original Escape
    $feature.phase='library_media_preview'
    $mediaFiles=@{}
    foreach($kind in @('png','pdf','wav','mp4')){
        $row=Library-Download personal -Kind $kind
        $null=Library-File $row
        $mediaFiles[$kind]=$row
        $field=Library-OpenDownloads
        Library-Query $field $row.name
        $name=Wait-For 'actual persisted media result' {Library-DownloadRow $row.name}
        Feature-Click $name
        if($kind -ceq 'png'){
            Wait-For 'verified PNG stream decoded in selected-file preview' {Feature-One 'Download Preview' ([Windows.Automation.ControlType]::Image)} | Out-Null
            $library.png_preview_capture=Library-Capture 'library-png-preview'
        }elseif($kind -ceq 'pdf'){
            Wait-For 'verified PDF stream decoded in selected-file preview' {Feature-One 'PDF Preview' ([Windows.Automation.ControlType]::Image)} | Out-Null
            $null=Wait-For 'selected PDF offers Reveal' {Feature-One 'Reveal in Explorer' $featureButton}
            $number=Wait-For 'selected PDF has a keyboard page field' {Feature-One 'Page number' $featureEdit}
            Feature-Click $number
            Feature-Type $number '999' -Replace
            Feature-Key Escape ($number.GetRuntimeId() -join ',')
            Wait-For 'Escape cancels the page edit before dismissing Downloads' {
                (Field-Value $number) -ceq '1' -and (Feature-One 'Reveal in Explorer' $featureButton)
            } | Out-Null
            Feature-Require (!(Feature-One 'Save PDF' $featureButton)) 'Downloads exposed the browsing Save action.'
            Feature-Require (!(Feature-One 'Show Preview in File Explorer' $featureButton)) 'PDF has two action headers.'
            Feature-Click (Feature-One 'More PDF actions' $featureButton)
            Feature-Click (Wait-For 'show PDF thumbnails' {Feature-One 'Show thumbnails' $featureMenuItem})
            $null=Wait-For 'first page thumbnail' {Feature-One 'Go to page 1' $featureButton}
            $library.pdf_preview_capture=Library-Capture 'library-pdf-preview'
        }else{
            Wait-For 'verified audio or video stream reached native transport controls' {Library-OwnedNamed 'Media Preview'} | Out-Null
            Feature-Require (!(Feature-One 'Pause' $featureButton)) 'Selected media unexpectedly started playback.'
            if($kind -ceq 'wav'){$library.audio_preview_capture=Library-Capture 'library-audio-preview'}
            else{$library.video_preview_capture=Library-Capture 'library-video-preview'}
        }
        $library.direct_downloads_media.previews[$kind]=[ordered]@{name=$row.name;file_sha256=$row.sha256;
            observation=if($kind -in @('wav','mp4')){'native transport present; Pause absent'}else{'decoded image present'}}
        if($kind -ceq 'pdf'){
            Library-Return $Original Escape
            Feature-Require (!(Feature-One 'Reveal in Explorer' $featureButton)) 'PDF controls survived Escape.'
        }else{
            Library-Return $Original Back
        }
    }
    $null=Library-OpenDownloads
    $null=Library-Section Media
    Library-Query (Library-Search Media) $mediaFiles.png.name
    $null=Feature-Retained $Original
    Wait-For 'Media grid includes the indexed image' {Feature-One ('Preview '+$mediaFiles.png.name) $featureButton} | Out-Null
    Library-Query (Library-Search Media) $mediaFiles.pdf.name
    Wait-For 'Media excludes a document file from recent media' {Feature-One 'No Matching Files — Try another filename.' $textType} | Out-Null
    Library-Query (Library-Search Media) ''
    Wait-For 'Media recent files include image, audio and video' {
        (Feature-One ('Preview '+$mediaFiles.png.name) $featureButton) -and
        (Feature-One ('Preview '+$mediaFiles.wav.name) $featureButton) -and
        (Feature-One ('Preview '+$mediaFiles.mp4.name) $featureButton)
    } | Out-Null
    $library.media_grid_capture=Library-Capture 'library-media-grid'
    Library-Return $Original Escape
    $library.direct_downloads_media.status='verified'
    $feature.phase='library_primary_archive_empty'
    $before=Saved-Workspace -Digest
    $null=Library-OpenArchive; Library-Hidden $Original
    Feature-Require ([bool](Feature-One 'No Archived Tabs' $textType)) 'The real empty archive is not empty.'
    Library-Return $Original Escape
    Feature-Require ((Saved-Workspace -Digest) -ceq $before) 'Empty Archive changed saved state.'
    $feature.phase='library_real_archive'
    $personalArchive=Library-CreateArchive personal
    $null=Feature-Retained $Original
    $field=Library-OpenArchive; Library-Query $field 'no-archive-match'
    Wait-For 'actual Archive search has no matches' {Feature-One 'No Matches' $textType} | Out-Null
    Library-Query $field 'Library Archived Personal'
    $restore=Wait-For 'actual enabled archive restore row' {Feature-One 'Restore Library Archived Personal' $featureButton}
    $savedBefore=Saved-Workspace -Digest; $saveLease=$null
    try{
        $saveLease=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
        Feature-Click $restore
        Wait-For 'real archive restore save refused without consuming its record' {
            $row=Feature-One 'Restore Library Archived Personal' $featureButton
            $errorText=@(@(foreach($root in Feature-Roots){$root.FindAll([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $textType))}) | Where-Object {$_.Current.Name -match '(?i)could not|cannot|unable|denied'})
            $row -and $row.Current.IsEnabled -and $errorText.Count -gt 0 -and (Saved-Workspace -Digest) -ceq $savedBefore
        } | Out-Null
    }finally{if($saveLease){$saveLease.Dispose()}}
    Feature-Button 'Restore Library Archived Personal'
    Wait-For 'real restored tab consumed only the selected archive and navigated in its original profile' {
        $state=Saved-Workspace
        $tab=@($state.spaces.tabs | Where-Object {$_.url -ceq $personalArchive.tab.url})
        if($tab.Count -eq 1 -and $tab[0].id -cne $personalArchive.tab.id -and
            @($state.archivedTabs | Where-Object {$_.id -ceq $personalArchive.id}).Count -eq 0 -and
            (Feature-One 'Archive candidate draft' $featureEdit)){$true}
    } | Out-Null
    Feature-Key ControlW
    $null=Feature-Retained $Original
    $feature.phase='library_more_real_downloads'
    $completed=[Collections.Generic.List[object]]::new()
    for($index=0;$index -lt 41;$index++){$row=Library-Download personal;$null=Library-File $row;$completed.Add($row)}
    $field=Library-OpenDownloads
    Wait-For 'real first page contains newest completion' {Library-DownloadRow $completed[-1].name} | Out-Null
    Feature-Require (!(Library-DownloadRow $held.name -Any)) 'The first page already contains the oldest row; pagination was not necessary.'
    Library-ScrollBottom
    Wait-For 'automatic pagination loaded the oldest completion' {Library-ScrollBottom;Library-DownloadRow $held.name} | Out-Null
    Library-Query (Library-Search Downloads) 'no-download-match'
    Wait-For 'actual Downloads no-match state' {Feature-One 'No Matches' $textType} | Out-Null
    Library-Query (Library-Search Downloads) ('x'*513)
    Wait-For 'actual search length error' {Feature-One 'Search Downloads is too long.' $textType} | Out-Null
    Library-Query (Library-Search Downloads) $completed[-1].name
    $null=Wait-For 'real filtered completed filename' {Library-DownloadRow $completed[-1].name}
    $searchId=$field.GetRuntimeId()-join ','
    $archiveField=Library-Section 'Archived Tabs'
    Feature-Require (($archiveField.GetRuntimeId()-join ',') -ceq $searchId -and (Field-Value $archiveField) -ceq $completed[-1].name) 'Archive lost the mounted Downloads editor or query.'
    Library-Query $archiveField 'Library Archived Personal'
    Feature-Key ControlA $searchId
    $field=Library-Section Downloads
    $null=Wait-For 'Downloads refocused the same editor' {if((Feature-Focus).id -ceq $searchId){$true}}
    $selection=$field.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern).GetSelection()
    Feature-Require (($field.GetRuntimeId()-join ',') -ceq $searchId -and (Field-Value $field) -ceq 'Library Archived Personal' -and
        $selection.Count -eq 1 -and $selection[0].GetText(-1) -ceq 'Library Archived Personal') 'Returning to Downloads lost the Archive edit or selection.'
    Library-Return $Original ControlW
    $feature.phase='library_profile_isolation'
    Feature-Space 'Work Draft'
    Feature-Navigate ($script:seed.origin+'/feature-page?library-profile=work')
    $workPage=Wait-For 'real Work profile page' {Feature-Page}
    Feature-Click $workPage.field $workPage.viewport; Feature-Type $workPage.field 'worklibrarydraft';$workPage=Feature-Page
    $workDownload=Library-Download work;$null=Library-File $workDownload
    $workArchive=Library-CreateArchive work;$null=Feature-Retained $workPage
    $field=Library-OpenDownloads;Library-Query $field $completed[-1].name
    Wait-For 'all-profile Library includes Personal completions while browsing Work' {Library-DownloadRow $completed[-1].name} | Out-Null
    Library-Filter Profile Work
    Wait-For 'explicit Work filter excludes Personal completions' {Feature-One 'No Matches' $textType} | Out-Null
    Library-Query $field $workDownload.name
    Wait-For 'Work Library includes its actual completion' {Library-DownloadRow $workDownload.name} | Out-Null
    $null=Library-Section 'Archived Tabs'
    $field=Library-Section Downloads
    Library-Query $field $completed[-1].name
    Wait-For 'Work filter still excludes Personal downloads after Archive' {Feature-One 'No Matches' $textType} | Out-Null
    Library-Return $workPage Escape
    Feature-Space 'Personal Draft';$null=Feature-Retained $Original
    Library-RevealRefusals $Original $completed[-2]
    Library-MissingRefusal $Original $completed[-3]
    Library-Reveal $Original $completed[-1]
    $library.owners.Add(@{kind='primary';pid=$featurePid;hwnd=$featureOwner.ToInt64();document=$Original.token;viewport=$Original.viewport.ToInt64();draft=$Original.value})

    $feature.phase='library_regular_child'
    $primarySelection=Saved-Workspace
    Feature-Key ControlN
    $featureOwner=Wait-For 'one actual regular child owner' {$children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));if($children.Count -eq 1){$children[0]}}
    $null=Feature-Command;Feature-Key Escape
    $null=Library-OpenArchive;Feature-Key ControlW
    Wait-For 'Ctrl+W dismissed Library and retained the blank child' {![bool](Feature-One 'Search Archived Tabs' $featureEdit) -and [AvenPinnedInput]::IsWindowVisible($featureOwner)} | Out-Null
    Feature-Navigate ($script:seed.origin+'/feature-page?library-profile=personal')
    $childPage=Wait-For 'actual child regular document' {Feature-Page}
    Feature-Click $childPage.field $childPage.viewport;Feature-Type $childPage.field 'childlibrarydraft';$childPage=Feature-Page
    $childHeld=Library-Download personal -Held
    $field=Library-OpenDownloads;Library-Hidden $childPage
    $childRunning=Wait-For 'actual running child transfer appears in the full Downloads Library' {Library-DownloadRow $childHeld.name}
    Feature-Click $childRunning
    Wait-For 'running child selection shows progress without decoding an incomplete file' {Feature-One 'Download in progress' $textType} | Out-Null
    Feature-Require (!(Feature-One ('Show '+$childHeld.name+' in File Explorer') $featureButton) -and
        !(Feature-One 'Show Preview in File Explorer' $featureButton) -and
        !(Feature-One 'Download Preview' ([Windows.Automation.ControlType]::Image)) -and
        !(Feature-One 'PDF Preview' ([Windows.Automation.ControlType]::Image)) -and
        !(Library-OwnedNamed 'Media Preview')) 'A running child transfer exposed completed actions or a decoded preview.'
    $childPath=Join-Path (Join-Path (Join-Path $temp 'downloads') $script:seed.spaces.personal.profileID) $childHeld.name
    Feature-Require (!(Test-Path -LiteralPath $childPath -PathType Leaf)) 'A held child transfer exposed a completed file before release.'
    $childQuery=Field-Value $field
    $null=Invoke-WebRequest -UseBasicParsing -Method Post -Uri ($script:seed.origin+'/library-release/'+$childHeld.key) -TimeoutSec 2
    Wait-For 'child Library refreshed only after its real completion committed' {
        $row=Library-DownloadRow $childHeld.name
        $reveal=Feature-One ('Show '+$childHeld.name+' in File Explorer') $featureButton
        if($row -and $reveal -and !(Feature-One 'Download in progress' $textType)){$row}
    } | Out-Null
    Feature-Require ((Field-Value (Feature-One 'Search Downloads' $featureEdit)) -ceq $childQuery) 'Child completion refresh replaced the active query.'
    $null=Library-File $childHeld
    Library-Return $childPage Escape
    $field=Library-OpenDownloads;Library-ScrollBottom
    Feature-Button 'Load More Downloads';Library-ScrollBottom
    Wait-For 'child More includes the real oldest Personal completion' {Library-DownloadRow $held.name} | Out-Null
    Library-Query (Library-Search Downloads) ('x'*513)
    Wait-For 'child Library reports actual search validation error' {Feature-One 'Search Downloads is too long.' $textType} | Out-Null
    Library-Query (Library-Search Downloads) $workDownload.name
    Wait-For 'child Personal Library excludes Work completion' {Feature-One 'No Matches' $textType} | Out-Null
    $null=Library-Section 'Archived Tabs';Library-Query (Library-Search Archive) 'Library Archived Work'
    Feature-Button 'Restore Library Archived Work'
    Wait-For 'child restored saved Work archive without selecting it in primary' {
        $state=Saved-Workspace
        Feature-Require ($state.selectedSpaceID -ceq $primarySelection.selectedSpaceID -and
            @($state.spaces | Where-Object {$_.id -ceq $primarySelection.selectedSpaceID})[0].selectedTabID -ceq
            @($primarySelection.spaces | Where-Object {$_.id -ceq $primarySelection.selectedSpaceID})[0].selectedTabID) 'Child restore changed primary selection.'
        @($state.archivedTabs | Where-Object {$_.id -ceq $workArchive.id}).Count -eq 0 -and
            (Feature-One 'Archive candidate draft' $featureEdit)
    } | Out-Null
    Feature-Space 'Personal Draft';$null=Feature-Retained $childPage
    $null=Library-OpenArchive;Library-Hidden $childPage;Library-Return $childPage Escape
    $null=Library-OpenDownloads;Library-Hidden $childPage;Library-Return $childPage ControlW
    Library-Reveal $childPage $childHeld
    $childOwner=$featureOwner
    Feature-Require ([AvenPinnedInput]::SetForegroundWindow($featurePrimary)) 'Could not explicitly activate the owned primary for its background Archive check.'
    $featureOwner=$featurePrimary;$null=Feature-Retained $Original
    $backgroundSearch=Library-OpenArchive;Library-Query $backgroundSearch 'Library Archived Personal'
    Feature-Require ([AvenPinnedInput]::SetForegroundWindow($childOwner)) 'Could not explicitly return to the owned child.'
    $backgroundWatch=[Diagnostics.Stopwatch]::StartNew()
    Wait-For 'background Archive retains its query and never activates over the child' {
        Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $childOwner -and
            (Field-Value $backgroundSearch) -ceq 'Library Archived Personal') 'Background Archive stole foreground or lost its search.'
        $backgroundWatch.ElapsedMilliseconds -ge 600
    } | Out-Null
    Feature-Require ([AvenPinnedInput]::SetForegroundWindow($featurePrimary)) 'Could not return explicitly to the Archive owner.'
    $null=Library-Search Archive;Library-Return $Original Escape
    Feature-Require ([AvenPinnedInput]::SetForegroundWindow($childOwner)) 'Could not return explicitly to the child.'
    $featureOwner=$childOwner;$null=Feature-Retained $childPage
    $library.owners.Add(@{kind='regular-child';pid=$featurePid;hwnd=$featureOwner.ToInt64();document=$childPage.token;viewport=$childPage.viewport.ToInt64();draft=$childPage.value})
    $child=$featureOwner
    Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $child -and [AvenPinnedInput]::PostMessage($child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not close the exact Library child owner.'
    Wait-For 'child retired normally' {![AvenPinnedInput]::IsWindow($child)} | Out-Null
    $featureOwner=$featurePrimary;$null=Feature-Retained $Original
    $feature.phase='library_borrowed_child'
    $row=Wait-For 'actual selected primary row before transfer' {Feature-One 'Feature Original, selected' $featureButton}
    $bounds=$row.Current.BoundingRectangle;$rowId=$row.GetRuntimeId()-join ','
    $x=[int]($bounds.Left+$bounds.Width/2);$y=[int]($bounds.Top+$bounds.Height/2)
    $site=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$x,$y)
    Feature-Require ([bool]$site) 'The selected row has no exact native hit.'
    $null=[AvenPinnedInput]::RightClickIsland($featureOwner,$featurePid,$site,$x,$y,[Func[bool]]{
        $current=Feature-One 'Feature Original, selected' $featureButton
        $current -and ($current.GetRuntimeId()-join ',') -ceq $rowId -and $current.Current.BoundingRectangle.Equals($bounds)
    })
    Feature-Click (Wait-For 'real Show in New Window menu command' {Feature-One 'Show in New Window' $featureMenuItem})
    $featureOwner=Wait-For 'one borrowed-page regular child' {$children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid));if($children.Count -eq 1){$children[0]}}
    $borrowed=Wait-For 'same original live document in its actual borrowed owner' {Feature-Page}
    Feature-Require ($borrowed.token -ceq $Original.token -and $borrowed.value -ceq $Original.value) 'Transfer recreated the original document or draft.'
    $null=Library-OpenArchive;Library-Hidden $borrowed;Library-Return $borrowed Escape
    $null=Library-OpenDownloads;Library-Hidden $borrowed;Library-Return $borrowed ControlW
    $library.owners.Add(@{kind='borrowed-child';pid=$featurePid;hwnd=$featureOwner.ToInt64();document=$borrowed.token;viewport=$borrowed.viewport.ToInt64();draft=$borrowed.value})
    $borrowedOwner=$featureOwner
    Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $borrowedOwner -and
        [AvenPinnedInput]::PostMessage($borrowedOwner,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not close the exact borrowed Library owner.'
    Wait-For 'borrowed owner retired and page returned' {![AvenPinnedInput]::IsWindow($borrowedOwner)} | Out-Null
    $featureOwner=$featurePrimary;$null=Feature-Retained $Original
    $field=Library-OpenDownloads;Library-Hidden $Original
    Feature-Require ([AvenPinnedInput]::PostMessage($featureOwner,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request close from the real open Library.'
    Wait-For 'clean exit with a real Library open' {$script:browser.Refresh();$script:browser.HasExited} | Out-Null
    Feature-Require ($script:browser.ExitCode -eq 0) 'Library close did not retire the native browser cleanly.'
    $savedIdentities=@((Saved-Workspace).spaces.tabs.id)
    $feature.phase='library_relaunch_repository'
    $reopened=Feature-Relaunch
    $featurePid=$reopened.pid;$featureOwner=$reopened.owner;$featurePrimary=$featureOwner
    $relaunchPage=Wait-For 'real restored primary page after Library exit' {Feature-Page}
    Feature-Require ($relaunchPage.token -cne $Original.token -and
        @((Saved-Workspace).spaces.tabs.id | Where-Object {$_ -notin $savedIdentities}).Count -eq 0) 'Relaunch replaced saved tab identities.'
    Feature-Click $relaunchPage.field $relaunchPage.viewport;Feature-Type $relaunchPage.field 'relaunchlibrarydraft';$relaunchPage=Feature-Page
    $field=Library-OpenDownloads;Library-Query $field $completed[-1].name
    Wait-For 'actual persisted completion is available after native relaunch' {Library-DownloadRow $completed[-1].name} | Out-Null
    Library-Query $field $completed[-2].name
    Wait-For 'failed identity observation remains unavailable after relaunch' {Feature-One 'No Matches' $textType} | Out-Null
    Library-Return $relaunchPage ControlW
    Feature-Exit
    $library.checks.Add('real-menu-archive-empty-search-save-refusal-restore')
    $library.checks.Add('real-loopback-download-live-progress-stable-refresh-automatic-pagination-explicit-profile-filter')
    $library.checks.Add('verified-PNG-PDF-audio-video-preview-no-autoplay-and-Media-recent-files')
    $library.checks.Add('primary-created-and-borrowed-child-doc-draft-focus-background-archive-empty-escape-ctrl-w')
    $library.checks.Add('locked-changed-missing-stale-reveal-refusal-and-actual-explorer-selection')
    $library.checks.Add('real-open-library-normal-clean-exit-and-durable-relaunch')
    $library.basis='actual pinned Windows execution'
}
