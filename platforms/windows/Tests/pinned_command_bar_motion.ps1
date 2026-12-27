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
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($inputSource))
$privateNative=Join-Path $repo 'platforms\windows\Tests\pinned_private_native.cs'
if((Get-FileHash -LiteralPath $privateNative).Hash -cne 'E461E540982E14CDE6FEE95A49BDF0E43100233BDEF4B93319A5CECD6D13A162'){throw 'Existing physical-client/caption helper changed.'}
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($privateNative))
$featureSource=Join-Path $repo 'platforms\windows\Tests\pinned_features.ps1'
if((Get-FileHash -LiteralPath $featureSource).Hash -cne '71A6BD429FBBA013E1751F59F7163B932D7EA6AE27B6744D1A41580DB2360C6F'){throw 'Exact canonical feature helpers changed.'}
foreach($sourceSet in @(@($main,@('Wait-For','Stop-OwnedFixtureProcesses','Property','Find-Named','Field-Value','Fixture-State','Saved-Workspace','Pin-PixelDigest','Require-PinCaptureOwner','Record-PinMotion')), @($featureSource,@('Feature-Require','Feature-Roots','Feature-Controls','Feature-One','Feature-Focus','Feature-OwnedFailureCapture','Feature-Key','Feature-Click','Feature-Button','Feature-Page','Feature-Retained','Feature-Command','Feature-Type','Feature-Navigate')))){
 $tokens=$null;$errors=$null;$ast=[Management.Automation.Language.Parser]::ParseFile($sourceSet[0],[ref]$tokens,[ref]$errors)
 if($errors.Count){throw ($errors.Message -join '; ')}
 foreach($name in $sourceSet[1]){
  $definitions=@($ast.FindAll({param($node)$node -is [Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -ceq $name},$true))
  if($definitions.Count -ne 1){throw 'Exact existing function definition is missing or ambiguous.'}
  $definition=$definitions[0].Extent.Text
  if($name -ceq 'Require-PinCaptureOwner'){$definition=$definition.Replace('function Require-PinCaptureOwner(', 'function Require-OriginalPinCaptureOwner(')}
  if($name -ceq 'Record-PinMotion'){
   $definition=$definition.Replace('function Record-PinMotion(', 'function Record-CommandMotion(')
   $oldNames="[ValidateSet('space-work','space-personal','sidebar-hide','sidebar-show','demo-selected-b-pins','demo-background-a-essential','demo-tile-reorder','demo-page-ghost')]"
   if(!$definition.Contains($oldNames)){throw 'The exact existing motion stem declaration changed.'}
   $definition=$definition.Replace($oldNames,"[ValidateSet('regular-command-cycle','regular-command-rapid','private-command-cycle','private-command-rapid')]")
  }
  . ([scriptblock]::Create($definition))
 }
}
if(![AvenPinnedInput]::IsDefaultInputDesktop()){throw 'Default input desktop unavailable.'}
$lease=[Threading.Mutex]::new($false,'Local\AvenPinnedArm64FocusRelink');$owned=$false
$script:browser=$null;$fixture=$null;$temp=$null;$run=$null;$workspace=$null;$ownsRun=$false;$ownsTemp=$false;$reportRoot=$null
$script:captureEvidencePending=$false
$report=[ordered]@{status='starting';scope='Owned command composites, exact Escape focus, existing owner-only recording brackets';current_route='setup';composites=[Collections.Generic.List[object]]::new();command_observations=[Collections.Generic.List[object]]::new();motion=[Collections.Generic.List[object]]::new();alpha_traces=[Collections.Generic.List[object]]::new();motion_alpha_qualified=[Collections.Generic.List[object]]::new()}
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
   $command=Feature-Command;$cb=$command.Current.BoundingRectangle
   $points=@([Drawing.Point]::new($area.Left,$area.Top),[Drawing.Point]::new($area.Right-1,$area.Top),[Drawing.Point]::new($area.Left,$area.Bottom-1),[Drawing.Point]::new($area.Right-1,$area.Bottom-1),[Drawing.Point]::new($area.Left+$area.Width/2,$area.Top+$area.Height/2),[Drawing.Point]::new($cb.Left+$cb.Width/2,$cb.Top+$cb.Height/2))
   $guard={
    $current=Feature-Command;$front=[AvenPinnedInput]::GetForegroundWindow()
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

# The sole additional native API is read-only. Every sample is qualified as the
# exact owned command scrim before and after the read; absence on close is logged.
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class AvenCommandAlphaRead {
 [DllImport("user32.dll", SetLastError=true)]
 private static extern bool GetLayeredWindowAttributes(IntPtr hwnd, out uint key, out byte alpha, out uint flags);
 public static int Read(IntPtr hwnd) {
  uint key, flags; byte alpha;
  return GetLayeredWindowAttributes(hwnd, out key, out alpha, out flags) && (flags & 2) != 0 ? alpha : -1;
 }
}
'@
function Command-AlphaScene {
 $front=[AvenPinnedInput]::GetForegroundWindow()
 Feature-Require ([AvenPinnedInput]::IsDefaultInputDesktop() -and !$script:browser.HasExited -and
  $script:browser.Id -eq $featurePid -and $featurePid -ne $ExpectedUserPid -and
  [AvenPinnedInput]::Owner($featureOwner) -eq $featurePid -and
  [AvenPinnedInput]::GetAncestor($featureOwner,2) -eq $featureOwner -and
  [AvenPinnedInput]::IsWindowVisible($featureOwner) -and [AvenPinnedInput]::IsWindowEnabled($featureOwner) -and
  ![AvenPinnedInput]::IsIconic($featureOwner) -and
  ($front -eq $featureOwner -or ([AvenPinnedInput]::Owner($front) -eq $featurePid -and
   [AvenPinnedInput]::ClassName($front) -ceq 'Microsoft.UI.Content.PopupWindowSiteBridge' -and
   [AvenPinnedInput]::ModalOwner($front) -eq $featureOwner -and
   [AvenPinnedInput]::IsWindowVisible($front) -and [AvenPinnedInput]::IsWindowEnabled($front)))) 'Alpha observation lost exact foreground/default-desktop owner.'
 if($privateMode){Feature-Require ($featureOwner -eq $privateOwner -and
  [AvenPinnedInput]::ModalOwner($privateOwner) -eq $regularOwner) 'Alpha observation lost its direct private owner.'}
}
function Command-Scrim {
 $matchedItems=@(foreach($item in [AvenPinnedInput]::NormalOwnedWindows($featurePid)){
  if([AvenPinnedInput]::ClassName($item) -ceq 'AvenCommandScrim' -and
   [AvenPinnedInput]::ModalOwner($item) -eq $featureOwner -and
   [AvenPinnedInput]::IsWindowVisible($item)){$item}
 })
 Feature-Require ($matchedItems.Count -le 1) 'More than one exact owned command scrim is visible.'
 if($matchedItems.Count -eq 1){$matchedItems[0]}else{[IntPtr]::Zero}
}
function Command-ReadAlpha([IntPtr]$Scrim) {
 Command-AlphaScene
 [int]$ownerPid=0;[int]$scrimPid=0
 $thread=[AvenPinnedInput]::GetWindowThreadProcessId($featureOwner,[ref]$ownerPid)
 $scrimThread=[AvenPinnedInput]::GetWindowThreadProcessId($Scrim,[ref]$scrimPid)
 Feature-Require ($Scrim -ne [IntPtr]::Zero -and $thread -ne 0 -and $scrimThread -eq $thread -and
  $ownerPid -eq $featurePid -and $scrimPid -eq $featurePid -and
  [AvenPinnedInput]::ClassName($Scrim) -ceq 'AvenCommandScrim' -and
  [AvenPinnedInput]::ModalOwner($Scrim) -eq $featureOwner -and
  [AvenPinnedInput]::IsWindowVisible($Scrim) -and [AvenPinnedInput]::IsWindowEnabled($Scrim)) 'The exact layered scrim changed before the read.'
 $alpha=[AvenCommandAlphaRead]::Read($Scrim)
 Feature-Require ($alpha -ge 1 -and $alpha -le 255 -and
  [AvenPinnedInput]::Owner($Scrim) -eq $featurePid -and
  [AvenPinnedInput]::ClassName($Scrim) -ceq 'AvenCommandScrim' -and
  [AvenPinnedInput]::ModalOwner($Scrim) -eq $featureOwner -and
  [AvenPinnedInput]::IsWindowVisible($Scrim)) 'The exact layered scrim changed during its non-atomic read.'
 Command-AlphaScene
 $alpha
}
function Command-TraceAlpha([ValidateSet('open','close')][string]$Phase,$Page,$Bounds,[IntPtr]$Expected=[IntPtr]::Zero) {
 $clock=[Diagnostics.Stopwatch]::StartNew();$samples=[Collections.Generic.List[object]]::new();$scrim=$Expected
 do{
  Command-AlphaScene;Require-MountedCommandPage $Page $Bounds
  $current=Command-Scrim;$alpha=$null
  if($current -ne [IntPtr]::Zero){
   if($scrim -eq [IntPtr]::Zero){$scrim=$current}
   Feature-Require ($current -eq $scrim) 'A different command scrim appeared inside the bounded alpha observation.'
   $alpha=Command-ReadAlpha $current
  }
  $samples.Add([ordered]@{elapsed_ms=$clock.Elapsed.TotalMilliseconds;qpc=[Diagnostics.Stopwatch]::GetTimestamp();hwnd=$current.ToInt64();alpha=$alpha;native_visible=($current -ne [IntPtr]::Zero)})
  Start-Sleep -Milliseconds 4
 }while($clock.ElapsedMilliseconds -lt 250 -and $samples.Count -lt 64)
 $trace=[ordered]@{context=$(if($privateMode){'private'}else{'regular'});phase=$Phase;owner=$featureOwner.ToInt64();pid=$featurePid;scrim=$scrim.ToInt64();samples=$samples;non_atomic_observation=$true;input_from_observer=$false;bounded_ms=250;viewport_rectangle_preserved=$true;claim='Native owned-scrim alpha only; no popup-panel pixels or frame-rate claim.'}
 $report.alpha_traces.Add($trace)
 $trace
}
function Command-VerifyAlpha($Open,$Close,[int]$Full) {
 $opening=@($Open.samples|Where-Object {$null -ne $_.alpha}|ForEach-Object {[int]$_.alpha})
 $closing=@($Close.samples|Where-Object {$null -ne $_.alpha}|ForEach-Object {[int]$_.alpha})
 Feature-Require ($Open.scrim -ne 0 -and $Open.scrim -eq $Close.scrim -and $Full -gt 1 -and
  @($opening|Where-Object {$_ -gt 1 -and $_ -lt $Full}).Count -gt 0 -and
  @($opening|Where-Object {$_ -eq $Full}).Count -gt 0 -and
  @($closing|Where-Object {$_ -gt 1 -and $_ -lt $Full}).Count -gt 0 -and
  @($Close.samples|Where-Object {!$_.native_visible}).Count -gt 0) 'Native open/close intermediate alpha was not observed; motion remains unqualified, without inferring an application defect.'
 for($i=1;$i -lt $opening.Count;$i++){Feature-Require ($opening[$i] -ge $opening[$i-1]) 'Observed open alpha regressed.'}
 for($i=1;$i -lt $closing.Count;$i++){Feature-Require ($closing[$i] -le $closing[$i-1]) 'Observed close alpha increased.'}
 $report.motion_alpha_qualified.Add([ordered]@{context=$Open.context;native_intermediate_open=$true;native_intermediate_close=$true;final_alpha=$Full;closed_scrim_retired=$true;popup_panel_motion_verified=$false})
}

# Reuse the canonical owned recorder and its timestamp/raw-to-PNG brackets.
# Capture the owner only: the separate command popup/scrim are represented by
# the unchanged six-point composites, not by a claim about these WGC pixels.
function Require-PinCaptureOwner([string]$Tool) {
 if(!$privateMode){Require-OriginalPinCaptureOwner $Tool;return}
 Assert-PrivateTitleFixture
 $file=Get-Item -LiteralPath $Tool -Force
 Feature-Require (!$Tool.StartsWith('\\') -and !$file.PSIsContainer -and
  !(($file.Attributes) -band [IO.FileAttributes]::ReparsePoint) -and
  (Get-FileHash -LiteralPath $Tool).Hash -ieq $CaptureHelperSha256) 'The exact local private owner recorder changed.'
}
function Command-Cycle([ValidateSet('regular','private')][string]$Kind,[switch]$Rapid) {
 $before=Feature-Page;$bounds=[PrivateNative]::PhysicalFrame($before.viewport)
 Feature-Click $before.field $before.viewport
 $stem=$Kind+'-command-'+$(if($Rapid){'rapid'}else{'cycle'})
 $report.current_route=$stem
 $clip=Record-CommandMotion $stem -Clips $report.motion -Action {
  Feature-Key ControlT
  if(!$Rapid){$openTrace=Command-TraceAlpha -Phase open -Page $before -Bounds $bounds}
  $edit=Feature-Command;$id=$edit.GetRuntimeId()-join ','
  Feature-Require ((Field-Value $edit) -ceq '') 'Motion entry must be the empty focused native command.'
  Require-MountedCommandPage $before $bounds
  if(!$Rapid){$scrim=Command-Scrim;$full=Command-ReadAlpha $scrim}
  Feature-Key Escape $id
  if(!$Rapid){$closeTrace=Command-TraceAlpha -Phase close -Page $before -Bounds $bounds -Expected $scrim;Command-VerifyAlpha -Open $openTrace -Close $closeTrace -Full $full}
  if($Rapid){
   # No added settle delay between Escape and the guarded reopen action.
   Feature-Key ControlT
   $reopened=Feature-Command;$reopenedId=$reopened.GetRuntimeId()-join ','
   Feature-Require ((Field-Value $reopened) -ceq '') 'Rapid reopen did not keep the native empty command.'
   Require-MountedCommandPage $before $bounds
   Feature-Key Escape $reopenedId
  }
  $null=Wait-For 'cycle closes its command and returns the exact retained field' {
   $focus=Feature-Focus
   !(Feature-One 'Search or Enter URL' $featureEdit) -and $focus -and
    $focus.front -eq $featureOwner -and $focus.id -ceq $before.id
  }
  $null=Feature-Retained $before
  Require-MountedCommandPage $before $bounds
  [ordered]@{context=$Kind;rapid=[bool]$Rapid;retained_document=$before.token;retained_field=$before.id;retained_draft=$before.value;viewport=$before.viewport.ToInt64();same_visible_viewport_rectangle=$true;exact_field_focus_restored=$true}
 }
 $clip.scope='Existing owner-only WGC recording with strict before/action/after timestamps. Separate popup/scrim pixels are absent; consult the six-point guarded composites. No FPS, cadence, smoothness, interrupted-transition or reduced-motion qualification.'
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
 [IO.File]::WriteAllText($workspace,($theme|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
 $browserArguments=@('--aven-desktop','--aven-winui-island','--aven-desktop-swift','--aven-pinned-private-window','--force-renderer-accessibility','--enable-logging','--lang=en-US','--mute-audio',('--user-data-dir="'+$data+'"'),('--log-file="'+(Join-Path $temp 'chrome_debug.log')+'"'))
 $script:browser=Start-Process -FilePath $exe -ArgumentList $browserArguments -WorkingDirectory (Split-Path $exe) -PassThru;$null=$script:browser.get_Handle();$browserPid=$script:browser.Id
 $titleFixtureBirth=$script:browser.StartTime.ToUniversalTime().Ticks.ToString()
 $owner=Wait-For 'owned visible primary' {if($script:browser.HasExited){throw 'Owned browser exited.'};$h=[AvenPinnedInput]::VisiblePrimary($browserPid);if($h -ne [IntPtr]::Zero){$h}};$regularOwner=$owner;$privateOwner=[IntPtr]::Zero;$privateMode=$false
 [AvenPinnedInput]::SetForegroundWindow($owner)|Out-Null;$null=Wait-For 'exact owned foreground' {[AvenPinnedInput]::GetForegroundWindow() -eq $owner}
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
 # Preserve first four composites and exact regular/private Escape replay.
 Command-Cycle private
 Command-Cycle private -Rapid
 Close-OwnedPrivateCommandFixture
 $owner=$regularOwner;$featureOwner=$owner;$privateMode=$false;$original=$regularOriginal
 [AvenPinnedInput]::SetForegroundWindow($owner)|Out-Null
 $null=Wait-For 'owned regular foreground for recorder' {[AvenPinnedInput]::GetForegroundWindow() -eq $owner}
 $null=Feature-Retained $regularOriginal
 Command-Cycle regular
 Command-Cycle regular -Rapid
 Feature-Require ($report.motion.Count -eq 4 -and $report.motion_alpha_qualified.Count -eq 2) 'Four owned recording brackets and two native open/close alpha witnesses are required.'
 $report.fixture_state=Fixture-State;$report.status='completed_pending_command_visual_review'
 $report.not_run=@('actual popup-panel transition pixels: owner WGC omits this surface; scrim alpha is separately observed','FPS/cadence/smoothness or reduced-motion claim','proof that rapid reopen interrupted the fade','functional cases: separate reviewed adapter','private Library Back focus','user profile or user-window input','full suite')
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
