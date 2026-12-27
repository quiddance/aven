# Providers-only continuation of the existing Settings case and its owned SG helpers.
function Invoke-PinnedSettingsProvidersWitness {
    $sp=[ordered]@{phase='setup';basis='pending actual pinned Windows execution';checks=[Collections.Generic.List[string]]::new()}
    $sg.providers=$sp
    $sp.queries=[Collections.Generic.List[object]]::new()
    $sp.confirmations=[Collections.Generic.List[object]]::new()
    $personal=$script:seed.spaces.personal.profileID;$work=$script:seed.spaces.work.profileID
    $providerName='Caf'+[char]0x00E9+' Search'
    $duplicateName='CAFE'+[char]0x0301+' SEARCH'
    $query='snow '+[char]0x96EA+' &/+'
    $encodedQuery='snow%20%E9%9B%AA%20%26%2F%2B'
    $templates=@{primary=($script:seed.origin+'/feature-page?provider=personal&q={query}');
                 child=($script:seed.origin+'/feature-page?provider=work&q={query}')}
    $guidance='Enter a name and an HTTP or HTTPS query URL with {query} in its path or query.'
    $duplicateError='A provider with this name already exists.'

    function SP-Roots([IntPtr]$Owner,[IntPtr]$Handle) {
        Feature-Require ((SG-Window $Owner) -eq $Handle) 'The exact Settings owner changed.'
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
    function SP-PopupControl([IntPtr]$Owner,[IntPtr]$Handle,[string]$Name,$Type) {
        $seen=@{}
        $items=@(foreach($root in SP-Roots $Owner $Handle) {
            foreach($item in $root.FindAll([Windows.Automation.TreeScope]::Descendants,
                (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name))) {
                $id=$item.GetRuntimeId()-join ','
                if($item.Current.ProcessId -eq $featurePid -and !$item.Current.IsOffscreen -and
                    !$item.Current.BoundingRectangle.IsEmpty -and (!$Type -or $item.Current.ControlType -eq $Type) -and
                    !$seen.ContainsKey($id)) {$seen[$id]=$true;$item}
            }
        })
        Feature-Require ($items.Count -le 1) ('Ambiguous Settings popup control: '+$Name)
        if($items.Count -eq 1){$items[0]}
    }
    function SP-Focus([IntPtr]$Owner,[IntPtr]$Handle) {
        if(![AvenPinnedInput]::IsDefaultInputDesktop() -or (SG-Window $Owner) -ne $Handle){return}
        $front=[AvenPinnedInput]::GetForegroundWindow()
        if($front -ne $Handle -and ([AvenPinnedInput]::ModalOwner($front) -ne $Handle -or
            [AvenPinnedInput]::ClassName($front) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge')){return}
        $native=[AvenPinnedInput]::FocusedWindow($front)
        $root=[AvenPinnedInput]::GetAncestor($native,2)
        if([AvenPinnedInput]::Owner($front) -ne $featurePid -or [AvenPinnedInput]::Owner($native) -ne $featurePid -or
            ($root -ne $Handle -and ([AvenPinnedInput]::ModalOwner($root) -ne $Handle -or
                [AvenPinnedInput]::ClassName($root) -cne 'Microsoft.UI.Content.PopupWindowSiteBridge'))){return}
        $item=[Windows.Automation.AutomationElement]::FocusedElement
        if(!$item -or !$item.Current.HasKeyboardFocus -or $item.Current.ProcessId -ne $featurePid -or
            $item.Current.IsOffscreen -or $item.Current.BoundingRectangle.IsEmpty){return}
        $same=SP-PopupControl -Owner $Owner -Handle $Handle -Name $item.Current.Name -Type $item.Current.ControlType
        if($same -and ($same.GetRuntimeId()-join ',') -ceq ($item.GetRuntimeId()-join ',') -and
            [AvenPinnedInput]::GetForegroundWindow() -eq $front -and [AvenPinnedInput]::FocusedWindow($front) -eq $native) {
            [pscustomobject]@{front=$front;native=$native;item=$item;id=($item.GetRuntimeId()-join ',')}
        }
    }
    function SP-Key($Focus,[ValidateSet('Down','Enter','Space','Escape','ControlW','Tab','BackTab')][string]$Key) {
        switch($Key) {
            Down {[AvenPinnedInput]::PressDown($Focus.front,$featurePid,$Focus.native)}
            Enter {[AvenPinnedInput]::PressEnter($Focus.front,$featurePid,$Focus.native)}
            Space {[AvenPinnedInput]::PressSpace($Focus.front,$featurePid,$Focus.native)}
            Escape {[AvenPinnedInput]::PressEscape($Focus.front,$featurePid,$Focus.native)}
            ControlW {[AvenPinnedInput]::PressControlW($Focus.front,$featurePid,$Focus.native)}
            Tab {[AvenPinnedInput]::PressTab($Focus.front,$featurePid,$Focus.native,$false)}
            BackTab {[AvenPinnedInput]::PressTab($Focus.front,$featurePid,$Focus.native,$true)}
        }
    }
    function SP-Scroll([string]$Key,[ValidateSet('0','100')][int]$Position) {
        $owner=$sg[$Key];$handle=$sg.windows[$Key]
        Feature-Require ((SG-Window $owner) -eq $handle -and [AvenPinnedInput]::GetForegroundWindow() -eq $handle) 'Provider scroll lost its exact Settings owner.'
        $root=[Windows.Automation.AutomationElement]::FromHandle($handle)
        $field=Find-Named $root 'Provider name' $featureEdit
        Feature-Require ($field -and $field.Current.ProcessId -eq $featurePid) 'The provider form has no exact owned name field.'
        $node=$field;$pattern=$null
        for($depth=0;$depth -lt 20 -and $node -and !$pattern;$depth++) {
            $candidate=$null
            if($node.TryGetCurrentPattern([Windows.Automation.ScrollPattern]::Pattern,[ref]$candidate)){$pattern=$candidate;break}
            $node=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($node)
        }
        Feature-Require ([bool]$pattern) 'The actual provider form has no native scrolling ancestor.'
        $picker=SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox)
        Feature-Require ([bool]$picker) 'The profile picker is not visible above the provider scroll.'
        $fixed=$picker.Current.BoundingRectangle
        if($pattern.Current.VerticallyScrollable){$pattern.SetScrollPercent(-1,$Position)}
        Feature-Require ((SG-Window $owner) -eq $handle -and [AvenPinnedInput]::GetForegroundWindow() -eq $handle -and
            $picker.Current.BoundingRectangle.Equals($fixed)) 'Scrolling moved the fixed profile picker or changed its owner.'
    }
    function SP-Type([string]$Key,[string]$Label,[string]$Text) {
        SP-Scroll $Key 100
        $owner=$sg[$Key];$handle=$sg.windows[$Key]
        $field=Wait-For ('the exact visible Settings editor '+$Label) {SG-Control $handle $Label $featureEdit}
        $id=$field.GetRuntimeId()-join ','
        SG-Click $owner $handle $field
        $focus=Wait-For 'the one clicked provider editor owns native and AX focus' {
            $current=SG-SettingFocus $owner $handle
            if($current -and $current.id -ceq $id){$current}
        }
        [AvenPinnedInput]::PressControlA($handle,$featurePid,$focus.native)
        if($Text.Length) {
            $null=[AvenPinnedInput]::TypeOwnedText($handle,$featurePid,$focus.native,$Text,[Func[bool]]{
                $current=SG-SettingFocus $owner $handle
                $current -and $current.native -eq $focus.native -and $current.id -ceq $id -and
                    $current.item.Current.ControlType -eq $featureEdit
            })
        } else {[AvenPinnedInput]::PressBackspace($handle,$featurePid,$focus.native)}
        Wait-For 'the exact typed provider draft and native focus' {
            $current=SG-SettingFocus $owner $handle
            $current -and $current.id -ceq $id -and (Field-Value $current.item) -ceq $Text
        } | Out-Null
    }
    function SP-Selected([IntPtr]$Handle) {
        $picker=SG-Control $Handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox)
        if(!$picker){return}
        $selected=@($picker.GetCurrentPattern([Windows.Automation.SelectionPattern]::Pattern).Current.GetSelection())
        if($selected.Count -eq 1){$selected[0].Current.Name}
    }
    function SP-Open([string]$Key,[string]$ProfileName) {
        if(!$sg.windows.ContainsKey($Key) -or [AvenPinnedInput]::GetForegroundWindow() -ne $sg.windows[$Key]) {
            $sg.windows[$Key]=SG-Open $sg[$Key]
        }
        $handle=$sg.windows[$Key]
        SG-Click $sg[$Key] $handle (SG-Control $handle 'Profiles' ([Windows.Automation.ControlType]::ListItem))
        Wait-For 'Profiles defaults to the actual initiating owner profile' {(SP-Selected $handle) -ceq $ProfileName} | Out-Null
        SP-Scroll $Key 100
        Feature-Require ((Field-Value (SG-Control $handle 'Provider name' $featureEdit)) -ceq '' -and
            (Field-Value (SG-Control $handle 'Provider query URL' $featureEdit)) -ceq '' -and
            !(SG-Control $handle 'Add Provider' $featureButton).Current.IsEnabled) 'A new provider pane did not begin with empty disabled drafts.'
    }
    function SP-AnyRowText([IntPtr]$Handle,[string]$Name) {
        $parent=[AvenPinnedInput]::ModalOwner($Handle)
        Feature-Require (($parent -eq $sg.primary -or $parent -eq $sg.child) -and (SG-Window $parent) -eq $Handle) 'The exact Settings row-read owner changed.'
        $root=[Windows.Automation.AutomationElement]::FromHandle($Handle)
        $items=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,
            (Property ([Windows.Automation.AutomationElement]::NameProperty) $Name)) | Where-Object {
            $_.Current.ProcessId -eq $featurePid
        })
        $items.Count -gt 0
    }
    function SP-ChooseWork([string]$Key) {
        $owner=$sg[$Key];$handle=$sg.windows[$Key];$digest=Saved-Workspace -Digest
        Feature-Require ((SP-Selected $handle) -ceq 'Personal') 'The one-step picker change requires exact Personal selection.'
        SG-Click $owner $handle (SG-Control $handle 'Settings profile' ([Windows.Automation.ControlType]::ComboBox))
        $focus=Wait-For 'the actual owned profile picker or one of its choices has native focus' {
            $current=SP-Focus $owner $handle
            if($current -and $current.item.Current.ControlType -in @([Windows.Automation.ControlType]::ComboBox,[Windows.Automation.ControlType]::ListItem) -and
                $current.item.Current.Name -cin @('Settings profile','Personal','Work')){$current}
        }
        SP-Key $focus Down
        $focus=Wait-For 'the same owned profile picker input remains current' {
            $current=SP-Focus $owner $handle
            if($current -and $current.item.Current.ControlType -in @([Windows.Automation.ControlType]::ComboBox,[Windows.Automation.ControlType]::ListItem) -and
                $current.item.Current.Name -cin @('Settings profile','Personal','Work')){$current}
        }
        SP-Key $focus Enter
        Wait-For 'one Down and Enter chose Work' {(SP-Selected $handle) -ceq 'Work'} | Out-Null
        Feature-Require ((Saved-Workspace -Digest) -ceq $digest) 'Choosing the Settings profile mutated saved Workspace bytes.'
        SP-Scroll $Key 100
        Feature-Require ((Field-Value (SG-Control $handle 'Provider name' $featureEdit)) -ceq '' -and
            (Field-Value (SG-Control $handle 'Provider query URL' $featureEdit)) -ceq '') 'A valid profile change did not reset both drafts.'
    }
    function SP-Saved([string]$ProfileIdentifier) {
        $profiles=@((Saved-Workspace).profiles | Where-Object {$_.id -ceq $ProfileIdentifier})
        Feature-Require ($profiles.Count -eq 1) 'The exact saved provider profile disappeared.'
        @($profiles[0].preferences.searchProviders | Where-Object {$_})
    }
    function SP-Row([string]$ProfileIdentifier,[string]$Name,[string]$URL) {
        $rows=@(SP-Saved $ProfileIdentifier | Where-Object {$_.name -ceq $Name -and $_.queryURL -ceq $URL})
        if($rows.Count -ne 1){return}
        $id=[Guid]::Empty
        if([Guid]::TryParse($rows[0].id,[ref]$id) -and $id -ne [Guid]::Empty){$rows[0]}
    }
    function SP-Add([string]$Key,[string]$ProfileIdentifier,[string]$Name,[string]$URL,[string]$CanonicalName,[string]$CanonicalURL) {
        $before=@(SP-Saved $ProfileIdentifier)
        SP-Type -Key $Key -Label 'Provider name' -Text $Name
        SP-Type -Key $Key -Label 'Provider query URL' -Text $URL
        $handle=$sg.windows[$Key]
        $add=Wait-For 'only a valid unique live draft enables Add Provider' {
            $button=SG-Control $handle 'Add Provider' $featureButton
            if($button -and $button.Current.IsEnabled){$button}
        }
        SG-Click $sg[$Key] $handle $add
        SP-Scroll $Key 100
        $row=Wait-For 'the actual committed canonical provider row and cleared fields' {
            $saved=SP-Row -ProfileIdentifier $ProfileIdentifier -Name $CanonicalName -URL $CanonicalURL
            if($saved -and (Field-Value (SG-Control $handle 'Provider name' $featureEdit)) -ceq '' -and
                (Field-Value (SG-Control $handle 'Provider query URL' $featureEdit)) -ceq ''){$saved}
        }
        $after=@(SP-Saved $ProfileIdentifier)
        Feature-Require ($after.Count -eq $before.Count+1 -and $row.id -cnotin @($before.id)) 'Add replaced a prior provider identity.'
        foreach($old in $before) {
            $current=@($after | Where-Object {$_.id -ceq $old.id})
            Feature-Require ($current.Count -eq 1 -and (Feature-JsonEqual $old $current[0])) 'Add changed an existing saved provider.'
        }
        SP-Scroll $Key 0
        Wait-For 'the actual canonical provider name and query address are visible' {
            [bool](SG-Control $handle ('Remove '+$CanonicalName) $featureButton) -and
                [bool](SG-Control $handle $CanonicalURL $sgText)
        } | Out-Null
        SP-Scroll $Key 100
        SG-AssertRetained
        $row
    }
    function SP-Dialog([string]$Key,[string]$Name) {
        $owner=$sg[$Key];$handle=$sg.windows[$Key]
        $title='Remove '+[char]0x201C+$Name+[char]0x201D+'?'
        $cancel=SP-PopupControl -Owner $owner -Handle $handle -Name 'Cancel' -Type $featureButton
        $remove=SP-PopupControl -Owner $owner -Handle $handle -Name 'Remove Provider' -Type $featureButton
        $heading=SP-PopupControl -Owner $owner -Handle $handle -Name $title -Type $sgText
        if(!$heading){$heading=SP-PopupControl -Owner $owner -Handle $handle -Name $title -Type ([Windows.Automation.ControlType]::Window)}
        if($cancel -and $remove -and $heading -and $cancel.Current.IsEnabled -and $remove.Current.IsEnabled) {
            [pscustomobject]@{cancel=$cancel.GetRuntimeId()-join ',';remove=$remove.GetRuntimeId()-join ','}
        }
    }
    function SP-Remove([string]$Key,[string]$ProfileIdentifier,[string]$Name,[ValidateSet('Cancel','Escape','ControlW','Confirm')][string]$Action) {
        $handle=$sg.windows[$Key];$digest=Saved-Workspace -Digest
        SP-Scroll $Key 0
        SG-Click $sg[$Key] $handle (SG-Control $handle ('Remove '+$Name) $featureButton)
        $dialog=Wait-For 'the actual owned named destructive confirmation' {SP-Dialog $Key $Name}
        $focus=Wait-For 'one exact named confirmation button owns native focus' {
            $current=SP-Focus $sg[$Key] $handle
            if($current -and $current.id -cin @($dialog.cancel,$dialog.remove)){$current}
        }
        if($Action -cin @('Cancel','Confirm')) {
            $desired=if($Action -ceq 'Cancel'){$dialog.cancel}else{$dialog.remove}
            if($focus.id -cne $desired) {
                SP-Key $focus $(if($Action -ceq 'Cancel'){'Tab'}else{'BackTab'})
                $focus=Wait-For 'one native Tab reaches the exact requested confirmation button' {
                    $current=SP-Focus $sg[$Key] $handle
                    if($current -and $current.id -ceq $desired){$current}
                }
            }
            SP-Key $focus Space
        } else {SP-Key $focus $Action}
        Wait-For 'only the confirmation retires and the same Settings stays open' {
            (SG-Window $sg[$Key]) -eq $handle -and !(SP-Dialog $Key $Name) -and
                [AvenPinnedInput]::GetForegroundWindow() -eq $handle
        } | Out-Null
        if($Action -ceq 'Confirm') {
            Wait-For 'only the confirmed named provider is absent from saved state' {@(SP-Saved $ProfileIdentifier | Where-Object {$_.name -ceq $Name}).Count -eq 0} | Out-Null
        } else {Feature-Require ((Saved-Workspace -Digest) -ceq $digest) 'Cancelled provider removal changed Workspace bytes.'}
        SG-AssertRetained
        $sp.confirmations.Add(@{action=$Action;profile=$ProfileIdentifier;settings=$handle.ToInt64();before=$digest;after=(Saved-Workspace -Digest)})
    }
    function SP-Search([string]$Key,[string]$ProfileTag) {
        $featureOwner=$sg[$Key]
        SG-Activate $featureOwner
        $before=Fixture-State
        Feature-Key ControlT
        $command=Feature-Command;$id=$command.GetRuntimeId()-join ','
        Feature-Type $command $providerName
        Feature-Key Tab $id
        Wait-For 'Tab selected the actual command-bar provider and cleared the query Edit' {
            (Field-Value (Feature-Command)) -ceq '' -and [bool](Feature-One $providerName $sgText)
        } | Out-Null
        Feature-Type (Feature-Command) $query
        Feature-Key Enter $id
        $route='/feature-page?provider='+$ProfileTag+'&q='+$encodedQuery
        $arrived=Wait-For 'one actual encoded loopback provider navigation in the requesting owner' {
            $state=Fixture-State;$page=Feature-Page
            if($page -and @($state.requests).Count -eq @($before.requests).Count+1 -and
                $state.requests[-1] -ceq $route -and
                @($state.loads.'/feature-page').Count -eq @($before.loads.'/feature-page').Count+1 -and
                $page.token -ceq $state.loads.'/feature-page'[-1]){$state}
        }
        Feature-Require (($arrived.requests[0..($before.requests.Count-1)] -join '|') -ceq ($before.requests -join '|')) 'Provider navigation changed earlier request evidence.'
        $sp.queries.Add(@{owner=$Key;hwnd=$featureOwner.ToInt64();pid=$featurePid;provider=$providerName;
            query=$query;request=$arrived.requests[-1];document=$arrived.loads.'/feature-page'[-1]})
        Feature-Key ControlW
        $null=Wait-For 'closing only the provider result restores the original renderer and draft' {SG-Renderer $Key}
        $sg.requests=$arrived.requests -join '|';$sg.documents=$arrived.loads.'/feature-page' -join '|'
        SG-AssertRetained
        $sp.checks.Add('real-tab-provider-encoded-loopback-'+$Key)
    }

    $sp.phase='primary_validation'
    SP-Open primary Personal
    Feature-Require (@(SP-Saved $personal).Count -eq 0 -and @(SP-Saved $work).Count -eq 0) 'The disposable provider profiles were not empty.'
    SP-Type -Key primary -Label 'Provider name' -Text '   '
    SP-Type -Key primary -Label 'Provider query URL' -Text $templates.primary
    Feature-Require (!(SG-Control $sg.windows.primary 'Add Provider' $featureButton).Current.IsEnabled) 'Whitespace enabled Add Provider.'
    SP-Type -Key primary -Label 'Provider name' -Text 'Invalid provider'
    SP-Type -Key primary -Label 'Provider query URL' -Text 'javascript:search(%s)'
    Wait-For 'the live invalid draft disables Add and shows guidance' {
        !(SG-Control $sg.windows.primary 'Add Provider' $featureButton).Current.IsEnabled -and
            [bool](SG-Control $sg.windows.primary $guidance $sgText)
    } | Out-Null
    $sp.personal=SP-Add -Key primary -ProfileIdentifier $personal -Name ('  '+$providerName+'  ') -URL (' '+$templates.primary.Replace('{query}','%s')+' ') -CanonicalName $providerName -CanonicalURL $templates.primary
    SP-Type -Key primary -Label 'Provider name' -Text $duplicateName
    SP-Type -Key primary -Label 'Provider query URL' -Text 'invalid address without placeholder'
    Wait-For 'Unicode duplicate precedence disables Add despite an invalid URL' {
        !(SG-Control $sg.windows.primary 'Add Provider' $featureButton).Current.IsEnabled -and
            [bool](SG-Control $sg.windows.primary $duplicateError $sgText) -and
            !(SG-Control $sg.windows.primary $guidance $sgText)
    } | Out-Null
    SG-CaptureSettings primary providers-duplicate
    $sp.phase='save_refusal'
    $retryName='Retry Provider';$retryURL=$script:seed.origin+'/feature-page?provider=retry&q={query}'
    SP-Type -Key primary -Label 'Provider name' -Text $retryName;SP-Type -Key primary -Label 'Provider query URL' -Text $retryURL
    $digest=Saved-Workspace -Digest
    $hold=[IO.File]::Open($workspace,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::ReadWrite)
    try {
        SG-Click $sg.primary $sg.windows.primary (SG-Control $sg.windows.primary 'Add Provider' $featureButton)
        $errorText=Wait-For 'a real refused save keeps both drafts and exposes a polite error' {
            $errorNode=SG-Control $sg.windows.primary 'Could not read or save the workspace.' $sgText
            if($errorNode -and [int]($errorNode.GetCurrentPropertyValue([Windows.Automation.AutomationElementIdentifiers]::LiveSettingProperty)) -eq 1 -and
                (Field-Value (SG-Control $sg.windows.primary 'Provider name' $featureEdit)) -ceq $retryName -and
                (Field-Value (SG-Control $sg.windows.primary 'Provider query URL' $featureEdit)) -ceq $retryURL){$errorNode}
        }
        Feature-Require ((Saved-Workspace -Digest) -ceq $digest -and @(SP-Saved $personal).Count -eq 1) 'Refused provider save changed bytes or rows.'
        $sp.refusal=@{digest=$digest;message=$errorText.Current.Name;draft_retained=$true}
    } finally {$hold.Dispose()}
    # Retry the same still-visible draft with one Add; do not retype it.
    SG-Click $sg.primary $sg.windows.primary (SG-Control $sg.windows.primary 'Add Provider' $featureButton)
    SP-Scroll primary 100
    $sp.retry=Wait-For 'the same draft commits once after the write denial retires' {SP-Row -ProfileIdentifier $personal -Name $retryName -URL $retryURL}
    Wait-For 'committed retry clears both fields' {
        (Field-Value (SG-Control $sg.windows.primary 'Provider name' $featureEdit)) -ceq '' -and
            (Field-Value (SG-Control $sg.windows.primary 'Provider query URL' $featureEdit)) -ceq '' -and
            !(SG-Control $sg.windows.primary 'Could not read or save the workspace.' $sgText)
    } | Out-Null
    Feature-Require (@(SP-Saved $personal).Count -eq 2 -and
        (SP-Row -ProfileIdentifier $personal -Name $providerName -URL $templates.primary).id -ceq $sp.personal.id -and
        $sp.retry.id -cne $sp.personal.id) 'Retry changed a prior provider or committed extra rows.'
    $sp.phase='confirmed_remove'
    SP-Type -Key primary -Label 'Provider name' -Text 'retained draft';SP-Type -Key primary -Label 'Provider query URL' -Text 'invalid retained URL'
    foreach($exit in @('Cancel','Escape','ControlW')) {
        SP-Remove -Key primary -ProfileIdentifier $personal -Name $retryName -Action $exit
        SP-Scroll primary 100
        Feature-Require ((Field-Value (SG-Control $sg.windows.primary 'Provider name' $featureEdit)) -ceq 'retained draft' -and
            (Field-Value (SG-Control $sg.windows.primary 'Provider query URL' $featureEdit)) -ceq 'invalid retained URL') 'Cancelled confirmation lost the provider draft.'
    }
    SP-Remove -Key primary -ProfileIdentifier $personal -Name $retryName -Action Confirm
    Feature-Require ([bool](SP-Row -ProfileIdentifier $personal -Name $providerName -URL $templates.primary)) 'Remove consumed a different saved provider.'
    $sp.phase='explicit_profile'
    SP-ChooseWork primary
    Feature-Require (!(SP-AnyRowText $sg.windows.primary ('Remove '+$providerName))) 'The selected Work profile retained a Personal row.'
    SG-Close primary Escape
    $sp.phase='child_profile'
    SP-Open primary Personal
    SP-Type -Key primary -Label 'Provider name' -Text 'background draft'
    SP-Type -Key primary -Label 'Provider query URL' -Text 'invalid background URL'
    $keptSettings=$sg.windows.primary
    $keptName=(SG-Control $keptSettings 'Provider name' $featureEdit).GetRuntimeId()-join ','
    $keptURL=(SG-Control $keptSettings 'Provider query URL' $featureEdit).GetRuntimeId()-join ','
    SP-Open child Work
    Feature-Require (!(SP-AnyRowText $sg.windows.child ('Remove '+$providerName))) 'The child default Work profile leaked a Personal provider.'
    $sp.work=SP-Add -Key child -ProfileIdentifier $work -Name $providerName -URL $templates.child -CanonicalName $providerName -CanonicalURL $templates.child
    SG-CaptureSettings child providers-saved
    Feature-Require ((SG-Window $sg.primary) -eq $keptSettings -and
        [AvenPinnedInput]::GetForegroundWindow() -eq $sg.windows.child -and
        (Field-Value (SG-Control $keptSettings 'Provider name' $featureEdit)) -ceq 'background draft' -and
        (Field-Value (SG-Control $keptSettings 'Provider query URL' $featureEdit)) -ceq 'invalid background URL') 'A saved provider in Work replaced or activated the background Personal draft.'
    $sg.windows.primary=SG-Open $sg.primary
    SP-Scroll primary 100
    $currentName=SG-Control $sg.windows.primary 'Provider name' $featureEdit
    $currentURL=SG-Control $sg.windows.primary 'Provider query URL' $featureEdit
    Feature-Require ($sg.windows.primary -eq $keptSettings -and (SP-Selected $keptSettings) -ceq 'Personal' -and
        ($currentName.GetRuntimeId()-join ',') -ceq $keptName -and ($currentURL.GetRuntimeId()-join ',') -ceq $keptURL -and
        (Field-Value $currentName) -ceq 'background draft' -and (Field-Value $currentURL) -ceq 'invalid background URL' -and
        !(SG-Control $keptSettings 'Add Provider' $featureButton).Current.IsEnabled) 'Reactivating and refreshing the same Settings replaced its profile, editor identity or drafts.'
    SG-Close primary Escape
    SG-Close child ControlW
    $sp.phase='real_provider_queries'
    SP-Search primary personal
    SP-Search child work
    Feature-Require ((SP-Row -ProfileIdentifier $personal -Name $providerName -URL $templates.primary).id -ceq $sp.personal.id -and
        (SP-Row -ProfileIdentifier $work -Name $providerName -URL $templates.child).id -ceq $sp.work.id) 'Cross-profile search changed saved provider identities.'
    SG-Activate $sg.child
    Feature-Require ([AvenPinnedInput]::PostMessage($sg.child,0x10,[IntPtr]::Zero,[IntPtr]::Zero)) 'Could not close the exact provider-test child.'
    Wait-For 'only the owned child retired before durable relaunch' {![AvenPinnedInput]::IsWindow($sg.child)} | Out-Null
    $featureOwner=$sg.primary;Feature-Exit
    $sp.phase='durable_relaunch'
    $again=Feature-Relaunch;$featurePid=$again.pid;$featureOwner=$again.owner;$featurePrimary=$featureOwner
    $sg.primary=$featureOwner;$sg.child=[IntPtr]::Zero;$sg.windows=@{}
    $null=Wait-For 'the real restored primary after provider save and exit' {Feature-Page}
    Feature-Require ((SP-Row -ProfileIdentifier $personal -Name $providerName -URL $templates.primary).id -ceq $sp.personal.id -and
        (SP-Row -ProfileIdentifier $work -Name $providerName -URL $templates.child).id -ceq $sp.work.id -and
        @(SP-Saved $personal).Count -eq 1 -and @(SP-Saved $work).Count -eq 1) 'A new process lost canonical providers or restored a removed row.'
    SP-Open primary Personal
    SP-Scroll primary 0
    Feature-Require ([bool](SG-Control $sg.windows.primary ('Remove '+$providerName) $featureButton) -and
        [bool](SG-Control $sg.windows.primary $templates.primary $sgText) -and
        !(SG-Control $sg.windows.primary $templates.child $sgText)) 'Relaunched Personal UI did not project its exact saved query URL in isolation.'
    SP-ChooseWork primary
    SP-Scroll primary 0
    Feature-Require ([bool](SG-Control $sg.windows.primary $templates.child $sgText) -and
        !(SP-AnyRowText $sg.windows.primary $templates.primary)) 'Relaunched Work UI did not isolate its exact saved query address.'
    $focus=Wait-For 'the same owned Settings is ready to close after durable verification' {SG-SettingFocus $sg.primary $sg.windows.primary}
    [AvenPinnedInput]::PressEscape($sg.windows.primary,$featurePid,$focus.native)
    Wait-For 'the exact relaunched Settings retired' {![AvenPinnedInput]::IsWindow($sg.windows.primary)} | Out-Null
    $featureOwner=$sg.primary;Feature-Exit
    $sp.checks.Add('native-live-validation-unicode-duplicate-canonical-rows')
    $sp.checks.Add('owned-cancel-escape-ctrl-w-confirm-remove-draft-retention')
    $sp.checks.Add('actual-save-refusal-bytes-drafts-retry-and-durable-profile-isolation')
    $sp.checks.Add('primary-child-default-profile-picker-and-owned-layout-captures')
    $sp.phase='passed';$sp.basis='actual pinned Windows execution';$sg.phase='passed'
    $feature.checks.Add('settings-providers-primary-child-validation-save-remove-relaunch-real-query')
}
