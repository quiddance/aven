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
# Use the helper snapshot staged beside this test from the same worktree.
$repo=Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$exe='C:\Users\nick\Aven Dev\chrome.exe'
$CaptureHelper='C:\Users\nick\aven-build\aven-window-motion-delivered\window-motion.exe'
$Python='C:\Users\nick\AppData\Local\vpython-root.0\store\cpython-mi7dcjml3vvcqgcfj26qe857pk\contents\bin\python.exe'
$main=Join-Path $repo 'platforms\windows\Tests\pinned_smoke.ps1'
$inputSource=Join-Path $repo 'platforms\windows\Tests\pinned_input.cs'
$fixtureModule=Join-Path $repo 'platforms\linux\Tests\pinned_smoke.py'
foreach($pair in @(@($main,'DF0DEA6FAE63BA3E234C1FF011815A1407DBC6ACD9B5F96B628E110AC2988EDC'),
 @($inputSource,'4CAF47387ED9974D81CCDE33D18868FFE0E95045B1C07C018A6BB7BAADD801D3'),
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
Add-Type -AssemblyName @('UIAutomationClient','UIAutomationTypes','WindowsBase','System.Windows.Forms','System.Drawing')
$rangeEndpointType=[System.Windows.Automation.Text.TextPatternRangeEndpoint]
if(!$rangeEndpointType.IsEnum -or $rangeEndpointType.Assembly.GetName().Name -cne 'UIAutomationTypes' -or
 [int][System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start -ne 0 -or
 [int][System.Windows.Automation.Text.TextPatternRangeEndpoint]::End -ne 1){throw 'Required native text range endpoint type is unavailable.'}
$inputText=[IO.File]::ReadAllText($inputSource)
$downAnchor=@'
    public static void PressDown(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x28, 0);
    }
'@
$upWrapper=@'
    public static void PressUp(IntPtr owner, int pid, IntPtr focus) {
        PressKey(owner, pid, focus, 0x26, 0);
    }
'@
$downAnchor+="`n";$upWrapper+="`n"
if(([regex]::Matches($inputText,[regex]::Escape($downAnchor))).Count -ne 1){throw 'The single verified native Down insertion anchor changed.'}
$inputText=$inputText.Replace($downAnchor,$downAnchor+$upWrapper)
$sha=[Security.Cryptography.SHA256]::Create()
try{$extendedHash=[BitConverter]::ToString($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($inputText))).Replace('-','')}finally{$sha.Dispose()}
if($extendedHash -cne '144B308FA5F996766C902EC6B7E340A13AF7AF4BD9405149B62BA4A0B08A549B'){throw 'The in-memory Up-only helper differs from the reviewed runtime helper.'}
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition $inputText
$privateNative=Join-Path $repo 'platforms\windows\Tests\pinned_private_native.cs'
if((Get-FileHash -LiteralPath $privateNative).Hash -cne 'E461E540982E14CDE6FEE95A49BDF0E43100233BDEF4B93319A5CECD6D13A162'){throw 'Existing physical-client/caption helper changed.'}
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($privateNative))
$featureSource=Join-Path $repo 'platforms\windows\Tests\pinned_features.ps1'
if((Get-FileHash -LiteralPath $featureSource).Hash -cne 'ED9B1D6D311352B5BAABD771F639FDFBFC402D6D32CCC034E9403F297E937019'){throw 'Exact canonical feature helpers changed.'}
foreach($sourceSet in @(@($main,@('Wait-For','Stop-OwnedFixtureProcesses','Property','Find-Named','Field-Value','Fixture-State','Saved-Workspace','Pin-PixelDigest')), @($featureSource,@('Feature-Require','Feature-Roots','Feature-Controls','Feature-One','Feature-Focus','Feature-OwnedFailureCapture','Feature-Key','Feature-Click','Feature-Button','Feature-Page','Feature-Retained','Feature-Command','Feature-Type','Feature-Navigate')))){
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
$report=[ordered]@{status='starting';scope='Owned regular/private command composites, exact Escape focus and sequential native functional cases';current_route='setup';composites=[Collections.Generic.List[object]]::new();command_observations=[Collections.Generic.List[object]]::new();functional=[Collections.Generic.List[object]]::new()}
function Assert-PrivateTitleFixture {
 Feature-Require ($ownsTemp -and $privateMode -and $owner -eq $privateOwner -and $owner -ne $regularOwner -and
  $browserPid -eq $script:browser.Id -and $browserPid -ne $ExpectedUserPid -and !$script:browser.HasExited) 'Private title resize lost its owned fixture instance.'
 $live=Get-Process -Id $browserPid
 try{Feature-Require ($live.StartTime.ToUniversalTime().Ticks.ToString() -ceq $titleFixtureBirth -and
  $live.MainModule.FileName -ieq $exe) 'The exact private fixture process birth/executable changed.'}finally{$live.Dispose()}
 $directory=Get-Item -LiteralPath $data -Force;$tempDirectory=Get-Item -LiteralPath $temp -Force
 Feature-Require ($directory.PSIsContainer -and $tempDirectory.PSIsContainer -and $directory.Name -ceq 'browser' -and
  $directory.Parent.FullName -ieq $tempDirectory.FullName -and
  !(($directory.Attributes -bor $tempDirectory.Attributes) -band [IO.FileAttributes]::ReparsePoint)) 'Private title resize lost its plain disposable profile boundary.'
 $record=Get-CimInstance -ClassName Win32_Process -Filter ('ProcessId='+$browserPid)
 $profileArgument='(?:^|\s)"?--user-data-dir="?'+[regex]::Escape($directory.FullName)+'"?(?:\s|$)'
 Feature-Require ($record -and $record.ExecutablePath -ieq $exe -and $record.CommandLine -match $profileArgument) 'The exact private fixture command line lacks its disposable profile.'
 [int]$ownerPid=0;[int]$primaryPid=0
 $thread=[AvenPinnedInput]::GetWindowThreadProcessId($owner,[ref]$ownerPid)
 $primaryThread=[AvenPinnedInput]::GetWindowThreadProcessId($regularOwner,[ref]$primaryPid)
 Feature-Require ($thread -ne 0 -and $thread -eq $primaryThread -and $ownerPid -eq $browserPid -and $primaryPid -eq $browserPid -and
  [AvenPinnedInput]::GetAncestor($owner,2) -eq $owner -and [AvenPinnedInput]::ModalOwner($owner) -eq $regularOwner -and
  [AvenPinnedInput]::ClassName($owner) -ceq 'WinUIDesktopWin32WindowClass' -and
  [AvenPinnedInput]::WindowTitle($owner) -ceq ('Aven '+[char]0x2014+' Private Browsing') -and
  [AvenPinnedInput]::ClassName($regularOwner) -ceq 'AvenPrimaryIslandWindow' -and [AvenPinnedInput]::GetAncestor($regularOwner,2) -eq $regularOwner -and
  [AvenPinnedInput]::IsWindowVisible($owner) -and [AvenPinnedInput]::IsWindowEnabled($owner) -and
  ![AvenPinnedInput]::IsIconic($owner) -and ![AvenPinnedInput]::IsZoomed($owner) -and
  [AvenPinnedInput]::IsDefaultInputDesktop() -and [AvenPinnedInput]::ProbeInputIdle($owner,$browserPid)) 'Exact private HWND/root/owner/thread/foreground/input eligibility changed.'
 [AvenPinnedInput]::RequireIdleMouse()
}

function Click-PrivateTitleNode($Node) {
 Assert-PrivateTitleFixture
 $id=$Node.GetRuntimeId()-join ',';$bounds=$Node.Current.BoundingRectangle
 Feature-Require ($Node.Current.ProcessId -eq $browserPid -and $Node.Current.IsEnabled -and !$Node.Current.IsOffscreen -and
  !$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4) 'The exact private entry control is unavailable.'
 $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
 $site=[AvenPinnedInput]::PrivateIslandHit($owner,$regularOwner,$browserPid,$x,$y)
 Feature-Require ($site -ne [IntPtr]::Zero -and ($Node.GetRuntimeId()-join ',') -ceq $id -and
  $Node.Current.BoundingRectangle.Equals($bounds)) 'The exact private control changed before physical input.'
 [AvenPinnedInput]::ClickPrivateIsland($owner,$regularOwner,$browserPid,$site,$x,$y)
}

 Add-Type -TypeDefinition 'using System; using System.Runtime.InteropServices; public static class AvenCommandCompositeDpi { [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context); }'
 function Capture-CommandComposite([string]$CommandId,[ValidateSet('regular-empty','regular-query','private-empty','private-query')][string]$Stage) {
  $savedDpi=[AvenCommandCompositeDpi]::SetThreadDpiAwarenessContext([IntPtr]::new(-4))
  if($savedDpi -eq [IntPtr]::Zero){throw 'Physical composite capture coordinates unavailable.'}
  $bitmap=$null
  try {
   $root=[Windows.Automation.AutomationElement]::FromHandle($featureOwner);$bounds=$root.Current.BoundingRectangle
   $area=[Drawing.Rectangle]::FromLTRB([int][Math]::Ceiling($bounds.Left)+12,[int][Math]::Ceiling($bounds.Top)+12,[int][Math]::Floor($bounds.Right)-12,[int][Math]::Floor($bounds.Bottom)-12)
   Feature-Require (!$bounds.IsEmpty -and $area.Width -ge 300 -and $area.Height -ge 200 -and [Windows.Forms.SystemInformation]::VirtualScreen.Contains($area)) 'Composite crop is outside the visible owned window.'
   $command=Command-EditById $CommandId;$cb=$command.Current.BoundingRectangle
   $points=@([Drawing.Point]::new($area.Left,$area.Top),[Drawing.Point]::new($area.Right-1,$area.Top),[Drawing.Point]::new($area.Left,$area.Bottom-1),[Drawing.Point]::new($area.Right-1,$area.Bottom-1),[Drawing.Point]::new($area.Left+$area.Width/2,$area.Top+$area.Height/2),[Drawing.Point]::new($cb.Left+$cb.Width/2,$cb.Top+$cb.Height/2))
   $guard={
    $current=Command-EditById $CommandId;$front=[AvenPinnedInput]::GetForegroundWindow()
    Feature-Require ([AvenPinnedInput]::IsDefaultInputDesktop() -and !$script:browser.HasExited -and $script:browser.Id -eq $featurePid -and [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid -and [AvenPinnedInput]::IsWindowVisible($featureOwner) -and [AvenPinnedInput]::IsWindowEnabled($featureOwner) -and ![AvenPinnedInput]::IsIconic($featureOwner) -and $root.Current.BoundingRectangle.Equals($bounds) -and ($current.GetRuntimeId()-join ',') -ceq $CommandId -and $current.Current.HasKeyboardFocus -and $current.Current.BoundingRectangle.Equals($cb)) 'Command owner, focus or geometry changed during composite capture.'
    [int]$ownerPid=0;$ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($featureOwner,[ref]$ownerPid)
    [int]$frontPid=0;$frontThread=[AvenPinnedInput]::GetWindowThreadProcessId($front,[ref]$frontPid)
    Feature-Require ($ownerThread -ne 0 -and $ownerPid -eq $featurePid -and $frontPid -eq $featurePid -and $frontThread -eq $ownerThread -and [AvenPinnedInput]::IsWindowVisible($front) -and [AvenPinnedInput]::IsWindowEnabled($front) -and ($front -eq $featureOwner -or ([AvenPinnedInput]::ClassName($front) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and [AvenPinnedInput]::ModalOwner($front) -eq $featureOwner))) 'The exact command owner or its direct popup lost foreground.'
    foreach($point in $points){
     Feature-Require ($area.Contains($point)) 'Composite command control falls outside its owned crop.'
     $hit=[AvenPinnedInput]::PhysicalHitWindow($point.X,$point.Y);$top=[AvenPinnedInput]::GetAncestor($hit,2)
     Feature-Require ($hit -ne [IntPtr]::Zero -and [AvenPinnedInput]::Owner($hit) -eq $featurePid -and [AvenPinnedInput]::IsWindowVisible($hit)) 'A composite sample is covered by another process.'
     if($top -eq $featureOwner){continue}
     [int]$topPid=0;$topThread=[AvenPinnedInput]::GetWindowThreadProcessId($top,[ref]$topPid);$class=[AvenPinnedInput]::ClassName($top)
     Feature-Require ($topPid -eq $featurePid -and $topThread -eq $ownerThread -and [AvenPinnedInput]::ModalOwner($top) -eq $featureOwner -and [AvenPinnedInput]::IsWindowVisible($top) -and [AvenPinnedInput]::IsWindowEnabled($top) -and ($class -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -or ($class -ceq 'AvenCommandScrim' -and [AvenPinnedInput]::BrowserScrimHit($featureOwner,$featurePid,$point.X,$point.Y) -eq $top))) 'A composite sample is outside the exact owner, command popup or scrim.'
    }
   }
   & $guard
   $bitmap=[Drawing.Bitmap]::new($area.Width,$area.Height);$graphics=[Drawing.Graphics]::FromImage($bitmap)
   try{$graphics.CopyFromScreen($area.Location,[Drawing.Point]::Empty,$area.Size)}finally{$graphics.Dispose()}
   & $guard
   $name='command-'+$Stage+'-composite.png';$path=Join-Path $run $name
   $stream=[IO.File]::Open($path,[IO.FileMode]::CreateNew,[IO.FileAccess]::Write,[IO.FileShare]::None)
   try{$bitmap.Save($stream,[Drawing.Imaging.ImageFormat]::Png)}finally{$stream.Dispose()}
   $pixels=Pin-PixelDigest $bitmap;$converted=[Drawing.Bitmap]::new($path)
   try{Feature-Require ($converted.Width -eq $bitmap.Width -and $converted.Height -eq $bitmap.Height -and (Pin-PixelDigest $converted) -ceq $pixels) 'Composite PNG changed the exact captured pixels.'}finally{$converted.Dispose()}
   if(!$report.Contains('composites')){$report.composites=[Collections.Generic.List[object]]::new()}
   $report.composites.Add([ordered]@{name=$name;sha256=(Get-FileHash -LiteralPath $path).Hash;argb32_sha256=$pixels;physical_crop=@($area.X,$area.Y,$area.Width,$area.Height);pre_and_post_owned_samples=6;command_focused=$true;input_injected=$false;utc=[DateTime]::UtcNow.ToString('o')})
  } finally {
   if($bitmap){$bitmap.Dispose()}
   if([AvenCommandCompositeDpi]::SetThreadDpiAwarenessContext($savedDpi) -eq [IntPtr]::Zero){throw 'Cannot restore the original thread DPI context.'}
  }
 }

function Require-MountedCommandPage($Before,$Bounds) {
 Feature-Require ([AvenPinnedInput]::IsWindow($Before.viewport) -and [AvenPinnedInput]::IsWindowVisible($Before.viewport) -and
  [AvenPinnedInput]::Owner($Before.viewport) -eq $featurePid -and [AvenPinnedInput]::GetParent($Before.viewport) -eq $featureOwner -and
  [AvenPinnedInput]::ClassName($Before.viewport) -ceq 'Chrome_WidgetWin_1' -and
  ([PrivateNative]::PhysicalFrame($Before.viewport)).Equals($Bounds)) 'Command presentation changed the original mounted visible viewport or its rectangle.'
}

function Observe-CommandRestore([string]$ContextName,[string]$SamplePhase,$PageSnapshot,$FocusSample) {
 if(!$report.Contains('restore_samples')){$report.restore_samples=[Collections.Generic.List[object]]::new()}
 if($report.restore_samples.Count -ge 7){return}
 $sample=[ordered]@{context=$ContextName;phase=$SamplePhase;utc=[DateTime]::UtcNow.ToString('o');expected_field_id=$PageSnapshot.id;expected_document=$PageSnapshot.token;expected_draft=$PageSnapshot.value;non_atomic_observation=$true;feature_focus=$(if($FocusSample){[ordered]@{id=$FocusSample.id;native=$FocusSample.native.ToInt64();front=$FocusSample.front.ToInt64()}}else{$null})}
 try{
  $front=[AvenPinnedInput]::GetForegroundWindow();$nativeFocus=[AvenPinnedInput]::FocusedWindow($featureOwner)
  [int]$frontPid=0;[int]$ownerPid=0;$frontThread=[AvenPinnedInput]::GetWindowThreadProcessId($front,[ref]$frontPid);$ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($featureOwner,[ref]$ownerPid)
  $sample.foreground=[ordered]@{hwnd=$front.ToInt64();pid=$frontPid;thread=$frontThread;class=[AvenPinnedInput]::ClassName($front);modal_owner=[AvenPinnedInput]::ModalOwner($front).ToInt64()}
  $sample.owner=[ordered]@{hwnd=$featureOwner.ToInt64();pid=$ownerPid;thread=$ownerThread;visible=[AvenPinnedInput]::IsWindowVisible($featureOwner);enabled=[AvenPinnedInput]::IsWindowEnabled($featureOwner)}
  $sample.native_focus=[ordered]@{hwnd=$nativeFocus.ToInt64();pid=[AvenPinnedInput]::Owner($nativeFocus);class=[AvenPinnedInput]::ClassName($nativeFocus);parent=[AvenPinnedInput]::GetParent($nativeFocus).ToInt64()}
  $sample.gui=@([AvenPinnedInput]::ProbeGuiState($featureOwner)|ForEach-Object {[long]$_})
  $view=$PageSnapshot.viewport;$viewFrame=[PrivateNative]::PhysicalFrame($view)
  $sample.viewport=[ordered]@{hwnd=$view.ToInt64();pid=[AvenPinnedInput]::Owner($view);exists=[AvenPinnedInput]::IsWindow($view);visible=[AvenPinnedInput]::IsWindowVisible($view);enabled=[AvenPinnedInput]::IsWindowEnabled($view);parent=[AvenPinnedInput]::GetParent($view).ToInt64();frame=@($viewFrame.X,$viewFrame.Y,$viewFrame.Width,$viewFrame.Height)}
  $surfaces=@(foreach($surface in [AvenPinnedInput]::NormalOwnedWindows($featurePid)){$class=[AvenPinnedInput]::ClassName($surface);if($class -cin @('AvenCommandScrim','Microsoft.UI.Content.PopupWindowSiteBridge') -and [AvenPinnedInput]::ModalOwner($surface) -eq $featureOwner){[ordered]@{hwnd=$surface.ToInt64();class=$class;pid=[AvenPinnedInput]::Owner($surface);visible=[AvenPinnedInput]::IsWindowVisible($surface);enabled=[AvenPinnedInput]::IsWindowEnabled($surface)}}})
  $sample.command_surfaces_count=$surfaces.Count;$sample.command_surfaces=@($surfaces|Select-Object -First 4);$sample.command_surfaces_truncated=($surfaces.Count -gt 4)
 }catch{$sample.native_observation_error=$_.Exception.GetBaseException().GetType().Name}
 try{
  $activeCommand=Feature-One 'Search or Enter URL' $featureEdit;$sample.command_lookup_succeeded=$true;$sample.command_present=[bool]$activeCommand
  if($activeCommand){$sample.command_id=$activeCommand.GetRuntimeId()-join ',';$sample.command_has_focus=$activeCommand.Current.HasKeyboardFocus}
 }catch{$sample.command_lookup_succeeded=$false;$sample.command_observation_error=$_.Exception.GetBaseException().GetType().Name}
 try{
  $globalFocus=[Windows.Automation.AutomationElement]::FocusedElement
  if($globalFocus){$sample.global_focus=[ordered]@{id=($globalFocus.GetRuntimeId()-join ',');pid=$globalFocus.Current.ProcessId;name=$globalFocus.Current.Name;type=$globalFocus.Current.ControlType.ProgrammaticName;focused=$globalFocus.Current.HasKeyboardFocus;offscreen=$globalFocus.Current.IsOffscreen}}
  $rawRoot=[Windows.Automation.AutomationElement]::FromHandle($PageSnapshot.viewport);$rawDocument=Find-Named $rawRoot ('Feature document '+$PageSnapshot.token) ([Windows.Automation.ControlType]::Text);$rawDraft=Find-Named $rawRoot 'Feature draft' $featureEdit
  $sample.raw_ax_read_succeeded=$true;$sample.raw_document_present=[bool]$rawDocument;$sample.raw_draft_present=[bool]$rawDraft
  if($rawDraft){$sample.raw_draft_id=$rawDraft.GetRuntimeId()-join ',';$sample.raw_draft_same_field=($sample.raw_draft_id -ceq $PageSnapshot.id);$sample.raw_draft_value=[string](Field-Value $rawDraft)}
 }catch{$sample.raw_ax_read_succeeded=$false;$sample.raw_ax_observation_error=$_.Exception.GetBaseException().GetType().Name}
 $report.restore_samples.Add($sample);$sample
}

# These functions add observations and sequential cases; all input still uses
# the exact imported Feature-Key/Feature-Type/Feature-Click/native house guard.
function Command-EditById([string]$Id) {
 try{
 Wait-For 'same owned command Edit runtime identity after provider label changes' {
  $focus=Feature-Focus
  if($focus -and $focus.id -ceq $Id -and $focus.item.Current.ControlType -eq $featureEdit -and
   $focus.item.Current.IsEnabled -and !$focus.item.Current.IsOffscreen){$focus.item}
 }
 }catch{
  $commandEditFailure=$_
  try{if(!$report.Contains('command_edit_timeout')){
   $sample=[ordered]@{expected_id=$Id;utc=[DateTime]::UtcNow.ToString('o');non_atomic_observation=$true;input_injected=$false;route=$report.current_route;callers=@(Get-PSCallStack|Select-Object -First 2|ForEach-Object {[ordered]@{function=$_.FunctionName;line=$_.ScriptLineNumber}})}
   $report.command_edit_timeout=$sample
   Feature-Require ($ownsTemp -and !$script:browser.HasExited -and $featurePid -eq $script:browser.Id -and
    $featurePid -ne $ExpectedUserPid -and [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid) 'Command Edit observation lost its owned fixture.'
   try{$focus=Feature-Focus;$sample.feature_focus_present=[bool]$focus
    if($focus){$sample.feature_focus=[ordered]@{id=$focus.id;front=$focus.front.ToInt64();native=$focus.native.ToInt64();type=$focus.item.Current.ControlType.ProgrammaticName;enabled=$focus.item.Current.IsEnabled;offscreen=$focus.item.Current.IsOffscreen;focused=$focus.item.Current.HasKeyboardFocus}}
   }catch{$sample.feature_focus_error=$_.Exception.GetBaseException().GetType().Name}
   try{$global=[Windows.Automation.AutomationElement]::FocusedElement;$sample.global_focus_present=[bool]$global
    if($global){$globalPid=$global.Current.ProcessId;$sample.global_focus=[ordered]@{pid=$globalPid}
     if($globalPid -eq $featurePid){$sample.global_focus.id=$global.GetRuntimeId()-join ',';$sample.global_focus.type=$global.Current.ControlType.ProgrammaticName;$sample.global_focus.enabled=$global.Current.IsEnabled;$sample.global_focus.offscreen=$global.Current.IsOffscreen;$sample.global_focus.focused=$global.Current.HasKeyboardFocus}}
   }catch{$sample.global_focus_error=$_.Exception.GetBaseException().GetType().Name}
   try{$sample.edits=[Collections.Generic.List[object]]::new();$seen=@{}
    :commandEdits foreach($root in Feature-Roots){foreach($panel in $root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) 'Command bar'))){
     if($panel.Current.ProcessId -ne $featurePid -or $panel.Current.IsOffscreen){continue}
     foreach($edit in $panel.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureEdit))){
      if($edit.Current.ProcessId -ne $featurePid -or $edit.Current.IsOffscreen){continue};$editId=$edit.GetRuntimeId()-join ','
      if($seen.ContainsKey($editId)){continue};$seen[$editId]=$true
      $sample.edits.Add([ordered]@{id=$editId;enabled=$edit.Current.IsEnabled;offscreen=$edit.Current.IsOffscreen;focused=$edit.Current.HasKeyboardFocus;name=$edit.Current.Name;value_length=([string](Field-Value $edit)).Length})
      if($sample.edits.Count -ge 8){$sample.edit_limit_reached=$true;break commandEdits}
     }
    }}
    $remove=Feature-One 'Stop searching with Command Loopback' $featureButton;$sample.remove_badge_present=[bool]$remove
    if($remove -and $remove.Current.ProcessId -eq $featurePid){$sample.remove_badge=[ordered]@{id=($remove.GetRuntimeId()-join ',');focused=$remove.Current.HasKeyboardFocus}}
    $sample.known_rows=[Collections.Generic.List[object]]::new()
    foreach($rowName in @('Command Loopback, Press Tab to search','Search the Web')){
     $row=Feature-One $rowName $featureButton;$ownRow=($row -and $row.Current.ProcessId -eq $featurePid);$state=[ordered]@{name=$rowName;present=[bool]$ownRow}
     if($ownRow){$state.id=$row.GetRuntimeId()-join ',';$state.status=$row.Current.ItemStatus;$state.enabled=$row.Current.IsEnabled;$state.offscreen=$row.Current.IsOffscreen}
     $sample.known_rows.Add($state)
    }
   }catch{$sample.command_controls_error=$_.Exception.GetBaseException().GetType().Name}
   try{foreach($kind in @('foreground','native_focus')){
    $hwnd=if($kind -ceq 'foreground'){[AvenPinnedInput]::GetForegroundWindow()}else{[AvenPinnedInput]::FocusedWindow($featureOwner)}
    $hwndPid=[AvenPinnedInput]::Owner($hwnd);$top=[AvenPinnedInput]::GetAncestor($hwnd,2)
    $known=($hwndPid -eq $featurePid -and ($top -eq $featureOwner -or ([AvenPinnedInput]::Owner($top) -eq $featurePid -and [AvenPinnedInput]::ModalOwner($top) -eq $featureOwner)))
    $sample[$kind]=[ordered]@{pid=$hwndPid;known_owner=$known}
    if($known){$sample[$kind].hwnd=$hwnd.ToInt64();$sample[$kind].class=[AvenPinnedInput]::ClassName($hwnd);$sample[$kind].root=$top.ToInt64()}
   }}catch{$sample.native_focus_error=$_.Exception.GetBaseException().GetType().Name}
  }}catch{$report.command_edit_observer_error=$_.Exception.GetBaseException().GetType().Name}
  throw $commandEditFailure
 }
}
function Command-Caret($Field) {
 $pattern=$Field.GetCurrentPattern([Windows.Automation.TextPattern]::Pattern)
 $selection=@($pattern.GetSelection())
 Feature-Require ($selection.Count -eq 1) 'The command needs one observable native text selection.'
 $prefix=$pattern.DocumentRange.Clone();$prefix.MoveEndpointByRange([System.Windows.Automation.Text.TextPatternRangeEndpoint]::End,$selection[0],[System.Windows.Automation.Text.TextPatternRangeEndpoint]::Start)
 [ordered]@{start=$prefix.GetText(-1).Length;length=$selection[0].GetText(-1).Length;text=[string](Field-Value $Field);id=($Field.GetRuntimeId()-join ',')}
}
function Command-Row([string]$Name) {
 Wait-For ('exact enabled command result '+$Name) {
  $row=Feature-One $Name $featureButton
  if($row -and $row.Current.IsEnabled){$row}
 }
}
function Command-Point($Row,[string]$CommandId,[ValidateSet('hover-before','hover-after','click-before')][string]$Purpose) {
 $id=$Row.GetRuntimeId()-join ',';$bounds=$Row.Current.BoundingRectangle
 Feature-Require ([AvenPinnedInput]::IsDefaultInputDesktop() -and !$script:browser.HasExited -and
  $script:browser.Id -eq $featurePid -and $featurePid -ne $ExpectedUserPid -and
  [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid -and
  [AvenPinnedInput]::IsWindowVisible($featureOwner) -and [AvenPinnedInput]::IsWindowEnabled($featureOwner) -and
  !$bounds.IsEmpty -and $bounds.Width -ge 4 -and $bounds.Height -ge 4 -and
  $Row.Current.IsEnabled -and !$Row.Current.IsOffscreen -and $Row.Current.ProcessId -eq $featurePid) 'The exact owned command row is unavailable.'
 $edit=Command-EditById $CommandId;$focus=Feature-Focus
 $x=[int][Math]::Floor($bounds.Left+$bounds.Width/2);$y=[int][Math]::Floor($bounds.Top+$bounds.Height/2)
 $hit=[AvenPinnedInput]::PhysicalHitWindow($x,$y);$popup=[AvenPinnedInput]::GetAncestor($hit,2)
 [int]$ownerPid=0;[int]$popupPid=0
 $ownerThread=[AvenPinnedInput]::GetWindowThreadProcessId($featureOwner,[ref]$ownerPid)
 $popupThread=[AvenPinnedInput]::GetWindowThreadProcessId($popup,[ref]$popupPid)
 # Cache exactly the values admitted by this conjunction, so a failed guard
 # reports its actual operands rather than a later non-atomic reconstruction.
 $focusId=if($focus){$focus.id}else{''};$focusFront=if($focus){$focus.front}else{[IntPtr]::Zero}
 $hitPid=[AvenPinnedInput]::Owner($hit);$hitVisible=[AvenPinnedInput]::IsWindowVisible($hit)
 $rootClass=[AvenPinnedInput]::ClassName($popup);$directOwner=[AvenPinnedInput]::ModalOwner($popup)
 $rootOwner=[AvenPinnedInput]::GetAncestor($popup,3)
 $rootVisible=[AvenPinnedInput]::IsWindowVisible($popup);$rootEnabled=[AvenPinnedInput]::IsWindowEnabled($popup)
 $currentId=$Row.GetRuntimeId()-join ',';$currentBounds=$Row.Current.BoundingRectangle
 $checks=[ordered]@{
  focus_present=[bool]$focus;focus_id_matches=($focusId -ceq $CommandId);owner_thread_nonzero=($ownerThread -ne 0)
  owner_popup_threads_match=($ownerThread -eq $popupThread);owner_pid_matches=($ownerPid -eq $featurePid);popup_pid_matches=($popupPid -eq $featurePid)
  hit_pid_matches=($hitPid -eq $featurePid);hit_visible=$hitVisible;root_class_is_command_popup=($rootClass -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge')
  direct_owner_matches=($directOwner -eq $featureOwner);root_owner_matches=($rootOwner -eq $featureOwner)
  root_visible=$rootVisible;root_enabled=$rootEnabled;focus_front_is_owner_or_popup=($focusFront -eq $featureOwner -or $focusFront -eq $popup)
  row_runtime_id_matches=($currentId -ceq $id);row_bounds_match=$currentBounds.Equals($bounds)
 }
 $admitted=($checks.focus_present -and $checks.focus_id_matches -and $checks.owner_thread_nonzero -and
  $checks.owner_popup_threads_match -and $checks.owner_pid_matches -and $checks.popup_pid_matches -and
  $checks.hit_pid_matches -and $checks.hit_visible -and $checks.root_class_is_command_popup -and
  $checks.direct_owner_matches -and $checks.root_owner_matches -and
  $checks.root_visible -and $checks.root_enabled -and $checks.focus_front_is_owner_or_popup -and
  $checks.row_runtime_id_matches -and $checks.row_bounds_match)
 if(!$admitted -and !$report.Contains('command_point_failure')){
  $report.command_point_failure=[ordered]@{purpose=$Purpose;utc=[DateTime]::UtcNow.ToString('o');non_atomic_observation=$true;cached_operands_used_by_guard=$true;input_injected_by_diagnostic=$false
   checks=$checks;failed_checks=@($checks.GetEnumerator()|Where-Object {!$_.Value}|ForEach-Object {$_.Key})
   expected=[ordered]@{owner=$featureOwner.ToInt64();command_root_owner=$featureOwner.ToInt64();pid=$featurePid;command_id=$CommandId;row_id=$id;row_bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height)}
   actual=[ordered]@{point=@($x,$y);hit=$hit.ToInt64();hit_pid=$hitPid;hit_class=[AvenPinnedInput]::ClassName($hit);hit_parent=[AvenPinnedInput]::GetParent($hit).ToInt64()
    hit_ga_root=$popup.ToInt64();hit_root_class=$rootClass;hit_root_direct_owner=$directOwner.ToInt64();hit_ga_rootowner=$rootOwner.ToInt64();owner_thread=$ownerThread;owner_pid=$ownerPid;hit_root_thread=$popupThread;hit_root_pid=$popupPid
    focus_present=[bool]$focus;focus_id=$focusId;focus_front=$focusFront.ToInt64();focus_front_is_owner=($focusFront -eq $featureOwner);focus_front_is_popup=($focusFront -eq $popup);focus_native=$(if($focus){$focus.native.ToInt64()}else{0})
    row_id=$currentId;row_bounds=@($currentBounds.X,$currentBounds.Y,$currentBounds.Width,$currentBounds.Height)}}
 }
 Feature-Require $admitted 'The exact direct command popup, source focus or row geometry changed.'
 if($privateMode){Feature-Require ($featureOwner -eq $privateOwner -and $privateOwner -ne $regularOwner -and
  [AvenPinnedInput]::ModalOwner($privateOwner) -eq $regularOwner -and
  [AvenPinnedInput]::ClassName($privateOwner) -ceq 'WinUIDesktopWin32WindowClass') 'The directly owned private session changed.'}
 [pscustomobject]@{id=$id;bounds=$bounds;x=$x;y=$y;popup=$popup;edit=$CommandId;native_focus=$focus.native}
}
function Observe-CommandHoverTimeout($Row,$Point,[string]$CommandId,[string]$RowName) {
 if($report.Contains('command_hover_timeout')){return}
 $sample=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');phase='after-original-hover-timeout';non_atomic_observation=$true;input_injected_by_observer=$false;movement_returned=$true;expected_point=@($Point.x,$Point.y);expected_row_id=$Point.id;expected_edit_id=$CommandId;expected_popup=$Point.popup.ToInt64();expected_bounds=@($Point.bounds.X,$Point.bounds.Y,$Point.bounds.Width,$Point.bounds.Height)}
 $report.command_hover_timeout=$sample
 try{
  Feature-Require ($ownsTemp -and !$script:browser.HasExited -and $featurePid -eq $script:browser.Id -and
   $featurePid -ne $ExpectedUserPid -and [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid) 'Hover observation lost its owned fixture.'
  $cursor=[PrivateNative]::PhysicalCursor();$sample.cursor=$cursor
  if($cursor -and $cursor.Count -eq 2){
   $hit=[AvenPinnedInput]::PhysicalHitWindow($cursor[0],$cursor[1]);$top=[AvenPinnedInput]::GetAncestor($hit,2)
   $sample.pointer_same_as_target=($cursor[0] -eq $Point.x -and $cursor[1] -eq $Point.y)
   $sample.pointer_hit=[ordered]@{hwnd=$hit.ToInt64();pid=[AvenPinnedInput]::Owner($hit);class=[AvenPinnedInput]::ClassName($hit);ga_root=$top.ToInt64();root_class=[AvenPinnedInput]::ClassName($top);direct_owner=[AvenPinnedInput]::ModalOwner($top).ToInt64();ga_rootowner=[AvenPinnedInput]::GetAncestor($top,3).ToInt64()}
  }
  $focus=Feature-Focus
  if($focus){$sample.focus=[ordered]@{id=$focus.id;front=$focus.front.ToInt64();native=$focus.native.ToInt64();native_class=[AvenPinnedInput]::ClassName($focus.native)}}
  $describe={param($Node)
   $bounds=$Node.Current.BoundingRectangle
   [ordered]@{id=($Node.GetRuntimeId()-join ',');status=$Node.Current.ItemStatus;enabled=$Node.Current.IsEnabled;offscreen=$Node.Current.IsOffscreen;bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height)}
  }
  try{$sample.cached_row=& $describe $Row}catch{$sample.cached_row_error=$_.Exception.GetBaseException().GetType().Name}
  try{
   $fresh=Feature-One $RowName $featureButton;$sample.fresh_target_present=[bool]$fresh
   if($fresh){$sample.fresh_row=& $describe $fresh;$sample.same_row_runtime_id=($sample.fresh_row.id -ceq $Point.id)}
  }catch{$sample.fresh_row_error=$_.Exception.GetBaseException().GetType().Name}
  $edit=Feature-One 'Search or Enter URL' $featureEdit;$sample.command_present=[bool]$edit
  if($edit){$sample.command_id=$edit.GetRuntimeId()-join ',';$sample.command_focused=$edit.Current.HasKeyboardFocus;$sample.query_length=([string](Field-Value $edit)).Length}
  $open=Feature-One 'Open URL' $featureButton
  if($open){$sample.navigation_row=& $describe $open}
  $rows=[Collections.Generic.List[object]]::new();$seen=@{}
  foreach($root in Feature-Roots){foreach($panel in $root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) 'Command bar'))){
   if($panel.Current.ProcessId -ne $featurePid -or $panel.Current.IsOffscreen){continue}
   foreach($node in $panel.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton))){
    $id=$node.GetRuntimeId()-join ','
    if(!$seen.ContainsKey($id) -and !$node.Current.IsOffscreen){$seen[$id]=$true;if($rows.Count -lt 16){$rows.Add((& $describe $node))}}
   }
  }}
  $sample.visible_command_buttons=$rows;$sample.visible_button_count=$seen.Count;$sample.buttons_truncated=($seen.Count -gt 16)
 }catch{$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
 # Observation only: UIA FromPoint/ancestry never admits a pointer or action.
 try{
  Feature-Require ($ownsTemp -and !$script:browser.HasExited -and $featurePid -ne $ExpectedUserPid -and
   [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid) 'XAML hit observation lost its owned fixture.'
  $physical=[PrivateNative]::PhysicalCursor()
  Feature-Require ($physical -and $physical.Count -eq 2) 'Physical cursor is unavailable for the read-only UIA hit.'
  $sample.xaml_cursor=$physical;$sample.xaml_node_limit=8
  $sample.xaml_chain=[Collections.Generic.List[object]]::new()
  $node=[System.Windows.Automation.AutomationElement]::FromPoint([System.Windows.Point]::new($physical[0],$physical[1]))
  $walker=[System.Windows.Automation.TreeWalker]::ControlViewWalker
  for($depth=0;$node -and $depth -lt 8;$depth++){
   $pidAtNode=$node.Current.ProcessId
   if($pidAtNode -ne $featurePid){$sample.xaml_foreign_pid_stop=$pidAtNode;break}
   $sample.xaml_chain.Add([ordered]@{id=($node.GetRuntimeId()-join ',');control_type=$node.Current.ControlType.ProgrammaticName;pid=$pidAtNode})
   $node=$walker.GetParent($node)
  }
  $sample.xaml_chain_limit_reached=($sample.xaml_chain.Count -eq 8 -and [bool]$node)
 }catch{$sample.xaml_hit_error=$_.Exception.GetBaseException().GetType().Name}
 try{
  Feature-Require ($ownsRun -and $ownsTemp -and !$script:browser.HasExited -and $featurePid -ne $ExpectedUserPid -and
   [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid) 'Hover composite lost the owned fixture.'
  $focused=Feature-Focus;$edit=Feature-One 'Search or Enter URL' $featureEdit
  Feature-Require ($focused -and $focused.id -ceq $CommandId -and $edit -and
   ($edit.GetRuntimeId()-join ',') -ceq $CommandId -and $edit.Current.HasKeyboardFocus) 'The existing composite focus guard is unavailable.'
  $parentRun=$run;$folder='command-hover-timeout';$run=Join-Path $parentRun $folder
  Feature-Require (!(Test-Path -LiteralPath $run)) 'The single hover-failure composite path is not fresh.'
  $null=New-Item -ItemType Directory -Path $run
  $count=$report.composites.Count
  Capture-CommandComposite $CommandId $(if($privateMode){'private-query'}else{'regular-query'})
  Feature-Require ($report.composites.Count -eq $count+1) 'One existing guarded hover-failure composite is required.'
  $capture=$report.composites[$count];$capture.name=$folder+'/'+$capture.name
  $sample.composite=[ordered]@{name=$capture.name;sha256=$capture.sha256;pre_and_post_owned_samples=$capture.pre_and_post_owned_samples;input_injected=$false}
 }catch{$sample.hover_composite_error=$_.Exception.GetBaseException().GetType().Name}
}

function Command-Hover($Row,[string]$CommandId,[string]$RowName) {
 $point=Command-Point -Row $Row -CommandId $CommandId -Purpose hover-before
 $edit=Command-EditById $CommandId;$queryBefore=[string](Field-Value $edit);$origin=Command-Point -Row $edit -CommandId $CommandId -Purpose hover-before
 $navigation=Feature-One 'Open URL' $featureButton
 Feature-Require ($navigation -and $navigation.Current.ItemStatus -ceq 'Selected' -and $Row.Current.ItemStatus -cne 'Selected') 'Hover needs the exact navigation row selected and target row unselected before arrangement.'
 $navigationId=$navigation.GetRuntimeId()-join ','
 Feature-Require ($origin.id -ceq $CommandId -and $origin.popup -eq $point.popup -and
  $origin.native_focus -eq $point.native_focus -and !$point.bounds.Contains([double]$origin.x,[double]$origin.y) -and
  ($origin.x -ne $point.x -or $origin.y -ne $point.y)) 'Hover needs a distinct command Edit origin outside the target row.'
 $report.command_hover_entry=[ordered]@{initial=[PrivateNative]::PhysicalCursor();origin=@($origin.x,$origin.y);target=@($point.x,$point.y);row_id=$point.id;command_id=$CommandId;popup=$point.popup.ToInt64();arrange_clicks=$false;query_before=$queryBefore;navigation_id=$navigationId}
 # Arrange a real entry using the same exact-popup pointer guard, without clicking.
 [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$origin.x,$origin.y,$true)
 $originCursor=[PrivateNative]::PhysicalCursor();$report.command_hover_entry.origin_observed=$originCursor
 Feature-Require ($originCursor -and $originCursor.Count -eq 2 -and $originCursor[0] -eq $origin.x -and
  $originCursor[1] -eq $origin.y) 'The hover origin was not physically reached.'
 $before=$point;$point=Command-Point -Row $Row -CommandId $CommandId -Purpose hover-before
 Feature-Require ($point.id -ceq $before.id -and $point.popup -eq $before.popup -and
  $point.bounds.Equals($before.bounds) -and $point.native_focus -eq $before.native_focus) 'Arranging hover changed the exact row, popup or source focus.'
 $focusAfterOrigin=Feature-Focus;$navigationAfterOrigin=Feature-One 'Open URL' $featureButton
 $report.command_hover_entry.query_after=$(if($focusAfterOrigin){[string](Field-Value $focusAfterOrigin.item)}else{$null})
 $report.command_hover_entry.target_unselected=($Row.Current.ItemStatus -cne 'Selected')
 Feature-Require ($focusAfterOrigin -and $focusAfterOrigin.id -ceq $CommandId -and
  $focusAfterOrigin.item.Current.HasKeyboardFocus -and $report.command_hover_entry.query_after -ceq $queryBefore) 'Hover arrangement changed the exact command Edit focus or query.'
 Feature-Require ($report.command_hover_entry.target_unselected -and $navigationAfterOrigin -and
  ($navigationAfterOrigin.GetRuntimeId()-join ',') -ceq $navigationId -and $navigationAfterOrigin.Current.ItemStatus -ceq 'Selected') 'Hover needs the same navigation row still selected and target row unselected after arrangement.'
 # The unchanged native helper authenticates the current command root owner;
 # the adapter separately authenticates private-to-regular ownership and focus.
 try{$report.command_hover_initial_cursor=[PrivateNative]::PhysicalCursor()}catch{$report.command_hover_initial_cursor_error=$_.Exception.GetBaseException().GetType().Name}
 [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$point.x,$point.y,$true)
 $targetCursor=[PrivateNative]::PhysicalCursor();$report.command_hover_entry.target_observed=$targetCursor
 Feature-Require ($targetCursor -and $targetCursor.Count -eq 2 -and $targetCursor[0] -eq $point.x -and
  $targetCursor[1] -eq $point.y -and ($targetCursor[0] -ne $originCursor[0] -or $targetCursor[1] -ne $originCursor[1])) 'Hover needs actual physical displacement into the target row.'
 $report.command_hover_entry.displacement=@(($targetCursor[0]-$originCursor[0]),($targetCursor[1]-$originCursor[1]))
 try{
 $null=Wait-For 'native hover selects the same owned command row' {$Row.Current.ItemStatus -ceq 'Selected'}
 }catch{
  $hoverFailure=$_
  try{Observe-CommandHoverTimeout -Row $Row -Point $point -CommandId $CommandId -RowName $RowName}catch{$report.hover_observer_error=$_.Exception.GetBaseException().GetType().Name}
  throw $hoverFailure
 }
 $after=Command-Point -Row $Row -CommandId $CommandId -Purpose hover-after
 Feature-Require ($after.id -ceq $point.id -and $after.popup -eq $point.popup -and
  $after.bounds.Equals($point.bounds) -and $after.native_focus -eq $point.native_focus) 'Hover changed the exact popup row or native source focus.'
}
function Command-ReverseTab([string]$CommandId) {
 $focus=Wait-For 'same owned Edit focus before reverse Tab' {$f=Feature-Focus;if($f -and $f.id -ceq $CommandId){$f}}
 [AvenPinnedInput]::PressTab($focus.front,$featurePid,$focus.native,$true)
}
function Command-Up([string]$CommandId) {
 $focus=Wait-For 'same owned Edit focus before Up' {$f=Feature-Focus;if($f -and $f.id -ceq $CommandId){$f}}
 [AvenPinnedInput]::PressUp($focus.front,$featurePid,$focus.native)
}
function Command-ReturnTab($Page,[ValidateSet('keyboard','click')][string]$Route) {
 Feature-Key ControlT
 $edit=Feature-Command;$id=$edit.GetRuntimeId()-join ','
 Feature-Require ((Field-Value $edit) -ceq '') 'Ctrl+T must start with an empty command field.'
 Feature-Type $edit 'Command'
 $strong=Command-Row ('Command retained '+$Page.token+', Switch to Tab')
 Feature-Require ($strong.Current.ItemStatus -ceq 'Selected') 'A strong title prefix did not select the retained page.'
 Feature-Type $edit ($seed.origin+'/feature-page') -Replace
 $literal=Command-Row 'Open URL'
 Feature-Require ($literal.Current.ItemStatus -ceq 'Selected') 'A matching retained tab displaced the typed URL.'
 $row=Command-Row ('Command retained '+$Page.token+', Switch to Tab')
 if(!$privateMode -and $Route -ceq 'keyboard' -and !$report.Contains('cached_row_captured')){
  Capture-CachedCommandArtwork $id row;$report.cached_row_captured=$true
 }
 if($Route -ceq 'keyboard'){
  Command-Hover -Row $row -CommandId $id -RowName ('Command retained '+$Page.token+', Switch to Tab')
  Command-Up $id
  $null=Wait-For 'Up selects the direct navigation row' {(Command-Row 'Open URL').Current.ItemStatus -ceq 'Selected'}
  Feature-Key Down $id
  $null=Wait-For 'Down selects the only matching retained open tab' {$row.Current.ItemStatus -ceq 'Selected'}
  Feature-Key Enter $id
 }else{
  $point=Command-Point -Row $row -CommandId $id -Purpose click-before
  [AvenPinnedInput]::ClickExactMenu($featureOwner,$featurePid,$point.popup,$point.x,$point.y)
 }
 $null=Wait-For 'accepted result returns the exact retained tab' {$page=Feature-Page;if($page -and $page.token -ceq $Page.token){$page}}
 $null=Feature-Retained $Page
}
function Capture-CachedCommandArtwork([string]$Id,[ValidateSet('row','badge')][string]$Part) {
 Feature-Require (!$privateMode -and $featureOwner -eq $regularOwner -and $report.cached_icon_seed) 'Cached artwork captures belong only to the seeded regular fixture.'
 $parentRun=$run;$folder='command-cached-'+$Part;$run=Join-Path $parentRun $folder
 Feature-Require (!(Test-Path -LiteralPath $run)) 'Cached artwork output must be fresh.'
 $null=New-Item -ItemType Directory -Path $run
 $count=$report.composites.Count
 Capture-CommandComposite $Id regular-query
 Feature-Require ($report.composites.Count -eq $count+1) 'One guarded cached-artwork composite is required.'
 $capture=$report.composites[$count];$capture.name=$folder+'/'+$capture.name
 $capture.artwork_part=$Part;$capture.seed_sha256=$report.cached_icon_seed.sha256
}
function Command-Provider([ValidateSet('regular','private')][string]$Kind) {
 Feature-Key ControlT
 $edit=Feature-Command;$id=$edit.GetRuntimeId()-join ','
 Feature-Type $edit 'Command Loopback'
 $provider=Command-Row 'Command Loopback, Press Tab to search'
 $search=Command-Row 'Search the Web'
 Feature-Require ($search.Current.ItemStatus -ceq 'Selected' -and $provider.Current.ItemStatus -cne 'Selected') 'A matching provider displaced the default web search.'
 Feature-Key Tab $id
 $edit=Command-EditById $id
 $remove=Wait-For 'native removable provider badge' {Feature-One 'Stop searching with Command Loopback' $featureButton}
 Feature-Require ((Field-Value $edit) -ceq '' -and $edit.Current.Name -ceq ('Search Command Loopback'+[char]0x2026)) 'Provider selection did not retain the same empty scoped native Edit.'
 if(!$privateMode){Capture-CachedCommandArtwork $id badge}
 Feature-Type $edit 'retained query'
 $caret=Command-Caret $edit
 Command-ReverseTab $id
 $removeId=$remove.GetRuntimeId()-join ','
 $null=Wait-For 'keyboard focus on exact provider-remove control' {$f=Feature-Focus;if($f -and $f.id -ceq $removeId){$f}}
 Feature-Key Space $removeId
 $edit=Command-EditById $id;$after=Command-Caret $edit
 Feature-Require (!(Feature-One 'Stop searching with Command Loopback' $featureButton) -and
  $after.text -ceq $caret.text -and $after.start -eq $caret.start -and $after.length -eq $caret.length) 'Removing the provider changed native query, caret, selection or Edit identity.'
 Feature-Type $edit 'Command Loopback' -Replace
 $provider=Command-Row 'Command Loopback, Press Tab to search'
 Feature-Key Tab $id
 $edit=Command-EditById $id
 Feature-Require ((Field-Value $edit) -ceq '') 'Reselected provider did not start empty.'
 Feature-Key Backspace $id
 $edit=Command-EditById $id
 Feature-Require (!(Feature-One 'Stop searching with Command Loopback' $featureButton) -and
  (Field-Value $edit) -ceq '' -and $edit.Current.Name -ceq 'Search or Enter URL') 'Empty Backspace failed to remove only provider scope.'
 Feature-Key Escape $id
 $null=Wait-For 'provider command has closed' {!(Feature-One 'Search or Enter URL' $featureEdit)}
 $report.functional.Add([ordered]@{context=$Kind;case='provider-tab-remove-empty-backspace';edit_id=$id;caret_before=$caret;caret_after=$after;native_input=$true})
}
function Test-CommandFunctional([ValidateSet('regular','private')][string]$Kind) {
 $feature.phase=$Kind+'-command-functional';$report.current_route=$feature.phase
 $before=Feature-Page;$bounds=[PrivateNative]::PhysicalFrame($before.viewport)
 Feature-Click $before.field $before.viewport
 $loads=@((Fixture-State).loads.'/feature-page').Count
 Feature-Key ControlT
 $edit=Feature-Command;$id=$edit.GetRuntimeId()-join ','
 $url=$seed.origin+'/feature-page?command=functional-'+$Kind
 Feature-Type $edit $url
 $open=Command-Row 'Open URL'
 Feature-Require ($open.Current.ItemStatus -ceq 'Selected') 'Typed loopback navigation is not the selected native result.'
 Require-MountedCommandPage $before $bounds
 Feature-Key Enter $id
 $next=Wait-For 'Enter opens the next actual loopback document' {$p=Feature-Page;if($p -and $p.token -cne $before.token){$p}}
 Feature-Click $next.field $next.viewport;Feature-Type $next.field ($Kind+' second command draft');$next=Feature-Page
 Feature-Require (@((Fixture-State).loads.'/feature-page').Count -eq $loads+1) 'The direct Enter route did not create exactly one loopback document.'
 Feature-Key ControlL
 $location=Feature-Command
 $selection=Command-Caret $location
 Feature-Require ($selection.text -ceq $url -and $selection.start -eq 0 -and $selection.length -eq $url.Length) 'Ctrl+L did not select the complete current URL.'
 Feature-Key Escape $selection.id
 $null=Wait-For 'Escape closes the location field' {!(Feature-One 'Search or Enter URL' $featureEdit)}
 $null=Feature-Retained $next
 Command-ReturnTab $before keyboard
 Feature-Require (([PrivateNative]::PhysicalFrame($before.viewport)).Equals($bounds)) 'Result selection resized the original web viewport.'
 Command-ReturnTab $next click;Command-ReturnTab $before keyboard
 $report.functional.Add([ordered]@{context=$Kind;case='native-query-down-enter-and-retained-tab';direct_url=$url;retained_document=$before.token;retained_draft=$before.value;new_document=$next.token;native_hover_up_down_and_click=$true;no_retained_reload=$true})
 Command-Provider $Kind
 $null=Feature-Retained $before
 Feature-Require (@((Fixture-State).loads.'/feature-page').Count -eq $loads+1) 'Selection/provider interactions reloaded or created another loopback page.'
}

function Observe-PrivateBootstrap([ValidateSet('before-enter','after-enter','after-document-wait')][string]$Phase) {
 if(!$report.Contains('private_bootstrap')){$report.private_bootstrap=[Collections.Generic.List[object]]::new()}
 if($report.private_bootstrap.Count -ge 3){return}
 if($Phase -ceq 'before-enter'){$report.current_route='private-bootstrap'}
 $sample=[ordered]@{phase=$Phase;utc=[DateTime]::UtcNow.ToString('o');non_atomic_observation=$true;content_free=$true}
 $report.private_bootstrap.Add($sample)
 try{
  Feature-Require ($ownsTemp -and $privateMode -and $owner -eq $privateOwner -and
   $featureOwner -eq $privateOwner -and $browserPid -ne $ExpectedUserPid -and
   $script:browser.Id -eq $browserPid -and !$script:browser.HasExited -and
   [AvenPinnedInput]::Owner($privateOwner) -eq $browserPid -and
   [AvenPinnedInput]::ModalOwner($privateOwner) -eq $regularOwner) 'Bootstrap observation lost the owned private fixture.'
  $live=Get-Process -Id $browserPid
  try{Feature-Require ($live.StartTime.ToUniversalTime().Ticks.ToString() -ceq $titleFixtureBirth -and
   $live.MainModule.FileName -ieq $exe) 'Bootstrap observation lost its exact fixture process birth.'}finally{$live.Dispose()}
  $sample.owned=$true;$front=[AvenPinnedInput]::GetForegroundWindow();$focus=[AvenPinnedInput]::FocusedWindow($privateOwner)
  $sample.foreground_is_private_owner=($front -eq $privateOwner)
  $sample.foreground_is_direct_popup=([AvenPinnedInput]::Owner($front) -eq $browserPid -and
   [AvenPinnedInput]::ClassName($front) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and [AvenPinnedInput]::ModalOwner($front) -eq $privateOwner)
  $sample.native_focus_owned=([AvenPinnedInput]::Owner($focus) -eq $browserPid)
  if($sample.native_focus_owned){$sample.native_focus_class=[AvenPinnedInput]::ClassName($focus)}
  $edit=Feature-One 'Search or Enter URL' $featureEdit;$sample.command_present=[bool]$edit
  if($edit){$sample.command_focused=$edit.Current.HasKeyboardFocus;$sample.query_length=([string](Field-Value $edit)).Length}
  $open=Feature-One 'Open URL' $featureButton
  $sample.open_url_present=[bool]$open;$sample.open_url_enabled=($open -and $open.Current.IsEnabled)
  $sample.open_url_selected=($open -and $open.Current.ItemStatus -ceq 'Selected')
  $panels=@(foreach($root in Feature-Roots){foreach($panel in $root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) 'Command bar'))){if($panel.Current.ProcessId -eq $browserPid -and !$panel.Current.IsOffscreen){$panel}}})
  $sample.command_panel_count=$panels.Count
  if($panels.Count -eq 1){$rows=@($panels[0].FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::ControlTypeProperty) $featureButton)));$sample.result_buttons=$rows.Count;$sample.selected_buttons=@($rows|Where-Object {$_.Current.ItemStatus -ceq 'Selected'}).Count}
  $views=@(foreach($view in [AvenPinnedInput]::ChromiumChildren($privateOwner,$browserPid)){if([AvenPinnedInput]::GetParent($view) -eq $privateOwner -and [AvenPinnedInput]::ClassName($view) -ceq 'Chrome_WidgetWin_1'){$view}})
  $sample.viewport_count=$views.Count
  $sample.viewports=@($views|Select-Object -First 2|ForEach-Object {$bounds=[PrivateNative]::PhysicalFrame($_);[ordered]@{hwnd=$_.ToInt64();visible=[AvenPinnedInput]::IsWindowVisible($_);enabled=[AvenPinnedInput]::IsWindowEnabled($_);parent_is_private=([AvenPinnedInput]::GetParent($_) -eq $privateOwner);frame=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height)}})
 }catch{$sample.observation_error=$_.Exception.GetBaseException().GetType().Name}
}
function Close-OwnedPrivateCommandFixture {
 $report.current_route='owned-private-normal-close'
 # The existing full guard checks disposable profile path, PID/birth/executable,
 # private HWND/root/regular owner/thread, foreground and idle default desktop.
 Assert-PrivateTitleFixture
 $before=Feature-Retained $original
 $root=[Windows.Automation.AutomationElement]::FromHandle($privateOwner);$id=$root.GetRuntimeId()-join ','
 Feature-Require ($root.Current.ProcessId -eq $browserPid -and
  [IntPtr]$root.Current.NativeWindowHandle -eq $privateOwner -and !$root.Current.IsOffscreen) 'The exact normal private-close root changed.'
 $window=$root.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern)
 Feature-Require (!$window.Current.IsModal) 'The fixture close target must be its owned nonmodal private window.'
 Assert-PrivateTitleFixture
 Feature-Require (($root.GetRuntimeId()-join ',') -ceq $id -and
  [IntPtr]$root.Current.NativeWindowHandle -eq $privateOwner) 'The exact private-close root changed before its normal request.'
 $target=$privateOwner;$window.Close()
 $null=Wait-For 'the exact normally closed private fixture HWND retires' {![AvenPinnedInput]::IsWindow($target)}
 Feature-Require (!$script:browser.HasExited -and [AvenPinnedInput]::Owner($regularOwner) -eq $browserPid -and
  [AvenPinnedInput]::IsWindowVisible($regularOwner) -and [AvenPinnedInput]::IsWindowEnabled($regularOwner)) 'Normal private close retired the regular fixture unexpectedly.'
 $report.private_normal_close=[ordered]@{hwnd=$target.ToInt64();pid=$browserPid;birth=$titleFixtureBirth;normal_window_pattern_close=$true;retired=$true;private_document_retained_before_close=$true;private_draft_retained_before_close=$true;input_target_was_protected_user=$false}
}

function Capture-CommandPair([ValidateSet('regular','private')][string]$Kind) {
 if($Kind -ceq 'private'){Assert-PrivateTitleFixture}
 $before=$original;$bounds=[PrivateNative]::PhysicalFrame($before.viewport)
 Feature-Key ControlT
 $field=Feature-Command;$id=$field.GetRuntimeId()-join ','
 Feature-Require ((Field-Value $field) -ceq '') 'New Tab command did not open with an empty query.'
 $hold=[Diagnostics.Stopwatch]::StartNew()
 $null=Wait-For 'same focused command and mounted page through its existing settle observation' {
  $current=Feature-Command
  Feature-Require (($current.GetRuntimeId()-join ',') -ceq $id) 'Command Edit identity changed during entry.'
  Require-MountedCommandPage $before $bounds
  $hold.ElapsedMilliseconds -ge 300
 }
 $report.current_route=$Kind+'-empty';Capture-CommandComposite $id ($Kind+'-empty');Require-MountedCommandPage $before $bounds
 $query=$seed.origin+'/feature-page#command-capture'
 Feature-Type $field $query -Replace
 $report.current_route=$Kind+'-query';Capture-CommandComposite $id ($Kind+'-query');Require-MountedCommandPage $before $bounds
 $restoreHolder=[ordered]@{first_recorded=$false;last_focus=$null};$restoreWaitFailure=$null
 $null=Observe-CommandRestore -ContextName $Kind -SamplePhase 'before-Escape' -PageSnapshot $before -FocusSample (Feature-Focus)
 Feature-Key Escape $id
 try{
  $null=Wait-For 'command retires and restores the same original page field focus' {
   $focus=Feature-Focus
   $restoreHolder.last_focus=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');id=$(if($focus){$focus.id}else{$null});native=$(if($focus){$focus.native.ToInt64()}else{$null});front=$(if($focus){$focus.front.ToInt64()}else{$null})}
   if(!$restoreHolder.first_recorded){$restoreHolder.first_recorded=$true;$null=Observe-CommandRestore -ContextName $Kind -SamplePhase 'first-post-Escape-poll' -PageSnapshot $before -FocusSample $focus}
   !(Feature-One 'Search or Enter URL' $featureEdit) -and $focus -and $focus.front -eq $featureOwner -and $focus.id -ceq $before.id
  }
 }catch{$restoreWaitFailure=$_;throw $restoreWaitFailure}
 finally{
  try{$endSample=Observe-CommandRestore -ContextName $Kind -SamplePhase 'after-restore-wait' -PageSnapshot $before -FocusSample (Feature-Focus);if($endSample){$endSample.last_wait_focus=$restoreHolder.last_focus;$endSample.original_wait_failed=[bool]$restoreWaitFailure}}catch{$report.restore_observation_error=$_.Exception.GetBaseException().GetType().Name}
 }
 $null=Feature-Retained $before
 if($Kind -ceq 'private'){Assert-PrivateTitleFixture}
 Feature-Require (([PrivateNative]::PhysicalFrame($before.viewport)).Equals($bounds)) 'Command dismissal changed the retained viewport rectangle.'
 $report.command_observations.Add([ordered]@{context=$Kind;query=$query;owner=$owner.ToInt64();viewport=$before.viewport.ToInt64();viewport_bounds=@($bounds.X,$bounds.Y,$bounds.Width,$bounds.Height);document=$before.token;draft=$before.value;entry_empty=$true;query_typed=$true;escape_focus_and_document_restored=$true;mounted_visible_and_same_rectangle=$true;input_during_capture=$false})
}
try{
 try{$owned=$lease.WaitOne(0)}catch [Threading.AbandonedMutexException]{$lease.ReleaseMutex();throw 'Abandoned native lease.'};if(!$owned){throw 'Native lease busy.'}
 $run=Join-Path '\\Mac\AvenTestResults' $FreshOutputLeaf;if(Test-Path -LiteralPath $run){throw 'Fresh task output required; no retry.'}
 $null=New-Item -ItemType Directory -Path $run;$ownsRun=$true;$reportRoot=$run
 $temp=Join-Path ([IO.Path]::GetTempPath()) ('aven-drawer-'+[Guid]::NewGuid().ToString('N'));$null=New-Item -ItemType Directory -Path $temp;$ownsTemp=$true
 $data=Join-Path $temp 'browser';$null=New-Item -ItemType Directory -Path $data;$workspace=Join-Path $data 'Default\Workspace.json'
 $caseServer=Join-Path $repo 'platforms\windows\Tests\pinned_library_fixture.py'
 $childFixture=Join-Path $repo 'platforms\windows\Tests\pinned_child_fixture.py'
 foreach($pin in @(@($caseServer,'E4AC9998AC7F12EAB423FF8813B72C73F9AD45FBFE9FBB124F4715954B99BED1'),@($childFixture,'E8F924811886DCFECA15BD45E0154AE50BDDD00B3F9F20384B9342A7E06AB495'))){if((Get-FileHash -LiteralPath $pin[0]).Hash -cne $pin[1]){throw 'Canonical Library fixture changed.'}}
 $seedCode=@'
import importlib.util,json,sys
from pathlib import Path
source,module,root,dock=sys.argv[1:];spec=importlib.util.spec_from_file_location('aven_library',source);library=importlib.util.module_from_spec(spec);spec.loader.exec_module(library)
original_load=library.load
def input_page(token):
 return r'''<!doctype html><meta charset=utf-8><title>Command retained TOKEN</title>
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
 foreach($profileEntry in $theme.profiles){
  if(!$profileEntry.preferences){$profileEntry|Add-Member NoteProperty preferences ([pscustomobject]@{})}
  $profileEntry.preferences|Add-Member NoteProperty suggestions $false -Force
  $profileEntry.preferences|Add-Member NoteProperty searchProviders @([pscustomobject]@{id=[Guid]::NewGuid().ToString().ToUpperInvariant();name='Command Loopback';queryURL=($seed.origin+'/feature-page?command=provider&q={query}')}) -Force
 }
 $faviconPath=Join-Path $repo 'platforms\windows\Tests\fixtures\sidebar-favicon-192.png'
 $faviconHash='982A0796859F2C19BFC44BF659E7E6EAB432B4765A023529B593395A02621CDE'
 Feature-Require ((Get-FileHash -LiteralPath $faviconPath).Hash -ceq $faviconHash) 'The verified owned 192px fixture icon changed.'
 $image=[Drawing.Bitmap]::new($faviconPath)
 try{Feature-Require ($image.Width -eq 192 -and $image.Height -eq 192) 'The saved fixture must remain a 192px square PNG.'}finally{$image.Dispose()}
 $iconTabs=@($selected[0].tabs|Where-Object {$_.id -ceq $selected[0].selectedTabID})
 Feature-Require ($iconTabs.Count -eq 1 -and $iconTabs[0].url -ceq ($seed.origin+'/feature-page')) 'The same-profile current-space icon target changed.'
 $iconTabs[0]|Add-Member NoteProperty faviconData ([Convert]::ToBase64String([IO.File]::ReadAllBytes($faviconPath))) -Force
 $report.cached_icon_seed=[ordered]@{sha256=$faviconHash;tab=$iconTabs[0].id;profile=$selected[0].profileID;schema='AvenTab.faviconData Data base64';width=192;height=192;regular_only=$true}
 [IO.File]::WriteAllText($workspace,($theme|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
 $browserArguments=@('--aven-desktop','--aven-winui-island','--aven-desktop-swift','--aven-pinned-private-window','--force-renderer-accessibility','--enable-logging','--lang=en-US','--mute-audio',('--user-data-dir="'+$data+'"'),('--log-file="'+(Join-Path $temp 'chrome_debug.log')+'"'))
 $script:browser=Start-Process -FilePath $exe -ArgumentList $browserArguments -WorkingDirectory (Split-Path $exe) -PassThru;$null=$script:browser.get_Handle();$browserPid=$script:browser.Id
 $titleFixtureBirth=$script:browser.StartTime.ToUniversalTime().Ticks.ToString()
 $owner=Wait-For 'owned visible primary' {if($script:browser.HasExited){throw 'Owned browser exited.'};$h=[AvenPinnedInput]::VisiblePrimary($browserPid);if($h -ne [IntPtr]::Zero){$h}};$regularOwner=$owner;$privateOwner=[IntPtr]::Zero;$privateMode=$false
 $activationReturned=[AvenPinnedInput]::SetForegroundWindow($owner)
 try{$null=Wait-For 'exact owned foreground' {[AvenPinnedInput]::GetForegroundWindow() -eq $owner}}
 catch{
  $activationFailure=$_
  $report.activation_timeout=[ordered]@{utc=[DateTime]::UtcNow.ToString('o');set_foreground_returned=[bool]$activationReturned;non_atomic_observation=$true;input_injected_by_observer=$false}
  try{
   $front=[AvenPinnedInput]::GetForegroundWindow()
   $report.activation_timeout.front=[ordered]@{hwnd=$front.ToInt64();pid=[AvenPinnedInput]::Owner($front);class=[AvenPinnedInput]::ClassName($front)}
   $report.activation_timeout.default_input_desktop=[AvenPinnedInput]::IsDefaultInputDesktop()
   $report.activation_timeout.owner=[ordered]@{hwnd=$owner.ToInt64();expected_pid=$browserPid;pid=[AvenPinnedInput]::Owner($owner);exists=[AvenPinnedInput]::IsWindow($owner);class=[AvenPinnedInput]::ClassName($owner);visible=[AvenPinnedInput]::IsWindowVisible($owner);enabled=[AvenPinnedInput]::IsWindowEnabled($owner);iconic=[AvenPinnedInput]::IsIconic($owner);ga_root=[AvenPinnedInput]::GetAncestor($owner,2).ToInt64();browser_exited=$script:browser.HasExited;expected_birth=$titleFixtureBirth}
  }catch{$report.activation_timeout.observation_error=$_.Exception.GetBaseException().GetType().Name}
  throw $activationFailure
 }
 $featureOwner=$owner;$featurePrimary=$owner;$featurePid=$browserPid;$featureEdit=[Windows.Automation.ControlType]::Edit;$featureButton=[Windows.Automation.ControlType]::Button;$featureMenuItem=[Windows.Automation.ControlType]::MenuItem
 $feature=[ordered]@{phase='command-incumbent-capture';checks=[Collections.Generic.List[string]]::new()}
 $original=Wait-For 'same neutral retained document' {Feature-Page};Feature-Click $original.field $original.viewport;$null=Wait-For 'original field focused' {$f=Feature-Focus;if($f -and $f.id -ceq $original.id){$f}}
 $regularOriginal=$original
 Feature-Click $original.field $original.viewport;Feature-Type $original.field 'regular command retained draft'
 $original=Feature-Page;$regularOriginal=$original
 Capture-CommandPair regular
 Feature-Key ControlShiftN
 $privateOwner=Wait-For 'one directly owned foreground private fixture' {
  $candidates=@([AvenPinnedInput]::PrivateWindowCandidates($browserPid)|Where-Object {
   [AvenPinnedInput]::ModalOwner($_) -eq $regularOwner -and [AvenPinnedInput]::GetForegroundWindow() -eq $_ -and [AvenPinnedInput]::IsWindowVisible($_)})
  if($candidates.Count -eq 1){$candidates[0]}
 }
 $owner=$privateOwner;$featureOwner=$owner;$privateMode=$true;$feature.phase='private-command-incumbent-capture'
 Assert-PrivateTitleFixture
 $search=Wait-For 'actual private home search button' {Feature-One 'Search or enter a URL' $featureButton}
 Click-PrivateTitleNode $search
 $field=Feature-Command;$fieldId=$field.GetRuntimeId()-join ','
 Feature-Type $field ($seed.origin+'/feature-page')
 Observe-PrivateBootstrap before-enter
 Feature-Key Enter $fieldId
 Observe-PrivateBootstrap after-enter
 try{$original=Wait-For 'the live owned private loopback document' {Feature-Page}}
 finally{Observe-PrivateBootstrap after-document-wait}
 Feature-Click $original.field $original.viewport;Feature-Type $original.field 'private titlebar retained draft'
 $original=Feature-Page
 $report.original=[ordered]@{owner=$owner.ToInt64();viewport=$original.viewport.ToInt64();document=$original.token;edit_id=$original.id;draft=$original.value}

 Capture-CommandPair private
 $state=Fixture-State
 Feature-Require (@($state.loads.'/feature-page').Count -eq 2 -and $state.loads.'/feature-page'[0] -ceq $regularOriginal.token -and
  $state.loads.'/feature-page'[1] -ceq $original.token) 'Command capture replaced or reloaded either owned document.'
 Feature-Require ($report.composites.Count -eq 4 -and $report.command_observations.Count -eq 2) 'All four incumbent command composites are required.'
 # Preserve the original four composites and strict Escape assertions first.
 Test-CommandFunctional private
 Close-OwnedPrivateCommandFixture
 $owner=$regularOwner;$featureOwner=$owner;$privateMode=$false;$original=$regularOriginal
 [AvenPinnedInput]::SetForegroundWindow($owner)|Out-Null
 $null=Wait-For 'same owned regular foreground after private functional cases' {[AvenPinnedInput]::GetForegroundWindow() -eq $owner}
 $null=Feature-Retained $regularOriginal
 Test-CommandFunctional regular
 $report.fixture_state=Fixture-State;$report.status='completed_pending_command_visual_review'
 $report.not_run=@('pending-response CtrlT/L: no existing Library page gate','Enter-second-key during fade: no unchanged guarded batch helper','popup in/out motion cadence','private Library Back focus','user profile or user-window input','full suite')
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
if($report.status -cne 'completed_pending_command_visual_review' -or !$report.cleanup.retired){exit 1}
