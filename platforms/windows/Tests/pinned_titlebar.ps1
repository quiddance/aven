param([ValidateSet('light','dark')][string]$Appearance='light',
      [Parameter(Mandatory=$true)][string]$BindingPath)
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$binding=Get-Content -Raw -LiteralPath $BindingPath|ConvertFrom-Json
$ProductsSha256=$binding.products_sha256
$ExpectedUiSha256=$binding.ui_sha256
$ExpectedNativeSha256=$binding.native_sha256
$ExpectedUserPid=$binding.protected_user_pid
$ExpectedUserBirth=$binding.protected_user_birth
$FreshOutputLeaf=$binding.output_leaf+'-'+$Appearance
$CaptureHelperSha256='765A0478AEB84D572B9AE1DFA27C7C969EB34E5517C4C71826EF60F0B216EE3E'
if(!$ProductsSha256 -or !$ExpectedUiSha256 -or !$ExpectedNativeSha256 -or !$ExpectedUserPid -or !$ExpectedUserBirth -or
 $FreshOutputLeaf -cnotmatch '^[a-z][a-z0-9-]{0,110}$'){throw 'Passed installed UI/native/product/process pins remain unbound.'}
$repo='\\Mac\AvenSource'
$exe='C:\Users\nick\Aven Dev\chrome.exe'
$CaptureHelper='C:\Users\nick\aven-build\aven-window-motion-delivered\window-motion.exe'
$Python='C:\Users\nick\AppData\Local\vpython-root.0\store\cpython-mi7dcjml3vvcqgcfj26qe857pk\contents\bin\python.exe'
$main=Join-Path $repo 'platforms\windows\Tests\pinned_smoke.ps1'
$inputSource=Join-Path $repo 'platforms\windows\Tests\pinned_input.cs'
$fixtureModule=Join-Path $repo 'platforms\linux\Tests\pinned_smoke.py'
foreach($pair in @(@($main,'F2F1ADCF28E10EBCF2BE1E7F7711FAB238BFB56728FBDDC4218EE8C3352EE62B'),
 @($inputSource,'D4099D94973A1AE44639A1D8775D2A22FC3EF723BC44FE5ECA8230F5B07A9669'),
 @($fixtureModule,'7C70B08A67E23DF04C9F0A663A4F4608D4452C833CE926EBEB367C6E83FCA13F'),
 @($Python,'5F7B89A612C9B8AF1D6456CDFCD1DBE5CA630849E79AEBCED9BEE9A6694952EC'),
 @($CaptureHelper,$CaptureHelperSha256))){if((Get-FileHash -LiteralPath $pair[0]).Hash -cne $pair[1]){throw 'Existing owned helper/source changed.'}}
$productsPath=$binding.products_path
if((Get-FileHash -LiteralPath $productsPath).Hash -cne $ProductsSha256){throw 'Actual installed product descriptor changed.'}
$products=Get-Content -Raw -LiteralPath $productsPath|ConvertFrom-Json
foreach($p in $products.products.PSObject.Properties){if((Get-FileHash -LiteralPath (Join-Path (Split-Path $exe) $p.Name)).Hash -ine $p.Value.sha256){throw 'Installed product differs.'}}
foreach($pin in @(@('AvenWinUI.dll',$ExpectedUiSha256),@('chrome.dll',$ExpectedNativeSha256))){
 if((Get-FileHash -LiteralPath (Join-Path (Split-Path $exe) $pin[0])).Hash -ine $pin[1]){throw 'Passed paired UI/native identity differs.'}
}
$user=Get-Process -Id $ExpectedUserPid
if($user.MainModule.FileName -cne $exe -or $user.StartTime.ToUniversalTime().Ticks.ToString() -cne $ExpectedUserBirth){throw 'Protected user Dev identity changed.'}
Add-Type -AssemblyName @('UIAutomationClient','UIAutomationTypes','System.Windows.Forms','System.Drawing')
$titleMinimumSource=@'
    public static int[] TitleMinimumTrack(IntPtr owner, int pid) {
        RequireIdleMouse();
        Func<bool> owns = () => IsDefaultInputDesktop() && ProbeInputIdle(owner, pid) &&
            OwnsNormalPrimary(owner, pid) && GetParent(owner) == IntPtr.Zero;
        if (!owns()) throw new InvalidOperationException("Minimum query lost its exact normal owned browser.");
        IntPtr saved = UsePhysicalCoordinates();
        IntPtr buffer = IntPtr.Zero;
        try {
            buffer = Marshal.AllocHGlobal(40);
            for (int offset = 0; offset < 40; offset += 4) Marshal.WriteInt32(buffer, offset, 0);
            IntPtr result;
            if (SendMessageTimeoutW(owner, 0x0024, IntPtr.Zero, buffer, 2, 200, out result) == IntPtr.Zero || !owns())
                throw new InvalidOperationException("Exact owned WM_GETMINMAXINFO query failed.");
            int width = Marshal.ReadInt32(buffer, 24), height = Marshal.ReadInt32(buffer, 28);
            if (width <= 0 || height <= 0) throw new InvalidOperationException("Invalid minimum tracking bounds.");
            return new[] { width, height };
        } finally { if (buffer != IntPtr.Zero) Marshal.FreeHGlobal(buffer); SetThreadDpiAwarenessContext(saved); }
    }
'@
$canonicalInputSource=[IO.File]::ReadAllText($inputSource)
$anchor='    public static bool SetNormalPrimaryFrame(IntPtr owner, int pid, Rectangle frame) {'
if($canonicalInputSource.IndexOf($anchor) -lt 0 -or $canonicalInputSource.IndexOf($anchor) -ne $canonicalInputSource.LastIndexOf($anchor)){throw 'Exact existing input helper anchor changed.'}
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ($canonicalInputSource.Replace($anchor,$titleMinimumSource+[Environment]::NewLine+$anchor))
$privateNative=Join-Path $repo 'platforms\windows\Tests\pinned_private_native.cs'
if((Get-FileHash -LiteralPath $privateNative).Hash -cne 'E461E540982E14CDE6FEE95A49BDF0E43100233BDEF4B93319A5CECD6D13A162'){throw 'Existing physical-client/caption helper changed.'}
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($privateNative))
$featureSource=Join-Path $repo 'platforms\windows\Tests\pinned_features.ps1'
if((Get-FileHash -LiteralPath $featureSource).Hash -cne '71A6BD429FBBA013E1751F59F7163B932D7EA6AE27B6744D1A41580DB2360C6F'){throw 'Exact canonical feature helpers changed.'}
foreach($sourceSet in @(@($main,@('Wait-For','Stop-OwnedFixtureProcesses','Property','Find-Named','Field-Value','Fixture-State','Saved-Workspace','Placement-SeedFrame','Workspace-Placement','Move-PrimaryPlacement','Pin-PixelDigest')), @($featureSource,@('Feature-Require','Feature-Roots','Feature-Controls','Feature-One','Feature-Focus','Feature-OwnedFailureCapture','Feature-Key','Feature-Click','Feature-Button','Feature-Page','Feature-Retained','Feature-Command','Feature-Type','Feature-Navigate')))){
 $tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseFile($sourceSet[0],[ref]$tokens,[ref]$errors)
 if($errors.Count){throw ($errors.Message -join '; ')}
 foreach($name in $sourceSet[1]){
  $definitions=@($ast.FindAll({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name},$true))
  if($definitions.Count -ne 1){throw 'Exact existing function definition is missing or ambiguous.'}
  . ([scriptblock]::Create($definitions[0].Extent.Text))
 }
}
if(![AvenPinnedInput]::IsDefaultInputDesktop()){throw 'Default input desktop unavailable.'}
$lease=[Threading.Mutex]::new($false,'Local\AvenPinnedArm64FocusRelink');$owned=$false
$script:browser=$null;$fixture=$null;$temp=$null;$run=$null;$workspace=$null;$ownsRun=$false;$ownsTemp=$false;$reportRoot=$null
$script:captureEvidencePending=$false
$report=[ordered]@{status='starting';scope='Owned regular titlebar initial-normal, minimum-shown and post-command native gap drags; compact controls and frame restoration';current_route='titlebar';title_observations=[Collections.Generic.List[object]]::new();title_keyboard_order=[Collections.Generic.List[object]]::new();title_captures=[Collections.Generic.List[object]]::new()}
function Test-TitleGapDrag {
 $before=[AvenPinnedInput]::PrimaryFrame($owner,$browserPid)
 $viewportBefore=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)
 $area=[AvenPinnedInput]::WorkArea($owner)
 $expectedFrame=[Drawing.Rectangle]::new($before.X+52,$before.Y+35,$before.Width,$before.Height)
 Feature-Require (!$before.IsEmpty -and $area.Contains($expectedFrame)) 'The owned fixture needs an in-work-area path for the existing 52x35 pixel native title drag.'
 $stateBefore=Fixture-State
 $requestsBefore=@($stateBefore.requests|Where-Object {$_ -cne '/favicon.ico'})
 Feature-Require (@($stateBefore.loads.'/feature-page').Count -eq 1 -and
  $stateBefore.loads.'/feature-page'[0] -ceq $original.token) 'A single retained document is required before the native title drag.'
 $entry=[ordered]@{stage='before-native-drag';owner=$owner.ToInt64();pid=$browserPid;
  before=@($before.X,$before.Y,$before.Width,$before.Height);viewport=$original.viewport.ToInt64();
  viewport_before=@($viewportBefore.X,$viewportBefore.Y,$viewportBefore.Width,$viewportBefore.Height);
  document=$original.token;edit_id=$original.id;draft=$original.value;passed=$false}
 $report.title_drag=$entry;$dragFailure=$null
 try{
  # Verbatim imported house function: genuine press, observed native move loop,
  # four guarded pointer moves, owned release, then exact saved-frame-on-release.
  $move=Move-PrimaryPlacement $owner 2 52 35
  $after=[AvenPinnedInput]::PrimaryFrame($owner,$browserPid)
  $viewportAfter=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)
  $dx=$after.X-$before.X;$dy=$after.Y-$before.Y
  Feature-Require ($move.before.Equals($before) -and $move.after.Equals($after) -and
   $after.Size -eq $before.Size -and $dx -ge 30 -and $dy -ge 20) 'The actual native move did not translate the same outer frame.'
  Feature-Require ($viewportAfter.Size -eq $viewportBefore.Size -and
   $viewportAfter.X-$viewportBefore.X -eq $dx -and $viewportAfter.Y-$viewportBefore.Y -eq $dy) 'The same viewport did not translate with its owner without resizing.'
  $null=Feature-Retained $original
  $stateAfter=Fixture-State;$requestsAfter=@($stateAfter.requests|Where-Object {$_ -cne '/favicon.ico'})
  Feature-Require (($requestsAfter|ConvertTo-Json -Compress) -ceq ($requestsBefore|ConvertTo-Json -Compress) -and
   @($stateAfter.loads.'/feature-page').Count -eq 1 -and $stateAfter.loads.'/feature-page'[0] -ceq $original.token) 'Native title dragging navigated, requested or reloaded the retained document.'
  $null=Read-TitleSnapshot after-native-drag
  $entry.stage='native-drag-complete';$entry.native_move_loop_verified_by_house_helper=$true
  $entry.press=$move.press;$entry.after=@($after.X,$after.Y,$after.Width,$after.Height)
  $entry.delta=@($dx,$dy);$entry.viewport_after=@($viewportAfter.X,$viewportAfter.Y,$viewportAfter.Width,$viewportAfter.Height)
  $entry.saved_while_held=@($move.saved_while_held.X,$move.saved_while_held.Y,$move.saved_while_held.Width,$move.saved_while_held.Height)
  $entry.workspace_unchanged_while_held=$true;$entry.saved_frame_on_release=$true;$entry.retained_document_and_draft=$true
  $entry.unchanged_nonfavicon_requests=$true;$entry.request_count=$requestsAfter.Count;$entry.moved_controls_observed=$true
 }catch{
  $dragFailure=$_;$entry.error=[string]$_.Exception.Message
  try{$entry.failure_native_queue=@([AvenPinnedInput]::ProbeGuiState($owner));$entry.failure_foreground=[AvenPinnedInput]::GetForegroundWindow().ToInt64()}catch{$entry.failure_observation_error=[string]$_.Exception.Message}
  try{Save-TitleCapture failure}catch{$entry.failure_capture_error=[string]$_.Exception.Message}
  throw $dragFailure
 }finally{
  try{
   Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($owner,$browserPid,$before)) 'The owned pre-drag frame could not be restored.'
   $null=Wait-For 'the original owned frame after the title drag' {if(([AvenPinnedInput]::PrimaryFrame($owner,$browserPid)).Equals($before)){$true}}
   $null=Feature-Retained $original
   Feature-Require (([AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)).Equals($viewportBefore)) 'The exact pre-drag viewport was not restored.'
   $entry.original_frame_and_viewport_restored=$true
  }catch{$entry.frame_restore_error=[string]$_.Exception.Message;if(!$dragFailure){throw}}
 }
 $entry.passed=$true
}

function Read-TitleSnapshot([string]$Stage) {
 Feature-Require ([AvenPinnedInput]::TitleMinimumTrack($owner,$browserPid).Count -eq 2) 'Title measurement lost its exact foreground owner.'
 $null=Feature-Retained $original
 $client=[PrivateNative]::PhysicalClient($owner);$frame=[PrivateNative]::PhysicalFrame($owner)
 $viewport=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)
 $dpi=[AvenPinnedInput]::GetDpiForWindow($owner);$scale=$dpi/96.0
 Feature-Require (!$client.IsEmpty -and !$frame.IsEmpty -and $viewport.Top -gt $client.Top) 'The exact browser has no measured client header.'
 $root=[Windows.Automation.AutomationElement]::FromHandle($owner)
 $buttons=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton))|Where-Object {
  $_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty -and
  $_.Current.BoundingRectangle.Top -ge $client.Top-1 -and $_.Current.BoundingRectangle.Bottom -le $viewport.Top+1
 })
 $roles=[ordered]@{}
 foreach($role in @('Aven Menu','Back','Forward','Minimize','Maximize','Close')){
  $matches=@($buttons|Where-Object {$_.Current.Name -ceq $role});Feature-Require ($matches.Count -eq 1) ('One visible title control required: '+$role);$roles[$role]=$matches[0]
 }
 $toggle=@($buttons|Where-Object {$_.Current.Name -in @('Hide Sidebar','Show Sidebar','Toggle Sidebar (Ctrl+S)')})
 $reload=@($buttons|Where-Object {$_.Current.Name -in @('Reload','Stop Loading')})
 $address=@($buttons|Where-Object {$_.Current.HelpText -in @('Open Location (Ctrl+L)','Connection is not secure')})
 $actions=@($buttons|Where-Object {$_.Current.Name -ceq 'Page Actions'})
 $copy=@($buttons|Where-Object {$_.Current.Name -ceq 'Copy Link'})
 Feature-Require ($toggle.Count -eq 1 -and $reload.Count -eq 1 -and $address.Count -eq 1 -and
  $actions.Count -eq $(if($privateMode){0}else{1}) -and $copy.Count -eq $(if($privateMode){0}else{1})) 'Title navigation/address/Page Actions roles are ambiguous or missing.'
 $roles.Sidebar=$toggle[0];$roles.Reload=$reload[0];$roles.Address=$address[0]
 if($copy.Count){$roles.CopyLink=$copy[0]}
 if($actions.Count){$roles.PageActions=$actions[0]}
 $rows=@(foreach($role in $roles.Keys){
  $node=$roles[$role];$b=$node.Current.BoundingRectangle
  Feature-Require ($b.Width -gt 0 -and $b.Height -gt 0 -and $b.Left -ge $client.Left-1 -and $b.Right -le $client.Right+1 -and
   $b.Top -ge $client.Top-1 -and $b.Bottom -le $viewport.Top+1) ('Title control clips the measured client/header: '+$role)
  $x=[int][Math]::Floor($b.Left+$b.Width/2);$y=[int][Math]::Floor($b.Top+$b.Height/2)
  $foregroundBefore=[AvenPinnedInput]::GetForegroundWindow()
  $raw=[AvenPinnedInput]::PhysicalHitWindow($x,$y);$hit=[PrivateNative]::ReadRootHit($owner,$x,$y)
  $foregroundAfter=[AvenPinnedInput]::GetForegroundWindow()
  $probe=[ordered]@{stage=$Stage;role=$role;owner=$owner.ToInt64();pid=$browserPid;dpi=$dpi;
   qpc_ticks=[Diagnostics.Stopwatch]::GetTimestamp();qpc_frequency=[Diagnostics.Stopwatch]::Frequency;
   frame=@($frame.X,$frame.Y,$frame.Width,$frame.Height);client=@($client.X,$client.Y,$client.Width,$client.Height);
   viewport=@($viewport.X,$viewport.Y,$viewport.Width,$viewport.Height);control=@($b.X,$b.Y,$b.Width,$b.Height);
   x=$x;y=$y;raw_hwnd=$raw.ToInt64();raw_class=[AvenPinnedInput]::ClassName($raw);
   raw_root=[AvenPinnedInput]::GetAncestor($raw,2).ToInt64();raw_pid=[AvenPinnedInput]::Owner($raw);
   foreground_before_hwnd=$foregroundBefore.ToInt64();foreground_before_pid=[AvenPinnedInput]::Owner($foregroundBefore);
   foreground_after_hwnd=$foregroundAfter.ToInt64();foreground_after_pid=[AvenPinnedInput]::Owner($foregroundAfter);
   actual_root_hit=$hit;assertion='exact_owned_point';failed_assertion=$null}
  $report.title_hit_probe=$probe
  Feature-Require ([AvenPinnedInput]::Owner($raw) -eq $browserPid -and [AvenPinnedInput]::GetAncestor($raw,2) -eq $owner) ('Title point is not owned: '+$role)
  if($role -in @('Minimize','Maximize','Close')){
   $probe.assertion='native_caption_hit'
   $expected=@{Minimize=8;Maximize=9;Close=20}[$role];Feature-Require ($hit -eq $expected) ('Native caption hit differs: '+$role)
  }else{
   # FromPoint may expose the bridge; canonical island ownership and physical commands are checked separately.
   $probe.assertion='owned_WinUI_site_geometry'
   $point=[Windows.Automation.AutomationElement]::FromPoint([Windows.Point]::new($x,$y))
   $expectedId=$node.GetRuntimeId()-join ',';$mapped=$false;$depth=0
   $probe.point_id=if($point){$point.GetRuntimeId()-join ','}else{$null}
   $probe.point_pid=if($point){$point.Current.ProcessId}else{$null};$probe.expected_id=$expectedId
   for(;$point -and $depth -le 8;++$depth){
    if($point.Current.ProcessId -ne $browserPid){break}
    if(($point.GetRuntimeId()-join ',') -ceq $expectedId){$mapped=$true;break}
    $point=[Windows.Automation.TreeWalker]::ControlViewWalker.GetParent($point)
   }
   $probe.control_view_depth=$depth;$probe.same_control_target=$mapped
   $site=[AvenPinnedInput]::IslandHit($owner,$browserPid,$x,$y);$probe.owned_island=$site.ToInt64()
   Feature-Require ($probe.raw_class -ceq 'Microsoft.UI.Content.DesktopChildSiteBridge' -and $site -eq $raw -and
    $probe.foreground_before_hwnd -eq $owner.ToInt64() -and $probe.foreground_after_hwnd -eq $owner.ToInt64() -and
    [AvenPinnedInput]::GetForegroundWindow() -eq $owner -and [AvenPinnedInput]::PhysicalHitWindow($x,$y) -eq $raw -and
    $node.Current.BoundingRectangle.Equals($b)) ('Aven control geometry does not belong to its exact owned WinUI site: '+$role)
   $probe.assertion='compact_control_height'
   Feature-Require ([Math]::Abs($b.Height-28*$scale) -le 1) ('Title control lost its compact height: '+$role)
  }
  $probe.assertion='passed'
  [ordered]@{role=$role;name=$node.Current.Name;runtime_id=($node.GetRuntimeId()-join ',');enabled=$node.Current.IsEnabled;
   x=$b.X;y=$b.Y;width=$b.Width;height=$b.Height;raw_hwnd=$raw.ToInt64();raw_class=[AvenPinnedInput]::ClassName($raw);root_hit=$hit;
   control_target=if($role -in @('Minimize','Maximize','Close')){$null}else{[ordered]@{point_id=$probe.point_id;expected_id=$probe.expected_id;control_view_depth=$probe.control_view_depth;matched=$probe.same_control_target;point_mapping_diagnostic_only=$true;owned_island=$probe.owned_island}}}
 })
 for($i=0;$i -lt $rows.Count;++$i){for($j=$i+1;$j -lt $rows.Count;++$j){
  $a=$rows[$i];$b=$rows[$j]
  Feature-Require ([Math]::Min($a.x+$a.width,$b.x+$b.width)-[Math]::Max($a.x,$b.x) -le 1 -or
   [Math]::Min($a.y+$a.height,$b.y+$b.height)-[Math]::Max($a.y,$b.y) -le 1) 'Visible title controls overlap.'
 }}
 $reloadBounds=$roles.Reload.Current.BoundingRectangle;$addressBounds=$roles.Address.Current.BoundingRectangle
 $gap=$addressBounds.Left-$reloadBounds.Right
 $firstBounds=if($copy.Count){$roles.CopyLink.Current.BoundingRectangle}else{$addressBounds}
 Feature-Require ($firstBounds.Left-$reloadBounds.Right -ge 12*$scale-1 -and $addressBounds.Width -ge 160*$scale-1 -and $addressBounds.Width -le 240*$scale+1) 'Navigation spacing or compact address width is invalid.'
 if($copy.Count){Feature-Require ([Math]::Abs($addressBounds.Left-$firstBounds.Right-4*$scale) -le 1) 'Copy must immediately precede the address field.'}
 Feature-Require (([PrivateNative]::PhysicalFrame($owner)).Equals($frame) -and
  ([AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)).Equals($viewport)) 'Window geometry changed during the finite title observation.'
 $report.title_observations.Add([ordered]@{stage=$Stage;private=$privateMode;owner=$owner.ToInt64();dpi=$dpi;
  outer=@($frame.X,$frame.Y,$frame.Width,$frame.Height);client=@($client.X,$client.Y,$client.Width,$client.Height);
  title_plus_status_height_pixels=$viewport.Top-$client.Top;nav_address_gap_pixels=$gap;controls=$rows;caption_reserve_basis='actual native caption button rectangles/hit codes; no inferred screenshot dimensions';passed=$true})
 [pscustomobject]@{roles=$roles;frame=$frame;client=$client}
}

function Test-RootAcceleratorTooltips {
 Feature-Require (!$privateMode -and [AvenPinnedInput]::GetForegroundWindow() -eq $owner) 'Tooltip regression needs its foreground regular fixture.'
 $null=Feature-Retained $original
 $client=[PrivateNative]::PhysicalClient($owner)
 $viewport=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)
 $scale=[AvenPinnedInput]::GetDpiForWindow($owner)/96.0
 $left=$viewport.Left-$client.Left;$right=$client.Right-$viewport.Right
 Feature-Require ([Math]::Max($left,$right) -gt 40*$scale -and $viewport.Height -gt 160*$scale) 'Tooltip fixture needs a shown sidebar and page.'
 $sidebarX=if($left -gt $right){($client.Left+$viewport.Left)/2}else{($viewport.Right+$client.Right)/2}
 $points=@(
  [pscustomobject]@{role='empty-sidebar';x=[int]$sidebarX;y=[int]($viewport.Top+$viewport.Height*0.65)},
  [pscustomobject]@{role='inert-page';x=[int]($viewport.Right-32*$scale);y=[int]($viewport.Bottom-32*$scale)})
 $visibleTooltips={
  $seen=@{}
  foreach($hwnd in [AvenPinnedInput]::NormalOwnedWindows($browserPid)){
   if(![AvenPinnedInput]::IsWindowVisible($hwnd)){continue}
   $surface=[Windows.Automation.AutomationElement]::FromHandle($hwnd)
   $query=Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) ([Windows.Automation.ControlType]::ToolTip)
   foreach($tip in $surface.FindAll([Windows.Automation.TreeScope]::Subtree,$query)){
    $id=$tip.GetRuntimeId()-join ','
    if($tip.Current.ProcessId -eq $browserPid -and !$tip.Current.IsOffscreen -and !$tip.Current.BoundingRectangle.IsEmpty -and !$seen.ContainsKey($id)){
     $seen[$id]=$true;$tip
    }
   }
  }
 }
 $checks=[Collections.Generic.List[object]]::new()
 foreach($point in $points){
  if($point.role -ceq 'inert-page'){
   Feature-Require ([AvenPinnedInput]::PageHit($owner,$browserPid,$point.x,$point.y) -eq $original.viewport) 'Inert hover point lost its exact page.'
  }else{
   Feature-Require ([AvenPinnedInput]::IslandHit($owner,$browserPid,$point.x,$point.y) -ne [IntPtr]::Zero) 'Empty sidebar hover point lost its WinUI site.'
  }
  [AvenPinnedInput]::MoveOwnedPointer($owner,$browserPid,$point.x,$point.y,$false)
  $clock=[Diagnostics.Stopwatch]::StartNew();$samples=0
  do{
   Start-Sleep -Milliseconds 100
   Feature-Require ([AvenPinnedInput]::GetForegroundWindow() -eq $owner) 'Tooltip dwell lost its foreground owner.'
   $tips=@(& $visibleTooltips);$samples++
   Feature-Require ($tips.Count -eq 0) ('Unused '+$point.role+' displayed a tooltip: '+(($tips|ForEach-Object {$_.Current.Name}) -join ', '))
  }while($clock.ElapsedMilliseconds -lt 2200)
  $checks.Add([ordered]@{role=$point.role;x=$point.x;y=$point.y;dwell_ms=$clock.ElapsedMilliseconds;samples=$samples;tooltips=0})
 }
 $hint=Feature-One 'Aven Menu' $featureButton
 Feature-Require ([bool]$hint) 'Preserved intentional Aven Menu hint needs its button.'
 $bounds=$hint.Current.BoundingRectangle
 [AvenPinnedInput]::MoveOwnedPointer($owner,$browserPid,[int]($bounds.Left+$bounds.Width/2),[int]($bounds.Top+$bounds.Height/2),$false)
 $null=Wait-For 'preserved explicit Aven Menu tooltip' {@(& $visibleTooltips|Where-Object {$_.Current.Name -ceq 'Aven Menu'})}
 [AvenPinnedInput]::MoveOwnedPointer($owner,$browserPid,$points[1].x,$points[1].y,$false)
 $null=Wait-For 'explicit tooltip retires away from its button' {if(@(& $visibleTooltips).Count -eq 0){$true}}
 Feature-Click $original.field $original.viewport
 Feature-Key ControlT $original.id
 $command=Feature-Command
 Feature-Require ((Field-Value $command) -ceq '') 'Ctrl+T did not open a blank command field.'
 Feature-Key Escape ($command.GetRuntimeId()-join ',')
 $null=Feature-Retained $original
 $null=Wait-For 'Ctrl+T dismissal returns focus to the retained page' {$focus=Feature-Focus;if($focus -and $focus.id -ceq $original.id){$focus}}
 $report.accelerator_tooltips=[ordered]@{dwells=@($checks);explicit_hint='Aven Menu';ctrl_t_blank=$true;escape_retained_page=$true;passed=$true}
}

function Test-TitleCommands {
 Feature-Click $original.field $original.viewport
 $null=Wait-For 'the original document field owns focus before title commands' {$focus=Feature-Focus;if($focus -and $focus.id -ceq $original.id){$focus}}
 $snapshot=Read-TitleSnapshot command-entry
 Feature-Click $snapshot.roles.Address
 $field=Feature-Command;$id=$field.GetRuntimeId()-join ','
 Feature-Key Escape $id
 $null=Feature-Retained $original
 $null=Wait-For 'same retained page receives address-dismissal focus' {$focus=Feature-Focus;if($focus -and $focus.id -ceq $original.id){$focus}}
 Feature-Button 'Aven Menu'
 $null=Wait-For 'actual owned Aven menu' {Feature-One 'New Tab' $featureMenuItem}
 Feature-Key Escape
 $null=Wait-For 'Aven menu retires without replacing the page' {if(!(Feature-One 'New Tab' $featureMenuItem)){$true}}
 $null=Feature-Retained $original
 $menuId=$snapshot.roles['Aven Menu'].GetRuntimeId()-join ','
 $focus=Wait-For 'Aven menu dismissal restores its actual invoker focus' {$focus=Feature-Focus;if($focus -and $focus.id -ceq $menuId){$focus}}
 $order=[Collections.Generic.List[string]]::new();$order.Add('Aven Menu')
 foreach($role in @('Sidebar','Back','Forward','Reload','Address','PageActions')){
  if(!$snapshot.roles.Contains($role) -or !$snapshot.roles[$role].Current.IsEnabled){continue}
  $expectedId=$snapshot.roles[$role].GetRuntimeId()-join ','
  [AvenPinnedInput]::PressTab($focus.front,$browserPid,$focus.native,$false)
  $focus=Wait-For ('guarded Tab reaches title '+$role) {$current=Feature-Focus;if($current -and $current.id -ceq $expectedId){$current}}
  $order.Add($role)
 }
 $report.title_keyboard_order.Add(@($order))
}

function Save-TitleCapture([ValidateSet('minimum','middle','wide','failure')][string]$Stage) {
 $null=[AvenPinnedInput]::TitleMinimumTrack($owner,$browserPid)
 $frame=[PrivateNative]::PhysicalFrame($owner);$viewport=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)
 $binary=Get-Item -LiteralPath $CaptureHelper -Force
 Feature-Require (!$binary.PSIsContainer -and !$binary.LinkType -and !($binary.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
  (Get-FileHash -LiteralPath $CaptureHelper).Hash -ceq $CaptureHelperSha256) 'Exact existing WGC capture helper changed.'
 $bmp=Join-Path $temp ('title-'+$Stage+'.bmp');$png=Join-Path $run ('title-'+$Stage+'.png')
 Feature-Require (!(Test-Path -LiteralPath $bmp) -and !(Test-Path -LiteralPath $png)) 'Title capture output must be fresh.'
 $entry=[ordered]@{stage=$Stage;owner=$owner.ToInt64();pid=$browserPid;mode='existing765A argc5 owned window nonmotion';helper_exit=$null;helper_terminal=$false;passed=$false}
 $report.title_captures.Add($entry)
 $arguments='{0} {1} "{2}" "{3}"' -f $owner.ToInt64(),$browserPid,$exe,$bmp
 $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,$arguments);$start.UseShellExecute=$false;$start.CreateNoWindow=$true
 $capture=[Diagnostics.Process]::Start($start);$script:captureEvidencePending=$true
 try{
  Feature-Require ($capture.WaitForExit(10000)) 'Owned title capture did not terminate within the existing bound.'
  $entry.helper_exit=$capture.ExitCode;$entry.helper_terminal=$true
  Feature-Require ($capture.ExitCode -eq 0) 'Owned title capture failed.'
 }finally{if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)};$capture.Dispose()}
 $null=[AvenPinnedInput]::TitleMinimumTrack($owner,$browserPid)
 Feature-Require (([PrivateNative]::PhysicalFrame($owner)).Equals($frame) -and
  ([AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)).Equals($viewport)) 'Owned title frame or viewport changed during capture.'
 $visual=Get-Item -LiteralPath $bmp -Force
 Feature-Require (!$visual.PSIsContainer -and !$visual.LinkType -and !($visual.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
  $visual.Length -gt 0 -and $visual.Length -le 268435456) 'Owned title bitmap is not a bounded plain file.'
 $entry.bmp_sha256=(Get-FileHash -LiteralPath $bmp).Hash
 $image=[Drawing.Bitmap]::new($bmp)
 try{
  $digest=Pin-PixelDigest $image;$width=$image.Width;$height=$image.Height
  $stream=[IO.File]::Open($png,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
  try{$image.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}
 }finally{$image.Dispose()}
 $converted=[Drawing.Bitmap]::new($png)
 try{Feature-Require ($converted.Width -eq $width -and $converted.Height -eq $height -and
  (Pin-PixelDigest $converted) -ceq $digest) 'Lossless title PNG differs from the owned bitmap.'}finally{$converted.Dispose()}
 $entry.png='title-'+$Stage+'.png';$entry.png_sha256=(Get-FileHash -LiteralPath $png).Hash;$entry.argb32_sha256=$digest
 $entry.width=$width;$entry.height=$height;$entry.exact_frame_before_after=$true;$entry.passed=$true
 Remove-Item -LiteralPath $bmp -Force;$script:captureEvidencePending=$false
}

try{
 try{$owned=$lease.WaitOne(0)}catch [Threading.AbandonedMutexException]{$lease.ReleaseMutex();throw 'Abandoned native lease.'};if(!$owned){throw 'Native lease busy.'}
 $run=Join-Path '\\Mac\AvenTestResults' $FreshOutputLeaf;if(Test-Path -LiteralPath $run){throw 'Fresh task output required; no retry.'}
 $null=New-Item -ItemType Directory -Path $run;$ownsRun=$true;$reportRoot=$run
 $temp=Join-Path ([IO.Path]::GetTempPath()) ('aven-drawer-'+[Guid]::NewGuid().ToString('N'));$null=New-Item -ItemType Directory -Path $temp;$ownsTemp=$true
 $data=Join-Path $temp 'browser';$null=New-Item -ItemType Directory -Path $data;$workspace=Join-Path $data 'Default\Workspace.json'
 $caseServer=Join-Path $repo 'platforms\windows\Tests\pinned_library_fixture.py'
 $childFixture=Join-Path $repo 'platforms\windows\Tests\pinned_child_fixture.py'
 foreach($pin in @(@($caseServer,'D2C1215CFE1BB4BE06C31FEABE64D90F1F34489E8F2303B097618CCF111A634C'),@($childFixture,'19D3B563EC75DD12A1E7FEE41BFF849A444287B889D1F1E22C7E5F6E5F43F06D'))){if((Get-FileHash -LiteralPath $pin[0]).Hash -cne $pin[1]){throw 'Canonical Library fixture changed.'}}
 $seedCode=@'
import importlib.util,json,sys
from pathlib import Path
source,module,root,dock=sys.argv[1:];spec=importlib.util.spec_from_file_location('aven_library',source);library=importlib.util.module_from_spec(spec);spec.loader.exec_module(library)
original_load=library.load
def input_page(token):
 return r'''<!doctype html><meta charset=utf-8><title>Drawer return page</title>
<style>html,body{background:#fff;color:#111;color-scheme:light}body{min-height:500vh}section{position:sticky;top:8px;left:8px;background:#fff}input{width:140px}</style>
<section><p>Feature document TOKEN</p><label>Feature draft<input id=draft aria-label="Feature draft" value=""></label>
<button id=probe>Feature physical click</button>
<label>Feature trusted input<input aria-label="Feature trusted input" readonly tabindex=-1></label>
<label>Feature trusted pointer count<input id=pointers aria-label="Feature trusted pointer count" value=0 readonly tabindex=-1></label>
<label>Feature scroll offset<input id=offset aria-label="Feature scroll offset" value=0 readonly tabindex=-1></label></section>
<script>const token='TOKEN',pointers=document.querySelector('#pointers'),offset=document.querySelector('#offset');
document.querySelector('#probe').addEventListener('click',e=>{if(e.isTrusted)pointers.value=String(Number(pointers.value)+1)});
addEventListener('scroll',()=>{offset.value=String(Math.round(scrollY))});</script>'''.replace('TOKEN',token)

def load(path,name):
 helper=original_load(path,name)
 if name=='aven_child_fixture':
  helper.feature_page=input_page
 return helper
library.load=load;library.run(Path(module),Path(root),dock)
'@
 $seedPath=Join-Path $temp 'seed.py';[IO.File]::WriteAllText($seedPath,$seedCode)
 $dock=if($Appearance -ceq 'light'){'left'}else{'right'}
 $fixture=Start-Process -FilePath $Python -ArgumentList @('-I','-B',('"'+$seedPath+'"'),('"'+$caseServer+'"'),('"'+$fixtureModule+'"'),('"'+$temp+'"'),$dock) -WorkingDirectory $temp -PassThru -RedirectStandardOutput (Join-Path $temp 'fixture.stdout.txt') -RedirectStandardError (Join-Path $temp 'fixture.stderr.txt');$null=$fixture.get_Handle()
 $script:seed=Wait-For 'owned canonical Library seed' {if($fixture.HasExited){throw 'Owned fixture exited.'};if(Test-Path -LiteralPath (Join-Path $temp 'seed.json')){Get-Content -Raw -LiteralPath (Join-Path $temp 'seed.json')|ConvertFrom-Json}}
 $theme=Get-Content -Raw -LiteralPath $workspace|ConvertFrom-Json;$selected=@($theme.spaces|Where-Object id -CEQ $seed.spaces.personal.id)
 Feature-Require ($ownsTemp -and $selected.Count -eq 1 -and $theme.selectedSpaceID -ceq $selected[0].id) 'Disposable fixture selection changed.'
 $selected[0]|Add-Member -MemberType NoteProperty -Name theme -Value ([pscustomobject]@{appearance=$Appearance}) -Force
 $placementSeed=Placement-SeedFrame ([AvenPinnedInput]::WorkArea([IntPtr]::Zero)) ([AvenPinnedInput]::PrimaryMonitorDpi())
 $theme|Add-Member -MemberType NoteProperty -Name primaryWindowFrame -Value @(@($placementSeed.X,$placementSeed.Y),@($placementSeed.Width,$placementSeed.Height)) -Force
 [IO.File]::WriteAllText($workspace,($theme|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
 Feature-Require ((Workspace-Placement (Saved-Workspace)).Equals($placementSeed)) 'The owned prelaunch placement seed changed.'
 $args=@('--aven-desktop','--aven-winui-island','--aven-desktop-swift','--aven-pinned-private-window','--force-renderer-accessibility','--enable-logging','--lang=en-US','--mute-audio',('--user-data-dir="'+$data+'"'),('--log-file="'+(Join-Path $temp 'chrome_debug.log')+'"'))
 $script:browser=Start-Process -FilePath $exe -ArgumentList $args -WorkingDirectory (Split-Path $exe) -PassThru;$null=$script:browser.get_Handle();$browserPid=$script:browser.Id
 $owner=Wait-For 'owned visible primary' {if($script:browser.HasExited){throw 'Owned browser exited.'};$h=[AvenPinnedInput]::VisiblePrimary($browserPid);if($h -ne [IntPtr]::Zero){$h}};$regularOwner=$owner;$privateOwner=[IntPtr]::Zero;$privateMode=$false
 [AvenPinnedInput]::SetForegroundWindow($owner)|Out-Null;$null=Wait-For 'exact owned foreground' {[AvenPinnedInput]::GetForegroundWindow() -eq $owner}
 $featureOwner=$owner;$featurePrimary=$owner;$featurePid=$browserPid;$featureEdit=[Windows.Automation.ControlType]::Edit;$featureButton=[Windows.Automation.ControlType]::Button;$featureMenuItem=[Windows.Automation.ControlType]::MenuItem
 $feature=[ordered]@{phase='compact-titlebar';checks=[Collections.Generic.List[string]]::new()}
 $original=Wait-For 'same neutral retained document' {Feature-Page};Feature-Click $original.field $original.viewport;$null=Wait-For 'original field focused' {$f=Feature-Focus;if($f -and $f.id -ceq $original.id){$f}}
 $feature.phase='compact-titlebar'
 Feature-Click $original.field $original.viewport;Feature-Type $original.field 'titlebar retained draft'
 $original=Feature-Page
 $report.original=[ordered]@{viewport=$original.viewport.ToInt64();document=$original.token;edit_id=$original.id;draft=$original.value}
 $initial=Read-TitleSnapshot initial-disabled-navigation
 Feature-Require (!$initial.roles.Back.Current.IsEnabled -and !$initial.roles.Forward.Current.IsEnabled) 'Initial navigation does not expose the intended disabled controls.'
 $originalFrame=[AvenPinnedInput]::PrimaryFrame($owner,$browserPid);$work=[AvenPinnedInput]::WorkArea($owner)
 $report.current_route='titlebar-initial-normal-drag';Test-TitleGapDrag;$report.initial_title_drag=$report.title_drag;$report.current_route='titlebar'
 $dpi=[AvenPinnedInput]::GetDpiForWindow($owner);$scale=$dpi/96.0
 $minimum=[AvenPinnedInput]::TitleMinimumTrack($owner,$browserPid)
 Feature-Require ([Math]::Abs($minimum[0]-640*$scale) -le 1 -and [Math]::Abs($minimum[1]-520*$scale) -le 1) 'Actual WM_GETMINMAXINFO differs from the approved 640x520 DIP minimum.'
 Feature-Require ($work.Width -ge $minimum[0] -and $work.Height -ge $minimum[1]) 'Actual work area cannot admit the approved minimum window.'
 $report.minimum_handler=[ordered]@{message='WM_GETMINMAXINFO';physical_minimum=@($minimum);dpi=$dpi;programmatic_resize_is_not_minimum_enforcement=$true}
 $sizes=@(@('minimum',$minimum[0],$minimum[1]),
  @('middle',[int][Math]::Min($work.Width,[Math]::Max($minimum[0],[Math]::Round(820*$scale))),[int][Math]::Min($work.Height,[Math]::Max($minimum[1],[Math]::Round(640*$scale)))),
  @('wide',$work.Width,[int][Math]::Min($work.Height,[Math]::Max($minimum[1],[Math]::Round(820*$scale)))))
 $report.requested_frames=@($sizes|ForEach-Object {[ordered]@{stage=$_[0];width_pixels=[int]$_[1];height_pixels=[int]$_[2]}})
 $report.distinct_width_count=@($sizes|ForEach-Object {[int]$_[1]}|Select-Object -Unique).Count
 $report.three_distinct_widths_observed=$report.distinct_width_count -eq 3
 $resizeFailure=$null
 try {
  foreach($size in $sizes){
   $target=[Drawing.Rectangle]::new($work.X,$work.Y,[int]$size[1],[int]$size[2])
   Feature-Require ($work.Contains($target)) ('Work area cannot admit requested title test size: '+$size[0])
   Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($owner,$browserPid,$target)) 'Exact owned regular resize was refused.'
   $null=Wait-For 'the requested actual regular outer frame' {if(([AvenPinnedInput]::PrimaryFrame($owner,$browserPid)).Equals($target)){$true}}
   if(!(Saved-Workspace).sidebarVisible){$toggle=Read-TitleSnapshot before-show;Feature-Click $toggle.roles.Sidebar}
   $null=Wait-For 'shown Sidebar preference after its one physical toggle' {if((Saved-Workspace).sidebarVisible){$true}}
   foreach($shown in @($true,$false)){
    if(!$shown){$toggle=Read-TitleSnapshot before-hide;Feature-Click $toggle.roles.Sidebar}
    $settle=@{last=$null}
    $null=Wait-For 'the requested Sidebar state and two equal native rectangle observations' {
     if([bool](Saved-Workspace).sidebarVisible -ne $shown){return}
     $current=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)
     if(!$shown){
      $client=[PrivateNative]::PhysicalClient($owner)
      if($client.IsEmpty -or [Math]::Abs($current.Left-$client.Left) -gt 1 -or
       [Math]::Abs($current.Right-$client.Right) -gt 1){return}
     }
     $equal=$null -ne $settle.last -and $current.Equals($settle.last);$settle.last=$current
     if($equal){$true}
    }
    $null=Read-TitleSnapshot ([string]$size[0]+'-'+$(if($shown){'shown'}else{'hidden'}))
    if($shown -and $size[0] -ceq 'minimum'){$report.current_route='titlebar-minimum-shown-drag';Test-TitleGapDrag;$report.minimum_title_drag=$report.title_drag;$report.current_route='titlebar'}
    if($shown){Save-TitleCapture ([string]$size[0]);if($size[0] -ceq 'minimum'){Test-TitleCommands}}
    $null=Feature-Retained $original
   }
  }
 }catch{
  $resizeFailure=$_
  if($report.title_hit_probe){$report.title_hit_probe.failed_assertion=[string]$resizeFailure.Exception.Message}
  try{Save-TitleCapture failure}catch{$report.failure_capture_error=[string]$_.Exception.Message}
  throw $resizeFailure
 }
 finally {
  try{
   Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($owner,$browserPid,$originalFrame)) 'Original owned regular frame restore refused.'
   $null=Wait-For 'original owned regular frame restored' {if(([AvenPinnedInput]::PrimaryFrame($owner,$browserPid)).Equals($originalFrame)){$true}}
   $report.original_frame_restored=$true
  }catch{$report.frame_restore_error=[string]$_.Exception.Message;if(!$resizeFailure){throw}}
 }
 Test-TitleCommands
 $report.current_route='titlebar-post-command-drag';Test-TitleGapDrag;$report.post_command_title_drag=$report.title_drag;$report.current_route='titlebar'
 Feature-Navigate ($seed.origin+'/feature-page#title-history')
 $null=Feature-Retained $original
 $back=Wait-For 'actual same-document history enables Back' {$button=Feature-One Back $featureButton;if($button -and $button.Current.IsEnabled){$button}}
 Feature-Click $back
 $forward=Wait-For 'actual Back enables Forward in the same document' {$button=Feature-One Forward $featureButton;if($button -and $button.Current.IsEnabled){$button}}
 $null=Read-TitleSnapshot forward-enabled
 Feature-Click $forward;$null=Feature-Retained $original
 $state=Fixture-State
 Feature-Require (@($state.loads.'/feature-page').Count -eq 1 -and $state.loads.'/feature-page'[0] -ceq $original.token) 'Title controls reloaded or replaced the original document.'
 $report.current_route='titlebar-owned-normal-close'
 $close=[ordered]@{pid=$browserPid;graceful_close_requested=$false;wait_ms=30000;exited=$false;actual_exit_code=$null;forced_termination=$false;passed=$false}
 $report.normal_close=$close
 Feature-Require ($ownsTemp -and $ownsRun -and !$script:browser.HasExited -and
  $script:browser.MainWindowHandle -eq $owner -and $script:browser.get_Handle() -ne [IntPtr]::Zero) 'Normal close requires the retained owned primary process and window.'
 $close.graceful_close_requested=$script:browser.CloseMainWindow()
 Feature-Require $close.graceful_close_requested 'The owned primary refused the normal close request.'
 $close.exited=$script:browser.WaitForExit($close.wait_ms)
 Feature-Require $close.exited 'The owned primary vetoed normal close or exceeded its 30-second bound.'
 $close.actual_exit_code=$script:browser.get_ExitCode()
 Feature-Require ($null -ne $close.actual_exit_code -and $close.actual_exit_code -eq 0) 'The owned primary did not exit normally with code zero.'
 $close.passed=$true;$report.current_route='titlebar'
 $report.fixture_state=$state;$report.status='passed_focused_titlebar'
 $report.not_run=@('maximized drag-to-restore','private physical title drag','held-loading state','private actual resize/capture (existing mounted private minimum geometry is separate evidence)','system-titlebar fallback','mixed DPI','high contrast','physical held-border minimum enforcement (actual handler response queried)','continuous geometry or paint')
}catch{
 $report.status='failed';$report.error=[string]::Copy([string]$_.Exception.Message)
}
finally{
 $cleanup=Stop-OwnedFixtureProcesses $fixture $script:browser;$report.cleanup=[ordered]@{retired=$cleanup.retired;errors=$cleanup.errors}
 if($ownsRun -and $temp -and $report.status -ceq 'failed'){
  foreach($name in @('fixture.stdout.txt','fixture.stderr.txt')){
   $log=Join-Path $temp $name;if(Test-Path -LiteralPath $log -PathType Leaf){Copy-Item -LiteralPath $log -Destination (Join-Path $run $name)}
  }
 }
 if($ownsTemp -and $cleanup.retired){
  if(Test-Path -LiteralPath $workspace){Copy-Item -LiteralPath $workspace -Destination (Join-Path $run 'Workspace-final.json')}
  $bad=@(Get-ChildItem -LiteralPath $temp -Force -Recurse|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint})
  $raw=@(Get-ChildItem -LiteralPath $temp -Filter 'title-*.bmp' -File -Force)
  if($script:captureEvidencePending -and $raw.Count){$report.cleanup.profile_retained=$true;$report.cleanup.profile_path=$temp;$report.cleanup.error='Unconverted owned title capture retained.'}elseif($bad.Count){$report.cleanup.profile_retained=$true;$report.cleanup.error='Unexpected reparse entry; no profile removal.'}else{Remove-Item -LiteralPath $temp -Force -Recurse;$report.cleanup.profile_removed=$true}
 }
 if($ownsRun){$json=$report|ConvertTo-Json -Depth 16;$stream=[IO.File]::Open((Join-Path $run 'result.json'),[IO.FileMode]::CreateNew);$writer=[IO.StreamWriter]::new($stream);try{$writer.Write($json)}finally{$writer.Dispose()}}
 if($owned){$lease.ReleaseMutex()};$lease.Dispose();$user.Dispose()
}
$report|ConvertTo-Json -Depth 20 -Compress
if($report.status -cne 'passed_focused_titlebar' -or !$report.cleanup.retired){exit 1}
