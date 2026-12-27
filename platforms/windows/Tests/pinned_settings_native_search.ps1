# First UI65 continuation of the public Settings case. No stage/process writer.
$ns=[ordered]@{phase='setup';basis='prepared; no native execution';coverage_complete=$false;
    checks=[Collections.Generic.List[string]]::new();pending=[Collections.Generic.List[string]]::new();
    owners=@{};preparation=@{};choices=[Collections.Generic.List[object]]::new();
    management=[Collections.Generic.List[object]]::new()}
$sg.native_search=$ns
$nsEngine='Search engine'
$nsSuggestions='Include search engine suggestions'
$nsManage='Manage search engines'
$nsRetry='Retry saving search settings'
$nsSaveError='Your change is active, but Aven could not save it. Retry to save the current settings.'

function NS-Pending([string]$Reason) {
    if(!$ns.pending.Contains($Reason)){$ns.pending.Add($Reason);$feature.pending.Add('NativeSearch: '+$Reason)}
}
function NS-Selected($Combo) {
    if(!$Combo){return}
    $pattern=$null
    if(!$Combo.TryGetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern,[ref]$pattern)){return}
    $items=@($pattern.Current.GetSelection())
    Feature-Require ($items.Count -le 1) 'A native Search ComboBox exposed multiple selections.'
    if($items.Count -eq 1){$items[0].Current.Name}
}
function NS-Roots([IntPtr]$Owner,[IntPtr]$Handle) {
    Feature-Require ((SG-Window $Owner) -eq $Handle) 'The exact native Search Settings retired.'
    [Windows.Automation.AutomationElement]::FromHandle($Handle)
    foreach($popup in [AvenPinnedInput]::NormalOwnedWindows($featurePid)) {
        if([AvenPinnedInput]::ModalOwner($popup) -eq $Handle -and
            [AvenPinnedInput]::Owner($popup) -eq $featurePid -and
            [AvenPinnedInput]::ClassName($popup) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
            [AvenPinnedInput]::IsWindowVisible($popup) -and [AvenPinnedInput]::IsWindowEnabled($popup)) {
            [Windows.Automation.AutomationElement]::FromHandle($popup)
        }
    }
}
function NS-Focus([string]$Key) {
    $owner=$sg[$Key];$handle=$sg.windows[$Key]
    if(![AvenPinnedInput]::IsDefaultInputDesktop() -or (SG-Window $owner) -ne $handle){return}
    $front=[AvenPinnedInput]::GetForegroundWindow()
    if($front -ne $handle -and ([AvenPinnedInput]::ModalOwner($front) -ne $handle -or
        [AvenPinnedInput]::ClassName($front) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge')){return}
    $native=[AvenPinnedInput]::FocusedWindow($front);$root=[AvenPinnedInput]::GetAncestor($native,2)
    if([AvenPinnedInput]::Owner($front) -ne $featurePid -or [AvenPinnedInput]::Owner($native) -ne $featurePid -or
        ($root -ne $handle -and ([AvenPinnedInput]::ModalOwner($root) -ne $handle -or
            [AvenPinnedInput]::ClassName($root) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge'))){return}
    $item=[Windows.Automation.AutomationElement]::FocusedElement
    if(!$item -or !$item.Current.HasKeyboardFocus -or $item.Current.ProcessId -ne $featurePid -or
        $item.Current.IsOffscreen -or $item.Current.BoundingRectangle.IsEmpty){return}
    $id=$item.GetRuntimeId()-join ',';$same=@{}
    foreach($tree in NS-Roots $owner $handle) {
        foreach($candidate in $tree.FindAll([Windows.Automation.TreeScope]::Descendants,
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $item.Current.Name))) {
            if($candidate.Current.ProcessId -eq $featurePid -and !$candidate.Current.IsOffscreen -and
                $candidate.Current.ControlType -eq $item.Current.ControlType -and
                ($candidate.GetRuntimeId()-join ',') -ceq $id){$same[$id]=$candidate}
        }
    }
    if($same.Count -eq 1 -and [AvenPinnedInput]::GetForegroundWindow() -eq $front -and
        [AvenPinnedInput]::FocusedWindow($front) -eq $native) {
        [pscustomobject]@{front=$front;native=$native;item=$item;id=$id}
    }
}
function NS-Key([string]$Key,[ValidateSet('Down','Enter','Escape')][string]$InputKey,[string[]]$Names) {
    Feature-Require ($Names.Count -gt 0) 'The native Search key requires exact expected picker names.'
    $focus=Wait-For 'the exact native Search ComboBox or popup owns input' {
        $current=NS-Focus $Key
        if($current -and $current.item.Current.ControlType -in @([Windows.Automation.ControlType]::ComboBox,[Windows.Automation.ControlType]::ListItem) -and
            $current.item.Current.Name -cin $Names){$current}
    }
    switch($InputKey) {
        Down {[AvenPinnedInput]::PressDown($focus.front,$featurePid,$focus.native)}
        Enter {[AvenPinnedInput]::PressEnter($focus.front,$featurePid,$focus.native)}
        Escape {[AvenPinnedInput]::PressEscape($focus.front,$featurePid,$focus.native)}
    }
}
function NS-Scroll([string]$Key,[ValidateSet('0','100')][int]$Position) {
    $owner=$sg[$Key];$handle=$sg.windows[$Key]
    Feature-Require ((SG-Window $owner) -eq $handle -and [AvenPinnedInput]::GetForegroundWindow() -eq $handle) 'Native Search scroll lost its Settings owner.'
    $tree=[Windows.Automation.AutomationElement]::FromHandle($handle)
    $node=Find-Named $tree 'Provider name' $featureEdit;$pattern=$null
    Feature-Require ($node -and $node.Current.ProcessId -eq $featurePid) 'The shared provider draft is missing.'
    for($depth=0;$depth -lt 20 -and $node -and !$pattern;$depth++) {
        $candidate=$null
        if($node.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$candidate)){$pattern=$candidate;break}
        $node=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($node)
    }
    Feature-Require ([bool]$pattern) 'The actual Profiles pane lacks its native scrolling ancestor.'
    $picker=SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox)
    Feature-Require ([bool]$picker) 'The fixed Settings profile picker is missing.'
    $bounds=$picker.Current.BoundingRectangle
    if($pattern.Current.VerticallyScrollable){$pattern.SetScrollPercent(-1,$Position)}
    Feature-Require ((SG-Window $owner) -eq $handle -and [AvenPinnedInput]::GetForegroundWindow() -eq $handle -and
        $picker.Current.BoundingRectangle.Equals($bounds)) 'Profiles scrolling moved the fixed picker or changed its owner.'
}
function NS-Read([string]$Key) {
    $handle=$sg.windows[$Key]
    if((SG-Window $sg[$Key]) -ne $handle){return}
    $engine=SG-Control $handle $nsEngine ([Windows.Automation.ControlType]::ComboBox)
    $toggle=SG-Control $handle $nsSuggestions $null
    $manage=SG-Control $handle $nsManage $featureButton
    if(!$engine -or !$toggle -or !$manage){return}
    $pattern=$null
    if(!$toggle.TryGetCurrentPattern($sgToggle,[ref]$pattern)){return}
    [pscustomobject]@{engine=$engine;name=(NS-Selected $engine);toggle=$toggle;
        on=($pattern.Current.ToggleState -eq [Windows.Automation.ToggleState]::On);manage=$manage;
        profile=(NS-Selected (SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox)));
        retry=(SG-Control $handle $nsRetry $featureButton);error=(SG-Control $handle $nsSaveError $sgText)}
}
function NS-Ready([string]$Key) {
    $description='native Search effective controls are ready in '+$Key
    try {
        Wait-For $description {
            $current=NS-Read $Key
            if($current -and $current.name -and $current.manage.Current.IsEnabled -and
                !(SG-Control $sg.windows[$Key] ('Saving search settings'+[char]0x2026) $sgText)){$current}
        }
    } catch {
        if($_.Exception.Message -cne ('Timed out waiting for '+$description+'.')){throw}
        NS-Pending ('native readiness not reached in '+$Key)
    }
}
function NS-Profiles([string]$Key,[string]$Expected) {
    if(!$sg.windows.ContainsKey($Key) -or [AvenPinnedInput]::GetForegroundWindow() -ne $sg.windows[$Key]) {
        $sg.windows[$Key]=SG-Open $sg[$Key]
    }
    SG-Click $sg[$Key] $sg.windows[$Key] (SG-Control $sg.windows[$Key] 'Profiles' ([Windows.Automation.ControlType]::ListItem))
    Wait-For 'Profiles uses the exact initiating owner profile' {
        (NS-Selected (SG-Control $sg.windows[$Key] 'Settings profile' ([Windows.Automation.ControlType]::ComboBox))) -ceq $Expected
    } | Out-Null
    NS-Scroll $Key 0
    Feature-Require ([bool](NS-Read $Key)) 'The NativeSearch pairing did not expose the actual UI65 controls.'
}
function NS-ChooseWork([string]$Key) {
    $handle=$sg.windows[$Key]
    Feature-Require ((NS-Selected (SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox))) -ceq 'Personal') 'The one-step profile change requires Personal.'
    SG-Click $sg[$Key] $handle (SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox))
    $focus=Wait-For 'the owned profile picker has native focus' {
        $current=NS-Focus $Key
        if($current -and $current.item.Current.ControlType -in @([Windows.Automation.ControlType]::ComboBox,[Windows.Automation.ControlType]::ListItem) -and
            $current.item.Current.Name -cin @('Settings profile','Personal','Work')){$current}
    }
    NS-Key -Key $Key -InputKey Down -Names @('Settings profile','Personal','Work')
    NS-Key -Key $Key -InputKey Enter -Names @('Settings profile','Personal','Work')
    Wait-For 'one Down and Enter selected Work' {
        (NS-Selected (SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox))) -ceq 'Work'
    } | Out-Null
}
function NS-TypeDraft([string]$Key,[string]$Name,[string]$Text) {
    NS-Scroll $Key 100
    $handle=$sg.windows[$Key];$owner=$sg[$Key]
    $field=Wait-For 'the exact owned shared provider editor' {SG-Control $handle $Name $featureEdit}
    $id=$field.GetRuntimeId()-join ','
    SG-Click $owner $handle $field
    $focus=Wait-For 'the one clicked provider draft owns native focus' {
        $current=SG-SettingFocus $owner $handle
        if($current -and $current.id -ceq $id){$current}
    }
    [AvenPinnedInput]::PressControlA($handle,$featurePid,$focus.native)
    $null=[AvenPinnedInput]::TypeOwnedText($handle,$featurePid,$focus.native,$Text,[Func[bool]]{
        $current=SG-SettingFocus $owner $handle
        $current -and $current.id -ceq $id -and $current.native -eq $focus.native -and
            $current.item.Current.ControlType -eq $featureEdit
    })
    Wait-For 'the exact native draft text and focus' {
        $current=SG-SettingFocus $owner $handle
        $current -and $current.id -ceq $id -and (Field-Value $current.item) -ceq $Text
    } | Out-Null
    $id
}
function NS-SavedProfile([string]$ProfileIdentifier) {
    $rows=@((Saved-Workspace).profiles | Where-Object {$_.id -ceq $ProfileIdentifier})
    Feature-Require ($rows.Count -eq 1) 'The exact native Search profile disappeared.'
    $rows[0]
}
function NS-SavedSuggestions([string]$ProfileIdentifier) {
    $row=NS-SavedProfile $ProfileIdentifier
    if($row.preferences -and $row.preferences.PSObject.Properties['suggestions']){[bool]$row.preferences.suggestions}
    else {$true}
}
function NS-StepEngine([string]$Key) {
    $before=NS-Ready $Key
    if(!$before){return}
    if(!$before.engine.Current.IsEnabled){NS-Pending ('engine is read-only in '+$Key);return}
    SG-Click $sg[$Key] $sg.windows[$Key] $before.engine
    $null=Wait-For 'the actual engine picker or choice owns native input' {NS-Focus $Key}
    $items=@{};$roots=@($before.engine)
    $roots+=@(NS-Roots $sg[$Key] $sg.windows[$Key] | Where-Object {
        $_.Current.NativeWindowHandle -ne $sg.windows[$Key].ToInt64()
    })
    foreach($tree in $roots) {
        foreach($item in $tree.FindAll([Windows.Automation.TreeScope]::Descendants,
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::ListItem)))) {
            if($item.Current.ProcessId -eq $featurePid -and !$item.Current.IsOffscreen -and
                !$item.Current.BoundingRectangle.IsEmpty) {
                $items[$item.GetRuntimeId()-join ',']=$item
            }
        }
    }
    $ordered=@($items.Values | Sort-Object {$_.Current.BoundingRectangle.Top})
    Feature-Require ($ordered.Count -le 40) 'The bounded engine choice observation is ambiguous.'
    $selected=@()
    if($ordered.Count){$selected=@(0..($ordered.Count-1) | Where-Object {$ordered[$_].Current.Name -ceq $before.name})}
    $target=$null
    if($ordered.Count -and $selected.Count -eq 1) {
        for($i=$selected[0]+1;$i -lt $ordered.Count;$i++) {
            if($ordered[$i].Current.IsEnabled){$target=$ordered[$i];break}
        }
    }
    $names=@($ordered | ForEach-Object {$_.Current.Name})
    if(!$target) {
        NS-Key -Key $Key -InputKey Escape -Names (@($nsEngine)+$names)
        $ns.choices.Add(@{owner=$Key;before=$before.name;visible_choices=$names;action='none'})
        NS-Pending ('no next visible selectable engine qualified in '+$Key)
        return
    }
    $name=$target.Current.Name
    Feature-Require (@($names | Where-Object {$_ -ceq $name}).Count -eq 1) 'The actual next engine name is ambiguous.'
    NS-Key -Key $Key -InputKey Down -Names (@($nsEngine)+$names)
    Wait-For 'one native Down selected the actual next engine' {(NS-Read $Key).name -ceq $name} | Out-Null
    NS-Key -Key $Key -InputKey Enter -Names (@($nsEngine)+$names)
    $after=NS-Ready $Key
    if(!$after){return}
    Feature-Require ($after.name -ceq $name -and !$after.error) 'The native engine change did not survive effective readback.'
    $ns.choices.Add(@{owner=$Key;before=$before.name;after=$after.name;visible_choices=$names;down=1;enter=1})
    $ns.checks.Add('actual-engine-choice-effective-readback-'+$Key)
}
function NS-MirrorRefusal([string]$Key,[string]$ProfileIdentifier,[string]$OtherKey,[string]$OtherProfile) {
    $before=NS-Ready $Key;$other=NS-Read $OtherKey
    if(!$other){NS-Pending ('background native Search read unavailable in '+$OtherKey)}
    if(!$before -or !$other){return}
    if(!$before.toggle.Current.IsEnabled){NS-Pending ('suggestions are read-only in '+$Key);return}
    Feature-Require (!(NS-Read $Key).error -and (NS-SavedSuggestions $ProfileIdentifier) -eq $before.on) 'Native and saved suggestions must agree before deliberate refusal.'
    $otherSaved=NS-SavedProfile $OtherProfile;$digest=Saved-Workspace -Digest;$target=!$before.on
    $hold=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try {
        SG-Click $sg[$Key] $sg.windows[$Key] $before.toggle
        $failed=Wait-For 'the actual native toggle stays changed with a polite save failure and Retry' {
            $current=NS-Read $Key
            if($current -and $current.on -eq $target -and $current.error -and $current.retry -and
                $current.retry.Current.IsEnabled -and
                [int]($current.error.GetCurrentPropertyValue([Windows.Automation.AutomationElementIdentifiers]::LiveSettingProperty)) -eq 1){$current}
        }
        Feature-Require ((Saved-Workspace -Digest) -ceq $digest -and (NS-SavedSuggestions $ProfileIdentifier) -eq $before.on) 'The refused mirror replacement changed durable bytes.'
        Feature-Require ((NS-Read $OtherKey).on -eq $other.on -and (Feature-JsonEqual (NS-SavedProfile $OtherProfile) $otherSaved)) 'The failed mirror changed another profile.'
        SG-CaptureSettings $Key native-search-refused
        $ns.owners[$Key].refusal=@{digest=$digest;active=$target;stored=$before.on;error=$failed.error.Current.Name}
    } finally {$hold.Dispose()}
    SG-Click $sg[$Key] $sg.windows[$Key] (NS-Read $Key).retry
    Wait-For 'one Retry saved current native values without reverting the active choice' {
        $current=NS-Read $Key
        $current -and $current.on -eq $target -and $current.name -ceq $before.name -and !$current.error -and !$current.retry -and
            (NS-SavedSuggestions $ProfileIdentifier) -eq $target
    } | Out-Null
    Feature-Require ((NS-Read $OtherKey).on -eq $other.on -and (Feature-JsonEqual (NS-SavedProfile $OtherProfile) $otherSaved)) 'Retry changed another profile.'
    $ns.checks.Add('native-active-mirror-refusal-bytes-retry-profile-isolation-'+$Key)
}
function Invoke-PinnedNativeSearchPreparation([IntPtr]$PrimaryNative) {
    $ns.phase='unused_profile_preparation'
    $profileIdentifier=$script:seed.spaces.work.profileID;$uuid=[Guid]::Empty
    Feature-Require ([Guid]::TryParse($profileIdentifier,[ref]$uuid) -and $uuid -ne [Guid]::Empty) 'The unused fixture profile ID is invalid.'
    $directory=Get-Item -LiteralPath $data -Force;$root=Get-Item -LiteralPath $temp -Force
    Feature-Require ($directory.PSIsContainer -and $root.PSIsContainer -and $root.Name -cmatch '^aven-pinned-[a-f0-9]{32}$' -and
        $directory.Name -ceq 'browser' -and $directory.Parent.FullName -ieq $root.FullName) 'Profile preparation is outside the disposable fixture root.'
    for($node=$directory;$node;$node=$node.Parent) {
        Feature-Require (($node.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0) 'The disposable profile path has a reparse ancestor.'
    }
    $path=Join-Path $directory.FullName ('Profile '+$profileIdentifier)
    if(Test-Path -LiteralPath $path) {
        $ns.preparation.status='inconclusive-path-already-present'
        NS-Pending 'unused profile preparation was not reached before native loading'
        return
    }
    $sg.pages.primary=SG-Page $sg.primary
    $sg.pages.primary | Add-Member -NotePropertyName native_focus -NotePropertyValue $PrimaryNative
    $sg.frames.primary=SG-BrowserFrame $sg.primary;$sg.selection=SG-Selections
    $state=Fixture-State;$sg.requests=$state.requests -join '|';$sg.documents=$state.loads.'/feature-page' -join '|'
    $marker=[Text.Encoding]::UTF8.GetBytes('Aven owned absent-profile fault '+[Guid]::NewGuid().ToString('N'))
    $file=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::Read)
    try {$file.Write($marker,0,$marker.Length);$file.Flush()}finally{$file.Dispose()}
    $markerHash=(Get-FileHash -LiteralPath $path).Hash
    try {
        NS-Profiles primary Personal
        $ready=NS-Ready primary
        if(!$ready){SG-Close primary Escape;SG-Activate $sg.child;return}
        $digest=Saved-Workspace -Digest
        NS-ChooseWork primary
        $message='This profile could not open. Select another profile or reopen Settings to try again.'
        Wait-For 'the genuine invalid unused profile path exposes unavailable controls' {
            $handle=$sg.windows.primary;$current=NS-Read primary
            [bool](SG-Control $handle $message $sgText) -and $current -and
                !$current.engine.Current.IsEnabled -and !$current.toggle.Current.IsEnabled -and !$current.manage.Current.IsEnabled
        } | Out-Null
        Feature-Require ((Saved-Workspace -Digest) -ceq $digest) 'Unavailable profile preparation changed durable Workspace bytes.'
        $ns.preparation.unavailable='actual-owned-absent-path-file-refusal'
        SG-Close primary Escape
    } finally {
        $owned=Get-Item -LiteralPath $path -Force
        Feature-Require (!$owned.PSIsContainer -and ($owned.Attributes -band [IO.FileAttributes]::ReparsePoint) -eq 0 -and
            $owned.Length -eq $marker.Length -and (Get-FileHash -LiteralPath $path).Hash -ceq $markerHash) 'The owned profile-fault path is no longer the same ordinary content; it was not removed.'
        Remove-Item -LiteralPath $path
    }
    NS-Profiles primary Personal
    NS-ChooseWork primary
    SG-Activate $sg.child
    $loading=NS-Read primary
    $stillLoading=$loading -and !$loading.manage.Current.IsEnabled -and
        ![bool](SG-Control $sg.windows.primary 'Search settings are unavailable for this profile.' $sgText)
    $ready=NS-Ready primary
    Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $sg.child) 'Background native profile preparation activated Settings.'
    if($stillLoading -and $ready){$ns.preparation.background='actual-loading-to-ready-while-child-foreground'}
    else {NS-Pending 'profile loading completed before a qualified background transition sample'}
    $sg.windows.primary=SG-Open $sg.primary
    SG-Close primary Escape
    SG-Activate $sg.child
    $featureOwner=$sg.child
}
function NS-SavedTabs {
    foreach($space in (Saved-Workspace).spaces) {
        foreach($tab in $space.tabs) {
            $profileIdentifier=if($tab.profileID){$tab.profileID}else{$space.profileID}
            [pscustomobject]@{id=$tab.id;profile=$profileIdentifier;url=$tab.url;title=$tab.title;space=$space.id}
        }
    }
}
function NS-ObserveManagement([string]$Key,[string]$ProfileIdentifier) {
    $owner=$sg[$Key];$handle=$sg.windows[$Key]
    $name='retained native '+$Key+' draft';$url='invalid native '+$Key+' URL'
    $nameID=NS-TypeDraft -Key $Key -Name 'Provider name' -Text $name
    $urlID=NS-TypeDraft -Key $Key -Name 'Provider query URL' -Text $url
    NS-Scroll $Key 0
    $before=@(NS-SavedTabs | ForEach-Object {$_.id})
    SG-Click $owner $handle (NS-Read $Key).manage
    $description='the exact retained Settings hides after its real management tab is saved in '+$Key
    try {
        $saved=Wait-For $description {
            $rows=@(NS-SavedTabs | Where-Object {
                $_.id -cnotin $before -and $_.url -ceq 'chrome://settings/searchEngines' -and $_.profile -ceq $ProfileIdentifier
            })
            if($rows.Count -eq 1 -and [AvenPinnedInput]::IsWindow($handle) -and
                [AvenPinnedInput]::Owner($handle) -eq $featurePid -and [AvenPinnedInput]::ModalOwner($handle) -eq $owner -and
                ![AvenPinnedInput]::IsWindowVisible($handle) -and [AvenPinnedInput]::GetForegroundWindow() -eq $owner){$rows[0]}
        }
    } catch {
        if($_.Exception.Message -cne ('Timed out waiting for '+$description+'.')){throw}
        NS-Pending ('management hide/foreground observation not reached in '+$Key)
        return $false
    }
    $featureOwner=$owner
    $documents=@(foreach($viewport in [AvenPinnedInput]::ChromiumChildren($owner,$featurePid)) {
        if([AvenPinnedInput]::GetParent($viewport) -ne $owner -or [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1'){continue}
        $tree=[Windows.Automation.AutomationElement]::FromHandle($viewport)
        foreach($document in $tree.FindAll([Windows.Automation.TreeScope]::Descendants,
            (Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::Document)))) {
            if($document.Current.ProcessId -eq $featurePid -and !$document.Current.IsOffscreen -and !$document.Current.BoundingRectangle.IsEmpty) {
                [pscustomobject]@{viewport=$viewport;root=$tree;document=$document}
            }
        }
    })
    $observation=[ordered]@{owner=$Key;settings=$handle.ToInt64();retained_hidden=$true;tab=$saved.id;profile=$ProfileIdentifier;
        saved_url=$saved.url;saved_title=$saved.title;document_count=$documents.Count;controls=@();actual_url=$null;
        local_filter='pending native observation review';add_edit_default='pending native observation review';global_subroutes='pending'}
    $ns.management.Add($observation)
    if($documents.Count -ne 1){NS-Pending ('unique management WebUI document not observed in '+$Key);return $false}
    $document=$documents[0];$observation.viewport=$document.viewport.ToInt64();$observation.document_name=$document.document.Current.Name
    $visible=0
    $controls=@(foreach($item in $document.root.FindAll([Windows.Automation.TreeScope]::Descendants,[Windows.Automation.Condition]::TrueCondition)) {
        if($item.Current.ProcessId -eq $featurePid -and !$item.Current.IsOffscreen -and !$item.Current.BoundingRectangle.IsEmpty -and
            $item.Current.ControlType -in @($featureButton,$featureEdit,$sgText,[Windows.Automation.ControlType]::ComboBox)) {
            $visible++;if($visible -gt 64){break}
            [ordered]@{name=$item.Current.Name.Substring(0,[Math]::Min(128,$item.Current.Name.Length));
                type=$item.Current.ControlType.ProgrammaticName;enabled=$item.Current.IsEnabled;id=($item.GetRuntimeId()-join ',')}
        }
    })
    $observation.controls=$controls;$observation.control_limit_reached=($visible -gt 64)
    $focus=Feature-Focus
    if(!$focus -or $focus.front -ne $owner){NS-Pending ('managed page native focus not observed in '+$Key);return $false}
    Feature-Key ControlL
    $command=Feature-Command;$observation.actual_url=Field-Value $command
    Feature-Require ($observation.actual_url -ceq 'chrome://settings/searchEngines') 'The actual management command-bar address differs from its fixed saved route.'
    Feature-Key Escape
    if((Feature-Focus).front -eq $owner){Feature-Capture ('native-search-webui-'+$Key)}
    Feature-Key ControlW
    $null=Wait-For 'closing only the management tab returns the original native renderer and Edit' {SG-Renderer $Key}
    Feature-Require (@(NS-SavedTabs | Where-Object {$_.id -ceq $saved.id}).Count -eq 0) 'Closing management left the ordinary saved tab open.'
    SG-AssertRetained
    $native=[AvenPinnedInput]::FocusedWindow($owner)
    Feature-Require ($native -and [AvenPinnedInput]::Owner($native) -eq $featurePid) 'Retained Settings reopen lacks exact browser input.'
    [AvenPinnedInput]::PressControlComma($owner,$featurePid,$native)
    Wait-For 'reopen shows the same retained Settings HWND' {(SG-Window $owner) -eq $handle -and [AvenPinnedInput]::GetForegroundWindow() -eq $handle} | Out-Null
    $sg.windows[$Key]=$handle
    NS-Scroll $Key 100
    $nameField=SG-Control $handle 'Provider name' $featureEdit;$urlField=SG-Control $handle 'Provider query URL' $featureEdit
    Feature-Require ($nameField -and $urlField -and ($nameField.GetRuntimeId()-join ',') -ceq $nameID -and
        ($urlField.GetRuntimeId()-join ',') -ceq $urlID -and (Field-Value $nameField) -ceq $name -and (Field-Value $urlField) -ceq $url) 'Management replaced retained provider editors or drafts.'
    Feature-Require ((NS-Selected (SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox))) -ceq $(if($Key -ceq 'primary'){'Personal'}else{'Work'})) 'Retained Settings changed its selected profile.'
    SG-CaptureSettings $Key native-search-retained
    SG-Close $Key Escape
    $ns.checks.Add('management-fixed-tab-hidden-retained-hwnd-drafts-reopen-close-focus-'+$Key)
    $true
}
function Invoke-PinnedSettingsNativeSearchFallback {
    $ns.phase='fallback'
    SG-Click $sg.primary $sg.windows.primary (SG-Control $sg.windows.primary 'Profiles' ([Windows.Automation.ControlType]::ListItem))
    foreach($name in @($nsEngine,$nsSuggestions,$nsManage,$nsRetry)) {
        Feature-Require (!(SG-Control $sg.windows.primary $name $null)) 'The expected optional native Search fallback exposed a native action.'
    }
    Feature-Require ([bool](SG-Control $sg.windows.primary 'Provider name' $featureEdit)) 'The older provider route is unavailable.'
    $ns.fallback='actual unavailable native group; unchanged Providers witness follows'
    . (Join-Path $PSScriptRoot 'pinned_settings_providers.ps1')
    Invoke-PinnedSettingsProvidersWitness
}
function Invoke-PinnedSettingsNativeSearchWitness {
    $ns.phase='controls'
    $profiles=@{primary=$script:seed.spaces.personal.profileID;child=$script:seed.spaces.work.profileID}
    NS-Profiles primary Personal
    $initial=NS-Ready primary
    $ns.owners.primary=@{profile=$profiles.primary;initial=$(if($initial){@{engine=$initial.name;suggestions=$initial.on}}else{$null})}
    SG-CaptureSettings primary native-search-initial
    NS-Profiles child Work
    $initial=NS-Ready child
    $ns.owners.child=@{profile=$profiles.child;initial=$(if($initial){@{engine=$initial.name;suggestions=$initial.on}}else{$null})}
    SG-CaptureSettings child native-search-initial
    $sg.windows.primary=SG-Open $sg.primary;NS-StepEngine primary
    $personal=NS-Read primary
    $sg.windows.child=SG-Open $sg.child;NS-StepEngine child
    if((NS-Read child).name -ceq $personal.name){NS-StepEngine child}
    Feature-Require ((NS-Read primary).name -ceq $personal.name) 'Changing the child native engine changed the background Personal projection.'
    if((NS-Read child).name -ceq $personal.name){NS-Pending 'distinct native engine choices did not qualify profile-isolation readback'}
    foreach($key in @('primary','child')) {
        $other=if($key -ceq 'primary'){'child'}else{'primary'}
        $sg.windows[$key]=SG-Open $sg[$key]
        NS-MirrorRefusal -Key $key -ProfileIdentifier $profiles[$key] -OtherKey $other -OtherProfile $profiles[$other]
        $current=NS-Read $key
        $ns.owners[$key].expected=@{engine=$current.name;suggestions=$current.on}
        SG-AssertRetained
    }
    $ns.phase='management-observation'
    $continued=$true
    foreach($key in @('primary','child')) {
        $sg.windows[$key]=SG-Open $sg[$key]
        if(!(NS-Ready $key)){NS-Pending ('management precondition unavailable in '+$key);$continued=$false;break}
        if(!(NS-ObserveManagement $key $profiles[$key])){$continued=$false;break}
    }
    foreach($reason in @('native WebUI local filter/add/edit/default actions await first AX/URL observation review',
        'global WebUI search/back/subroutes remain unverified under the fixed-route admission',
        'positive HTTPS suggestions and private/off/cancellation/credential privacy need a real endpoint positive control',
        'actual managed policy state is not provided by this disposable fixture',
        'light/dark/reduced-motion and accessibility delivery remain native qualification work')) {NS-Pending $reason}
    if($continued) {
        SG-Activate $sg.child
        Feature-Require ([AvenPinnedInput]::PostMessage($sg.child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not close the exact Search-test child.'
        Wait-For 'the owned Search-test child retired' {![AvenPinnedInput]::IsWindow($sg.child)} | Out-Null
        $featureOwner=$sg.primary;Feature-Exit
        $again=Feature-Relaunch;$featurePid=$again.pid;$featureOwner=$again.owner;$featurePrimary=$featureOwner
        $sg.primary=$featureOwner;$sg.child=[IntPtr]::Zero;$sg.windows=@{};$sg.pages=@{}
        $null=Wait-For 'the actual original page after native Search durable relaunch' {Feature-Page}
        NS-Profiles primary Personal
        $durable=0
        $current=NS-Ready primary
        if($current) {
            Feature-Require ($current.name -ceq $ns.owners.primary.expected.engine -and
                $current.on -eq $ns.owners.primary.expected.suggestions) 'A new process lost Personal native Search settings.'
            $durable++
        }
        NS-ChooseWork primary
        $current=NS-Ready primary
        if($current) {
            Feature-Require ($current.name -ceq $ns.owners.child.expected.engine -and
                $current.on -eq $ns.owners.child.expected.suggestions) 'A new process lost Work native Search settings.'
            $durable++
        }
        $focus=Wait-For 'the relaunched Settings owns its close input' {SG-SettingFocus $sg.primary $sg.windows.primary}
        [AvenPinnedInput]::PressEscape($sg.windows.primary,$featurePid,$focus.native)
        Wait-For 'the relaunched Settings retired' {![AvenPinnedInput]::IsWindow($sg.windows.primary)} | Out-Null
        $featureOwner=$sg.primary;Feature-Exit
        if($durable -eq 2){$ns.checks.Add('actual-native-profile-engine-and-suggestions-durable-relaunch')}
    } else {
        NS-Pending 'remaining management/relaunch checks were not reached after bounded native observation'
        if([AvenPinnedInput]::IsWindow($sg.child)) {
            Feature-Require ([AvenPinnedInput]::Owner($sg.child) -eq $featurePid -and
                [AvenPinnedInput]::PostMessage($sg.child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not close the exact unreached-scope child.'
            Wait-For 'the exact unreached-scope child retired' {![AvenPinnedInput]::IsWindow($sg.child)} | Out-Null
        }
        $featureOwner=$sg.primary;Feature-Exit
    }
    $ns.phase='executed-scope-complete-with-pending';$ns.basis='actual Windows execution of recorded checks only';$sg.phase='native-search-inconclusive'
    $feature.checks.Add('settings-native-search-recorded-executed-scope-only')
}
