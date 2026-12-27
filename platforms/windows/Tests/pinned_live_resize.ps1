param([Parameter(Mandatory=$true)][string]$BindingPath)
$Mode='regular-light'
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

Add-Type -AssemblyName @('UIAutomationClient','UIAutomationTypes','WindowsBase','System.Windows.Forms','System.Drawing')
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($inputSource))
$privateNative=Join-Path $repo 'platforms\windows\Tests\pinned_private_native.cs'
if((Get-FileHash -LiteralPath $privateNative).Hash -cne 'E461E540982E14CDE6FEE95A49BDF0E43100233BDEF4B93319A5CECD6D13A162'){throw 'Existing physical-client/caption helper changed.'}
Add-Type -ReferencedAssemblies @('System.dll','System.Drawing.dll') -TypeDefinition ([IO.File]::ReadAllText($privateNative))
$featureSource=Join-Path $repo 'platforms\windows\Tests\pinned_features.ps1'
if((Get-FileHash -LiteralPath $featureSource).Hash -cne '71A6BD429FBBA013E1751F59F7163B932D7EA6AE27B6744D1A41580DB2360C6F'){throw 'Exact canonical feature helpers changed.'}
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

$report=[ordered]@{status='starting';scope='Owned actual held HTBOTTOMRIGHT resize; native geometry, independent DOM beacons and WGC paint before release';current_route='setup';captures=[Collections.Generic.List[object]]::new()}

function Read-ResizeMetrics {
 $prefix='/event/feature/'+$original.token+'/live-resize/'
 $events=@((Fixture-State).events|Where-Object {$_.StartsWith($prefix)})
 if($events.Count){$events[-1].Substring($prefix.Length)|ConvertFrom-Json}
}
function Test-HeldResize {
 $area=[AvenPinnedInput]::WorkArea($owner);$before=[AvenPinnedInput]::PrimaryFrame($owner,$browserPid)
 $point=$null;$scale=[AvenPinnedInput]::GetDpiForWindow($owner)/96.0
 for($y=2;$y -le [int](9*$scale) -and !$point;$y+=2){for($x=2;$x -le [int](9*$scale);$x+=2){
  if([AvenPinnedInput]::PrimaryHit($owner,$browserPid,$before.Right-$x,$before.Bottom-$y) -eq 17){$point=@(($before.Right-$x),($before.Bottom-$y));break}
 }}
 Feature-Require ($point -and $area.Contains($point[0]+132,$point[1]+108)) 'No owned in-work-area physical HTBOTTOMRIGHT path.'
 $initial=Wait-For 'independent initial DOM resize metrics' {Read-ResizeMetrics};$previous=$initial
 $viewport=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport);$clientBefore=[PrivateNative]::PhysicalClient($owner)
 $saved=Workspace-Placement (Saved-Workspace);$digest=Saved-Workspace -Digest;$write=[IO.File]::GetLastWriteTimeUtc($workspace)
 $report.resize=[ordered]@{hit=17;press=$point;before=@($before.X,$before.Y,$before.Width,$before.Height);initial_dom=$initial;initial_viewport=@($viewport.X,$viewport.Y,$viewport.Width,$viewport.Height);samples=[Collections.Generic.List[object]]::new();released=$false}
 try{
  [AvenPinnedInput]::BeginPlacementDrag($owner,$browserPid,$point[0],$point[1],17)
  $null=Wait-For 'actual owned native resize loop' {[AvenPinnedInput]::PrimaryMoving($owner,$browserPid)} 3
  for($step=1;$step -le 4;$step++){
   $x=[int]($point[0]+132*$step/4);$y=[int]($point[1]+108*$step/4)
   [AvenPinnedInput]::MovePlacementDrag($owner,$browserPid,$x,$y)
   try{
    $geometry=Wait-For 'held native frame and viewport reach physical step' {
     $n=[AvenPinnedInput]::PrimaryFrame($owner,$browserPid);$c=[PrivateNative]::PhysicalClient($owner)
     $v=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport);$w=[PrivateNative]::PhysicalClient($original.viewport)
     $report.resize.last_native_observation=[ordered]@{step=$step;frame=@($n.X,$n.Y,$n.Width,$n.Height);client=@($c.X,$c.Y,$c.Width,$c.Height);viewport=@($v.X,$v.Y,$v.Width,$v.Height);web_client=@($w.X,$w.Y,$w.Width,$w.Height)}
     if($n.Width-$before.Width -eq 132*$step/4 -and $n.Height-$before.Height -eq 108*$step/4 -and
      [Math]::Abs(($v.Width-$viewport.Width)-($c.Width-$clientBefore.Width)) -le 1 -and
      [Math]::Abs(($v.Height-$viewport.Height)-($c.Height-$clientBefore.Height)) -le 1){[pscustomobject]@{frame=$n;client=$c;view=$v;web=$w}}
    } 2
   }catch{Save-ResizeCapture ('native-wait-failure-'+$step);throw}
   $native=$geometry.frame;$client=$geometry.client;$view=$geometry.view;$webClient=$geometry.web
   $sample=[ordered]@{step=$step;before_release=$true;native_loop=$true;frame=@($native.X,$native.Y,$native.Width,$native.Height);owner_client=@($client.X,$client.Y,$client.Width,$client.Height);viewport=@($view.X,$view.Y,$view.Width,$view.Height);viewport_client=@($webClient.X,$webClient.Y,$webClient.Width,$webClient.Height);dom=$null;dom_updated_while_held=$false}
   $sample.native_geometry_updated=([Math]::Abs(($view.Width-$viewport.Width)-($client.Width-$clientBefore.Width)) -le 1 -and [Math]::Abs(($view.Height-$viewport.Height)-($client.Height-$clientBefore.Height)) -le 1 -and $native.Width -gt $before.Width -and $native.Height -gt $before.Height)
   $report.resize.samples.Add($sample)
   try{$sample.dom=Wait-For 'independent DOM innerWidth/resize counter during held border' {$m=Read-ResizeMetrics;if($m -and $m.count -gt $previous.count -and $m.width -gt $previous.width -and [Math]::Abs($m.width*$m.dpr-$webClient.Width) -le 2 -and [Math]::Abs($m.height*$m.dpr-$webClient.Height) -le 2){$m}} 2;$sample.dom_updated_while_held=$true}catch{if($_.Exception.Message -cne 'Timed out waiting for independent DOM innerWidth/resize counter during held border.'){throw};$sample.dom=Read-ResizeMetrics;$sample.dom_deadline_expired=$true}
   Save-ResizeCapture ('held-'+$step)
   $previous=$sample.dom
   Feature-Require ($sample.dom.token -ceq $original.token -and $sample.dom.draft -ceq $original.value -and $sample.dom.dpr -eq $initial.dpr -and $sample.dom.zoom -eq $initial.zoom) 'The owned DOM identity, draft, DPR or zoom changed while held.'
   [AvenPinnedInput]::MovePlacementDrag($owner,$browserPid,$x,$y)
   Feature-Require ((Workspace-Placement (Saved-Workspace)).Equals($saved) -and (Saved-Workspace -Digest) -ceq $digest -and [IO.File]::GetLastWriteTimeUtc($workspace) -eq $write) 'Workspace changed before actual resize release.'
  }
 }finally{[AvenPinnedInput]::ReleaseOwnedDrag();$report.resize.released=$true}
 $null=Wait-For 'released native resize loop' {![AvenPinnedInput]::PrimaryMoving($owner,$browserPid)}
 $report.resize.after_release_dom=Read-ResizeMetrics
 $samples=$report.resize.samples
 Feature-Require ($samples.Count -eq 4 -and @($samples|Where-Object {!$_.dom_updated_while_held -or !$_.native_geometry_updated}).Count -eq 0) 'DOM viewport did not follow every held physical border step before mouseup.'
 Feature-Require (@($samples|ForEach-Object {$_.viewport[2]}|Select-Object -Unique).Count -ge 3 -and @($samples|ForEach-Object {$_.dom.width}|Select-Object -Unique).Count -ge 3 -and @($samples|ForEach-Object {$_.dom.count}|Select-Object -Unique).Count -ge 3) 'Held resize did not produce three distinct native and DOM sizes.'
 $null=Feature-Retained $original
}
function Save-ResizeCapture([string]$Stage) {
 $frame=[PrivateNative]::PhysicalFrame($owner)
 $binary=Get-Item -LiteralPath $CaptureHelper -Force
 Feature-Require (!$binary.PSIsContainer -and !$binary.LinkType -and !($binary.Attributes -band [IO.FileAttributes]::ReparsePoint) -and
  (Get-FileHash -LiteralPath $CaptureHelper).Hash -ceq $CaptureHelperSha256) 'Exact existing WGC capture helper changed.'
 $bmp=Join-Path $temp ('resize-'+$Stage+'.bmp');$png=Join-Path $run ('resize-'+$Stage+'.png')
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
  [AvenPinnedInput]::PrimaryMoving($owner,$browserPid)) 'Owned held resize frame or native loop changed during capture.'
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
 $entry.png='resize-'+$Stage+'.png';$entry.png_sha256=(Get-FileHash -LiteralPath $png).Hash;$entry.argb32_sha256=$digest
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
<div id=paint style="position:fixed;left:20px;top:220px;width:300px;height:80px;background:#2080e0;color:#fff;font:22px monospace">Resize marker</div>
<section><p>Feature document TOKEN</p><label>Feature draft<input id=draft aria-label="Feature draft" value=""></label>
<button id=probe>Feature physical click</button>
<label>Feature trusted input<input aria-label="Feature trusted input" readonly tabindex=-1></label>
<label>Feature trusted pointer count<input id=pointers aria-label="Feature trusted pointer count" value=0 readonly tabindex=-1></label>
<label>Feature scroll offset<input id=offset aria-label="Feature scroll offset" value=0 readonly tabindex=-1></label></section>
<script>const token='TOKEN',pointers=document.querySelector('#pointers'),offset=document.querySelector('#offset');
document.querySelector('#probe').addEventListener('click',e=>{if(e.isTrusted)pointers.value=String(Number(pointers.value)+1)});
addEventListener('scroll',()=>{offset.value=String(Math.round(scrollY))});
let resizeCount=0;const publish=()=>{const data={token,width:innerWidth,height:innerHeight,dpr:devicePixelRatio,zoom:visualViewport.scale,count:resizeCount,draft:document.querySelector('#draft').value,pointers:Number(pointers.value),scroll:scrollY};paint.textContent='WIDTH '+innerWidth+' HEIGHT '+innerHeight+' COUNT '+resizeCount;paint.style.backgroundColor=resizeCount%2?'#e08020':'#2080e0';navigator.sendBeacon('/event/feature/'+token+'/live-resize/'+encodeURIComponent(JSON.stringify(data)));};
addEventListener('resize',()=>{resizeCount++;publish()});document.querySelector('#draft').addEventListener('input',publish);document.querySelector('#probe').addEventListener('click',publish);addEventListener('scroll',publish);publish();</script>'''.replace('TOKEN',token)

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
 Feature-Click $original.field $original.viewport;Feature-Type $original.field 'live resize retained draft'
 $original=Feature-Page
 $report.original=[ordered]@{viewport=$original.viewport.ToInt64();document=$original.token;edit_id=$original.id;draft=$original.value}


 $report.current_route='held-border'
 $area=[AvenPinnedInput]::WorkArea($owner)
 $frame=[Drawing.Rectangle]::new($area.X+40,$area.Y+40,[int]($area.Width*0.68),[int]($area.Height*0.68))
 Feature-Require ([AvenPinnedInput]::SetNormalPrimaryFrame($owner,$browserPid,$frame)) 'Owned setup frame refused.'
 $null=Wait-For 'setup native frame' {([AvenPinnedInput]::PrimaryFrame($owner,$browserPid)).Equals($frame)}
 $null=Wait-For 'setup DOM matches physical client' {$m=Read-ResizeMetrics;$b=[PrivateNative]::PhysicalClient($original.viewport);if($m -and [Math]::Abs($m.width*$m.dpr-$b.Width) -le 2 -and [Math]::Abs($m.height*$m.dpr-$b.Height) -le 2){$m}}
 Test-HeldResize
 $report.current_route='post-release-interaction'
 $probe=Feature-One 'Feature physical click' $featureButton;Feature-Click $probe $original.viewport
 $null=Wait-For 'trusted physical click after live resize' {$m=Read-ResizeMetrics;if($m.pointers -gt 0){$m}}
 for($i=0;$i -lt 4;$i++){Feature-Key Down}
 $null=Wait-For 'page scroll after live resize' {$m=Read-ResizeMetrics;if($m.scroll -gt 0){$m}}
 $report.interaction=[ordered]@{physical_click=$true;native_keyboard_scroll=$true}
 $null=Feature-Retained $original
 $beforeDrawer=[AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport);$beforeDOM=Read-ResizeMetrics
 $footer=Feature-One 'Downloads' $featureButton;Feature-Click $footer
 $null=Wait-For 'Downloads Library focused search' {$s=Feature-One 'Search Downloads' $featureEdit;$f=Feature-Focus;if($s -and $f -and $f.id -ceq ($s.GetRuntimeId()-join ',')){$s}}
 Feature-Require (([AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)).Equals($beforeDrawer)) 'Drawer open resized native page.'
 Feature-Key Escape;$null=Feature-Retained $original;$afterDOM=Read-ResizeMetrics
 Feature-Require (([AvenPinnedInput]::ViewportBounds($owner,$browserPid,$original.viewport)).Equals($beforeDrawer) -and $afterDOM.width -eq $beforeDOM.width -and $afterDOM.height -eq $beforeDOM.height -and $afterDOM.count -eq $beforeDOM.count) 'Drawer open/close resized the retained page.'
 $report.drawer=[ordered]@{native_and_DOM_size_unchanged=$true}
 $state=Fixture-State
 Feature-Require (@($state.loads.'/feature-page').Count -eq 1 -and @($state.requests|Where-Object {$_ -cne '/favicon.ico'}).Count -eq 1 -and !$state.downloads.Count) 'Resize navigated, requested, reloaded or downloaded.'
 $report.fixture_state=$state
 $report.current_route='owned-normal-close'
 $close=[ordered]@{pid=$browserPid;graceful_close_requested=$false;wait_ms=30000;exited=$false;actual_exit_code=$null;forced_termination=$false;passed=$false};$report.normal_close=$close
 Feature-Require (!$script:browser.HasExited -and $script:browser.MainWindowHandle -eq $owner -and $script:browser.get_Handle() -ne [IntPtr]::Zero) 'Normal close requires the retained owned primary.'
 $close.graceful_close_requested=$script:browser.CloseMainWindow();Feature-Require $close.graceful_close_requested 'Owned normal close request was refused.'
 $close.exited=$script:browser.WaitForExit($close.wait_ms);Feature-Require $close.exited 'Owned normal close was vetoed or timed out.'
 $close.actual_exit_code=$script:browser.get_ExitCode();Feature-Require ($null -ne $close.actual_exit_code -and $close.actual_exit_code -eq 0) 'Owned browser did not exit normally with code zero.'
 $close.passed=$true;
 $report.status='passed_focused_live_resize';$report.current_route='complete'
}catch{
 $report.status='failed';$report.error=[string]::Copy([string]$_.Exception.Message)
 try{$report.failure_capture=Feature-OwnedFailureCapture $regularOwner $browserPid 'live-resize-failure'}catch{$report.failure_capture_error=[string]$_.Exception.Message}
}
finally{
 [AvenPinnedInput]::ReleaseOwnedDrag()
 $cleanup=Stop-OwnedFixtureProcesses $fixture $script:browser;$report.cleanup=[ordered]@{retired=$cleanup.retired;errors=$cleanup.errors}
 if($ownsRun -and $temp -and $report.status -ceq 'failed'){
  foreach($name in @('fixture.stdout.txt','fixture.stderr.txt')){
   $log=Join-Path $temp $name;if(Test-Path -LiteralPath $log -PathType Leaf){Copy-Item -LiteralPath $log -Destination (Join-Path $run $name)}
  }
 }
 if($ownsTemp -and $cleanup.retired){
  if(Test-Path -LiteralPath $workspace){Copy-Item -LiteralPath $workspace -Destination (Join-Path $run 'Workspace-final.json')}
  $bad=@(Get-ChildItem -LiteralPath $temp -Force -Recurse|Where-Object {$_.Attributes -band [IO.FileAttributes]::ReparsePoint})
  $raw=@(Get-ChildItem -LiteralPath $temp -Filter 'resize-*.bmp' -File -Force)
  if($script:captureEvidencePending -and $raw.Count){$report.cleanup.profile_retained=$true;$report.cleanup.profile_path=$temp;$report.cleanup.error='Unconverted owned title capture retained.'}elseif($bad.Count){$report.cleanup.profile_retained=$true;$report.cleanup.error='Unexpected reparse entry; no profile removal.'}else{Remove-Item -LiteralPath $temp -Force -Recurse;$report.cleanup.profile_removed=$true}
 }
 if($ownsRun){$json=$report|ConvertTo-Json -Depth 16;$stream=[IO.File]::Open((Join-Path $run 'result.json'),[IO.FileMode]::CreateNew);$writer=[IO.StreamWriter]::new($stream);try{$writer.Write($json)}finally{$writer.Dispose()}}
 if($owned){$lease.ReleaseMutex()};$lease.Dispose();$user.Dispose()
}
$report|ConvertTo-Json -Depth 20 -Compress
if($report.status -cne 'passed_focused_live_resize' -or !$report.cleanup.retired){exit 1}
