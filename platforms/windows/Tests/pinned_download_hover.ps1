param([ValidateSet('regular-light','regular-dark','private')][string]$Mode='regular-light',[Parameter(Mandatory=$true)][string]$BindingPath)
$Appearance=if($Mode -ceq 'regular-dark'){'dark'}else{'light'}
$ErrorActionPreference='Stop'
$ProgressPreference='SilentlyContinue'
$binding=Get-Content -Raw -LiteralPath $BindingPath|ConvertFrom-Json
$ProductsSha256=$binding.products_sha256
$ExpectedUiSha256=$binding.ui_sha256
$ExpectedNativeSha256=$binding.native_sha256
$ExpectedUserPid=$binding.protected_user_pid
$ExpectedUserBirth=$binding.protected_user_birth
$FreshOutputLeaf=$binding.output_leaf+'-'+$Mode
$CaptureHelperSha256='765A0478AEB84D572B9AE1DFA27C7C969EB34E5517C4C71826EF60F0B216EE3E'
if(!$ProductsSha256 -or !$ExpectedUiSha256 -or !$ExpectedNativeSha256 -or !$ExpectedUserPid -or !$ExpectedUserBirth -or
 $FreshOutputLeaf -cnotmatch '^[a-z][a-z0-9-]{0,110}$'){throw 'Passed installed UI/native/product/process pins remain unbound.'}
# Bind the script and helpers to the same staged source snapshot.
$repo=Split-Path (Split-Path (Split-Path $PSScriptRoot -Parent) -Parent) -Parent
$exe='C:\Users\nick\Aven Dev\chrome.exe'
$CaptureHelper='C:\Users\nick\aven-build\aven-window-motion-delivered\window-motion.exe'
$Python='C:\Users\nick\AppData\Local\vpython-root.0\store\cpython-mi7dcjml3vvcqgcfj26qe857pk\contents\bin\python.exe'
$main=Join-Path $repo 'platforms\windows\Tests\pinned_smoke.ps1'
$inputSource=Join-Path $repo 'platforms\windows\Tests\pinned_input.cs'
$fixtureModule=Join-Path $repo 'platforms\linux\Tests\pinned_smoke.py'
foreach($pair in @(@($main,'0C85212FBF483D620DBAA3840A6EEC12689C3DCAF9676ED7074A6C170236AABC'),
 @($inputSource,'4CAF47387ED9974D81CCDE33D18868FFE0E95045B1C07C018A6BB7BAADD801D3'),
 @($fixtureModule,'8CE653C65E59E1DA6DE3A07029DBE88170E5AC48852A85931D67C524165F389D'),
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
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($inputSource))
$privateNative=Join-Path $repo 'platforms\windows\Tests\pinned_private_native.cs'
if((Get-FileHash -LiteralPath $privateNative).Hash -cne 'E461E540982E14CDE6FEE95A49BDF0E43100233BDEF4B93319A5CECD6D13A162'){throw 'Existing physical-client/caption helper changed.'}
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($privateNative))
$featureSource=Join-Path $repo 'platforms\windows\Tests\pinned_features.ps1'
if((Get-FileHash -LiteralPath $featureSource).Hash -cne '6AD9293A95B85D64A179F1B9A90E537E72A258CA026ED6E3416F61643536349C'){throw 'Exact canonical feature helpers changed.'}
foreach($sourceSet in @(@($main,@('Wait-For','Stop-OwnedFixtureProcesses','Property','Find-Named','Field-Value','Fixture-State','Saved-Workspace','Placement-SeedFrame','Workspace-Placement','Pin-PixelDigest')), @($featureSource,@('Feature-Require','Feature-Roots','Feature-Controls','Feature-One','Feature-Focus','Feature-OwnedFailureCapture','Feature-Key','Feature-Click','Feature-Button','Feature-Page','Feature-Retained','Feature-Command','Feature-Type','Feature-Navigate')))){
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

$report=[ordered]@{status='starting';scope='Owned empty recent-download hover regular Light/Dark and forced-dark private; one regular footer Library/Escape retention';current_route='setup';captures=[Collections.Generic.List[object]]::new()}
$commandSource=Join-Path $repo 'platforms\windows\Tests\pinned_command_bar.ps1'
if((Get-FileHash -LiteralPath $commandSource).Hash -cne 'F669C0D482F81A7DDCE1ACA89873483DE31EBFD44DC6D0F9CE6F7CBDB4458C15'){throw 'Existing exact private ownership guard changed.'}
$t=$null;$e=$null;$ast=[Management.Automation.Language.Parser]::ParseFile($commandSource,[ref]$t,[ref]$e);if($e.Count){throw 'Private guard source parse failed.'}
foreach($name in @('Assert-PrivateTitleFixture')){$defs=@($ast.FindAll({param($n)$n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -ceq $name},$true));if($defs.Count -ne 1){throw 'One existing private ownership guard required.'};. ([scriptblock]::Create($defs[0].Extent.Text))}
function Read-HoverContent {
 $root=[Windows.Automation.AutomationElement]::FromHandle($owner)
 $groups=@($root.FindAll([Windows.Automation.TreeScope]::Descendants,(Property ([Windows.Automation.AutomationElement]::NameProperty) 'Recent downloads'))|Where-Object {$_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty})
 if(!$groups.Count){return}
 Feature-Require ($groups.Count -eq 1) 'One owned Recent downloads root is required.'
 $group=$groups[0];$nodes=@($group.FindAll([Windows.Automation.TreeScope]::Subtree,[Windows.Automation.Condition]::TrueCondition))
 Feature-Require ($nodes.Count -le 128) 'Recent downloads content exceeds its bounded empty fixture.'
 $visible=@($nodes|Where-Object {$_.Current.ProcessId -eq $browserPid -and !$_.Current.IsOffscreen -and !$_.Current.BoundingRectangle.IsEmpty})
 $labels=@($visible|Where-Object {$_.Current.Name -ceq 'No recent downloads' -and $_.Current.ControlType -eq [Windows.Automation.ControlType]::Text})
 Feature-Require ($labels.Count -eq 1) 'The owned hover must expose exactly one empty label.'
 $other=@($visible|Where-Object {$_.Current.Name -and $_.Current.Name -cnotin @('Recent downloads','No recent downloads')})
 $report.hover_probe=[ordered]@{root_id=($group.GetRuntimeId()-join ',');other_named_count=$other.Count;button_count=@($visible|Where-Object {$_.Current.ControlType -eq $featureButton}).Count;visible_nodes=@($visible|ForEach-Object {$n=$_.Current;$b=$n.BoundingRectangle;[ordered]@{id=($_.GetRuntimeId()-join ',');name=$n.Name;type=$n.ControlType.ProgrammaticName;enabled=$n.IsEnabled;offscreen=$n.IsOffscreen;bounds=@($b.Left,$b.Top,$b.Width,$b.Height)}});uia_reads_nonatomic=$true}
 foreach($node in $visible){
  $state=$node.Current;$box=$state.BoundingRectangle
  if($state.IsOffscreen -or $box.IsEmpty -or $box.Width -le 0 -or $box.Height -le 0){return}
  foreach($coordinate in @($box.Left,$box.Top,$box.Width,$box.Height)){
   if([double]::IsNaN($coordinate) -or [double]::IsInfinity($coordinate)){return}
  }
 }
 Feature-Require (!$other.Count -and !@($visible|Where-Object {$_.Current.ControlType -eq $featureButton}).Count) 'The empty hover exposed extra heading, Close, Library entry or action controls.'
 $bounds=$group.Current.BoundingRectangle;$label=$labels[0].Current.BoundingRectangle
 Feature-Require ([Math]::Abs(($label.Left+$label.Width/2)-($bounds.Left+$bounds.Width/2)) -le 2) 'The empty hover label is not horizontally centered in its owned root.'
 [pscustomobject]@{id=($group.GetRuntimeId()-join ',');root=$group;bounds=@($bounds.Left,$bounds.Top,$bounds.Width,$bounds.Height);label_id=($labels[0].GetRuntimeId()-join ',');label_bounds=@($label.Left,$label.Top,$label.Width,$label.Height);names=@($visible|ForEach-Object {$_.Current.Name});only_empty_label=$true;centered_within_two_physical_pixels=$true}
}
function Move-ToDownloads($Button) {
 $id=$Button.GetRuntimeId()-join ',';$b=$Button.Current.BoundingRectangle
 Feature-Require ($Button.Current.ProcessId -eq $browserPid -and $Button.Current.IsEnabled -and !$Button.Current.IsOffscreen -and !$b.IsEmpty -and $b.Width -ge 4 -and $b.Height -ge 4) 'The owned Downloads footer is unavailable.'
 $x=[int][Math]::Floor($b.Left+$b.Width/2);$y=[int][Math]::Floor($b.Top+$b.Height/2)
 if($privateMode){Assert-PrivateTitleFixture;$site=[AvenPinnedInput]::PrivateIslandHit($owner,$regularOwner,$browserPid,$x,$y)}else{$site=[AvenPinnedInput]::IslandHit($owner,$browserPid,$x,$y)}
 Feature-Require ($site -ne [IntPtr]::Zero -and ($Button.GetRuntimeId()-join ',') -ceq $id -and $Button.Current.BoundingRectangle.Equals($b)) 'The exact footer hover target changed.'
 if($privateMode){
  $front=[PrivateNative]::GetForegroundWindow();$hit=[PrivateNative]::PhysicalHit($x,$y)
  $report.private_pointer_admission=[ordered]@{point=@($x,$y);site=$site.ToInt64();observations=@(
   foreach($entry in @(@('private',$owner),@('regular',$regularOwner),@('foreground',$front),@('physical-hit',$hit))){
    $handle=[IntPtr]$entry[1]
    [ordered]@{role=$entry[0];hwnd=$handle.ToInt64();pid=[AvenPinnedInput]::Owner($handle);class=[PrivateNative]::ClassName($handle);enabled=[PrivateNative]::IsWindowEnabled($handle);root=([PrivateNative]::GetAncestor($handle,2)).ToInt64();root_owner=([PrivateNative]::GetAncestor($handle,3)).ToInt64()}
   }
  );non_atomic_readonly=$true;input_sent=$false}
  Feature-Require ($front -eq $owner -and $hit -ne [IntPtr]::Zero -and [AvenPinnedInput]::Owner($hit) -eq $browserPid -and
   [PrivateNative]::GetAncestor($hit,3) -eq $owner -and [AvenPinnedInput]::PrivateIslandHit($owner,$regularOwner,$browserPid,$x,$y) -eq $site) 'The private footer lost its exact foreground/root-owner admission.'
  [AvenPinnedInput]::MoveOwnedPointer($owner,$browserPid,$x,$y,$false);$report.private_pointer_admission.input_sent=$true
  Assert-PrivateTitleFixture;Feature-Require ([AvenPinnedInput]::PrivateIslandHit($owner,$regularOwner,$browserPid,$x,$y) -eq $site) 'The private hover left its exact island.'
 }else{[AvenPinnedInput]::MoveOwnedPointer($owner,$browserPid,$x,$y,$false)}
 [ordered]@{footer_id=$id;point=@($x,$y);site=$site.ToInt64();physical_pointer_move=$true;clicked=$false;private=$privateMode}
}
function Save-HoverCapture([string]$Stage) {
 $frame=[PrivateNative]::PhysicalFrame($owner);$hover=Read-HoverContent
 $binary=Get-Item -LiteralPath $CaptureHelper -Force
 Feature-Require (!$binary.PSIsContainer -and !$binary.LinkType -and !($binary.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
  (Get-FileHash -LiteralPath $CaptureHelper).Hash -ceq $CaptureHelperSha256) 'Exact existing WGC capture helper changed.'
 $bmp=Join-Path $temp ('hover-'+$Stage+'.bmp');$png=Join-Path $run ('hover-'+$Stage+'.png')
 Feature-Require (!(Test-Path -LiteralPath $bmp) -and !(Test-Path -LiteralPath $png)) 'Title capture output must be fresh.'
 $entry=[ordered]@{stage=$Stage;owner=$owner.ToInt64();pid=$browserPid;mode='existing765A owned window nonmotion';helper_exit=$null;helper_terminal=$false;passed=$false}
 $report.captures.Add($entry)
 $arguments='{0} {1} "{2}" "{3}"' -f $owner.ToInt64(),$browserPid,$exe,$bmp
 $start=[Diagnostics.ProcessStartInfo]::new($CaptureHelper,$arguments);$start.UseShellExecute=$false;$start.CreateNoWindow=$true
 $capture=[Diagnostics.Process]::Start($start);$script:captureEvidencePending=$true
 try{
  Feature-Require ($capture.WaitForExit(10000)) 'Owned hover capture did not terminate within the existing bound.'
  $entry.helper_exit=$capture.ExitCode;$entry.helper_terminal=$true
  Feature-Require ($capture.ExitCode -eq 0) 'Owned hover capture failed.'
 }finally{if(!$capture.HasExited){$capture.Kill();$null=$capture.WaitForExit(1000)};$capture.Dispose()}
 Feature-Require (([PrivateNative]::PhysicalFrame($owner)).Equals($frame) -and
  (Read-HoverContent).id -ceq $hover.id) 'Owned hover frame or content changed during capture.'
 $visual=Get-Item -LiteralPath $bmp -Force
 Feature-Require (!$visual.PSIsContainer -and !$visual.LinkType -and !($visual.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
  $visual.Length -gt 0 -and $visual.Length -le 268435456) 'Owned hover bitmap is not a bounded plain file.'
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
 $entry.png='hover-'+$Stage+'.png';$entry.png_sha256=(Get-FileHash -LiteralPath $png).Hash;$entry.argb32_sha256=$digest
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
 foreach($pin in @(@($caseServer,'E4AC9998AC7F12EAB423FF8813B72C73F9AD45FBFE9FBB124F4715954B99BED1'),@($childFixture,'E8F924811886DCFECA15BD45E0154AE50BDDD00B3F9F20384B9342A7E06AB495'))){if((Get-FileHash -LiteralPath $pin[0]).Hash -cne $pin[1]){throw 'Canonical Library fixture changed.'}}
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
 $dock=if($Mode -ceq 'regular-dark'){'right'}else{'left'}
 $fixture=Start-Process -FilePath $Python -ArgumentList @('-I','-B',('"'+$seedPath+'"'),('"'+$caseServer+'"'),('"'+$fixtureModule+'"'),('"'+$temp+'"'),$dock) -WorkingDirectory $temp -PassThru -RedirectStandardOutput (Join-Path $temp 'fixture.stdout.txt') -RedirectStandardError (Join-Path $temp 'fixture.stderr.txt');$null=$fixture.get_Handle()
 $script:seed=Wait-For 'owned canonical Library seed' {if($fixture.HasExited){throw 'Owned fixture exited.'};if(Test-Path -LiteralPath (Join-Path $temp 'seed.json')){Get-Content -Raw -LiteralPath (Join-Path $temp 'seed.json')|ConvertFrom-Json}}
 $theme=Get-Content -Raw -LiteralPath $workspace|ConvertFrom-Json;$selected=@($theme.spaces|Where-Object id -CEQ $seed.spaces.personal.id)
 Feature-Require ($ownsTemp -and $selected.Count -eq 1 -and $theme.selectedSpaceID -ceq $selected[0].id) 'Disposable fixture selection changed.'
 $selected[0]|Add-Member -MemberType NoteProperty -Name theme -Value ([pscustomobject]@{appearance=$Appearance}) -Force
 $placementSeed=Placement-SeedFrame ([AvenPinnedInput]::WorkArea([IntPtr]::Zero)) ([AvenPinnedInput]::PrimaryMonitorDpi())
 $theme|Add-Member -MemberType NoteProperty -Name primaryWindowFrame -Value @(@($placementSeed.X,$placementSeed.Y),@($placementSeed.Width,$placementSeed.Height)) -Force
 [IO.File]::WriteAllText($workspace,($theme|ConvertTo-Json -Depth 32),[Text.UTF8Encoding]::new($false))
 Feature-Require ((Workspace-Placement (Saved-Workspace)).Equals($placementSeed)) 'The owned prelaunch placement seed changed.'
 $browserArguments=@('--aven-desktop','--aven-winui-island','--aven-desktop-swift','--aven-pinned-private-window','--force-renderer-accessibility','--enable-logging','--lang=en-US','--mute-audio',('--user-data-dir="'+$data+'"'),('--log-file="'+(Join-Path $temp 'chrome_debug.log')+'"'))
 $script:browser=Start-Process -FilePath $exe -ArgumentList $browserArguments -WorkingDirectory (Split-Path $exe) -PassThru;$null=$script:browser.get_Handle();$browserPid=$script:browser.Id
 $owner=Wait-For 'owned visible primary' {if($script:browser.HasExited){throw 'Owned browser exited.'};$h=[AvenPinnedInput]::VisiblePrimary($browserPid);if($h -ne [IntPtr]::Zero){$h}};$regularOwner=$owner;$privateOwner=[IntPtr]::Zero;$privateMode=$false
 [AvenPinnedInput]::SetForegroundWindow($owner)|Out-Null;$null=Wait-For 'exact owned foreground' {[AvenPinnedInput]::GetForegroundWindow() -eq $owner}
 $featureOwner=$owner;$featurePrimary=$owner;$featurePid=$browserPid;$featureEdit=[Windows.Automation.ControlType]::Edit;$featureButton=[Windows.Automation.ControlType]::Button;$featureMenuItem=[Windows.Automation.ControlType]::MenuItem
 $feature=[ordered]@{phase='compact-titlebar';checks=[Collections.Generic.List[string]]::new()}
 $original=Wait-For 'same neutral retained document' {Feature-Page};Feature-Click $original.field $original.viewport;$null=Wait-For 'original field focused' {$f=Feature-Focus;if($f -and $f.id -ceq $original.id){$f}}
 $feature.phase='compact-titlebar'
 Feature-Click $original.field $original.viewport;Feature-Type $original.field 'downloads hover retained draft'
 $original=Feature-Page
 $report.original=[ordered]@{viewport=$original.viewport.ToInt64();document=$original.token;edit_id=$original.id;draft=$original.value}

 $titleFixtureBirth=$script:browser.StartTime.ToUniversalTime().Ticks.ToString()
 if($Mode -ceq 'private'){
  Feature-Key ControlShiftN
  $privateOwner=Wait-For 'one exact directly owned private fixture' {$candidates=@([AvenPinnedInput]::PrivateWindowCandidates($browserPid)|Where-Object {[AvenPinnedInput]::ModalOwner($_) -eq $regularOwner -and [AvenPinnedInput]::GetForegroundWindow() -eq $_ -and [AvenPinnedInput]::IsWindowVisible($_)});if($candidates.Count -eq 1){$candidates[0]}}
  $owner=$privateOwner;$featureOwner=$owner;$privateMode=$true;Assert-PrivateTitleFixture
  if(Feature-One 'Search or Enter URL' $featureEdit){Feature-Key Escape}
 }
 $report.current_route='empty-hover'
 $button=Wait-For 'one owned Downloads footer' {Feature-One 'Downloads' $featureButton}
 $report.hover_entry=Move-ToDownloads $button
 $hover=Wait-For 'owned recent downloads content exposes only its centered empty label' {Read-HoverContent}
 $report.hover=[ordered]@{id=$hover.id;bounds=$hover.bounds;label_id=$hover.label_id;label_bounds=$hover.label_bounds;names=$hover.names;only_empty_label=$true;centered=$true;private_forced_dark=($Mode -ceq 'private');regular_seed_appearance=$Appearance}
 Save-HoverCapture $Mode
 if($Mode -ceq 'regular-light'){
  $report.current_route='footer-full-Library'
  Feature-Click $button
  $search=Wait-For 'actual Downloads Library with focused search' {$s=Feature-One 'Search Downloads' $featureEdit;$f=Feature-Focus;if($s -and $f -and $f.id -ceq ($s.GetRuntimeId()-join ',')){$s}}
  Feature-Require ([AvenPinnedInput]::Owner($original.viewport) -eq $browserPid -and [AvenPinnedInput]::GetParent($original.viewport) -eq $regularOwner -and [AvenPinnedInput]::IsWindowVisible($original.viewport) -and ![AvenPinnedInput]::IsWindowEnabled($original.viewport)) 'Full Library replaced or enabled its retained page.'
  $report.library=[ordered]@{footer_physical_click=$true;search_id=($search.GetRuntimeId()-join ',');same_viewport_mounted_disabled=$true;escape_returned=$false}
  Feature-Key Escape
  $null=Wait-For 'Downloads Library dismissed through Escape' {!(Feature-One 'Search Downloads' $featureEdit)}
  $null=Feature-Retained $original;$report.library.escape_returned=$true;$report.library.same_document_and_draft=$true
 }
 if($privateMode){
  $report.current_route='owned-private-normal-close';Assert-PrivateTitleFixture
  $root=[Windows.Automation.AutomationElement]::FromHandle($privateOwner);$window=$root.GetCurrentPattern([Windows.Automation.WindowPattern]::Pattern)
  Feature-Require ([IntPtr]$root.Current.NativeWindowHandle -eq $privateOwner -and !$window.Current.IsModal) 'Only the exact owned nonmodal private fixture may close.'
  $target=$privateOwner;$window.Close();$null=Wait-For 'the normally closed owned private HWND retires' {![AvenPinnedInput]::IsWindow($target)}
  Feature-Require (!$script:browser.HasExited -and [AvenPinnedInput]::Owner($regularOwner) -eq $browserPid) 'Private close retired the regular fixture.'
  $privateMode=$false;$owner=$regularOwner;$featureOwner=$owner;[AvenPinnedInput]::SetForegroundWindow($owner)|Out-Null
  $null=Wait-For 'owned regular foreground after private close' {[AvenPinnedInput]::GetForegroundWindow() -eq $owner}
  $report.private_normal_close=[ordered]@{hwnd=$target.ToInt64();normal_WindowPattern_close=$true;retired=$true}
 }
 $null=Feature-Retained $original
 $state=Fixture-State
 Feature-Require (@($state.loads.'/feature-page').Count -eq 1 -and @($state.requests|Where-Object {$_ -cne '/favicon.ico'}).Count -eq 1 -and !$state.downloads.Count) 'The empty hover or Library navigated, reloaded, requested or started a download.'
 $report.current_route='owned-normal-close'
 $close=[ordered]@{pid=$browserPid;graceful_close_requested=$false;wait_ms=30000;exited=$false;actual_exit_code=$null;forced_termination=$false;passed=$false};$report.normal_close=$close
 Feature-Require (!$script:browser.HasExited -and $script:browser.MainWindowHandle -eq $owner -and $script:browser.get_Handle() -ne [IntPtr]::Zero) 'Normal close requires the retained owned primary.'
 $close.graceful_close_requested=$script:browser.CloseMainWindow();Feature-Require $close.graceful_close_requested 'Owned normal close request was refused.'
 $close.exited=$script:browser.WaitForExit($close.wait_ms);Feature-Require $close.exited 'Owned normal close was vetoed or timed out.'
 $close.actual_exit_code=$script:browser.get_ExitCode();Feature-Require ($null -ne $close.actual_exit_code -and $close.actual_exit_code -eq 0) 'Owned browser did not exit normally with code zero.'
 $close.passed=$true;$report.fixture_state=$state;$report.status='passed_focused_download_hover';$report.current_route='complete'
 $report.not_run=@('populated row actions: unchanged source, no runtime qualification','legacy fallback Flyout: retained source, not forced','continuous animation or optical gradient qualification','real-profile shutdown')
}catch{
 $report.status='failed';$report.error=[string]::Copy([string]$_.Exception.Message)
 try{$report.failure_capture=Feature-OwnedFailureCapture $regularOwner $browserPid 'hover-content-failure'}catch{$report.failure_capture_error=[string]$_.Exception.Message}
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
  $raw=@(Get-ChildItem -LiteralPath $temp -Filter 'hover-*.bmp' -File -Force)
  if($script:captureEvidencePending -and $raw.Count){$report.cleanup.profile_retained=$true;$report.cleanup.profile_path=$temp;$report.cleanup.error='Unconverted owned title capture retained.'}elseif($bad.Count){$report.cleanup.profile_retained=$true;$report.cleanup.error='Unexpected reparse entry; no profile removal.'}else{Remove-Item -LiteralPath $temp -Force -Recurse;$report.cleanup.profile_removed=$true}
 }
 if($ownsRun){$json=$report|ConvertTo-Json -Depth 16;$stream=[IO.File]::Open((Join-Path $run 'result.json'),[IO.FileMode]::CreateNew);$writer=[IO.StreamWriter]::new($stream);try{$writer.Write($json)}finally{$writer.Dispose()}}
 if($owned){$lease.ReleaseMutex()};$lease.Dispose();$user.Dispose()
}
$report|ConvertTo-Json -Depth 20 -Compress
if($report.status -cne 'passed_focused_download_hover' -or !$report.cleanup.retired){exit 1}
