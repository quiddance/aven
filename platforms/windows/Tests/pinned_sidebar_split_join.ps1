# Physical Sidebar row-on-row joins. No grip, HUD or direct commit invocation.
function Invoke-PinnedSidebarSplitJoinWitness($Original) {
    $join = [ordered]@{phase='setup';scope='regular primary Sidebar rows';
        checks=[Collections.Generic.List[string]]::new();gestures=[Collections.Generic.List[object]]::new();
        pending=[Collections.Generic.List[string]]::new()}
    $feature.sidebar_split_join=$join
    $join.pending.Add('full-child physical drag requires separately qualified child input guards')
    $birth=$script:browser.StartTime.ToUniversalTime().Ticks
    $seed=$script:seed.sidebar_split_join
    Feature-Require ($featureOwner -eq $featurePrimary -and $script:seed.feature_case -ceq 'SidebarSplitJoin' -and
        $report.sidebar_split_join_admission -and $seed -and @($seed.tabs.PSObject.Properties).Count -eq 10) 'The named SidebarSplitJoin seed and API89 admission are required.'
    $spaceID=$script:seed.spaces.personal.id
    $pages=@{}
    function RJ-Identity {
        !$script:browser.HasExited -and $script:browser.Id -eq $featurePid -and
            $script:browser.StartTime.ToUniversalTime().Ticks -eq $birth -and
            [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid -and
            [AvenPinnedInput]::ClassName($featureOwner) -ceq 'AvenPrimaryIslandWindow'
    }
    function RJ-State { (Invoke-WebRequest -UseBasicParsing -Uri ($script:seed.origin+'/multi-window-state') -TimeoutSec 2).Content|ConvertFrom-Json }
    function RJ-Space { @((Saved-Workspace).spaces|Where-Object{$_.id -ceq $spaceID})[0] }
    function RJ-Role([string]$Key) { if($Key -ceq 'a'){'primary'}else{'row-join-'+$Key} }
    function RJ-Read($Node) {
        $pattern=$Node.GetCurrentPattern([Windows.Automation.ValuePattern]::Pattern)
        Feature-Require $pattern.Current.IsReadOnly 'The live document witness must remain read-only.'
        $pattern.Current.Value
    }
    function RJ-Endpoint($Node,$Viewport) {
        for($step=0;$step -lt 20 -and $Node;$step++) {
            if($Node.Current.ProcessId -ne $featurePid){return [IntPtr]::Zero}
            $native=[IntPtr]$Node.Current.NativeWindowHandle
            if($native -ne [IntPtr]::Zero -and [AvenPinnedInput]::ClassName($native) -ceq 'Chrome_RenderWidgetHostHWND' -and
                [AvenPinnedInput]::GetParent($native) -eq $Viewport){return $native}
            $Node=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($Node)
        }
        [IntPtr]::Zero
    }
    function RJ-Page([string]$Key) {
        $role=RJ-Role $Key
        $issued=@((RJ-State).sources|Where-Object{$_.role -ceq $role})
        Feature-Require ($issued.Count -le 1) 'A Sidebar join page reloaded or cloned.'
        if($issued.Count -ne 1){return}
        $suffix=if($Key -ceq 'a'){''}else{' '+$role}
        $found=@(foreach($viewport in [AvenPinnedInput]::ChromiumChildren($featureOwner,$featurePid)) {
            if([AvenPinnedInput]::GetParent($viewport) -ne $featureOwner -or [AvenPinnedInput]::ClassName($viewport) -cne 'Chrome_WidgetWin_1'){continue}
            $root=[Windows.Automation.AutomationElement]::FromHandle($viewport)
            $field=Find-Named $root ('Feature draft'+$suffix) $featureEdit
            $marker=Find-Named $root ('Feature document '+$issued[0].token) ([Windows.Automation.ControlType]::Text)
            if(!$field -or !$marker -or $field.Current.IsOffscreen -or !$field.Current.IsEnabled){continue}
            $box=$field.Current.BoundingRectangle
            if($box.IsEmpty){continue}
            $x=[int]($box.Left+$box.Width/2);$y=[int]($box.Top+$box.Height/2)
            $renderer=RJ-Endpoint $field $viewport
            $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y)
            if($renderer -ne [IntPtr]::Zero -and [AvenPinnedInput]::PageHit($featureOwner,$featurePid,$x,$y) -eq $viewport -and
                ($hit -eq $renderer -or [AvenPinnedInput]::IsChild($renderer,$hit))) {
                [pscustomobject]@{key=$Key;role=$role;tab=$seed.tabs.$Key.id;viewport=$viewport;renderer=$renderer;
                    field=$field;id=($field.GetRuntimeId()-join ',');token=$issued[0].token;suffix=$suffix;value=(Field-Value $field)}
            }
        })
        Feature-Require ($found.Count -le 1) 'The exact Sidebar join document has ambiguous native endpoints.'
        if($found.Count -eq 1){$found[0]}
    }
    function RJ-Row([string]$Key) {
        $space=RJ-Space;$tab=@($space.tabs|Where-Object{$_.id -ceq $seed.tabs.$Key.id})[0]
        Feature-Require ([bool]$tab) 'An original Sidebar tab disappeared.'
        $title=$tab.customTitle
        $groups=@($space.splits|Where-Object{$_.tabIDs -ccontains $tab.id})
        Feature-Require ($groups.Count -le 1) 'A Sidebar tab belongs to duplicate Split groups.'
        $names=if($groups.Count){
            $order=@($groups[0].tabIDs);@('Split pane '+$title+', pane '+([Array]::IndexOf($order,$tab.id)+1)+' of '+$order.Count)
        }else{@($title,($title+', selected'))}
        $found=@(foreach($name in $names){Feature-One $name $featureButton})
        Feature-Require ($found.Count -le 1) 'The exact Sidebar row is ambiguous.'
        if($found.Count -eq 1){$found[0]}
    }
    function RJ-Reveal($Page,$Control) {
        Feature-Require ([bool]$Control) 'The owned document lost its natural visibility target.'
        $id=$Control.GetRuntimeId()-join ',';$renderer=RJ-Endpoint $Control $Page.viewport
        Feature-Require ($renderer -eq $Page.renderer -and (RJ-Identity)) 'The exact visibility target is not in its retained renderer.'
        if($Control.Current.IsOffscreen){
            $pattern=$Control.GetCurrentPattern([Windows.Automation.ScrollItemPattern]::Pattern)
            $pattern.ScrollIntoView()
        }
        Wait-For 'the same naturally revealed document control' {
            (RJ-Identity) -and ($Control.GetRuntimeId()-join ',') -ceq $id -and
                (RJ-Endpoint $Control $Page.viewport) -eq $renderer -and !$Control.Current.IsOffscreen -and !$Control.Current.BoundingRectangle.IsEmpty
        }|Out-Null
    }
    function RJ-Warm([string]$Key) {
        $row=Wait-For 'the exact original Sidebar row before page preparation' {RJ-Row $Key}
        Feature-Click $row
        Wait-For 'the original tab selected by its real Sidebar row' {(RJ-Space).selectedTabID -ceq $seed.tabs.$Key.id}|Out-Null
        $page=Wait-For 'the exact visible document for the Sidebar row' {RJ-Page $Key}
        Feature-Click $page.field $page.viewport
        Feature-Type $page.field ('row-join-draft-'+$Key) -Replace
        $historyName=if($Key -ceq 'a'){'Advance multiwindow history'}else{'Advance split history '+$page.role}
        $root=[Windows.Automation.AutomationElement]::FromHandle($page.viewport)
        $history=Find-Named $root $historyName $featureButton
        RJ-Reveal $page $history;Feature-Click $history $page.viewport;RJ-Reveal $page $page.field
        Feature-Click $page.field $page.viewport
        Feature-Type $page.field ('row-join-draft-'+$Key) -Replace
        $page.value=Field-Value $page.field
        $page|Add-Member NoteProperty document_node (Find-Named $root ('Multiwindow document state'+$page.suffix) $featureEdit)
        $page|Add-Member NoteProperty profile_node (Find-Named $root ('Multiwindow profile state'+$page.suffix) $featureEdit)
        $page|Add-Member NoteProperty trusted_node (Find-Named $root ('Feature trusted input'+$page.suffix) $featureEdit)
        Feature-Require ($page.document_node -and $page.profile_node -and $page.trusted_node) 'The prepared page lost its exact public witnesses.'
        $page|Add-Member NoteProperty document ((RJ-Read $page.document_node)|ConvertFrom-Json)
        $page|Add-Member NoteProperty profile ((RJ-Read $page.profile_node)|ConvertFrom-Json)
        Feature-Require ($page.document.token -ceq $page.token -and $page.document.history_state.step -eq 1 -and
            $page.document.draft -ceq $page.value -and $page.profile.token -ceq $page.token -and
            $page.profile.cookie -ceq 'personal' -and $page.profile.storage -ceq 'personal' -and
            (RJ-Read $page.trusted_node) -ceq $page.value) 'Trusted draft, history or same-profile state is wrong.'
        $pages[$Key]=$page
    }
    function RJ-Live {
        if(!(RJ-Identity)){return $false}
        foreach($pane in $pages.Values) {
            if(![AvenPinnedInput]::IsWindow($pane.renderer) -or [AvenPinnedInput]::Owner($pane.renderer) -ne $featurePid){return $false}
            if([AvenPinnedInput]::IsWindowVisible($pane.renderer)) {
                if([AvenPinnedInput]::GetParent($pane.renderer) -ne $pane.viewport){return $false}
                if(($pane.field.GetRuntimeId()-join ',') -cne $pane.id -or (Field-Value $pane.field) -cne $pane.value -or
                    !(Feature-JsonEqual ((RJ-Read $pane.document_node)|ConvertFrom-Json) $pane.document) -or
                    !(Feature-JsonEqual ((RJ-Read $pane.profile_node)|ConvertFrom-Json) $pane.profile) -or
                    (RJ-Read $pane.trusted_node) -cne $pane.value){return $false}
            }
        }
        $true
    }
    function RJ-Target([string]$Key) {
        $space=RJ-Space;$group=@($space.splits|Where-Object{$_.tabIDs -ccontains $seed.tabs.$Key.id})
        $keys=if($group.Count){@(foreach($id in $group[0].tabIDs){@($seed.tabs.PSObject.Properties|Where-Object{$_.Value.id -ceq $id})[0].Name})}else{@($Key)}
        $faces=@(foreach($key in $keys){Wait-For 'the exact target Sidebar face' {RJ-Row $key}})
        $root=$faces[0]
        if($group.Count){
            $root=$null;$node=$faces[0]
            for($step=0;$step -lt 20 -and $node;$step++){
                Feature-Require ($node.Current.ProcessId -eq $featurePid) 'The Split root ancestry left its owned process.'
                if($node.Current.Name -ceq 'Split View'){$root=$node;break}
                $node=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($node)
            }
            Feature-Require ([bool]$root) 'The exact named whole Split View root is unavailable.'
            foreach($face in $faces){
                $descendant=Find-Named $root $face.Current.Name $featureButton
                Feature-Require ($descendant -and ($descendant.GetRuntimeId()-join ',') -ceq ($face.GetRuntimeId()-join ',')) 'The named Split root does not contain the exact target pane faces.'
            }
        }
        $bounds=$root.Current.BoundingRectangle
        Feature-Require (!$bounds.IsEmpty -and !$root.Current.IsOffscreen -and $root.Current.ProcessId -eq $featurePid) 'The original full row envelope is unavailable.'
        foreach($face in $faces){Feature-Require ($bounds.Contains($face.Current.BoundingRectangle)) 'The target face lies outside its measured whole row envelope.'}
        [pscustomobject]@{keys=$keys;bounds=$bounds;root_id=($root.GetRuntimeId()-join ',');faces=$faces}

    }
    function RJ-UnrelatedRows([string[]]$Exclude,[hashtable]$Baseline=$null,[switch]$Remember) {
        @(foreach($key in 'a','b','c','d','e','f','g','h','i','j') {
            if($key -cin $Exclude){continue}
            $row=RJ-Row $key
            if(!$row){
                $failure=[ordered]@{key=$key;phase=$feature.phase;source=$Source;target=$Target;owner=$featureOwner.ToInt64();pid=$featurePid;
                    island=$island.ToInt64();baseline=$null;retained=$null;raw_matches=@();raw_walk_count=0;raw_walk_truncated=$false}
                try{
                    if($Baseline -and $Baseline.ContainsKey($key)){
                        $failure.baseline=$Baseline[$key].initial;$node=$Baseline[$key].node
                        try{if($node.Current.ProcessId -eq $featurePid){$failure.retained=@{id=($node.GetRuntimeId()-join ',');name=$node.Current.Name;pid=$node.Current.ProcessId;
                            type=$node.Current.ControlType.ProgrammaticName;control=$node.Current.IsControlElement;content=$node.Current.IsContentElement;
                            offscreen=$node.Current.IsOffscreen;enabled=$node.Current.IsEnabled;status=$node.Current.ItemStatus;
                            bounds=$node.Current.BoundingRectangle.ToString();native=$node.Current.NativeWindowHandle}}
                        else{$failure.retained=@{own_process=$false}}}catch{$failure.retained_error=@{type=$_.Exception.GetBaseException().GetType().Name;hresult=$_.Exception.GetBaseException().HResult}}
                    }
                    $failure.source_original=@{id=$sourceID;bounds=$sourceBox.ToString();point=$from}
                    $refs=@([pscustomobject]@{label='source';node=$sourceRow})+@(foreach($face in $targetInfo.faces){[pscustomobject]@{label='target';node=$face}})
                    $failure.expected_controls=@(foreach($ref in $refs){$node=$ref.node;try{if($node.Current.ProcessId -eq $featurePid){
                        @{label=$ref.label;id=($node.GetRuntimeId()-join ',');name=$node.Current.Name;pid=$node.Current.ProcessId;type=$node.Current.ControlType.ProgrammaticName;
                            control=$node.Current.IsControlElement;content=$node.Current.IsContentElement;offscreen=$node.Current.IsOffscreen;
                            enabled=$node.Current.IsEnabled;status=$node.Current.ItemStatus;bounds=$node.Current.BoundingRectangle.ToString();native=$node.Current.NativeWindowHandle}}}
                        catch{@{label=$ref.label;error_type=$_.Exception.GetBaseException().GetType().Name;hresult=$_.Exception.GetBaseException().HResult}}})
                    if((RJ-Identity) -and [AvenPinnedInput]::Owner($island) -eq $featurePid -and
                        [AvenPinnedInput]::DirectChild($featureOwner,$island) -eq $island -and
                        [AvenPinnedInput]::ClassName($island) -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge'){
                        $failure.native_queue=[AvenPinnedInput]::ProbeGuiState($featureOwner)
                        $failure.ghost=@([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid))
                        try{if($failure.ghost.Count -eq 2){$failure.ghost_bounds=([Windows.Automation.AutomationElement]::FromHandle([IntPtr]$failure.ghost[0])).Current.BoundingRectangle.ToString()}}
                        catch{$failure.ghost_bounds_error=@{type=$_.Exception.GetBaseException().GetType().Name;hresult=$_.Exception.GetBaseException().HResult}}
                        try{
                        $node=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($from[0],$from[1]))
                        $failure.source_point_ancestors=@(for($step=0;$step -lt 20 -and $node -and $node.Current.ProcessId -eq $featurePid;$step++){
                            @{id=($node.GetRuntimeId()-join ',');name=$node.Current.Name;type=$node.Current.ControlType.ProgrammaticName;
                                control=$node.Current.IsControlElement;content=$node.Current.IsContentElement;offscreen=$node.Current.IsOffscreen;
                                bounds=$node.Current.BoundingRectangle.ToString()};$node=[Windows.Automation.TreeWalker]::RawViewWalker.GetParent($node)})
                        }catch{$failure.source_point_error=@{type=$_.Exception.GetBaseException().GetType().Name;hresult=$_.Exception.GetBaseException().HResult}}
                        $wanted=@(@($key,$Source,$Target)|Where-Object{$_ -cin @('a','b','c','d','e','f','g','h','i','j')}|ForEach-Object{'Row Join '+$_.ToUpperInvariant()}|Select-Object -Unique)
                        $matchedItems=[Collections.Generic.List[object]]::new()
                        $stack=[Collections.Generic.Stack[Windows.Automation.AutomationElement]]::new()
                        $stack.Push([Windows.Automation.AutomationElement]::FromHandle($island));$walker=[Windows.Automation.TreeWalker]::RawViewWalker
                        try{while($stack.Count -and $failure.raw_walk_count -lt 2048){
                            $node=$stack.Pop();$failure.raw_walk_count++
                            if($node.Current.ProcessId -ne $featurePid){continue}
                            $name=$node.Current.Name
                            $matching=@($wanted|Where-Object{$name -ceq $_ -or $name -ceq ($_+', selected') -or
                                $name.StartsWith(('Split pane '+$_+', pane '),[StringComparison]::Ordinal)})
                            if($matching.Count){
                                $matchedItems.Add(@{id=($node.GetRuntimeId()-join ',');name=$name;pid=$node.Current.ProcessId;type=$node.Current.ControlType.ProgrammaticName;
                                    control=$node.Current.IsControlElement;content=$node.Current.IsContentElement;offscreen=$node.Current.IsOffscreen;
                                    enabled=$node.Current.IsEnabled;status=$node.Current.ItemStatus;bounds=$node.Current.BoundingRectangle.ToString();native=$node.Current.NativeWindowHandle})
                            }
                            for($child=$walker.GetFirstChild($node);$child -and ($failure.raw_walk_count+$stack.Count) -lt 2048;$child=$walker.GetNextSibling($child)){$stack.Push($child)}
                            if($child){$failure.raw_walk_truncated=$true}
                        }}finally{$failure.raw_matches=@($matchedItems.ToArray());$failure.raw_walk_truncated=($failure.raw_walk_truncated -or $stack.Count -gt 0)}
                    }
                }catch{$failure.diagnostic_error=@{type=$_.Exception.GetBaseException().GetType().Name;hresult=$_.Exception.GetBaseException().HResult}}
                $join.row_failure=$failure
            }
            Feature-Require ([bool]$row) ('An unrelated original Sidebar row is unavailable: '+$key+'.')
            $state=[pscustomobject]@{key=$key;id=($row.GetRuntimeId()-join ',');name=$row.Current.Name;box=$row.Current.BoundingRectangle.ToString()}
            if($Remember){$Baseline[$key]=@{node=$row;initial=$state}}
            $state
        })
    }
    function RJ-Settle {
        $sample=@{last='';count=0}
        Wait-For 'the saved model settles before the next original gesture' {
            $now=(Saved-Workspace -Digest)+':'+[IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
            if($sample.last -ceq $now){$sample.count++}else{$sample.last=$now;$sample.count=0}
            $sample.count -ge 2
        }|Out-Null
    }
    function RJ-Drag([string]$Label,[string]$Source,[string]$Target,[ValidateSet('join','before','after','equivalent','self','escape','outside','full')][string]$Mode,[int]$Slot=0,[switch]$ExpectUnloadedB) {
        $feature.phase='sidebar-row-join-'+$Label;$join.phase=$Label
        RJ-Settle
        $sourceRow=Wait-For 'the exact original standalone drag source' {RJ-Row $Source}
        $sourceID=$sourceRow.GetRuntimeId()-join ',';$sourceBox=$sourceRow.Current.BoundingRectangle
        $targetRow=if($Mode -ceq 'outside'){Feature-One 'Hide Sidebar' $featureButton}else{$null}
        $targetInfo=if($targetRow){[pscustomobject]@{keys=@();bounds=$targetRow.Current.BoundingRectangle;root_id=($targetRow.GetRuntimeId()-join ',');faces=@($targetRow)}}else{RJ-Target $Target}
        $box=$targetInfo.bounds
        $fraction=if($Mode -ceq 'join' -or $Mode -ceq 'escape'){($Slot+0.5)/($targetInfo.keys.Count+1)}else{0.5}
        $edge=[Math]::Min(7*$dpi/96,$box.Height/4)
        $targetY=if($Mode -cin @('before','equivalent')){$box.Top+$edge/2}elseif($Mode -ceq 'after'){$box.Bottom-$edge/2}else{$box.Top+$box.Height/2}
        $from=@([int]($sourceBox.Left+$sourceBox.Width*0.3),[int]($sourceBox.Top+$sourceBox.Height/2))
        $at=@([int]($box.Left+$box.Width*$fraction),[int]$targetY)
        if($Mode -cin @('join','escape','full')){Feature-Require ($at[1] -gt $box.Top+$edge -and $at[1] -lt $box.Bottom-$edge) 'The join point must be inside the whole root center band.'}
        if($Mode -cin @('before','equivalent')){Feature-Require ($at[1] -ge $box.Top -and $at[1] -le $box.Top+$edge) 'The top reorder point is outside its original root edge.'}
        if($Mode -ceq 'after'){Feature-Require ($at[1] -ge $box.Bottom-$edge -and $at[1] -lt $box.Bottom) 'The bottom reorder point is outside its original root edge.'}

        $digest=Saved-Workspace -Digest;$write=[IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
        $rowBaseline=@{};$requests=@((RJ-State).sources);$unrelated=RJ-UnrelatedRows (@($Source)+@($targetInfo.keys)) $rowBaseline -Remember;$frame=[AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid)
        $sample=[ordered]@{label=$Label;source=$Source;target=$Target;mode=$Mode;slot=$Slot;source_id=$sourceID;from=$from;target_point=$at;
            source_bounds=$sourceBox.ToString();target_bounds=$box.ToString();target_root=$targetInfo.root_id;edge_band=$edge;before_digest=$digest;before_write=$write}
        $join.gestures.Add($sample)
        $pure={
            (RJ-Identity) -and (Saved-Workspace -Digest) -ceq $digest -and
                [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -ceq $write -and (RJ-Live) -and
                (Feature-JsonEqual @((RJ-State).sources) $requests) -and
                (Feature-JsonEqual (RJ-UnrelatedRows (@($Source)+@($targetInfo.keys)) $rowBaseline) $unrelated) -and
                [AvenPinnedInput]::PrimaryFrame($featureOwner,$featurePid).Equals($frame)
        }
        Feature-Require (& $pure) 'The initial row gesture scene is not stable.'
        [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$from[0],$from[1],$false)
        Feature-Require ([AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$from[0],$from[1]) -eq $island -and
            ($sourceRow.GetRuntimeId()-join ',') -ceq $sourceID -and $sourceRow.Current.BoundingRectangle.Equals($sourceBox)) 'The original source point changed before press.'
        $latched=@{ghost=[IntPtr]::Zero;generation=[long]0;capture=[IntPtr]::Zero;focus=[IntPtr]::Zero}
        try {
            [AvenPinnedInput]::BeginSidebarDrag($featureOwner,$featurePid,$island,$from[0],$from[1])
            $lift=@(($from[0]+[int][Math]::Ceiling(8*$dpi/96)),$from[1])
            Feature-Require ($sourceBox.Contains([double]$lift[0],[double]$lift[1])) 'The original threshold must remain inside the source row.'
            [AvenPinnedInput]::MoveHeldReorderPointer($featureOwner,$featurePid,$island,[IntPtr]::Zero,[long]0,[IntPtr]::Zero,[IntPtr]::Zero,$lift[0],$lift[1])
            Wait-For 'one owned row ghost and masked retained source' {
                Feature-Require (& $pure) 'The row lift changed saved state, a document or an unrelated row.'
                $ghost=@([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid));$queue=[AvenPinnedInput]::ProbeGuiState($featureOwner)
                if($ghost.Count -ne 2 -or $queue.Count -ne 7 -or $sourceRow.Current.IsControlElement -or $sourceRow.Current.IsContentElement){return}
                Feature-Require ($queue[2] -eq $featureOwner.ToInt64() -and $queue[3] -ne 0 -and
                    [AvenPinnedInput]::DirectChild($featureOwner,[IntPtr]$queue[3]) -eq $island -and
                    ($queue[4] -eq 0 -or [AvenPinnedInput]::DirectChild($featureOwner,[IntPtr]$queue[4]) -eq $island)) 'The original Sidebar capture/focus left its exact island.'
                $latched.ghost=[IntPtr]$ghost[0];$latched.generation=[long]$ghost[1];$latched.capture=[IntPtr]$queue[4];$latched.focus=[IntPtr]$queue[3];$true
            }|Out-Null
            for($step=1;$step -le 6;$step++) {
                Feature-Require (& $pure) 'The held row preview changed saved state or live identity.'
                $x=[int]($lift[0]+($at[0]-$lift[0])*$step/6);$cy=[int]($lift[1]+($at[1]-$lift[1])*$step/6)
                [AvenPinnedInput]::MoveHeldReorderPointer($featureOwner,$featurePid,$island,$latched.ghost,$latched.generation,$latched.capture,$latched.focus,$x,$cy)
            }
            Feature-Require (& $pure) 'The target preview saved or changed an unrelated row/document before release.'
            if($Label -cin @('standalone-left','standalone-right','two-pane-middle','two-pane-before',
                'three-pane-after-to-four','three-pane-middle-to-four','escape-valid-join')){
                $padding=[int][Math]::Ceiling(4*$dpi/96)
                $top=$box.Top;$bottom=$box.Bottom
                if($Mode -ceq 'escape'){$top=[Math]::Min($top,$sourceBox.Top);$bottom=[Math]::Max($bottom,$sourceBox.Bottom)}
                $area=[Drawing.Rectangle]::FromLTRB(([int][Math]::Ceiling($box.Left)+1),([int][Math]::Floor($top)-$padding),
                    ([int][Math]::Floor($box.Right)-1),([int][Math]::Ceiling($bottom)+$padding))
                $captures=@([pscustomobject]@{label=$Label;point=$at})
                if($Label -ceq 'two-pane-middle'){
                    $captures=@([pscustomobject]@{label='two-pane-before-same-hold';point=@([int]($box.Left+$box.Width/6),$at[1])},
                        [pscustomobject]@{label='two-pane-middle-same-hold';point=$at})
                }
                $sample.held_captures=[Collections.Generic.List[object]]::new()
                foreach($capture in $captures){
                    Feature-Require (& $pure) 'The original scene changed before a held preview capture.'
                    $point=$capture.point
                    if($Label -ceq 'two-pane-middle'){
                        [AvenPinnedInput]::MoveHeldReorderPointer($featureOwner,$featurePid,$island,$latched.ghost,$latched.generation,$latched.capture,$latched.focus,$point[0],$point[1])
                    }
                    Start-Sleep -Milliseconds 170
                    $queue=[AvenPinnedInput]::ProbeGuiState($featureOwner)
                    Feature-Require ((& $pure) -and $queue.Count -eq 7 -and $queue[3] -eq $latched.focus.ToInt64() -and
                        $queue[4] -eq $latched.capture.ToInt64() -and [AvenPinnedInput]::HeldReorderPoint($point[0],$point[1])) 'The exact held native capture scene changed.'
                    $file=Join-Path $run ('sidebar-row-join-held-'+$capture.label+'.png')
                    Feature-Require (!(Test-Path -LiteralPath $file)) 'The held capture path already exists.'
                    $image=[AvenPinnedInput]::CaptureHeldSidebar($featureOwner,$featurePid,$island,$area,$latched.ghost,$latched.generation)
                    try{
                        $ghost=@([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid))
                        Feature-Require ((& $pure) -and (Feature-JsonEqual @([AvenPinnedInput]::ProbeGuiState($featureOwner)) @($queue)) -and
                            $ghost.Count -eq 2 -and $ghost[0] -eq $latched.ghost.ToInt64() -and $ghost[1] -eq $latched.generation -and
                            [AvenPinnedInput]::HeldReorderPoint($point[0],$point[1])) 'The exact held scene changed during capture.'
                        $image.Save($file,[Drawing.Imaging.ImageFormat]::Png)
                        $sample.held_captures.Add(@{artifact=[IO.Path]::GetFileName($file);sha256=(Get-FileHash $file).Hash;
                            area=$area.ToString();point=$point;ghost=$latched.ghost.ToInt64();generation=$latched.generation;focus=$queue[3];capture=$queue[4]})
                    }finally{$image.Dispose()}
                }
            }
            if($ExpectUnloadedB){Feature-Require (@((RJ-State).sources|Where-Object{$_.role -ceq 'row-join-b'}).Count -eq 0) 'The restored target loaded before the commit release.'}
            $sample.held_digest=Saved-Workspace -Digest;$sample.held_write=[IO.File]::GetLastWriteTimeUtc($workspace).ToString('o')
            $sample.native=@{ghost=$latched.ghost.ToInt64();generation=$latched.generation;focus=$latched.focus.ToInt64();capture=$latched.capture.ToInt64()}
            if($Mode -ceq 'escape'){
                [AvenPinnedInput]::PressEscape($featureOwner,$featurePid,$latched.focus)
                Wait-For 'Escape retires the exact row preview before release' {@([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid)).Count -eq 0}|Out-Null
            }
            $sample.release_utc=[DateTime]::UtcNow.ToString('o')
            [AvenPinnedInput]::ReleaseOwnedDrag()
        }finally{[AvenPinnedInput]::ReleaseOwnedDrag()}
        Wait-For 'the original row source restores accessibility with no capture or ghost' {
            $queue=[AvenPinnedInput]::ProbeGuiState($featureOwner)
            $queue.Count -eq 7 -and $queue[4] -eq 0 -and @([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid)).Count -eq 0
        }|Out-Null
        if($Mode -cin @('self','equivalent','escape','outside','full')){
            $quiet=[Diagnostics.Stopwatch]::StartNew()
            Wait-For 'canceled or refused row drop remains unchanged after the native release' {
                Feature-Require ((Saved-Workspace -Digest) -ceq $digest -and [IO.File]::GetLastWriteTimeUtc($workspace).ToString('o') -ceq $write -and
                    (Feature-JsonEqual @((RJ-State).sources) $requests) -and (RJ-Live) -and
                    ($sourceRow.GetRuntimeId()-join ',') -ceq $sourceID -and $sourceRow.Current.IsControlElement -and $sourceRow.Current.IsContentElement) 'A refused/canceled/no-op row drop changed saved/live state or source accessibility.'
                $quiet.ElapsedMilliseconds -ge 500
            }|Out-Null
            $join.checks.Add($Label+'-no-save-no-load-same-live-state')
        }
        if($Label -ceq 'escape-valid-join'){
            $queue=[AvenPinnedInput]::ProbeGuiState($featureOwner)
            Feature-Require ((& $pure) -and $queue.Count -eq 7 -and $queue[4] -eq 0) 'The restored cancellation scene changed.'
            $file=Join-Path $run 'sidebar-row-join-escape-restored.png'
            Feature-Require (!(Test-Path -LiteralPath $file)) 'The restored capture path already exists.'
            $image=[AvenPinnedInput]::CaptureSidebar($featureOwner,$featurePid,$island,$area)
            try{
                Feature-Require ((& $pure) -and (Feature-JsonEqual @([AvenPinnedInput]::ProbeGuiState($featureOwner)) @($queue)) -and
                    @([AvenPinnedInput]::SidebarDragGhost($featureOwner,$featurePid)).Count -eq 0) 'The restored cancellation scene changed during capture.'
                $image.Save($file,[Drawing.Imaging.ImageFormat]::Png)
                $sample.restored_capture=@{artifact=[IO.Path]::GetFileName($file);sha256=(Get-FileHash $file).Hash;area=$area.ToString();focus=$queue[3];capture=$queue[4]}
            }finally{$image.Dispose()}
        }
        $sample.after_digest=Saved-Workspace -Digest
    }
    function RJ-AssertGroup([string[]]$Keys,[string]$Moving) {
        $ids=@($Keys|ForEach-Object{$seed.tabs.$_.id})
        $layout=if($Keys.Count -eq 2){'sideBySide'}elseif($Keys.Count -eq 3){'columns'}else{'grid'}
        $group=Wait-For 'the exact committed Sidebar Split membership and selected source' {
            $space=RJ-Space;$matchedItems=@($space.splits|Where-Object{Feature-JsonEqual @($_.tabIDs) $ids})
            if($matchedItems.Count -eq 1 -and $matchedItems[0].layout -ceq $layout -and $space.selectedTabID -ceq $seed.tabs.$Moving.id){$matchedItems[0]}
        }
        $boxes=[Collections.Generic.List[object]]::new();$rowRight=[double]::NegativeInfinity
        foreach($key in $Keys){
            $page=Wait-For 'the original committed document in its actual pane slot' {RJ-Page $key}
            if($pages.ContainsKey($key)){Feature-Require ($page.token -ceq $pages[$key].token -and $page.id -ceq $pages[$key].id -and $page.renderer -eq $pages[$key].renderer) 'A commit replaced an original document/Edit/renderer.'}
            $bounds=$page.field.Current.BoundingRectangle;$row=(RJ-Row $key).Current.BoundingRectangle
            Feature-Require ($row.Left -ge $rowRight) 'Saved pane order differs from Sidebar segment order.'
            $boxes.Add($bounds);$rowRight=$row.Right
        }
        if($Keys.Count -lt 4){
            for($index=1;$index -lt $boxes.Count;$index++){Feature-Require ($boxes[$index-1].Right -le $boxes[$index].Left) 'Saved pane order differs from the automatic column layout.'}
        }else{
            Feature-Require ($boxes[0].Right -le $boxes[1].Left -and $boxes[2].Right -le $boxes[3].Left -and
                $boxes[0].Bottom -le $boxes[2].Top -and $boxes[1].Bottom -le $boxes[3].Top -and
                [Math]::Max($boxes[0].Left,$boxes[2].Left) -lt [Math]::Min($boxes[0].Right,$boxes[2].Right) -and
                [Math]::Max($boxes[1].Left,$boxes[3].Left) -lt [Math]::Min($boxes[1].Right,$boxes[3].Right)) 'Saved order differs from the actual row-major two-by-two grid slots.'
        }
        Feature-Require (RJ-Live) 'A committed join changed trusted draft/history/profile state.'
        $movingPage=$pages[$Moving]
        $focus=Wait-For 'automatic native and accessible focus in the retained incoming page' {
            $f=Feature-Focus
            if($f -and $f.front -eq $featureOwner -and $f.id -ceq $movingPage.id -and
                ($f.native -eq $movingPage.renderer -or [AvenPinnedInput]::IsChild($movingPage.renderer,$f.native))){$f}
        }
        $null=[AvenPinnedInput]::TypeOwnedText($featureOwner,$featurePid,$focus.native,'x',[Func[bool]]{
            $current=Feature-Focus
            (RJ-Identity) -and $current -and $current.native -eq $focus.native -and $current.id -ceq $movingPage.id
        })
        Wait-For 'trusted text reaches the original incoming page without focus repair' {(RJ-Read $movingPage.trusted_node) -ceq ($movingPage.value+'x')}|Out-Null
        Feature-Key Backspace $movingPage.id
        Wait-For 'the exact incoming draft and history restore after its focus pulse' {RJ-Live}|Out-Null
        RJ-Settle
        Feature-Require ((RJ-Space).selectedTabID -ceq $seed.tabs.$Moving.id) 'The committed join lost its incoming selection after settling.'
        $join.checks.Add('join-'+($Keys -join '-')+'-model-row-page-order-live-state-native-AX-focus')
        $group
    }

    RJ-Warm 'a'
    $menu=(Feature-One 'Aven Menu' $featureButton).Current.BoundingRectangle
    $island=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,[int]($menu.Left+$menu.Width/2),[int]($menu.Top+$menu.Height/2))
    Feature-Require ($island -ne [IntPtr]::Zero) 'The exact main Sidebar island is required.'
    $dpi=[AvenPinnedInput]::GetDpiForWindow($featureOwner)
    $unloaded=@((RJ-State).sources|Where-Object{$_.role -ceq 'row-join-b'}).Count -eq 0
    $join.initial_target_unloaded=$unloaded
    if(!$unloaded){RJ-Warm 'b';Feature-Click (RJ-Row 'a');$join.pending.Add('restored-unloaded target was already loaded by ordinary restoration')}
    RJ-Drag -Label 'standalone-left' -Source 'a' -Target 'b' -Mode 'join' -Slot 0 -ExpectUnloadedB:$unloaded
    $first=RJ-AssertGroup @('a','b') 'a'
    Feature-Require (@((RJ-State).sources|Where-Object{$_.role -ceq 'row-join-b'}).Count -eq 1) 'The first joined target must have exactly one initial request.'
    if(!$pages.ContainsKey('b')){RJ-Warm 'b'}
    foreach($key in 'c','d','e','f','g','h','i','j'){RJ-Warm $key}
    $baseline=Saved-Workspace;$requests=@((RJ-State).sources)
    Feature-Require ($requests.Count -eq 10 -and @($requests.role|Sort-Object -Unique).Count -eq 10) 'Exactly ten independent fixture documents must be loaded once.'
    $originalOrder=@((RJ-Space).tabs.id)
    function RJ-ReorderAroundSplit([string]$Label,[string]$Mode) {
        $before=RJ-Space;$anchor=@($before.splits|Where-Object{$_.id -ceq $first.id})[0].anchor
        Feature-Require ($anchor -ceq $seed.tabs.b.id -and $anchor -cne $seed.tabs.a.id) 'The physical reorder must target the real non-pane0 group anchor.'
        $expected=[Collections.Generic.List[string]]::new()
        foreach($id in $before.tabs.id){if($id -cne $seed.tabs.i.id){$expected.Add($id)}}
        $index=$expected.IndexOf($anchor);Feature-Require ($index -ge 0) 'The real Split root anchor is absent.'
        if($Mode -ceq 'after'){$index++};$expected.Insert($index,$seed.tabs.i.id)
        RJ-Drag -Label $Label -Source 'i' -Target 'a' -Mode $Mode
        Wait-For 'ordinary edge reorder targets the real Split anchor and preserves selection' {
            $space=RJ-Space
            (Feature-JsonEqual @($space.tabs.id) @($expected.ToArray())) -and $space.selectedTabID -ceq $before.selectedTabID -and
                (Feature-JsonEqual @($space.splits) @($before.splits)) -and (RJ-Live)
        }|Out-Null
        $row=(RJ-Row 'i').Current.BoundingRectangle;$root=(RJ-Target 'a').bounds
        Feature-Require ($(if($Mode -ceq 'after'){$row.Top -ge $root.Bottom}else{$row.Bottom -le $root.Top})) 'Rendered row order disagrees with the real Split root reorder.'
        $join.checks.Add($Label+'-non-pane0-anchor-exact-order-selection-preserved')
    }
    RJ-ReorderAroundSplit 'split-root-bottom' 'after'
    RJ-ReorderAroundSplit 'split-root-top' 'before'
    RJ-Drag -Label 'ordinary-loose-restore' -Source 'i' -Target 'j' -Mode 'before'
    Wait-For 'ordinary reorder restores the original exact tab order' {Feature-JsonEqual @((RJ-Space).tabs.id) $originalOrder}|Out-Null
    RJ-Drag -Label 'adjacent-equivalent-noop' -Source 'i' -Target 'j' -Mode 'equivalent'
    RJ-Drag -Label 'self-noop' -Source 'j' -Target 'j' -Mode 'self'
    RJ-Drag -Label 'escape-valid-join' -Source 'i' -Target 'j' -Mode 'escape' -Slot 0
    RJ-Drag -Label 'outside-drop-rail' -Source 'i' -Target 'j' -Mode 'outside'
    RJ-Drag -Label 'standalone-right' -Source 'c' -Target 'd' -Mode 'join' -Slot 1
    $second=RJ-AssertGroup @('d','c') 'c'
    RJ-Drag -Label 'two-pane-middle' -Source 'e' -Target 'a' -Mode 'join' -Slot 1
    $grownFirst=RJ-AssertGroup @('a','e','b') 'e'
    Feature-Require ($grownFirst.id -ceq $first.id -and $grownFirst.anchor -ceq $first.anchor) 'Insertion replaced the original group identity or anchor.'
    RJ-Drag -Label 'two-pane-before' -Source 'f' -Target 'd' -Mode 'join' -Slot 0
    $grownSecond=RJ-AssertGroup @('f','d','c') 'f'
    Feature-Require ($grownSecond.id -ceq $second.id -and $grownSecond.anchor -ceq $second.anchor) 'Insertion replaced the second group identity or anchor.'
    RJ-Drag -Label 'three-pane-after-to-four' -Source 'g' -Target 'a' -Mode 'join' -Slot 3
    $four=RJ-AssertGroup @('a','e','b','g') 'g'
    Feature-Require ($four.id -ceq $first.id -and $four.anchor -ceq $first.anchor) 'The four-pane result replaced the original group.'
    RJ-Drag -Label 'full-four-refusal' -Source 'j' -Target 'a' -Mode 'full' -Slot 2
    RJ-Drag -Label 'three-pane-middle-to-four' -Source 'h' -Target 'd' -Mode 'join' -Slot 2
    $last=RJ-AssertGroup @('f','d','h','c') 'h'
    Feature-Require ($last.id -ceq $second.id -and $last.anchor -ceq $second.anchor) 'The second four-pane result replaced its original group.'
    Feature-Require (Feature-JsonEqual @((RJ-State).sources) $requests) 'A committed join loaded or cloned a page.'
    Feature-Capture 'sidebar-row-join-active-four-pane'
    $after=Saved-Workspace
    Feature-Require (Feature-JsonEqual @($baseline.spaces.tabs.id|Sort-Object) @($after.spaces.tabs.id|Sort-Object)) 'Row joins copied or removed saved tabs.'
    foreach($space in $baseline.spaces){if($space.id -cne $spaceID){Feature-Require (Feature-JsonEqual $space @($after.spaces|Where-Object{$_.id -ceq $space.id})[0]) 'A row join changed an unrelated Space.'}}
    Feature-Require (Feature-JsonEqual $baseline.regularWindowStates $after.regularWindowStates) 'The primary case changed another regular owner.'
    foreach($key in 'a','b','c','d','e','f','g','h','i','j'){
        Feature-Click (RJ-Row $key)
        $page=Wait-For 'the same original page on natural final revisit' {RJ-Page $key}
        $old=$pages[$key]
        Feature-Require ($page.id -ceq $old.id -and $page.token -ceq $old.token -and $page.renderer -eq $old.renderer -and (RJ-Live)) 'A final revisit lost a retained page, renderer, draft, history or profile.'
        Feature-Require (Feature-JsonEqual @((RJ-State).sources) $requests) 'A final revisit loaded a replacement page.'
    }
    $join.documents=@($pages.Values|ForEach-Object{@{tab=$_.tab;token=$_.token;edit=$_.id;renderer=$_.renderer.ToInt64();history=$_.document.history_state;profile=$_.profile}})
    $join.requests=$requests;$join.phase='six_primary_sidebar_joins_and_refusal_cancel_reorder_verified'
    Feature-Require ((RJ-Identity) -and [AvenPinnedInput]::IsDefaultInputDesktop() -and
        [AvenPinnedInput]::GetForegroundWindow() -eq $featureOwner -and
        [AvenPinnedInput]::ProbeGuiState($featureOwner)[4] -eq 0) 'The exact fixture is required before normal close.'
    Request-Close
    $join.unload_decisions=[Collections.Generic.List[object]]::new();$lastCancel=''
    $origin=([Uri]$script:seed.origin).GetLeftPart([UriPartial]::Authority)
    for($decision=0;$decision -lt 10 -and !$script:browser.HasExited;$decision++){
        $next=Wait-For 'normal fixture exit or the next exact synthetic unload decision' {
            $script:browser.Refresh();if($script:browser.HasExited){return [pscustomobject]@{closed=$true}}
            $front=[AvenPinnedInput]::GetForegroundWindow()
            if($front -eq $featureOwner -or [AvenPinnedInput]::Owner($front) -ne $featurePid -or
                [AvenPinnedInput]::ModalOwner($front) -ne $featureOwner -or [AvenPinnedInput]::IsWindowEnabled($featureOwner)){return}
            $root=[Windows.Automation.AutomationElement]::FromHandle($front)
            $cancel=Find-Named $root 'Cancel' $featureButton;$leave=Find-Named $root 'Leave' $featureButton
            $page=Find-Named $root ('Page: '+$origin) ([Windows.Automation.ControlType]::Text)
            if($cancel -and $leave -and $page -and $cancel.Current.ProcessId -eq $featurePid -and
                $cancel.Current.HasKeyboardFocus -and !$cancel.Current.IsOffscreen -and
                !$leave.Current.IsOffscreen -and $leave.Current.IsEnabled -and !$page.Current.IsOffscreen -and
                ($cancel.GetRuntimeId()-join ',') -cne $lastCancel){
                [pscustomobject]@{closed=$false;hwnd=$front.ToInt64();cancel=($cancel.GetRuntimeId()-join ',')}
            }
        }
        if($next.closed){break}
        Feature-UnloadDecision Leave
        $lastCancel=$next.cancel;$join.unload_decisions.Add($next)
    }
    Wait-For 'clean fixture browser exit' {$script:browser.Refresh();$script:browser.HasExited}|Out-Null
    $join.retained_exit_code=$script:retainedPinnedCaseBrowser.get_ExitCode()
    Feature-Require ($join.retained_exit_code -is [int] -and $join.retained_exit_code -eq 0) 'The retained browser did not exit with typed Int32zero.'
    $join.normal_browser_exit=$true
}
