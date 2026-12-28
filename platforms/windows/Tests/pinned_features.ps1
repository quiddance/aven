# Uses the versioned entry's stage admission, owned process, fixture and cleanup.
function Invoke-PinnedFeatureWitness {
    $feature = [ordered]@{ phase='startup'; checks=[Collections.Generic.List[string]]::new(); pending=[Collections.Generic.List[string]]::new(); create_menu_clicks=[Collections.Generic.List[object]]::new() }
    $report.features = $feature
    $featurePid = $script:browser.Id
    $featureOwner = [IntPtr]$script:window.Current.NativeWindowHandle
    $featurePrimary = $featureOwner
    $featureEdit = [Windows.Automation.ControlType]::Edit
    $featureButton = [Windows.Automation.ControlType]::Button
    $featureMenuItem = [Windows.Automation.ControlType]::MenuItem

    function Feature-Require([bool]$Condition, [string]$Message) {
        if (!$Condition) { throw $Message }
    }
    function Feature-Roots {
        if ($script:browser.HasExited -or [AvenPinnedInput]::Owner($featureOwner) -ne $featurePid) { return }
        [Windows.Automation.AutomationElement]::FromHandle($featureOwner)
        foreach ($popup in [AvenPinnedInput]::NormalOwnedWindows($featurePid)) {
            if ([AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                [AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::IsWindowEnabled($popup) -and
                [AvenPinnedInput]::ModalOwner($popup) -eq $featureOwner) {
                [Windows.Automation.AutomationElement]::FromHandle($popup)
            }
        }
    }
    function Feature-Controls([string]$AccessibleName, $ControlType) {
        $seen = @{}
        foreach ($root in Feature-Roots) {
            $query = [Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $AccessibleName),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $ControlType))
            foreach ($item in $root.FindAll([Windows.Automation.TreeScope]::Descendants, $query)) {
                $id = $item.GetRuntimeId() -join ','
                $bounds=$item.Current.BoundingRectangle
                if ($item.Current.ProcessId -eq $featurePid -and !$item.Current.IsOffscreen -and
                    !$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4 -and !$seen.ContainsKey($id)) {
                    $seen[$id] = $true
                    $item
                }
            }
        }
    }
    function Feature-One([string]$AccessibleName, $ControlType) {
        $matchedItems = @(Feature-Controls $AccessibleName $ControlType)
        if ($matchedItems.Count -gt 1) { throw "Ambiguous owned control: $AccessibleName" }
        if ($matchedItems.Count -eq 1) { $matchedItems[0] }
    }
    function Feature-Focus {
        $front = [AvenPinnedInput]::GetForegroundWindow()
        if ($front -ne $featureOwner -and ([AvenPinnedInput]::Owner($front) -ne $featurePid -or
            [AvenPinnedInput]::ModalOwner($front) -ne $featureOwner)) { return }
        $native = [AvenPinnedInput]::FocusedWindow($front)
        $item = [Windows.Automation.AutomationElement]::FocusedElement
        if ($native -and [AvenPinnedInput]::Owner($native) -eq $featurePid -and $item -and
            $item.Current.ProcessId -eq $featurePid -and $item.Current.HasKeyboardFocus -and !$item.Current.IsOffscreen -and
            [AvenPinnedInput]::GetForegroundWindow() -eq $front -and [AvenPinnedInput]::FocusedWindow($front) -eq $native) {
            [pscustomobject]@{ front=$front; native=$native; item=$item; id=($item.GetRuntimeId() -join ',') }
        }
    }
    function Feature-OwnedFailureCapture([IntPtr]$Owner, [int]$ExpectedPid, [ValidatePattern('^[a-z][a-z0-9-]{0,63}$')][string]$Label) {
        if($CaptureHelper -and $Owner -eq $featurePrimary -and $featureOwner -eq $Owner -and $featurePid -eq $ExpectedPid -and
            $script:browser.Id -eq $ExpectedPid -and !$script:browser.HasExited -and
            [AvenPinnedInput]::Owner($Owner) -eq $ExpectedPid -and
            [AvenPinnedInput]::GetAncestor($Owner,2) -eq $Owner -and
            [AvenPinnedInput]::ClassName($Owner) -ceq 'AvenPrimaryIslandWindow' -and
            [AvenPinnedInput]::IsWindowVisible($Owner) -and ![AvenPinnedInput]::IsIconic($Owner) -and
            (Get-FileHash -LiteralPath $CaptureHelper).Hash -ieq $CaptureHelperSha256) {
            $bmp=Join-Path $temp ($Label+'.bmp');$png=Join-Path $run ($Label+'.png')
            Feature-Require (!(Test-Path -LiteralPath $bmp) -and !(Test-Path -LiteralPath $png)) 'Failure capture paths already exist.'
            $arguments='{0} {1} "{2}" "{3}"' -f $Owner.ToInt64(),$ExpectedPid,$exe,$bmp
            $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,$arguments);$start.UseShellExecute=$false;$start.CreateNoWindow=$true
            $capture=[Diagnostics.Process]::Start($start)
            try {Feature-Require ($capture.WaitForExit(10000) -and $capture.ExitCode -eq 0) 'Owned failure WGC capture failed.'}
            finally {if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)};$capture.Dispose()}
            $image=[Drawing.Bitmap]::new($bmp)
            try {$stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew);try {$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)} finally {$stream.Dispose()}}
            finally {$image.Dispose()}
            @{artifact=($Label+'.png');sha256=(Get-FileHash -LiteralPath $png).Hash;hwnd=$Owner.ToInt64();pid=$ExpectedPid;requires_focus=$false}
        }
    }
    function Feature-Key([ValidateSet('Escape','Enter','Space','Down','Tab','ControlA','ControlR','ControlL','ControlT','ControlW','ControlN','ControlShiftN','ContextMenu','Backspace')][string]$Key, [string]$ExpectedFieldId = '') {
        $keyOwner=$featureOwner;$keyPid=$featurePid
        try {
            $focus = Wait-For "owned focus before $Key" {
                $current=Feature-Focus
                if($current -and (!$ExpectedFieldId -or $current.id -ceq $ExpectedFieldId)){$current}
            }
        } catch {
            if($_.Exception.Message -cne "Timed out waiting for owned focus before $Key."){throw}
            $keyFailure=$_
            $sample=[ordered]@{key=$Key;phase=$feature.phase;expected_id=$ExpectedFieldId;owner=$keyOwner.ToInt64();pid=$keyPid;script_stack=$keyFailure.ScriptStackTrace}
            $feature.key_focus_timeout=$sample
            try {
                $front=[AvenPinnedInput]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($keyOwner)
                $sample.owner_state=@{exists=[AvenPinnedInput]::IsWindow($keyOwner);pid=[AvenPinnedInput]::Owner($keyOwner);
                    class=[AvenPinnedInput]::ClassName($keyOwner);visible=[AvenPinnedInput]::IsWindowVisible($keyOwner);enabled=[AvenPinnedInput]::IsWindowEnabled($keyOwner);browser_exited=$script:browser.HasExited}
                $sample.foreground=@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front);
                    owner=[AvenPinnedInput]::ModalOwner($front).ToInt64();root=[AvenPinnedInput]::GetAncestor($front,2).ToInt64()}
                $sample.native=@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);class=[AvenPinnedInput]::ClassName($native);
                    parent=[AvenPinnedInput]::GetParent($native).ToInt64();root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64()}
                $sample.gui=[AvenPinnedInput]::ProbeGuiState($keyOwner)
                if($original){$viewport=$original.viewport;$sample.primary_viewport=@{hwnd=$viewport.ToInt64();pid=[AvenPinnedInput]::Owner($viewport);
                    class=[AvenPinnedInput]::ClassName($viewport);parent=[AvenPinnedInput]::GetParent($viewport).ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($viewport);enabled=[AvenPinnedInput]::IsWindowEnabled($viewport)}}
            } catch {$sample.native_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                $global=[Windows.Automation.AutomationElement]::FocusedElement
                if($global -and $global.Current.ProcessId -eq $keyPid){$sample.global=@{id=($global.GetRuntimeId()-join ',');name=$global.Current.Name;
                    type=$global.Current.ControlType.ProgrammaticName;pid=$global.Current.ProcessId;focused=$global.Current.HasKeyboardFocus;offscreen=$global.Current.IsOffscreen}}
            } catch {$sample.focus_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                $image=Feature-OwnedFailureCapture -Owner $keyOwner -ExpectedPid $keyPid -Label 'key-focus-failure'
                if($image){$sample.failure_capture=$image}
            } catch {$sample.capture_error=$_.Exception.GetBaseException().GetType().Name}
            throw $keyFailure
        }
        switch ($Key) {
            Tab { [AvenPinnedInput]::PressTab($focus.front,$featurePid,$focus.native,$false) }
            Escape { [AvenPinnedInput]::PressEscape($focus.front,$featurePid,$focus.native) }
            Enter { [AvenPinnedInput]::PressEnter($focus.front,$featurePid,$focus.native) }
            Space { [AvenPinnedInput]::PressSpace($focus.front,$featurePid,$focus.native) }
            Down { [AvenPinnedInput]::PressDown($focus.front,$featurePid,$focus.native) }
            ControlA { [AvenPinnedInput]::PressControlA($focus.front,$featurePid,$focus.native) }
            ControlR { [AvenPinnedInput]::PressControlR($focus.front,$featurePid,$focus.native) }
            ControlL { [AvenPinnedInput]::PressControlL($focus.front,$featurePid,$focus.native) }
            ControlT { [AvenPinnedInput]::PressControlT($focus.front,$featurePid,$focus.native) }
            ControlW { [AvenPinnedInput]::PressControlW($focus.front,$featurePid,$focus.native) }
            ControlN { [AvenPinnedInput]::PressControlN($focus.front,$featurePid,$focus.native) }
            ControlShiftN { [AvenPinnedInput]::PressControlShiftN($focus.front,$featurePid,$focus.native) }
            ContextMenu { [AvenPinnedInput]::PressContextMenu($focus.front,$featurePid,$focus.native) }
            Backspace { [AvenPinnedInput]::PressBackspace($focus.front,$featurePid,$focus.native) }
        }
    }
    function Feature-Type($Field, [string]$ExpectedFeatureText, [switch]$Replace) {
        $id = $Field.GetRuntimeId() -join ','
        try {
            $focus=Wait-For 'the same owned Edit and native endpoint after its one activation' {
                $current=Feature-Focus
                if($current -and $current.id -ceq $id -and $Field.Current.IsEnabled){$current}
            }
        } catch {
            try {
                $native=[AvenPinnedInput]::FocusedWindow($featureOwner)
                $global=[Windows.Automation.AutomationElement]::FocusedElement
                $bounds=$Field.Current.BoundingRectangle
                $sample=[ordered]@{expected_id=$id;expected_bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height);
                    foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();native=$native.ToInt64();
                    native_class=[AvenPinnedInput]::ClassName($native);gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)}
                if($global){$sample.global=@{id=($global.GetRuntimeId() -join ',');name=$global.Current.Name;
                    type=$global.Current.ControlType.ProgrammaticName;pid=$global.Current.ProcessId;
                    focused=$global.Current.HasKeyboardFocus;offscreen=$global.Current.IsOffscreen}}
                $feature.type_focus_refusal=$sample
            } catch {$feature.type_focus_observation_error=$_.Exception.GetBaseException().GetType().Name}
            throw
        }
        if ($Replace) {
            Feature-Key ControlA $id
            if ($ExpectedFeatureText.Length -eq 0) { Feature-Key Backspace $id }
        }
        $native = (Feature-Focus).native
        $null = [AvenPinnedInput]::TypeOwnedText($focus.front,$featurePid,$native,$ExpectedFeatureText,[Func[bool]]{
            $current = Feature-Focus
            $current -and $current.id -ceq $id -and $current.native -eq $native -and
                $current.item.Current.ControlType -eq $featureEdit
        })
        Wait-For 'exact text in the same focused Edit' {
            $current = Feature-Focus
            $current -and $current.id -ceq $id -and (Field-Value $current.item) -ceq $ExpectedFeatureText
        } | Out-Null
    }
    function Feature-Click($Item, [IntPtr]$ExpectedViewport = [IntPtr]::Zero, $CreateMenuObservation = $null) {
        $id = $Item.GetRuntimeId() -join ','
        $click=[ordered]@{id=$id;name=$Item.Current.Name;expected_viewport=$ExpectedViewport.ToInt64()}
        if($CreateMenuObservation){$CreateMenuObservation.click=$click}
        try {
            $target=Wait-For 'the same laid-out control, bounds and exact native owner before its one click' {
                $rect=$Item.Current.BoundingRectangle
                if(!$Item.Current.IsEnabled -or $Item.Current.IsOffscreen -or $rect.IsEmpty -or
                    $rect.Width -lt 4 -or $rect.Height -lt 4){return}
                $x=[int][Math]::Floor($rect.Left+$rect.Width/2)
                $y=[int][Math]::Floor($rect.Top+$rect.Height/2)
                $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
                $top=[AvenPinnedInput]::GetAncestor($hit,2)
                $click.bounds=@($rect.Left,$rect.Top,$rect.Width,$rect.Height);$click.x=$x;$click.y=$y
                $click.hit=$hit.ToInt64();$click.hit_class=[AvenPinnedInput]::ClassName($hit)
                if($ExpectedViewport -ne [IntPtr]::Zero) {
                    if([AvenPinnedInput]::PageHit($featureOwner,$featurePid,$x,$y) -ne $ExpectedViewport){return}
                } elseif($top -eq $featureOwner) {
                    if(![AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$x,$y)){return}
                } elseif([AvenPinnedInput]::Owner($top) -ne $featurePid -or
                    [AvenPinnedInput]::ModalOwner($top) -ne $featureOwner -or
                    [AvenPinnedInput]::ClassName($top) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge'){return}
                if(($Item.GetRuntimeId() -join ',') -ceq $id -and $Item.Current.BoundingRectangle.Equals($rect)) {
                    [pscustomobject]@{x=$x;y=$y;top=$top}
                }
            }
            $x=$target.x;$y=$target.y;$top=$target.top
            if($ExpectedViewport -ne [IntPtr]::Zero) {
                Feature-Require ([AvenPinnedInput]::GetParent($ExpectedViewport) -eq $featureOwner -and
                    [AvenPinnedInput]::Owner($ExpectedViewport) -eq $featurePid -and
                    [AvenPinnedInput]::PageHit($featureOwner,$featurePid,$x,$y) -eq $ExpectedViewport) 'The exact document viewport does not own the physical target.'
                [AvenPinnedInput]::ClickPage($featureOwner,$featurePid,$ExpectedViewport,$x,$y)
                return
            }
            if($CreateMenuObservation){
                $CreateMenuObservation.route=if($top -eq $featureOwner){'island'}else{'popup'}
                try {
                    $ownedPopup=Feature-CreatePopup $top
                    $CreateMenuObservation.popup_before=@{hwnd=$top.ToInt64();authenticated=[bool]$ownedPopup;
                        class=[AvenPinnedInput]::ClassName($top);exists=[AvenPinnedInput]::IsWindow($top);visible=[AvenPinnedInput]::IsWindowVisible($top);
                        pid=[AvenPinnedInput]::Owner($top);owner=[AvenPinnedInput]::ModalOwner($top).ToInt64()}
                    if($ownedPopup){$CreateMenuObservation.popup_before.item_ids=$ownedPopup.ids}
                    $point=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($x,$y))
                    if($point){$CreateMenuObservation.at_point=@{id=($point.GetRuntimeId() -join ',');
                        name=$point.Current.Name;type=$point.Current.ControlType.ProgrammaticName;pid=$point.Current.ProcessId}}
                } catch {$CreateMenuObservation.before_error=$_.Exception.GetBaseException().GetType().Name}
            }
            if ($top -eq $featureOwner) {
                $site = [AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$x,$y)
                Feature-Require ([bool]$site) 'The owned WinUI site does not own the physical target.'
                [AvenPinnedInput]::ClickIsland($featureOwner,$featurePid,$site,$x,$y)
            } else {
                Feature-Require ([AvenPinnedInput]::ModalOwner($top) -eq $featureOwner) 'The click is outside the exact owner popup.'
                [AvenPinnedInput]::ClickExactMenu($featureOwner,$featurePid,$top,$x,$y)
            }
            if($CreateMenuObservation){
                $CreateMenuObservation.native_click_returned=$true
                try {
                    $ownedPopup=Feature-CreatePopup $top
                    $CreateMenuObservation.popup_after=@{hwnd=$top.ToInt64();authenticated=[bool]$ownedPopup;
                        class=[AvenPinnedInput]::ClassName($top);exists=[AvenPinnedInput]::IsWindow($top);visible=[AvenPinnedInput]::IsWindowVisible($top);
                        pid=[AvenPinnedInput]::Owner($top);owner=[AvenPinnedInput]::ModalOwner($top).ToInt64()}
                    if($ownedPopup){$CreateMenuObservation.popup_after.item_ids=$ownedPopup.ids}
                } catch {$CreateMenuObservation.after_error=$_.Exception.GetBaseException().GetType().Name}
            }
        } catch {
            $now=[AvenPinnedInput]::PhysicalHitWindow([int]$click.x,[int]$click.y)
            $click.refused_hit=$now.ToInt64();$click.refused_class=[AvenPinnedInput]::ClassName($now)
            $click.refused_pid=[AvenPinnedInput]::Owner($now)
            $click.refused_root=[AvenPinnedInput]::GetAncestor($now,2).ToInt64()
            $click.foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64()
            $click.gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)
            $feature.click_refusal=$click
            throw
        }
    }
    function Feature-Button([string]$AccessibleName) {
        Feature-Click (Wait-For "owned $AccessibleName button" { Feature-One $AccessibleName $featureButton })
    }
    function Feature-Page {
        $pages = @(foreach ($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
            if ([AvenPinnedInput]::GetParent($viewport) -ne $featureOwner -or
                [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1') { continue }
            $root = [Windows.Automation.AutomationElement]::FromHandle($viewport)
            $field = Find-Named $root 'Feature draft' $featureEdit
            if (!$field -or $field.Current.IsOffscreen -or !$field.Current.IsEnabled -or $field.Current.ProcessId -ne $featurePid) { continue }
            $bounds=$field.Current.BoundingRectangle
            if($bounds.IsEmpty -or $bounds.Width -lt 4 -or $bounds.Height -lt 4){continue}
            $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2)
            $y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
            if([AvenPinnedInput]::PageHit($featureOwner,$featurePid,$x,$y) -ne $viewport){continue}
            $tokens = @((Fixture-State).loads.'/feature-page')
            foreach ($token in $tokens) {
                if (Find-Named $root ('Feature document ' + $token) ([Windows.Automation.ControlType]::Text)) {
                    [pscustomobject]@{ viewport=$viewport; field=$field; id=($field.GetRuntimeId() -join ',');
                        token=$token; value=(Field-Value $field) }
                }
            }
        })
        if ($pages.Count -gt 1) { throw 'More than one current fixture document is exposed.' }
        if ($pages.Count -eq 1) { $pages[0] }
    }
    function Feature-DomWitness($Page) {
        Feature-Require ([AvenPinnedInput]::GetParent($Page.viewport) -eq $featureOwner -and
            [AvenPinnedInput]::Owner($Page.viewport) -eq $featurePid -and
            [AvenPinnedInput]::ClassName($Page.viewport) -ceq 'Chrome_WidgetWin_1') 'The DOM witness lost its exact owned viewport.'
        $root=[Windows.Automation.AutomationElement]::FromHandle($Page.viewport)
        $draft=Find-Named $root 'Feature draft' $featureEdit
        Feature-Require ($draft -and $draft.Current.ProcessId -eq $featurePid -and
            ($draft.GetRuntimeId() -join ',') -ceq $Page.id -and
            (Find-Named $root ('Feature document '+$Page.token) ([Windows.Automation.ControlType]::Text))) 'The DOM witness lost its original document or Edit identity.'
        $values=@(foreach($label in @('Feature trusted input','Feature trusted pointer count')) {
            $query=[Windows.Automation.AndCondition]::new(
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $label),
                (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit))
            $nodes=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,$query))
            Feature-Require ($nodes.Count -eq 1 -and $nodes[0].Current.ProcessId -eq $featurePid) 'The exact document needs one of each named DOM witness.'
            $pattern=$nodes[0].GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
            Feature-Require $pattern.Current.IsReadOnly 'A DOM witness must expose a read-only value.'
            $pattern.Current.Value
        })
        $pointerCount=0
        Feature-Require ($values[1] -cmatch '^(0|[1-9][0-9]*)$' -and
            [int]::TryParse($values[1],[ref]$pointerCount)) 'The trusted pointer counter is invalid.'
        [pscustomobject]@{trusted_input=$values[0];pointer_count=$pointerCount}
    }
    function Feature-Metadata {
        $page=Wait-For 'the exact document before its metadata action' {Feature-Page}
        $button=Wait-For 'the laid-out metadata button in that exact viewport' {
            $root=[Windows.Automation.AutomationElement]::FromHandle($page.viewport)
            $node=Find-Named $root 'Change current document metadata' $featureButton
            if(!$node -or $node.Current.ProcessId -ne $featurePid -or !$node.Current.IsEnabled -or $node.Current.IsOffscreen){return}
            $bounds=$node.Current.BoundingRectangle
            if(!$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4 -and
                [AvenPinnedInput]::PageHit($featureOwner,$featurePid,[int]($bounds.Left+$bounds.Width/2),[int]($bounds.Top+$bounds.Height/2)) -eq $page.viewport){$node}
        }
        Feature-Click $button $page.viewport
    }
    function Feature-Retained($Before) {
        $current = Wait-For 'retained exact document, renderer and draft' { Feature-Page }
        Feature-Require ($current.token -ceq $Before.token -and $current.id -ceq $Before.id -and
            $current.viewport -eq $Before.viewport -and $current.value -ceq $Before.value) 'The fixture document or draft changed.'
        $current
    }
    function Feature-Command([string]$Name = 'Search or Enter URL') {
        Wait-For 'unique owned focused command Edit' {
            $field = Feature-One $Name $featureEdit
            $focus = Feature-Focus
            if ($field -and $focus -and $focus.id -ceq ($field.GetRuntimeId() -join ',')) { $field }
        }
    }
    function Feature-Navigate([string]$Destination) {
        Feature-Key ControlL
        $command = Feature-Command
        Feature-Type $command $Destination -Replace
        Feature-Key Enter
    }
    function Feature-DenyNewProfileDirectories {
        $directory=Get-Item -LiteralPath $data -Force
        $root=Get-Item -LiteralPath $temp -Force
        Feature-Require ($directory.PSIsContainer -and !$directory.FullName.StartsWith('\\') -and $root.PSIsContainer -and $root.Name -cmatch '^aven-pinned-[a-f0-9]{32}$' -and
            $directory.Name -ceq 'browser' -and $directory.Parent.FullName -ieq $root.FullName -and
            $directory.FullName -ieq [IO.Path]::GetFullPath((Join-Path $temp 'browser'))) 'The profile fault is outside the owned GUID test root.'
        $ancestor=$directory
        while($ancestor) {
            Feature-Require (($ancestor.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'The owned profile fault path uses a reparse point.'
            $ancestor=$ancestor.Parent
        }
        $hold=[AvenPinnedInput]::HoldFixtureDirectory($directory.FullName)
        $originalAcl=$null
        $originalDacl=$null
        try {
            $identity=[AvenPinnedInput]::FixtureDirectoryIdentity($hold) -join ':'
            $access=[Security.AccessControl.AccessControlSections]::Access
            $originalAcl=[IO.Directory]::GetAccessControl($directory.FullName,($access -bor [Security.AccessControl.AccessControlSections]::Owner))
            $current=[Security.Principal.WindowsIdentity]::GetCurrent()
            try {$sid=$current.User}finally{$current.Dispose()}
            Feature-Require ($originalAcl.GetOwner([Security.Principal.SecurityIdentifier]).Value -ceq $sid.Value) 'The disposable profile directory is not owned by the current user.'
            $originalDacl=$originalAcl.GetSecurityDescriptorSddlForm($access)
            $denied=[Security.AccessControl.DirectorySecurity]::new()
            $denied.SetSecurityDescriptorSddlForm($originalDacl,$access)
            $rule=[Security.AccessControl.FileSystemAccessRule]::new($sid,[Security.AccessControl.FileSystemRights]::CreateDirectories,
                [Security.AccessControl.InheritanceFlags]::None,[Security.AccessControl.PropagationFlags]::None,[Security.AccessControl.AccessControlType]::Deny)
            $denied.AddAccessRule($rule)
            [IO.Directory]::SetAccessControl($directory.FullName,$denied)
            Feature-Require (([AvenPinnedInput]::FixtureDirectoryIdentity($hold) -join ':') -ceq $identity) 'The held profile directory identity changed.'
            $writable=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::ReadWrite,([IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete))
            $writable.Dispose()
            $probe=Join-Path $data ('aven-directory-denial-'+[Guid]::NewGuid().ToString('N'))
            $refused=$false
            try {$null=[IO.Directory]::CreateDirectory($probe)}catch [UnauthorizedAccessException]{$refused=$true}
            if(Test-Path -LiteralPath $probe){[IO.Directory]::Delete($probe)}
            Feature-Require $refused 'The fixture-only CreateDirectories denial did not engage.'
            [pscustomobject]@{handle=$hold;identity=$identity;acl=$originalAcl;dacl=$originalDacl;path=$directory.FullName}
        } catch {
            try {
                if($originalDacl) {
                    $restore=[Security.AccessControl.DirectorySecurity]::new()
                    $restore.SetSecurityDescriptorSddlForm($originalDacl,[Security.AccessControl.AccessControlSections]::Access)
                    [IO.Directory]::SetAccessControl($directory.FullName,$restore)
                }
            } finally {$hold.Dispose()}
            throw
        }
    }
    function Feature-RestoreProfileDirectories($Lease) {
        if(!$Lease){return}
        try {
            Feature-Require (([AvenPinnedInput]::FixtureDirectoryIdentity($Lease.handle) -join ':') -ceq $Lease.identity) 'The held profile directory identity changed before restoration.'
            $restore=[Security.AccessControl.DirectorySecurity]::new()
            $restore.SetSecurityDescriptorSddlForm($Lease.dacl,[Security.AccessControl.AccessControlSections]::Access)
            [IO.Directory]::SetAccessControl($Lease.path,$restore)
            $restored=[IO.Directory]::GetAccessControl($Lease.path,[Security.AccessControl.AccessControlSections]::Access)
            Feature-Require ($restored.GetSecurityDescriptorSddlForm([Security.AccessControl.AccessControlSections]::Access) -ceq $Lease.dacl) 'The disposable profile DACL was not restored exactly.'
        } finally {$Lease.handle.Dispose()}
    }
    function Feature-UnloadDecision([ValidateSet('Cancel','Leave')][string]$Decision, [switch]$RepeatPending, [switch]$Reload) {
        $prompt=Wait-For 'exact browser-owned unload decision' {
            $front=[AvenPinnedInput]::GetForegroundWindow()
            if($front -ne $featureOwner -and [AvenPinnedInput]::Owner($front) -eq $featurePid -and
                [AvenPinnedInput]::ModalOwner($front) -eq $featureOwner -and
                ![AvenPinnedInput]::IsWindowEnabled($featureOwner)){$front}
        }
        $root=[Windows.Automation.AutomationElement]::FromHandle($prompt)
        $cancel=Find-Named $root 'Cancel' $featureButton
        $leave=Find-Named $root $(if($Reload){'Reload'}else{'Leave'}) $featureButton
        Feature-Require ($cancel -and $leave -and $cancel.Current.HasKeyboardFocus -and
            [bool](Find-Named $root $(if($Reload){'Reload site?'}else{'Leave site?'}) ([Windows.Automation.ControlType]::Text))) 'The genuine unload decision lost its exact owner or initial Cancel focus.'
        if($RepeatPending) {
            [AvenPinnedInput]::PressControlW($prompt,$featurePid,[AvenPinnedInput]::FocusedWindow($prompt))
            Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $prompt -and
                [AvenPinnedInput]::ModalOwner($prompt) -eq $featureOwner -and $cancel.Current.HasKeyboardFocus) 'Repeated pending close changed the original unload decision.'
        }
        if($Decision -ceq 'Cancel') {
            [AvenPinnedInput]::PressEnter($prompt,$featurePid,[AvenPinnedInput]::FocusedWindow($prompt))
        } else {
            [AvenPinnedInput]::PressTab($prompt,$featurePid,[AvenPinnedInput]::FocusedWindow($prompt),$true)
            Wait-For 'exact Leave receives native backward Tab' {$leave.Current.HasKeyboardFocus} | Out-Null
            [AvenPinnedInput]::PressSpace($prompt,$featurePid,[AvenPinnedInput]::FocusedWindow($prompt))
        }
    }
    function Feature-Capture([string]$Label) {
        if (!$CaptureHelper) { return }
        if (!$feature.Contains('captures')) { $feature.captures=[Collections.Generic.List[object]]::new() }
        $before=Feature-Focus
        $frame=([Windows.Automation.AutomationElement]::FromHandle($featureOwner)).Current.BoundingRectangle
        Feature-Require ($before -and $before.front -eq $featureOwner -and !$frame.IsEmpty -and
            (Get-FileHash -LiteralPath $CaptureHelper).Hash -ieq $CaptureHelperSha256) 'The exact owned capture scene changed.'
        $stem='feature-'+$Label+'-'+$feature.captures.Count
        $bmp=Join-Path $temp ($stem+'.bmp'); $png=Join-Path $run ($stem+'.png')
        Feature-Require (!(Test-Path -LiteralPath $bmp) -and !(Test-Path -LiteralPath $png)) 'Owned capture paths already exist.'
        $arguments='{0} {1} "{2}" "{3}"' -f $featureOwner.ToInt64(),$featurePid,$exe,$bmp
        $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,$arguments)
        $start.UseShellExecute=$false; $start.CreateNoWindow=$true
        $capture=[Diagnostics.Process]::Start($start)
        try { Feature-Require ($capture.WaitForExit(10000) -and $capture.ExitCode -eq 0) 'Owned WGC capture failed.' }
        finally {
            if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)}
            $capture.Dispose()
        }
        $after=Feature-Focus
        Feature-Require ($after -and $after.front -eq $before.front -and $after.native -eq $before.native -and
            $after.id -ceq $before.id -and ([Windows.Automation.AutomationElement]::FromHandle($featureOwner)).Current.BoundingRectangle.Equals($frame)) 'Owned capture changed frame or focus.'
        $image=[Drawing.Bitmap]::new($bmp)
        try {
            $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew)
            try{$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}
            $feature.captures.Add(@{artifact=$stem+'.png';sha256=(Get-FileHash -LiteralPath $png).Hash;
                hwnd=$featureOwner.ToInt64();pid=$featurePid;width=$image.Width;height=$image.Height})
        } finally {$image.Dispose()}
    }
    function Feature-Exit {
        Request-Close
        Wait-For 'clean fixture browser exit' { $script:browser.Refresh(); $script:browser.HasExited } | Out-Null
        Feature-Require ($script:browser.ExitCode -eq 0) 'The fixture browser did not exit cleanly.'
    }
    function Feature-Relaunch {
        Start-Browser
        $featurePid = $script:browser.Id
        $featureOwner = [IntPtr]$script:window.Current.NativeWindowHandle
        $featurePrimary = $featureOwner
        # Assign the enclosing case's owner after this helper returns.
        [pscustomobject]@{ pid=$featurePid; owner=$featureOwner }
    }
    function Feature-Space([string]$SpaceName) {
        $spaceOwner=$featureOwner;$spacePrimary=$featurePrimary;$spacePid=$featurePid
        $last=[ordered]@{child_button_found=$false;child_item_status=$null;workspace=$null;selected=@()}
        Feature-Button ('Space ' + $SpaceName)
        try {
            Wait-For 'saved selected Space after one physical footer click' {
                if($featureOwner -ne $featurePrimary) {
                    $button=Feature-One ('Space '+$SpaceName) $featureButton
                    $last.child_button_found=[bool]$button
                    $last.child_item_status=if($button){$button.Current.ItemStatus}else{$null}
                    $button -and $last.child_item_status -ceq 'Selected'
                } else {
                    $state = Saved-Workspace
                    $selected = @($state.spaces | Where-Object { $_.id -ceq $state.selectedSpaceID })
                    $last.workspace=$state;$last.selected=$selected
                    $selected.Count -eq 1 -and $selected[0].name -ceq $SpaceName
                }
            } | Out-Null
        } catch {
            if($_.Exception.Message -cne 'Timed out waiting for saved selected Space after one physical footer click.'){throw}
            $spaceFailure=$_
            $sample=[ordered]@{space=$SpaceName;requested_button_label=('Space '+$SpaceName);phase=$feature.phase;owner=$spaceOwner.ToInt64();primary=$spacePrimary.ToInt64();pid=$spacePid;
                current_owner=$featureOwner.ToInt64();current_primary=$featurePrimary.ToInt64();current_pid=$featurePid;
                last_child_button_found=$last.child_button_found;last_child_item_status=$last.child_item_status;cached_workspace_available=($null -ne $last.workspace)}
            $feature.space_selection_timeout=$sample
            try {
                $sample.seed_spaces=@($script:seed.spaces.PSObject.Properties.Value | ForEach-Object {@{id=$_.id;name=$_.name;selected_tab_id=$_.selectedTabID}})
                if($last.workspace){$sample.cached_selected_space_id=$last.workspace.selectedSpaceID;$sample.cached_selected_spaces=@($last.selected | ForEach-Object {
                    @{id=$_.id;name=$_.name;selected_tab_id=$_.selectedTabID;tab_ids=@($_.tabs.id)}})}
            } catch {$sample.selection_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                $front=[AvenPinnedInput]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($spaceOwner)
                $frame=if($spaceOwner -eq $spacePrimary){[AvenPinnedInput]::PrimaryFrame($spaceOwner,$spacePid)}else{[AvenPinnedInput]::ProbeChildFrame($spaceOwner,$spacePid)}
                $sample.owner_state=@{exists=[AvenPinnedInput]::IsWindow($spaceOwner);pid=[AvenPinnedInput]::Owner($spaceOwner);class=[AvenPinnedInput]::ClassName($spaceOwner);
                    parent=[AvenPinnedInput]::GetParent($spaceOwner).ToInt64();root=[AvenPinnedInput]::GetAncestor($spaceOwner,2).ToInt64();owner=[AvenPinnedInput]::ModalOwner($spaceOwner).ToInt64();
                    visible=[AvenPinnedInput]::IsWindowVisible($spaceOwner);enabled=[AvenPinnedInput]::IsWindowEnabled($spaceOwner);frame=@($frame.X,$frame.Y,$frame.Width,$frame.Height);frame_empty=$frame.IsEmpty}
                $sample.foreground=@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front);root=[AvenPinnedInput]::GetAncestor($front,2).ToInt64()}
                $sample.native_focus=@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);class=[AvenPinnedInput]::ClassName($native);root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64()}
                $sample.gui=[AvenPinnedInput]::ProbeGuiState($spaceOwner)
            } catch {$sample.native_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                if([AvenPinnedInput]::Owner($spaceOwner) -eq $spacePid){
                    $root=[Windows.Automation.AutomationElement]::FromHandle($spaceOwner)
                    $buttons=$root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton))
                    $sample.space_buttons=@();$sample.headings=@();$sample.button_count=$buttons.Count;$sample.button_limit_reached=($buttons.Count -gt 128)
                    for($index=0;$index -lt [Math]::Min(128,$buttons.Count);$index++){
                        $item=$buttons[$index];if($item.Current.ProcessId -ne $spacePid){continue}
                        $name=$item.Current.Name;$status=$item.Current.ItemStatus;$help=$item.Current.HelpText
                        $footer=$name.StartsWith('Space ',[StringComparison]::Ordinal)
                        $heading=$help -ceq 'Show pinned tabs' -or $help -ceq 'Hide pinned tabs'
                        if(!$footer -and !$heading){continue}
                        $bounds=$item.Current.BoundingRectangle
                        $row=@{name=$name;status=$status;id=($item.GetRuntimeId()-join ',');enabled=$item.Current.IsEnabled;offscreen=$item.Current.IsOffscreen;
                            bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)}
                        if($footer){$sample.space_buttons+=,$row};if($heading){$sample.headings+=,$row}
                    }
                }
            } catch {$sample.controls_observation_error=$_.Exception.GetBaseException().GetType().Name}
            try {
                $image=Feature-OwnedFailureCapture -Owner $spaceOwner -ExpectedPid $spacePid -Label 'space-selection-failure'
                if($image){$sample.failure_capture=$image}
            } catch {$sample.capture_error=$_.Exception.GetBaseException().GetType().Name}
            throw $spaceFailure
        }
    }
    function Feature-CreatePopup([IntPtr]$ExpectedPopup = [IntPtr]::Zero) {
        if($ExpectedPopup -eq [IntPtr]::Zero) {
            $item=Feature-One 'New Tab' $featureMenuItem
            if(!$item){return}
            $rect=$item.Current.BoundingRectangle
            $hit=[AvenPinnedInput]::PhysicalHitWindow([int]($rect.Left+$rect.Width/2),[int]($rect.Top+$rect.Height/2))
            $ExpectedPopup=[AvenPinnedInput]::GetAncestor($hit,2)
        }
        if([AvenPinnedInput]::Owner($ExpectedPopup) -ne $featurePid -or
            [AvenPinnedInput]::ModalOwner($ExpectedPopup) -ne $featureOwner -or
            [AvenPinnedInput]::ClassName($ExpectedPopup) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
            ![AvenPinnedInput]::IsWindowVisible($ExpectedPopup) -or ![AvenPinnedInput]::IsWindowEnabled($ExpectedPopup)){return}
        $root=[Windows.Automation.AutomationElement]::FromHandle($ExpectedPopup)
        $ids=@(foreach($label in @('New Tab',('New Folder'+[char]0x2026),('New Space'+[char]0x2026),('New Profile'+[char]0x2026))) {
            $entry=Find-Named $root $label $featureMenuItem
            if(!$entry -or $entry.Current.ProcessId -ne $featurePid -or !$entry.Current.IsEnabled -or $entry.Current.IsOffscreen -or
                $entry.Current.BoundingRectangle.Width -lt 4 -or $entry.Current.BoundingRectangle.Height -lt 4){return}
            $entry.GetRuntimeId() -join ','
        })
        if($ids.Count -eq 4){[pscustomobject]@{popup=$ExpectedPopup;ids=$ids}}
    }
    function Feature-Menu([string]$MenuLabel) {
        Feature-Button 'Create New'
        Wait-For 'all four exact current Create New menu entries' {
            $ready=$true
            foreach($label in @('New Tab',('New Folder'+[char]0x2026),('New Space'+[char]0x2026),('New Profile'+[char]0x2026))) {
                $entry=Feature-One $label $featureMenuItem
                if(!$entry -or !$entry.Current.IsEnabled){$ready=$false}
            }
            $ready
        } | Out-Null
        $item = Wait-For "exact owned $MenuLabel menu item" { Feature-One $MenuLabel $featureMenuItem }
        $observation=[ordered]@{label=$MenuLabel;owner=$featureOwner.ToInt64();pid=$featurePid}
        $feature.create_menu_clicks.Add($observation)
        Feature-Click $item -CreateMenuObservation $observation
    }
    function Feature-JsonEqual($LeftValue, $RightValue) {
        if($null -eq $LeftValue -or $null -eq $RightValue){return ($null -eq $LeftValue -and $null -eq $RightValue)}
        # Swift and the fixture can serialize the same object in different key orders.
        if($LeftValue -is [pscustomobject] -or $RightValue -is [pscustomobject]) {
            if($LeftValue -isnot [pscustomobject] -or $RightValue -isnot [pscustomobject]){return $false}
            $leftProperties=@($LeftValue.PSObject.Properties)
            $rightProperties=@($RightValue.PSObject.Properties)
            if($leftProperties.Count -ne $rightProperties.Count){return $false}
            foreach($property in $leftProperties) {
                $matchedItems=@($rightProperties | Where-Object {[string]::Equals($_.Name,$property.Name,[StringComparison]::Ordinal)})
                if($matchedItems.Count -ne 1 -or !(Feature-JsonEqual $property.Value $matchedItems[0].Value)){return $false}
            }
            return $true
        }
        if($LeftValue -is [Array] -or $RightValue -is [Array]) {
            if($LeftValue -isnot [Array] -or $RightValue -isnot [Array] -or $LeftValue.Count -ne $RightValue.Count){return $false}
            for($index=0;$index -lt $LeftValue.Count;$index++) {
                if(!(Feature-JsonEqual $LeftValue[$index] $RightValue[$index])){return $false}
            }
            return $true
        }
        return [string]::Equals((ConvertTo-Json -InputObject $LeftValue -Depth 20 -Compress),
            (ConvertTo-Json -InputObject $RightValue -Depth 20 -Compress),[StringComparison]::Ordinal)
    }
    function Feature-CreationDelta($BeforeState, $AfterState, [string]$CreatedKind, [string]$CreatedName) {
        $extraProfiles=@($AfterState.profiles | Where-Object { $_.id -cnotin @($BeforeState.profiles.id) })
        $extraSpaces=@($AfterState.spaces | Where-Object { $_.id -cnotin @($BeforeState.spaces.id) })
        Feature-Require ($extraProfiles.Count -eq $(if($CreatedKind -ceq 'Profile'){1}else{0}) -and
            $extraSpaces.Count -eq $(if($CreatedKind -ceq 'Folder'){0}else{1})) 'Creation changed the wrong number of profiles or Spaces.'
        foreach($priorProfile in $BeforeState.profiles) {
            $current=@($AfterState.profiles | Where-Object { $_.id -ceq $priorProfile.id })
            Feature-Require ($current.Count -eq 1 -and (Feature-JsonEqual $current[0] $priorProfile)) 'Creation changed or removed an existing profile.'
        }
        foreach($priorSpace in $BeforeState.spaces) {
            $current=@($AfterState.spaces | Where-Object { $_.id -ceq $priorSpace.id })
            Feature-Require ($current.Count -eq 1) 'Creation removed or duplicated an existing Space.'
            foreach($propertyName in @('name','profileID','selectedTabID','tabs')) {
                Feature-Require (Feature-JsonEqual ($current[0].$propertyName) ($priorSpace.$propertyName)) 'Creation changed an existing Space or tab selection.'
            }
            $oldFolders=@($priorSpace.folders | Where-Object { $_ })
            $newFolders=@($current[0].folders | Where-Object { $_ })
            foreach($priorFolder in $oldFolders) {
                $retained=@($newFolders | Where-Object { $_.id -ceq $priorFolder.id })
                Feature-Require ($retained.Count -eq 1 -and (Feature-JsonEqual $retained[0] $priorFolder)) 'Creation changed or lost an existing folder.'
            }
            $additions=@($newFolders | Where-Object { $_.id -cnotin @($oldFolders.id) })
            $expectsFolder=$CreatedKind -ceq 'Folder' -and $priorSpace.id -ceq $BeforeState.selectedSpaceID
            Feature-Require ($newFolders.Count -eq $oldFolders.Count + $(if($expectsFolder){1}else{0}) -and
                $additions.Count -eq $(if($expectsFolder){1}else{0})) 'Expected exactly one named folder in the initiating Space.'
            if($expectsFolder) {
                Feature-Require ($additions[0].name -ceq $CreatedName -and $additions[0].id -match '^[A-Fa-f0-9-]{36}$') 'Created folder name or identity is invalid.'
            }
        }
        if($CreatedKind -cne 'Folder') {
            Feature-Require ($extraSpaces[0].name -ceq $CreatedName -and
                ($featureOwner -ne $featurePrimary -or $AfterState.selectedSpaceID -ceq $extraSpaces[0].id) -and
                @($extraSpaces[0].tabs | Where-Object { $_ }).Count -eq 0) 'Created Space has wrong identity, name or selection.'
        }
    }
    function Feature-NameForm([string]$Kind, [string]$ExpectedNameValue, [switch]$Cancel) {
        Feature-Menu ('New ' + $Kind + [char]0x2026)
        $feature.name_form_wait_first=$null
        $feature.name_form_wait_last=@{kind=$Kind;owner=$featureOwner.ToInt64();pid=$featurePid}
        try {
            $name = Wait-For 'focused Name with disabled Create' {
                $field = Feature-One 'Name' $featureEdit
                $create = Feature-One 'Create' $featureButton
                $focus = Feature-Focus
                $sample=[ordered]@{kind=$Kind;owner=$featureOwner.ToInt64();pid=$featurePid}
                $feature.name_form_wait_last=$sample
                try {
                    $front=[AvenPinnedInput]::GetForegroundWindow()
                    $native=[AvenPinnedInput]::FocusedWindow($featureOwner)
                    $sample.foreground=$front.ToInt64();$sample.foreground_class=[AvenPinnedInput]::ClassName($front)
                    $sample.foreground_owner=[AvenPinnedInput]::ModalOwner($front).ToInt64()
                    $sample.gui=[AvenPinnedInput]::ProbeGuiState($featureOwner);$sample.native=$native.ToInt64()
                    $sample.native_class=[AvenPinnedInput]::ClassName($native);$sample.native_root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64()
                    $sample.gate_name_found=[bool]$field;$sample.name=@{found=$false};$sample.create=@{found=[bool]$create}
                    $observedName=$field
                    if(!$observedName){
                        foreach($root in Feature-Roots){
                            $observedName=Find-Named $root 'Name' $featureEdit
                            if($observedName){break}
                        }
                    }
                    if($observedName){$sample.name=@{found=$true;id=($observedName.GetRuntimeId() -join ',');
                        enabled=$observedName.Current.IsEnabled;offscreen=$observedName.Current.IsOffscreen;
                        focused=$observedName.Current.HasKeyboardFocus;empty=((Field-Value $observedName) -ceq '')}}
                    if($create){$sample.create=@{found=$true;enabled=$create.Current.IsEnabled}}
                    if($focus){$sample.feature_focus=@{id=$focus.id;front=$focus.front.ToInt64();native=$focus.native.ToInt64()}}
                    $global=[Windows.Automation.AutomationElement]::FocusedElement
                    if($global){$sample.global=@{id=($global.GetRuntimeId() -join ',');name=$global.Current.Name;
                        type=$global.Current.ControlType.ProgrammaticName;pid=$global.Current.ProcessId;
                        focused=$global.Current.HasKeyboardFocus}}
                } catch {$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
                if(!$feature.name_form_wait_first){$feature.name_form_wait_first=$sample}
                if ($field -and $create -and !$create.Current.IsEnabled -and $focus -and
                    $focus.id -ceq ($field.GetRuntimeId() -join ',') -and (Field-Value $field) -ceq '') { $field }
            }
        } catch {
            $feature.name_form_wait_timeout=$feature.name_form_wait_last
            throw
        }
        Feature-Type $name '   '
        Feature-Require (!(Feature-One 'Create' $featureButton).Current.IsEnabled) 'Whitespace enabled Create.'
        Feature-Type $name ([string][char]0x200B) -Replace
        Feature-Require (!(Feature-One 'Create' $featureButton).Current.IsEnabled) 'Unicode whitespace enabled Create.'
        Feature-Type $name $ExpectedNameValue -Replace
        Wait-For 'only current nonblank Name enables Create' { (Feature-One 'Create' $featureButton).Current.IsEnabled } | Out-Null
        if ($Cancel) { Feature-Button 'Cancel'; return }
        if ($Kind -ceq 'Space') {
            $picker = Feature-One 'Profile' ([Windows.Automation.ControlType]::ComboBox)
            Feature-Require ([bool]$picker) 'New Space has no profile picker.'
            $selected = @($picker.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection())
            Feature-Require ($selected.Count -eq 1 -and $selected[0].Current.Name -ceq 'Personal') 'The profile picker did not default to the initiating profile.'
            Feature-Click $picker
            Feature-Key Down
            Feature-Key Enter
            Wait-For 'chosen Work profile' {
                $selection = @($picker.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection())
                $selection.Count -eq 1 -and $selection[0].Current.Name -ceq 'Work'
            } | Out-Null
        }
        if ($Kind -ceq 'Profile') {
            $emoji = Feature-One 'Emoji (optional)' $featureEdit
            $feature.icon_field_available = [bool]$emoji
            Feature-Require (([bool]$emoji) -eq ($CreationCapability -ceq 'Icon')) 'The real icon capability does not match the requested library control.'
            if ($emoji) {
                Feature-Click $emoji
                Feature-Type $emoji ([char]::ConvertFromUtf32(0x1F33F))
            }
        }
        Feature-Capture ('form-'+$Kind.ToLowerInvariant())
        Feature-Button 'Create'
        Wait-For 'Name form retired' { !(Feature-One 'Name' $featureEdit) } | Out-Null
    }

    $original = Wait-For 'real initial feature document' { Feature-Page } -TimeoutSeconds $PinnedCaseStartupSeconds
    $initialFocus=Feature-Focus
    if($CaptureHelper -and $initialFocus -and $initialFocus.front -eq $featureOwner){Feature-Capture 'initial-ready'}
    Feature-Click $original.field $original.viewport
    Feature-Type $original.field 'featuredraft'
    $original = Feature-Page
    Wait-For 'trusted draft input and positive pointer counter in the original document' {
        $witness=Feature-DomWitness $original
        $feature.initial_dom_witness=$witness
        $witness.trusted_input -ceq 'featuredraft' -and $witness.pointer_count -ge 3
    } | Out-Null
    switch ($PinnedCase) {
        SpaceEditor {
            . (Join-Path $PSScriptRoot 'pinned_space_editor.ps1')
            Invoke-PinnedSpaceEditorWitness $original
            if ($feature.space_editor.pending.Count) { return }
        }
        MultiWindow {
            . (Join-Path $PSScriptRoot 'pinned_multiwindow.ps1')
            Invoke-PinnedMultiWindowWitness $original
        }
        SplitDrag {
            . (Join-Path $PSScriptRoot 'pinned_split_drag.ps1')
            Invoke-PinnedSplitDragWitness $original
        }
        SidebarSplitJoin {
            . (Join-Path $PSScriptRoot 'pinned_sidebar_split_join.ps1')
            Invoke-PinnedSidebarSplitJoinWitness $original
        }
        QuickView {
            . (Join-Path $PSScriptRoot 'pinned_quick_view.ps1')
            Invoke-PinnedQuickViewWitness $original
        }
        Settings {
            . (Join-Path $PSScriptRoot 'pinned_settings_general.ps1')
            Invoke-PinnedSettingsGeneralWitness
        }
        Library {
            . (Join-Path $PSScriptRoot 'pinned_library.ps1')
            Invoke-PinnedLibraryWitness $original
        }
        Creation {
            if($CreationCapability -ceq 'Direct') {
                Feature-Require (!(Feature-One 'Create New' $featureButton)) 'The requested legacy direct capability unexpectedly exposes Create New.'
                $beforeFallback=Saved-Workspace -Digest
                Feature-Button 'New Tab'
                $command=Feature-Command
                Feature-Require ((Field-Value $command) -ceq '') 'Legacy direct New Tab did not open a blank command.'
                Feature-Key Escape
                $null=Feature-Retained $original
                Feature-Require ((Saved-Workspace -Digest) -ceq $beforeFallback) 'Legacy direct New Tab cancellation changed saved state.'
                $feature.checks.Add('explicit-legacy-primary-direct-new-tab')
                Feature-Exit
                break
            }
            if($CreationWindow -ceq 'Primary') {
                $feature.phase = 'creation_cancel'
                $before = Saved-Workspace -Digest
                Feature-NameForm Folder 'cancelled' -Cancel
                Feature-Require ((Saved-Workspace -Digest) -ceq $before) 'Cancel changed saved Workspace bytes.'
                $null = Feature-Retained $original
                $feature.phase = 'menu_outside_dismiss'
                $outsideBounds = $original.field.Current.BoundingRectangle
                $beforeOutside = (Feature-DomWitness $original).pointer_count
                Feature-Button 'Create New'
                $menu=(Wait-For 'one owned populated Create menu before its outside click' {Feature-CreatePopup}).popup
                $outsideX=[int]($outsideBounds.Left+$outsideBounds.Width/2)
                $outsideY=[int]($outsideBounds.Top+$outsideBounds.Height/2)
                foreach($label in @('New Tab',('New Folder'+[char]0x2026),('New Space'+[char]0x2026),('New Profile'+[char]0x2026))) {
                    $menuItem=Feature-One $label $featureMenuItem
                    Feature-Require ($menuItem -and !$menuItem.Current.BoundingRectangle.Contains([double]$outsideX,[double]$outsideY)) 'The intended page-dismissal point is inside a menu action.'
                }
                Feature-Require ([bool](Feature-CreatePopup $menu)) 'The exact populated Create menu changed before its outside click.'
                $scrim=Wait-For 'the exact owned Create page shield at the original document point' {
                    $hit=[AvenPinnedInput]::BrowserScrimHit($featureOwner,$featurePid,$outsideX,$outsideY)
                    if($hit -ne [IntPtr]::Zero){$hit}
                }
                [AvenPinnedInput]::ClickBrowserScrim($featureOwner,$featurePid,$scrim,$outsideX,$outsideY)
                Wait-For 'menu dismissed and native capture released after one consumed page click' {
                    !(Feature-One 'New Tab' $featureMenuItem) -and [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)
                } | Out-Null
                $outsideWatch=[Diagnostics.Stopwatch]::StartNew()
                Wait-For 'the dismissing menu click stays consumed with capture released' {
                    $null=Feature-Retained $original
                    Feature-Require ((Feature-DomWitness $original).pointer_count -eq $beforeOutside -and
                        [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)) 'Create dismissal leaked pointer input or retained capture.'
                    $outsideWatch.ElapsedMilliseconds -ge 600
                } | Out-Null
                Feature-Require ((Saved-Workspace -Digest) -ceq $before) 'Menu outside dismissal changed Workspace bytes.'
                $feature.phase='menu_held_down_escape_release'
                $heldCount=(Feature-DomWitness $original).pointer_count
                Feature-Button 'Create New'
                $heldMenu=(Wait-For 'the exact populated Create menu before its held outside press' {Feature-CreatePopup}).popup
                $heldScrim=Wait-For 'the exact owned Create shield for its held press' {
                    $hit=[AvenPinnedInput]::BrowserScrimHit($featureOwner,$featurePid,$outsideX,$outsideY)
                    if($hit -ne [IntPtr]::Zero){$hit}
                }
                $escapeSent=$false
                try {
                    [AvenPinnedInput]::BeginBrowserScrimPress($featureOwner,$featurePid,$heldScrim,$outsideX,$outsideY)
                    $down=Wait-For 'the actual held press capture or native menu retirement' {
                        Feature-Require ([AvenPinnedInput]::HeldReorderPoint($outsideX,$outsideY)) 'The owned held press lost its button or point.'
                        $gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)
                        $retired=![AvenPinnedInput]::IsWindow($heldMenu) -or ![AvenPinnedInput]::IsWindowVisible($heldMenu)
                        $capture=if($gui.Count -eq 7){[IntPtr]$gui[4]}else{[IntPtr]::Zero}
                        $hit=[AvenPinnedInput]::PhysicalHitWindow($outsideX,$outsideY)
                        $sample=[ordered]@{popup=$heldMenu.ToInt64();scrim=$heldScrim.ToInt64();gui=$gui;
                            menu_exists=[AvenPinnedInput]::IsWindow($heldMenu);menu_visible=[AvenPinnedInput]::IsWindowVisible($heldMenu);
                            menu_enabled=[AvenPinnedInput]::IsWindowEnabled($heldMenu);menu_pid=[AvenPinnedInput]::Owner($heldMenu);
                            menu_class=[AvenPinnedInput]::ClassName($heldMenu);menu_owner=[AvenPinnedInput]::ModalOwner($heldMenu).ToInt64();
                            capture=$capture.ToInt64();capture_class=[AvenPinnedInput]::ClassName($capture);
                            capture_pid=[AvenPinnedInput]::Owner($capture);capture_owner=[AvenPinnedInput]::ModalOwner($capture).ToInt64();
                            capture_visible=[AvenPinnedInput]::IsWindowVisible($capture);point=@($outsideX,$outsideY);
                            held_point=[AvenPinnedInput]::HeldReorderPoint($outsideX,$outsideY);
                            physical_hit=$hit.ToInt64();physical_class=[AvenPinnedInput]::ClassName($hit);
                            physical_pid=[AvenPinnedInput]::Owner($hit);physical_root=[AvenPinnedInput]::GetAncestor($hit,2).ToInt64();
                            dom_pointer_count=(Feature-DomWitness $original).pointer_count}
                        $feature.held_wait_last=$sample
                        try {
                            $focus=Feature-Focus
                            if($focus){$sample.focus=@{id=$focus.id;front=$focus.front.ToInt64();native=$focus.native.ToInt64();
                                type=$focus.item.Current.ControlType.ProgrammaticName;focused=$focus.item.Current.HasKeyboardFocus}}
                            if([AvenPinnedInput]::IsWindow($heldMenu)) {
                                $menuRoot=[Windows.Automation.AutomationElement]::FromHandle($heldMenu)
                                $sample.menu_controls=@(foreach($label in @('New Tab',('New Folder'+[char]0x2026),('New Space'+[char]0x2026),('New Profile'+[char]0x2026))) {
                                    $row=Find-Named $menuRoot $label $featureMenuItem
                                    $item=[ordered]@{label=$label;present=[bool]$row}
                                    if($row){$rect=$row.Current.BoundingRectangle;$item.id=$row.GetRuntimeId() -join ',';
                                        $item.pid=$row.Current.ProcessId;$item.enabled=$row.Current.IsEnabled;
                                        $item.offscreen=$row.Current.IsOffscreen;$item.focused=$row.Current.HasKeyboardFocus;
                                        $item.bounds=@($rect.Left,$rect.Top,$rect.Width,$rect.Height)}
                                    $item
                                })
                            }
                        } catch {$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
                        $current=if(!$retired){Feature-CreatePopup $heldMenu}
                        $sample.menu_authenticated=[bool]$current
                        if($current){$sample.menu_ids=$current.ids}
                        if($retired -or ($current -and $gui.Count -eq 7 -and
                            ($gui[4] -eq 0 -or $gui[4] -eq $heldScrim.ToInt64()) -and $gui[5] -eq 0 -and $gui[6] -eq 0 -and
                            [AvenPinnedInput]::HeldReorderPoint($outsideX,$outsideY) -and
                            [AvenPinnedInput]::BrowserScrimHit($featureOwner,$featurePid,$outsideX,$outsideY) -eq $heldScrim)) {
                            [pscustomobject]@{retired=$retired;menu=$current;gui=$gui}
                        }
                    }
                    $feature.held_create_press=@{popup=$heldMenu.ToInt64();scrim=$heldScrim.ToInt64();menu_retired_on_down=$down.retired;gui_after_down=$down.gui}
                    if($down.retired) {
                        $feature.pending.Add('Held DOWN/Escape/UP: native Create menu retired on DOWN, so Escape was not sent to another surface.')
                    } else {
                        $current=Feature-CreatePopup $heldMenu
                        $focus=Feature-Focus
                        Feature-Require ($current -and $focus -and $focus.id -cin $current.ids -and
                            [AvenPinnedInput]::HeldReorderPoint($outsideX,$outsideY)) 'Escape is outside the exact still-open held Create menu.'
                        [AvenPinnedInput]::PressEscape($focus.front,$featurePid,$focus.native)
                        $escapeSent=$true
                        Wait-For 'the same Create menu retires while its original button remains held' {
                            [AvenPinnedInput]::HeldReorderPoint($outsideX,$outsideY) -and
                                (![AvenPinnedInput]::IsWindow($heldMenu) -or ![AvenPinnedInput]::IsWindowVisible($heldMenu))
                        } | Out-Null
                    }
                } catch {
                    try {Feature-Capture 'held-menu-timeout'}
                    catch {$feature.held_capture_error=$_.Exception.GetBaseException().GetType().Name}
                    throw
                } finally {[AvenPinnedInput]::ReleaseOwnedDrag()}
                $heldWatch=[Diagnostics.Stopwatch]::StartNew()
                Wait-For 'the held Create press stays consumed after final UP with capture released' {
                    $null=Feature-Retained $original
                    Feature-Require ((Feature-DomWitness $original).pointer_count -eq $heldCount) 'Held Create dismissal leaked document pointer input.'
                    !(Feature-One 'New Tab' $featureMenuItem) -and [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid) -and
                        $heldWatch.ElapsedMilliseconds -ge 600
                } | Out-Null
                Feature-Require ((Saved-Workspace -Digest) -ceq $before) 'Held menu dismissal changed Workspace bytes.'
                $feature.held_create_press.escape_sent=$escapeSent
                $feature.checks.Add($(if($escapeSent){'held-down-escape-up-consumed'}else{'native-down-dismiss-final-up-consumed'}))
                $feature.phase = 'folder'
                $beforeFolder=Saved-Workspace
                Feature-NameForm Folder 'Feature Folder'
                $folder = Wait-For 'one new folder in the initiating Space' {
                    $state = Saved-Workspace
                    $space = @($state.spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id })
                    $matchedItems = @($space.folders | Where-Object { $_ -and $_.name -ceq 'Feature Folder' })
                    if ($space.Count -eq 1 -and $matchedItems.Count -eq 1 -and $matchedItems[0].id -and
                        $state.selectedSpaceID -ceq $space[0].id) { $matchedItems[0] }
                }
                Feature-CreationDelta -BeforeState $beforeFolder -AfterState (Saved-Workspace) -CreatedKind Folder -CreatedName 'Feature Folder'
                $null = Feature-Retained $original
                $feature.phase = 'space'
                $beforeSpace=Saved-Workspace
                Feature-NameForm Space 'Feature Space'
                $newSpace = Wait-For 'new Space saved and selected with chosen profile' {
                    $state = Saved-Workspace
                    $space = @($state.spaces | Where-Object { $_.name -ceq 'Feature Space' })
                    if ($space.Count -eq 1 -and $space[0].profileID -ceq $script:seed.spaces.work.profileID -and
                        $state.selectedSpaceID -ceq $space[0].id) { $space[0] }
                }
                Feature-CreationDelta -BeforeState $beforeSpace -AfterState (Saved-Workspace) -CreatedKind Space -CreatedName 'Feature Space'
                # Open the real empty-Space search before Escape and the physical Create handoff.
                $feature.phase = 'empty_space_close_to_create'
                Feature-Button 'Search or enter a URL'
                $null = Feature-Command 'Search or enter a URL'
                Feature-Key Escape
                Feature-Button 'Create New'
                $null = Wait-For 'owned populated menu after the empty command exit' { Feature-One ('New Profile' + [char]0x2026) $featureMenuItem }
                Feature-Key Escape
                $feature.phase = 'profile'
                $beforeProfile=Saved-Workspace
                Feature-NameForm Profile 'Feature Profile'
                $created = Wait-For 'atomic same-named Profile and Space selected' {
                    $state = Saved-Workspace
                    $matchedProfiles = @($state.profiles | Where-Object { $_.name -ceq 'Feature Profile' })
                    $space = @($state.spaces | Where-Object { $_.name -ceq 'Feature Profile' })
                    if ($matchedProfiles.Count -eq 1 -and $space.Count -eq 1 -and $space[0].profileID -ceq $matchedProfiles[0].id -and
                        $state.selectedSpaceID -ceq $space[0].id) { [pscustomobject]@{ profile=$matchedProfiles[0]; space=$space[0] } }
                }
                Feature-CreationDelta -BeforeState $beforeProfile -AfterState (Saved-Workspace) -CreatedKind Profile -CreatedName 'Feature Profile'
                if ($feature.icon_field_available) {
                    Feature-Require ($created.profile.icon -ceq [char]::ConvertFromUtf32(0x1F33F)) 'The optional profile icon was not persisted.'
                    $feature.created_profile_icon=$created.profile.icon
                }
                Feature-Space 'Personal Draft'
                $null = Feature-Retained $original
                $persisted = Saved-Workspace -Digest
                Feature-Exit
                $reopened = Feature-Relaunch
                $featurePid=$reopened.pid; $featureOwner=$reopened.owner; $featurePrimary=$featureOwner
                $null = Wait-For 'the persisted original tab after real relaunch' { Feature-Page }
                $state = Saved-Workspace
                Feature-Require (@($state.spaces.folders | Where-Object { $_ -and $_.id -ceq $folder.id }).Count -eq 1 -and
                    @($state.spaces | Where-Object { $_.id -ceq $newSpace.id }).Count -eq 1 -and
                    @($state.profiles | Where-Object { $_.id -ceq $created.profile.id }).Count -eq 1) 'Created identities were lost on relaunch.'
                $feature.persisted_before_relaunch=$persisted
                $feature.checks.Add('cancel-folder-profile-space-empty-command-handoff-relaunch')
                Feature-Exit
                break
            }
            $feature.phase='child_scoped_creation'
            $primaryAfterRelaunch=Feature-Page
            $primarySelection=Saved-Workspace
            Feature-Key ControlN
            $featureOwner=Wait-For 'one regular child with its own creation context' {
                $children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid))
                if($children.Count -eq 1){$children[0]}
            }
            $null=Feature-Command
            Feature-Require ([bool](Feature-One 'Create New' $featureButton)) 'The fresh blank child did not bind its Create New footer before navigation.'
            Feature-Key Escape
            Wait-For 'the same blank child alive with its initial Command Bar dismissed' {
                [AvenPinnedInput]::IsWindow($featureOwner) -and [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid -and
                    !(Feature-One 'Search or Enter URL' $featureEdit)
            } | Out-Null
            Feature-Button 'Create New'
            Wait-For 'all current menu actions on the fresh blank child' {
                $ready=$true
                foreach($label in @('New Tab',('New Folder'+[char]0x2026),('New Space'+[char]0x2026),('New Profile'+[char]0x2026))) {
                    $entry=Feature-One $label $featureMenuItem
                    if(!$entry -or !$entry.Current.IsEnabled){$ready=$false}
                }
                $ready
            } | Out-Null
            Feature-Key Escape
            Feature-Navigate ($script:seed.origin+'/feature-page')
            $childOriginal=Wait-For 'child-owned feature document' { Feature-Page }
            Feature-Click $childOriginal.field $childOriginal.viewport
            Feature-Type $childOriginal.field 'childdraft'
            $childOriginal=Feature-Page
            if($CreationProfileFailure) {
                $feature.phase='child_profile_load_refusal'
                $beforeFault=Saved-Workspace
                $faultLease=$null
                try {
                    $faultLease=Feature-DenyNewProfileDirectories
                    Feature-NameForm Profile 'Recoverable Child Profile'
                    $failedPair=Wait-For 'saved atomic pair and child-local profile-load failure status' {
                        $state=Saved-Workspace
                        $matchedProfiles=@($state.profiles | Where-Object {$_.name -ceq 'Recoverable Child Profile'})
                        $space=@($state.spaces | Where-Object {$_.name -ceq 'Recoverable Child Profile'})
                        $row=Feature-One 'Space Recoverable Child Profile' $featureButton
                        $status=Feature-One 'The Profile and Space were created, but the Space could not open.' ([Windows.Automation.ControlType]::Text)
                        $selected=Feature-One 'Space Personal Draft' $featureButton
                        if($matchedProfiles.Count -eq 1 -and $space.Count -eq 1 -and $space[0].profileID -ceq $matchedProfiles[0].id -and
                            $row -and $status -and $selected -and $selected.Current.ItemStatus -ceq 'Selected') {
                            [pscustomobject]@{profile=$matchedProfiles[0];space=$space[0]}
                        }
                    }
                    Feature-CreationDelta -BeforeState $beforeFault -AfterState (Saved-Workspace) -CreatedKind Profile -CreatedName 'Recoverable Child Profile'
                    $returnFocus=Wait-For 'failed creation returns to the same owned child invoker' {
                        $invoker=Feature-One 'Create New' $featureButton
                        $focus=Feature-Focus
                        if($invoker -and $focus -and $focus.id -ceq ($invoker.GetRuntimeId() -join ',')){$focus}
                    }
                    $feature.profile_failure_return_focus=$returnFocus.id
                    Feature-Capture 'child-profile-failure'
                    $null=Feature-Retained $childOriginal
                    Feature-Require ((Saved-Workspace).selectedSpaceID -ceq $primarySelection.selectedSpaceID) 'Failed child profile loading changed primary selection.'
                } finally {Feature-RestoreProfileDirectories $faultLease}
                $feature.profile_fault_dacl_restored=$true
                Feature-Space 'Recoverable Child Profile'
                $null=Feature-Command
                Feature-Space 'Personal Draft'
                $null=Feature-Retained $childOriginal
                $feature.checks.Add('atomic-pair-child-status-fresh-rows-exact-dacl-restore-successful-retry')
                $childSpace=$failedPair.space
                $childProfile=$failedPair.profile
            } else {
                $beforeChildFolder=Saved-Workspace
                Feature-NameForm Folder 'Child Feature Folder'
                Wait-For 'child-created folder persisted in shared initiating Space' {
                    $space=@((Saved-Workspace).spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id })
                    @($space.folders | Where-Object { $_ -and $_.name -ceq 'Child Feature Folder' }).Count -eq 1
                } | Out-Null
                Feature-CreationDelta -BeforeState $beforeChildFolder -AfterState (Saved-Workspace) -CreatedKind Folder -CreatedName 'Child Feature Folder'
                $null=Feature-Retained $childOriginal
                $beforeChildSpace=Saved-Workspace
                Feature-NameForm Space 'Child Feature Space'
                $childSpace=Wait-For 'child-created Work-profile Space selected only in child' {
                    $space=@((Saved-Workspace).spaces | Where-Object { $_.name -ceq 'Child Feature Space' })
                    $button=Feature-One 'Space Child Feature Space' $featureButton
                    if($space.Count -eq 1 -and $space[0].profileID -ceq $script:seed.spaces.work.profileID -and
                        $button -and $button.Current.ItemStatus -ceq 'Selected'){$space[0]}
                }
                Feature-CreationDelta -BeforeState $beforeChildSpace -AfterState (Saved-Workspace) -CreatedKind Space -CreatedName 'Child Feature Space'
                $beforeChildProfile=Saved-Workspace
                Feature-NameForm Profile 'Child Feature Profile'
                $childProfile=Wait-For 'atomic child Profile and Space after real profile loading' {
                    $state=Saved-Workspace
                    $matchedProfiles=@($state.profiles | Where-Object { $_.name -ceq 'Child Feature Profile' })
                    $space=@($state.spaces | Where-Object { $_.name -ceq 'Child Feature Profile' })
                    $selected=Feature-One 'Space Child Feature Profile' $featureButton
                    if($matchedProfiles.Count -eq 1 -and $space.Count -eq 1 -and $space[0].profileID -ceq $matchedProfiles[0].id -and
                        $selected -and $selected.Current.ItemStatus -ceq 'Selected'){$matchedProfiles[0]}
                }
                Feature-CreationDelta -BeforeState $beforeChildProfile -AfterState (Saved-Workspace) -CreatedKind Profile -CreatedName 'Child Feature Profile'
            }
            Feature-Space 'Personal Draft'
            $null=Feature-Retained $childOriginal
            $canonical=Saved-Workspace
            $personal=@($canonical.spaces | Where-Object { $_.id -ceq $script:seed.spaces.personal.id })
            Feature-Require ($canonical.selectedSpaceID -ceq $primarySelection.selectedSpaceID -and
                $personal[0].selectedTabID -ceq $script:seed.spaces.personal.selectedTabID) 'Child creation changed the primary selection.'
            $childOwner=$featureOwner
            Feature-Require ([AvenPinnedInput]::PostMessage($childOwner,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request exact child cleanup.'
            Wait-For 'creation child retired and primary foreground' {
                ![AvenPinnedInput]::IsWindow($childOwner) -and [AvenPinnedInput]::GetForegroundWindow() -eq $featurePrimary
            } | Out-Null
            $featureOwner=$featurePrimary
            $null=Feature-Retained $primaryAfterRelaunch
            Feature-Exit
            $reopened=Feature-Relaunch
            $featurePid=$reopened.pid; $featureOwner=$reopened.owner; $featurePrimary=$featureOwner
            $null=Wait-For 'the primary document is live after child creation relaunch' {Feature-Page}
            Wait-For 'shared child-created identities survive another real relaunch' {
                $state=Saved-Workspace
                @($state.spaces | Where-Object { $_.id -ceq $childSpace.id }).Count -eq 1 -and
                    @($state.profiles | Where-Object { $_.id -ceq $childProfile.id }).Count -eq 1
            } | Out-Null
            if(!$CreationProfileFailure){$feature.checks.Add('child-folder-selected-profile-atomic-pair-primary-isolation-shared-relaunch')}
            Feature-Exit
        }
        SaveRecovery {
            $feature.phase = 'workspace_replace_denied'
            $savedBefore = Saved-Workspace -Digest
            $lease = $null
            try {
                $lease = [IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                Feature-Metadata
                $warning = Wait-For 'first real save warning owned by this browser process' {
                    $matchedItems = @([AvenPinnedInput]::NormalOwnedWindows($featurePid) | Where-Object {
                        [AvenPinnedInput]::ClassName($_) -ceq '#32770' -and [AvenPinnedInput]::WindowTitle($_) -ceq 'Aven' -and
                        [AvenPinnedInput]::IsWindowVisible($_) -and [AvenPinnedInput]::GetForegroundWindow() -eq $_ })
                    if ($matchedItems.Count -eq 1) { $matchedItems[0] }
                }
                $feature.first_warning_hwnd = $warning.ToInt64()
                Feature-Require ((Saved-Workspace -Digest) -ceq $savedBefore) 'The refused save changed old Workspace bytes.'
                $focus = [AvenPinnedInput]::FocusedWindow($warning)
                [AvenPinnedInput]::PressEnter($warning,$featurePid,$focus)
                Wait-For 'save warning retired and exact primary restored' {
                    ![AvenPinnedInput]::IsWindow($warning) -and [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner
                } | Out-Null
                $null = Feature-Retained $original
                Feature-Metadata
                Wait-For 'second trusted same-document metadata event' {
                    @((Fixture-State).events | Where-Object { $_ -clike ('/event/feature/' + $original.token + '/metadata/*"revision":2*') }).Count -eq 1
                } | Out-Null
                $watch = [Diagnostics.Stopwatch]::StartNew()
                do {
                    $warnings = @([AvenPinnedInput]::NormalOwnedWindows($featurePid) | Where-Object {
                        [AvenPinnedInput]::ClassName($_) -ceq '#32770' -and [AvenPinnedInput]::IsWindowVisible($_) })
                    Feature-Require ($warnings.Count -eq 0) 'A repeated save failure repeated the warning.'
                    Start-Sleep -Milliseconds 120
                } while ($watch.ElapsedMilliseconds -lt 1200)
                Feature-Require ((Saved-Workspace -Digest) -ceq $savedBefore) 'Repeated failure changed old saved state.'
            } finally { if ($lease) { $lease.Dispose() } }
            $feature.phase = 'validated_later_event_retries'
            Feature-Metadata
            $latest = $script:seed.origin + '/feature-page#revision-3'
            Wait-For 'latest URL and title persisted through the same live tab after release' {
                $state = Saved-Workspace
                $row = @($state.spaces.tabs | Where-Object { $_.id -ceq $script:seed.spaces.personal.selectedTabID })
                $row.Count -eq 1 -and $row[0].url -ceq $latest -and $row[0].title -ceq 'Feature Revision 3'
            } | Out-Null
            $null = Feature-Retained $original
            $metadataPrefix='/event/feature/'+$original.token+'/metadata/'
            $metadata=Wait-For 'trusted latest metadata beacon with retained draft, cookie and storage' {
                foreach($fixtureEvent in (Fixture-State).events) {
                    if($fixtureEvent.StartsWith($metadataPrefix,[StringComparison]::Ordinal)) {
                        $value=$fixtureEvent.Substring($metadataPrefix.Length) | ConvertFrom-Json
                        if($value.revision -eq 3 -and $value.url -ceq $latest -and $value.title -ceq 'Feature Revision 3' -and
                            $value.draft -ceq $original.value -and $value.cookie -cmatch '(?:^|; )aven-feature=retained(?:;|$)' -and
                            $value.storage -ceq 'retained') { $value }
                    }
                }
            }
            $feature.recovered_metadata=$metadata
            Feature-Require (@((Fixture-State).loads.'/feature-page').Count -eq 1) 'Save retry recreated the document.'
            Feature-Button 'Feature Revision 3, selected'
            Feature-Key ContextMenu
            $null = Wait-For 'pin and rename available after successful retry' {
                $pin = Feature-One 'Pin' $featureMenuItem
                $rename = Feature-One ('Rename' + [char]0x2026) $featureMenuItem
                $pin -and $pin.Current.IsEnabled -and $rename -and $rename.Current.IsEnabled
            }
            Feature-Key Escape
            Feature-Exit
            $reopened = Feature-Relaunch
            $featurePid=$reopened.pid; $featureOwner=$reopened.owner; $featurePrimary=$featureOwner
            $reopenedPage=Wait-For 'real latest document after save-recovery relaunch' {Feature-Page}
            Feature-Require ($reopenedPage.token -cne $original.token) 'Relaunch did not create the expected new document.'
            Wait-For 'relaunch loads the actual latest saved URL' {
                (Fixture-State).events -ccontains ('/event/feature/'+$reopenedPage.token+'/ready/'+$latest)
            } | Out-Null
            Wait-For 'relaunch restores the latest saved tab URL and title' {
                $row = @((Saved-Workspace).spaces.tabs | Where-Object { $_.id -ceq $script:seed.spaces.personal.selectedTabID })
                $row.Count -eq 1 -and $row[0].url -ceq $latest -and $row[0].title -ceq 'Feature Revision 3'
            } | Out-Null
            $feature.checks.Add('one-warning-old-bytes-live-document-later-event-eligibility-relaunch')
            Feature-Exit
        }
        SelectedClose {
            $feature.phase='command_bar_and_library_precedence'
            Feature-Key ControlT
            $null=Feature-Command
            Feature-Key ControlW
            Wait-For 'Ctrl+W dismisses only the open Command Bar' {!(Feature-One 'Search or Enter URL' $featureEdit)} | Out-Null
            $null=Feature-Retained $original
            $feature.checks.Add('command-bar-close-precedence')
            Feature-Button 'Downloads'
            $null=Wait-For 'opened owned Downloads with its focused Close before checking its real Library route' {
                $close=Feature-One 'Close Downloads' $featureButton
                $focus=Feature-Focus
                if($close -and $focus -and $focus.id -ceq ($close.GetRuntimeId() -join ',')){$close}
            }
            $library=Feature-One 'Open Downloads Library' $featureButton
            if($library -and $library.Current.IsEnabled) {
                Feature-Click $library
                $null=Wait-For 'owned Downloads Library search from the supported user route' {Feature-One 'Search Downloads' $featureEdit}
                Feature-Key ControlW
                Wait-For 'Ctrl+W dismisses only the open Library' {!(Feature-One 'Search Downloads' $featureEdit)} | Out-Null
                $feature.checks.Add('reachable-library-close-precedence')
            } else {
                $feature.pending.Add('Library close precedence: this runtime exposes no enabled Library user route.')
                function Feature-DownloadsCloseState($Expected) {
                    $bounds=$Expected.Current.BoundingRectangle
                    $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2)
                    $y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
                    $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
                    $popups=@(foreach($popup in [AvenPinnedInput]::NormalOwnedWindows($featurePid)) {
                        if([AvenPinnedInput]::ClassName($popup) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge' -or
                            [AvenPinnedInput]::ModalOwner($popup) -ne $featureOwner){continue}
                        $root=[Windows.Automation.AutomationElement]::FromHandle($popup)
                        [ordered]@{hwnd=$popup.ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($popup);
                            enabled=[AvenPinnedInput]::IsWindowEnabled($popup);controls=@($root.FindAll(
                                [Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton)) |
                                Select-Object -First 12 | ForEach-Object {
                                    $rect=$_.Current.BoundingRectangle
                                    @{id=($_.GetRuntimeId() -join ',');name=$_.Current.Name;enabled=$_.Current.IsEnabled;
                                        offscreen=$_.Current.IsOffscreen;focused=$_.Current.HasKeyboardFocus;
                                        bounds=@($rect.Left,$rect.Top,$rect.Width,$rect.Height)}
                                })}
                    })
                    [ordered]@{id=($Expected.GetRuntimeId() -join ',');bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height);
                        point=@($x,$y);hit=$hit.ToInt64();hit_class=[AvenPinnedInput]::ClassName($hit);
                        hit_root=[AvenPinnedInput]::GetAncestor($hit,2).ToInt64();foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();
                        native_focus=[AvenPinnedInput]::FocusedWindow($featureOwner).ToInt64();gui=[AvenPinnedInput]::ProbeGuiState($featureOwner);popups=$popups}
                }
                $close=Feature-One 'Close Downloads' $featureButton
                $feature.downloads_close_before=Feature-DownloadsCloseState $close
                Feature-Button 'Close Downloads'
                try {
                    Wait-For 'Downloads retired without a synthetic Library opening' {!(Feature-One 'Close Downloads' $featureButton)} | Out-Null
                } catch {
                    try {$feature.downloads_close_timeout=Feature-DownloadsCloseState $close}
                    catch {$feature.downloads_close_observation_error=$_.Exception.Message}
                    try {Feature-Capture 'downloads-close-timeout'}
                    catch {$feature.downloads_close_capture_error=$_.Exception.Message}
                    throw
                }
            }
            $null=Feature-Retained $original
            Feature-Click $original.field $original.viewport
            $feature.phase = 'renderer_close_veto'
            Feature-Key ControlW
            Feature-UnloadDecision Cancel -RepeatPending
            $null = Feature-Retained $original
            $feature.phase = 'row_close_keeps_blank_window'
            Feature-Click $original.field $original.viewport
            Feature-Key ControlA $original.id
            Feature-Key Backspace
            Wait-For 'trusted empty draft before row close' { (Feature-Page).value -ceq '' } | Out-Null
            function Feature-CloseRefusalState($Before,[IntPtr]$Warning=[IntPtr]::Zero) {
                $sample=[ordered]@{expected=@{owner=$refusalOwner.ToInt64();pid=$refusalPid;viewport=$Before.viewport.ToInt64();id=$Before.id;token=$Before.token;value=$Before.value}}
                try {
                    $front=[AvenPinnedInput]::GetForegroundWindow();$native=[AvenPinnedInput]::FocusedWindow($featureOwner)
                    $gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)
                    $sample.owner=@{hwnd=$featureOwner.ToInt64();pid=[AvenPinnedInput]::Owner($featureOwner);class=[AvenPinnedInput]::ClassName($featureOwner);
                        exists=[AvenPinnedInput]::IsWindow($featureOwner);visible=[AvenPinnedInput]::IsWindowVisible($featureOwner);enabled=[AvenPinnedInput]::IsWindowEnabled($featureOwner)}
                    $sample.foreground=@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front);owner=[AvenPinnedInput]::ModalOwner($front).ToInt64();root_owner=[AvenPinnedInput]::GetAncestor($front,3).ToInt64()}
                    $sample.native=@{hwnd=$native.ToInt64();pid=[AvenPinnedInput]::Owner($native);class=[AvenPinnedInput]::ClassName($native);parent=[AvenPinnedInput]::GetParent($native).ToInt64()}
                    $sample.gui=$gui;if($gui.Count -eq 7){$held=[IntPtr]$gui[4];$sample.capture=@{hwnd=$gui[4];pid=[AvenPinnedInput]::Owner($held);class=[AvenPinnedInput]::ClassName($held)}}
                    if($Warning -ne [IntPtr]::Zero){$sample.warning=@{hwnd=$Warning.ToInt64();exists=[AvenPinnedInput]::IsWindow($Warning);pid=[AvenPinnedInput]::Owner($Warning);class=[AvenPinnedInput]::ClassName($Warning);native=[AvenPinnedInput]::FocusedWindow($Warning).ToInt64();gui=[AvenPinnedInput]::ProbeGuiState($Warning);owner=[AvenPinnedInput]::ModalOwner($Warning).ToInt64();root_owner=[AvenPinnedInput]::GetAncestor($Warning,3).ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($Warning)}}
                    $viewport=$Before.viewport
                    $sample.viewport=@{hwnd=$viewport.ToInt64();exists=[AvenPinnedInput]::IsWindow($viewport);pid=[AvenPinnedInput]::Owner($viewport);
                        parent=[AvenPinnedInput]::GetParent($viewport).ToInt64();class=[AvenPinnedInput]::ClassName($viewport);
                        visible=[AvenPinnedInput]::IsWindowVisible($viewport);enabled=[AvenPinnedInput]::IsWindowEnabled($viewport)}
                    $sample.children=@([AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid) | ForEach-Object {$_.ToInt64()})
                    $sample.gates=[ordered]@{enumerated=$viewport.ToInt64() -in $sample.children;parent=$sample.viewport.parent -eq $featureOwner.ToInt64();class=$sample.viewport.class -ceq 'Chrome_WidgetWin_1';
                        edit_found=$false;edit_pid=$false;edit_enabled=$false;edit_onscreen=$false;bounds_nonempty=$false;bounds_size=$false;page_hit=$false;expected_marker=$false}
                } catch {$sample.native_error=$_.Exception.GetBaseException().GetType().Name}
                try {
                    $state=Fixture-State;$sample.requests=$state.requests;$sample.documents=$state.loads.'/feature-page'
                } catch {$sample.fixture_error=$_.Exception.GetBaseException().GetType().Name}
                try {
                    if([AvenPinnedInput]::Owner($Before.viewport) -eq $refusalPid) {
                        $root=[Windows.Automation.AutomationElement]::FromHandle($Before.viewport)
                        $sample.viewport.ax_pid=$root.Current.ProcessId;$sample.viewport.ax_bounds=$root.Current.BoundingRectangle
                        $field=Find-Named $root 'Feature draft' $featureEdit
                        $sample.edit=@{found=[bool]$field}
                        $sample.gates.edit_found=[bool]$field
                        if($field) {
                            $bounds=$field.Current.BoundingRectangle
                            $sample.edit=@{found=$true;id=($field.GetRuntimeId()-join ',');pid=$field.Current.ProcessId;enabled=$field.Current.IsEnabled;
                                offscreen=$field.Current.IsOffscreen;focused=$field.Current.HasKeyboardFocus;bounds=$bounds}
                            try {$sample.edit.value=Field-Value $field} catch {$sample.edit.value_error=$_.Exception.GetBaseException().GetType().Name}
                            $sample.gates.edit_pid=$field.Current.ProcessId -eq $featurePid;$sample.gates.edit_enabled=$field.Current.IsEnabled
                            $sample.gates.edit_onscreen=!$field.Current.IsOffscreen;$sample.gates.bounds_nonempty=!$bounds.IsEmpty
                            $sample.gates.bounds_size=$bounds.Width -ge 4 -and $bounds.Height -ge 4
                            if(!$bounds.IsEmpty) {
                                $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
                                $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y);$pageHit=[AvenPinnedInput]::PageHit($featureOwner,$featurePid,$x,$y)
                                $sample.point=@{x=$x;y=$y;hit=$hit.ToInt64();pid=[AvenPinnedInput]::Owner($hit);class=[AvenPinnedInput]::ClassName($hit);root=[AvenPinnedInput]::GetAncestor($hit,2).ToInt64();page_hit=$pageHit.ToInt64()}
                                $sample.gates.page_hit=$pageHit -eq $Before.viewport
                            }
                        }
                        $marker=Find-Named $root ('Feature document '+$Before.token) ([Windows.Automation.ControlType]::Text)
                        $sample.marker=@{found=[bool]$marker}
                        $sample.gates.expected_marker=[bool]$marker
                        if($marker){$sample.marker=@{found=$true;id=($marker.GetRuntimeId()-join ',');pid=$marker.Current.ProcessId;name=$marker.Current.Name;offscreen=$marker.Current.IsOffscreen;bounds=$marker.Current.BoundingRectangle}}
                    }
                } catch {$sample.page_error=$_.Exception.GetBaseException().GetType().Name}
                try {
                    $sample.popups=@(foreach($popup in [AvenPinnedInput]::NormalOwnedWindows($featurePid)) {
                        if($popup -ne $featureOwner -and ([AvenPinnedInput]::ModalOwner($popup) -eq $featureOwner -or [AvenPinnedInput]::GetAncestor($popup,3) -eq $featureOwner -or $popup -eq $Warning)) {
                            @{hwnd=$popup.ToInt64();pid=[AvenPinnedInput]::Owner($popup);class=[AvenPinnedInput]::ClassName($popup);owner=[AvenPinnedInput]::ModalOwner($popup).ToInt64();root_owner=[AvenPinnedInput]::GetAncestor($popup,3).ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($popup);enabled=[AvenPinnedInput]::IsWindowEnabled($popup)}
                        }
                    })
                } catch {$sample.popup_error=$_.Exception.GetBaseException().GetType().Name}
                $sample
            }
            $feature.phase='close_persistence_refusal'
            $unmodified=Feature-Page
            $refusalOwner=$featureOwner;$refusalPid=$featurePid
            $feature.close_refusal=[ordered]@{}
            try {$feature.close_refusal.before=Feature-CloseRefusalState $unmodified} catch {$feature.close_refusal.before_error=$_.Exception.GetBaseException().GetType().Name}
            $beforeRefusal=Saved-Workspace -Digest
            $closeLease=$null
            try {
                $closeLease=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
                Feature-Key ControlW
                $warning=Wait-For 'real refused-close save warning' {
                    $windows=@([AvenPinnedInput]::NormalOwnedWindows($featurePid) | Where-Object {
                        [AvenPinnedInput]::ClassName($_) -ceq '#32770' -and [AvenPinnedInput]::WindowTitle($_) -ceq 'Aven' -and
                        [AvenPinnedInput]::GetForegroundWindow() -eq $_ -and [AvenPinnedInput]::IsWindowVisible($_)})
                    if($windows.Count -eq 1){$windows[0]}
                }
                Feature-Require ((Saved-Workspace -Digest) -ceq $beforeRefusal -and !$script:browser.HasExited) 'Failed close persistence retired the owner or changed saved bytes.'
                try {$feature.close_refusal.before_enter=Feature-CloseRefusalState $unmodified $warning} catch {$feature.close_refusal.before_enter_error=$_.Exception.GetBaseException().GetType().Name}
                [AvenPinnedInput]::PressEnter($warning,$featurePid,[AvenPinnedInput]::FocusedWindow($warning))
                Wait-For 'refused-close warning retired' {![AvenPinnedInput]::IsWindow($warning)} | Out-Null
                try {$feature.close_refusal.after_warning=Feature-CloseRefusalState $unmodified $warning} catch {$feature.close_refusal.after_warning_error=$_.Exception.GetBaseException().GetType().Name}
                try {$null=Feature-Retained $unmodified} catch {
                    try {$feature.close_refusal.retention_failure=Feature-CloseRefusalState $unmodified $warning} catch {$feature.close_refusal.retention_error=$_.Exception.GetBaseException().GetType().Name}
                    try {
                        $image=Feature-OwnedFailureCapture -Owner $refusalOwner -ExpectedPid $refusalPid -Label 'close-refusal-retention-failure'
                        if($image){$feature.close_refusal.failure_capture=$image}
                    } catch {$feature.close_refusal.capture_error=$_.Exception.GetBaseException().GetType().Name}
                    throw
                }
            } finally {if($closeLease){$closeLease.Dispose()}}
            $feature.phase='row_close_keeps_blank_window'
            Feature-Button 'Close Feature Original'
            Wait-For 'row Close removed only the original tab' {
                $state=Saved-Workspace
                @($state.spaces.tabs | Where-Object { $_.id -ceq $script:seed.spaces.personal.selectedTabID }).Count -eq 0
            } | Out-Null
            Feature-Require (!$script:browser.HasExited -and [AvenPinnedInput]::IsWindowVisible($featureOwner)) 'Row Close retired the window.'
            $feature.phase = 'blank_child_ctrl_w'
            Feature-Key ControlN
            $child = Wait-For 'one native regular child' {
                $children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid))
                if ($children.Count -eq 1) { $children[0] }
            }
            $featureOwner=$child
            $null=Feature-Command
            Feature-Key ControlW
            Wait-For 'blank child retired while primary remains live' {
                ![AvenPinnedInput]::IsWindow($child) -and [AvenPinnedInput]::IsWindowVisible($featurePrimary)
            } | Out-Null
            $featureOwner=$featurePrimary
            $feature.phase = 'blank_primary_ctrl_w'
            function Feature-BlankPrimaryCloseState {
                try {
                    $owner=$featurePrimary
                    $front=[AvenPinnedInput]::GetForegroundWindow()
                    $gui=[AvenPinnedInput]::ProbeGuiState($owner)
                    $native=if($gui.Count -eq 7){[IntPtr]$gui[3]}else{[IntPtr]::Zero}
                    $direct=[IntPtr]::Zero;$node=$native
                    $iconicMethod=[AvenPinnedInput].GetMethod('IsIconic',[Reflection.BindingFlags]'NonPublic, Static')
                    for($level=0;$node -ne [IntPtr]::Zero -and $node -ne $owner -and $level -lt 16;$level++) {
                        $parent=[AvenPinnedInput]::GetParent($node)
                        if($parent -eq $owner){$direct=$node;break}
                        $node=$parent
                    }
                    $windows=@([AvenPinnedInput]::NormalOwnedWindows($featurePid))
                    $snapshot=[ordered]@{primary=$owner.ToInt64();alive=[AvenPinnedInput]::IsWindow($owner);
                        visible=[AvenPinnedInput]::IsWindowVisible($owner);enabled=[AvenPinnedInput]::IsWindowEnabled($owner);
                        iconic=[bool]$iconicMethod.Invoke($null,@($owner));foreground=$front.ToInt64();
                        foreground_class=[AvenPinnedInput]::ClassName($front);gui=$gui;
                        focus=$native.ToInt64();focus_class=[AvenPinnedInput]::ClassName($native);
                        focus_pid=[AvenPinnedInput]::Owner($native);focus_root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64();
                        focus_parent=[AvenPinnedInput]::GetParent($native).ToInt64();direct_child=$direct.ToInt64();
                        focus_visible=[AvenPinnedInput]::IsWindowVisible($native);focus_enabled=[AvenPinnedInput]::IsWindowEnabled($native);
                        retired_child=$child.ToInt64();retired_child_alive=[AvenPinnedInput]::IsWindow($child);
                        visible_regular_children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid) | ForEach-Object {$_.ToInt64()});
                        enumerated_own_windows=$windows.Count;window_limit_reached=($windows.Count -eq 16);
                        children=@();popups=@();controls=@()}
                    foreach($window in $windows) {
                        $class=[AvenPinnedInput]::ClassName($window)
                        $immediate=[AvenPinnedInput]::ModalOwner($window)
                        $row=@{hwnd=$window.ToInt64();class=$class;owner=$immediate.ToInt64();
                            root=[AvenPinnedInput]::GetAncestor($window,2).ToInt64();
                            visible=[AvenPinnedInput]::IsWindowVisible($window);enabled=[AvenPinnedInput]::IsWindowEnabled($window)}
                        if($class -ceq 'AvenRegularChildIslandWindow'){$snapshot.children+=,$row}
                        if($class -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
                            ($immediate -eq $owner -or $immediate -eq $child)){$snapshot.popups+=,$row}
                    }
                    if($snapshot.alive -and [AvenPinnedInput]::Owner($owner) -eq $featurePid) {
                        try {
                            $root=[Windows.Automation.AutomationElement]::FromHandle($owner)
                            foreach($spec in @(@('Search or Enter URL',$featureEdit),@('Search or enter a URL',$featureButton))) {
                                $query=[Windows.Automation.AndCondition]::new(
                                    (Property ([Windows.Automation.AutomationElement]::NameProperty) $spec[0]),
                                    (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $spec[1]))
                                $controls=$root.FindAll([Windows.Automation.TreeScope]::Descendants,$query)
                                $snapshot.controls+=,@{name=$spec[0];count=$controls.Count;items=@($controls | Select-Object -First 4 | ForEach-Object {
                                    @{id=($_.GetRuntimeId() -join ',');pid=$_.Current.ProcessId;focused=$_.Current.HasKeyboardFocus;
                                        offscreen=$_.Current.IsOffscreen;enabled=$_.Current.IsEnabled;
                                        type=$_.Current.ControlType.ProgrammaticName}
                                })}
                            }
                        } catch {$snapshot.uia_observation_error=$_.Exception.GetType().FullName}
                    }
                    $snapshot
                } catch {
                    @{observation_error=$_.Exception.GetType().FullName}
                }
            }
            $feature.blank_primary_close=[ordered]@{before=(Feature-BlankPrimaryCloseState)}
            Feature-Key ControlW
            try {
                Wait-For 'blank primary clean exit after Ctrl+W' { $script:browser.Refresh(); $script:browser.HasExited } | Out-Null
            } catch {
                $feature.blank_primary_close.timeout=Feature-BlankPrimaryCloseState
                throw
            }
            Feature-Require ($script:browser.ExitCode -eq 0) 'Blank primary did not exit cleanly.'
            $feature.phase = 'approved_last_ordinary_command'
            $reopened=Feature-Relaunch
            $featurePid=$reopened.pid; $featureOwner=$reopened.owner; $featurePrimary=$featureOwner
            try {
                $null=Wait-For 'the exact ready empty primary search button after relaunch' {
                    $empty=Feature-One 'Search or enter a URL' $featureButton
                    $focus=Feature-Focus
                    try {
                        $native=[AvenPinnedInput]::FocusedWindow($featureOwner)
                        $sample=[ordered]@{owner=$featureOwner.ToInt64();pid=$featurePid;
                            browser_exited=$script:browser.HasExited;foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();
                            gui=[AvenPinnedInput]::ProbeGuiState($featureOwner);native=$native.ToInt64();
                            native_class=[AvenPinnedInput]::ClassName($native);native_root=[AvenPinnedInput]::GetAncestor($native,2).ToInt64();
                            normal_input_idle=[AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid);gate_found=[bool]$empty;empty=@{found=$false}}
                        $feature.relaunch_empty_wait_last=$sample
                        $observedEmpty=$empty
                        if(!$observedEmpty){$observedEmpty=Find-Named ([Windows.Automation.AutomationElement]::FromHandle($featureOwner)) 'Search or enter a URL' $featureButton}
                        if($observedEmpty) {
                            $bounds=$observedEmpty.Current.BoundingRectangle
                            $sample.empty=@{found=$true;id=($observedEmpty.GetRuntimeId() -join ',');pid=$observedEmpty.Current.ProcessId;enabled=$observedEmpty.Current.IsEnabled;
                                offscreen=$observedEmpty.Current.IsOffscreen;focused=$observedEmpty.Current.HasKeyboardFocus;
                                bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height)}
                        }
                        $global=[Windows.Automation.AutomationElement]::FocusedElement
                        if($global){$sample.global=@{id=($global.GetRuntimeId() -join ',');name=$global.Current.Name;
                            type=$global.Current.ControlType.ProgrammaticName;pid=$global.Current.ProcessId;
                            focused=$global.Current.HasKeyboardFocus}}
                        $saved=Saved-Workspace
                        $sample.selected_space_id=$saved.selectedSpaceID
                        $sample.selected_spaces=@($saved.spaces | Where-Object {$_.id -ceq $saved.selectedSpaceID} | ForEach-Object {
                            @{id=$_.id;selected_tab_id=$_.selectedTabID;tabs=@($_.tabs | Where-Object {$_} | ForEach-Object {
                                @{id=$_.id;pinned=$_.pinned}
                            })}
                        })
                    } catch {$feature.relaunch_empty_observation_error=$_.Exception.GetBaseException().GetType().Name}
                    $empty -and $empty.Current.IsEnabled -and !$empty.Current.IsOffscreen -and $focus -and
                        $focus.id -ceq ($empty.GetRuntimeId() -join ',') -and
                        [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)
                }
            } catch {
                $feature.relaunch_empty_wait_timeout=$feature.relaunch_empty_wait_last
                throw
            }
            Feature-Navigate ($script:seed.origin+'/feature-page')
            $closing=Wait-For 'new ordinary tab after blank relaunch' { Feature-Page }
            Feature-Click $closing.field $closing.viewport
            Feature-Type $closing.field 'protected'
            Feature-Key ControlW
            Feature-UnloadDecision Leave
            Wait-For 'approved last ordinary command retires the browser once' { $script:browser.Refresh(); $script:browser.HasExited } | Out-Null
            Feature-Require ($script:browser.ExitCode -eq 0 -and @((Saved-Workspace).spaces.tabs | Where-Object { $_ -and !$_.pinned }).Count -eq 0) 'Approved close did not persist removal before retirement.'
            $feature.phase='last_live_pin_resets_before_retirement'
            $reopened=Feature-Relaunch
            $featurePid=$reopened.pid; $featureOwner=$reopened.owner; $featurePrimary=$featureOwner
            Feature-Space 'Work Draft'
            Feature-Button 'Feature Revision 7'
            $pinPage=Wait-For 'the existing saved pin mounted in its own profile' {Feature-Page}
            Feature-Click $pinPage.field $pinPage.viewport
            Feature-Type $pinPage.field 'pinprotected'
            Feature-Key ControlW
            Feature-UnloadDecision Leave
            Wait-For 'last live pin command retires once after reset' {$script:browser.Refresh();$script:browser.HasExited} | Out-Null
            $pin=@((Saved-Workspace).spaces.tabs | Where-Object {$_.id -ceq $script:seed.spaces.work.tabs[0].id})
            Feature-Require ($script:browser.ExitCode -eq 0 -and $pin.Count -eq 1 -and $pin[0].pinned -and
                $pin[0].url -ceq $pin[0].pinnedURL -and $pin[0].title -ceq 'Feature Pin') 'Selected pin close did not reset the saved destination before retirement.'
            $feature.checks.Add('veto-repeated-pending-persistence-refusal-row-origin-blank-child-primary-ordinary-archive-pin-reset')
        }
        Security {
            $feature.phase='http_warning'
            $feature.security=[Collections.Generic.List[object]]::new()
            Feature-Require ($SecurityHttpsUrl -and ([Uri]$SecurityHttpsUrl).Scheme -ceq 'https' -and !([Uri]$SecurityHttpsUrl).UserInfo -and
                ![string]::IsNullOrWhiteSpace($SecurityHttpsExpectedText)) 'Security requires an explicit normally verified HTTPS destination and expected visible text.'
            foreach ($kind in @('primary','child','private')) {
                if ($kind -ceq 'child') {
                    $null=Wait-For 'actual exposed HTTP document and settled owned chrome before the one Ctrl+N' {
                        $sample=[ordered]@{owner=$featureOwner.ToInt64();foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64();
                            native=[AvenPinnedInput]::FocusedWindow($featureOwner).ToInt64();gui=[AvenPinnedInput]::ProbeGuiState($featureOwner)}
                        $feature.security_child_readiness_last=$sample
                        $sample.native_class=[AvenPinnedInput]::ClassName([IntPtr]$sample.native)
                        try {
                            $page=Feature-Page
                            $reload=Feature-One 'Reload' $featureButton
                            $stop=Feature-One 'Stop Loading' $featureButton
                            $command=Feature-One 'Search or Enter URL' $featureEdit
                            $focus=Feature-Focus
                            $sample.page_ready=[bool]$page;$sample.reload_ready=[bool]($reload -and $reload.Current.IsEnabled)
                            $sample.stop_present=[bool]$stop;$sample.command_present=[bool]$command
                            if($page){$sample.document=$page.token;$sample.viewport=$page.viewport.ToInt64();$sample.field_id=$page.id}
                            if($focus){$sample.focus=@{id=$focus.id;native=$focus.native.ToInt64();front=$focus.front.ToInt64();
                                type=$focus.item.Current.ControlType.ProgrammaticName}}
                            $page -and $reload -and $reload.Current.IsEnabled -and !$stop -and !$command -and $focus -and
                                $focus.front -eq $featureOwner -and [AvenPinnedInput]::NormalInputIdle($featureOwner,$featurePid)
                        } catch [Windows.Automation.ElementNotAvailableException] {
                            $sample.provider_transition=$_.Exception.GetBaseException().GetType().Name
                            throw
                        }
                    }
                    Feature-Key ControlN
                    $featureOwner=Wait-For 'one regular child for passive security checks' {
                        $children=@([AvenPinnedInput]::VisibleRegularChildren($featurePid)); if($children.Count -eq 1){$children[0]}
                    }
                    $null=Feature-Command
                    Feature-Navigate ($script:seed.origin+'/feature-page')
                } elseif ($kind -ceq 'private') {
                    Feature-Key ControlShiftN
                    $featureOwner=Wait-For 'exact private owner for passive security checks' {
                        $private=@([AvenPinnedInput]::PrivateWindowCandidates($featurePid) | Where-Object {
                            [AvenPinnedInput]::IsWindowVisible($_) -and [AvenPinnedInput]::ModalOwner($_) -eq $featurePrimary -and
                            [AvenPinnedInput]::WindowTitle($_) -ceq ('Aven ' + [char]0x2014 + ' Private Browsing') })
                        if($private.Count -eq 1){$private[0]}
                    }
                    $null=Feature-Command
                    Feature-Navigate ($script:seed.origin+'/feature-page')
                }
                $null=Wait-For 'actual HTTP passive insecure address' {
                    Feature-One 'Not secure, 127.0.0.1' $featureButton
                }
                $feature.phase='security-'+$kind+'-https'
                $feature.https_verification='not_established'
                Feature-Navigate $SecurityHttpsUrl
                $trustedHost=([Uri]$SecurityHttpsUrl).Host
                $secure=Wait-For 'normally verified HTTPS address without insecure warning' {
                    $address=Feature-One $trustedHost $featureButton
                    $reload=Feature-One 'Reload' $featureButton
                    if($address -and $reload -and $reload.Current.IsEnabled -and !(Feature-One 'Stop Loading' $featureButton)){$address}
                } -TimeoutSeconds 45
                Feature-Require ($secure.Current.HelpText -ceq 'Open Location' -and $secure.Current.AcceleratorKey -ceq 'Ctrl+L') 'HTTPS did not establish the ordinary secure address presentation.'
                # A plain address alone could also be a DNS error; require the independently checked endpoint's real content.
                $null=Wait-For 'the endpoint-specific expected text in the real loaded HTTPS document' {
                    foreach($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
                        if([AvenPinnedInput]::GetParent($viewport) -eq $featureOwner) {
                            $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
                            $heading=Find-Named $root $SecurityHttpsExpectedText ([Windows.Automation.ControlType]::Text)
                            if($heading -and $heading.Current.ProcessId -eq $featurePid -and !$heading.Current.IsOffscreen -and
                                $heading.Current.BoundingRectangle.Width -ge 4 -and $heading.Current.BoundingRectangle.Height -ge 4){$heading}
                        }
                    }
                } -TimeoutSeconds 45
                $feature.https_verification='normally_loaded'
                $actions=Wait-For 'available HTTPS Page Actions' {
                    $button=Feature-One 'Page Actions' $featureButton
                    if($button -and $button.Current.IsEnabled){$button}
                }
                Feature-Click $actions
                $status=Wait-For 'secure status with certificate inspection in the header' {
                    $item=Feature-One 'Connection is secure' $featureButton
                    if($item -and $item.Current.IsEnabled -and $item.Current.IsKeyboardFocusable -and
                        $item.Current.HelpText -clike '*encrypted*View Certificate*'){$item}
                }
                $close=Feature-One 'Close Page Actions' $featureButton
                Feature-Require ($close -and $status.Current.BoundingRectangle.Right -le $close.Current.BoundingRectangle.Left -and
                    $status.Current.BoundingRectangle.Top -lt $close.Current.BoundingRectangle.Bottom -and
                    $status.Current.BoundingRectangle.Bottom -gt $close.Current.BoundingRectangle.Top) 'Inspection is outside the header.'
                Feature-Key Escape
                $null=Wait-For 'Escape dismisses without inspecting a certificate' {
                    !(Feature-One 'Close Page Actions' $featureButton) -and [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner
                }
                Feature-Key ControlL
                $verifiedLocation=Feature-Command
                Feature-Require ((Field-Value $verifiedLocation) -ceq ([Uri]$SecurityHttpsUrl).AbsoluteUri) 'The normally loaded HTTPS destination differs from the explicit final endpoint.'
                Feature-Key Escape
                $feature.phase='security-'+$kind+'-expired-interstitial'
                Feature-Navigate $script:seed.expired_url
                $warning=Wait-For 'actual expired TLS interstitial keeps passive insecure address' {
                    Feature-One 'Not secure, 127.0.0.1' $featureButton
                } -TimeoutSeconds 45
                $interstitial=Wait-For 'real certificate interstitial without proceeding' { @(foreach($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
                    if([AvenPinnedInput]::GetParent($viewport) -eq $featureOwner) {
                        $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
                        Find-Named $root 'Your connection is not private' ([Windows.Automation.ControlType]::Text)
                    }
                }) } -TimeoutSeconds 45
                Feature-Require (@($interstitial).Count -eq 1) 'No real certificate interstitial was exposed; security state remains unverified.'
                $actions=Feature-One 'Page Actions' $featureButton
                Feature-Require ($actions -and !$actions.Current.IsEnabled) 'The interstitial exposed actionable Page Actions.'
                Feature-Require (@((Fixture-State).tls_requests).Count -eq 0) 'The expired TLS endpoint received HTTP despite certificate refusal.'
                Feature-Capture ('security-'+$kind)
                $feature.security.Add(@{owner=$kind; https=$SecurityHttpsUrl; expected_visible_text=$SecurityHttpsExpectedText; expired=$script:seed.expired_url;
                    passive_insecure=$true; interstitial=$true; numeric_security_level_exposed=$false; no_bypass=$true})
                if($kind -ceq 'primary') { Feature-Navigate ($script:seed.origin+'/feature-page') }
                if($kind -ne 'primary') {
                    Feature-Require ([AvenPinnedInput]::Owner($featureOwner) -eq $featurePid -and [AvenPinnedInput]::PostMessage($featureOwner,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not request the exact auxiliary security window close.'
                    $retired=$featureOwner
                    Wait-For 'auxiliary security owner retired' { ![AvenPinnedInput]::IsWindow($retired) } | Out-Null
                    $featureOwner=$featurePrimary
                }
            }
            $feature.checks.Add('actual-http-trusted-https-expired-interstitial-primary-child-private')
            Feature-Exit
        }
    }
    $feature.phase='complete'
}
