# Dot-source beside pinned_features.ps1/pinned_input.cs in an OWNED synthetic
# encrypted-Space fixture. No test creates or enrolls a real user profile.
# Cases must include private download, capture and clipboard PNG rows; each has
# kind, label, row (exact accessible name), name, bytes and sha256 (synthetic bytes).
# CloseOwner/RestoreOwner, BeginSeal and ReadSealState use real fixture UI actions.
function Test-PrivateMediaFirstDrag {
    param(
        $Original,
        [Parameter(Mandatory)][string]$FixtureRoot,
        [Parameter(Mandatory)][object[]]$Cases,
        [Parameter(Mandatory)][string]$MediaTestExe,
        [Parameter(Mandatory)][string]$PrivateProfile,
        [Parameter(Mandatory)][scriptblock]$CloseOwner,
        [Parameter(Mandatory)][scriptblock]$RestoreOwner,
        [Parameter(Mandatory)][scriptblock]$BeginSeal,
        [Parameter(Mandatory)][scriptblock]$ReadSealState
    )
    Feature-Require ($Cases.Count -eq 3 -and ($Cases.kind -join ',') -ceq 'download,capture,clipboard') 'Supply the ordered synthetic download, capture and clipboard cases.'
    $profilePrefix=[IO.Path]::GetFullPath((Join-Path $FixtureRoot 'profile'))+[IO.Path]::DirectorySeparatorChar
    Feature-Require ([IO.Path]::GetFullPath($PrivateProfile).StartsWith($profilePrefix,[StringComparison]::OrdinalIgnoreCase) -and (Split-Path $PrivateProfile -Leaf) -match '^Profile [0-9a-fA-F-]{36}$') 'Private staging checks require the owned synthetic profile.'
    Feature-Require (([IO.File]::ReadAllText((Join-Path $FixtureRoot '.aven-media-fixture'))) -ceq "aven-owned-media-fixture`n") 'The owned Media fixture marker is absent.'
    Feature-Require (Test-Path -LiteralPath $MediaTestExe -PathType Leaf) 'The compiled owned Media fixture receiver is absent.'
    if(-not ('AvenPrivateMediaPointer' -as [type])) {
        Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Text;
public static class AvenPrivateMediaPointer {
    [StructLayout(LayoutKind.Sequential)] public struct Point { public int X, Y; public Point(int x,int y){X=x;Y=y;} }
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w,out uint pid);
    [DllImport("user32.dll")] static extern short GetAsyncKeyState(int key);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPhysicalPoint(Point point);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetClassName(IntPtr w,StringBuilder text,int size);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr w,StringBuilder text,int size);
    [DllImport("user32.dll")] static extern bool SetPhysicalCursorPos(int x,int y);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] public static extern IntPtr FindWindow(string kind,string title);
    [DllImport("user32.dll")] public static extern bool MoveWindow(IntPtr w,int x,int y,int width,int height,bool repaint);
    [DllImport("user32.dll")] public static extern IntPtr SendMessage(IntPtr w,uint message,IntPtr wp,IntPtr lp);
    public static bool ExactSink(IntPtr sink,int pid,string nonce) {
        uint actual; GetWindowThreadProcessId(sink,out actual);
        var kind=new StringBuilder(128); GetClassName(sink,kind,kind.Capacity);
        var title=new StringBuilder(128); GetWindowText(sink,title,title.Capacity);
        return actual==(uint)pid && kind.ToString()=="AvenOwnedPrivateMediaDrop" &&
            title.ToString()=="Aven retained Media fixture "+nonce;
    }
    public static void MoveHeldToSink(IntPtr source,int sourcePid,IntPtr sink,int sinkPid,string nonce,int x,int y) {
        uint actual; GetWindowThreadProcessId(source,out actual);
        if(actual!=(uint)sourcePid || GetForegroundWindow()!=source ||
           (GetAsyncKeyState(1)&0x8000)==0 || !ExactSink(sink,sinkPid,nonce) ||
           WindowFromPhysicalPoint(new Point(x,y))!=sink)
            throw new InvalidOperationException("The exact owned held-drag receiver is unavailable.");
        if(!SetPhysicalCursorPos(x,y) || GetForegroundWindow()!=source ||
           !ExactSink(sink,sinkPid,nonce) || WindowFromPhysicalPoint(new Point(x,y))!=sink)
            throw new InvalidOperationException("The owned drag receiver changed while moving.");
    }
}
'@
    }
    $gate=Join-Path $FixtureRoot 'private-media.prepare-blocked'
    $gateState=@{owned=$false}
    $log=Join-Path $FixtureRoot 'chrome_debug.log'
    $page=[Windows.Automation.AutomationElement]::FromHandle($Original.viewport)
    $receipt=[Collections.Generic.List[object]]::new()
    $temporaryBefore=@(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'aven-media-*' | ForEach-Object Name | Sort-Object)
    function Private-Staging {
        @(Get-ChildItem -LiteralPath $PrivateProfile -Directory -Filter '.aven-media-*')
    }
    function Private-NoGlobalFallback {
        $now=@(Get-ChildItem -LiteralPath ([IO.Path]::GetTempPath()) -Directory -Filter 'aven-media-*' | ForEach-Object Name | Sort-Object)
        Feature-Require (($now -join ',') -ceq ($temporaryBefore -join ',')) 'Protected dragging changed ordinary temporary export directories.'
    }
    function Private-StageCount([int]$stage) {
        @(Select-String -LiteralPath $log -SimpleMatch ('AvenMediaDrag stage='+$stage+' ')).Count
    }
    function Private-Block {
        Feature-Require (!(Test-Path -LiteralPath $gate)) 'Do not overwrite an existing preparation gate.'
        [IO.File]::WriteAllText($gate,"aven-owned-private-media-gate`n",[Text.UTF8Encoding]::new($false))
        $gateState.owned=$true
        Feature-Click (Feature-One 'Refresh Media Folders' $featureButton)
        $null=Wait-For 'refreshed private rows before a first press' {
            $refresh=Feature-One 'Refresh Media Folders' $featureButton
            if($refresh -and $refresh.Current.IsEnabled -and (@(Private-Staging).Count -eq 0)){$true}
        }
    }
    function Private-Unblock {
        if($gateState.owned -and (Test-Path -LiteralPath $gate)) {
            Feature-Require (([IO.File]::ReadAllText($gate)) -ceq "aven-owned-private-media-gate`n") 'The owned preparation gate changed.'
            Remove-Item -LiteralPath $gate
            $gateState.owned=$false
        }
    }
    function Private-Press($case,[switch]$Threshold) {
        $source=Wait-For 'exact synthetic private drag row' {Feature-One $case.row $featureButton}
        $bounds=$source.Current.BoundingRectangle
        $x=[int]($bounds.Left+$bounds.Width/2);$y=[int]($bounds.Top+$bounds.Height/2)
        $site=[AvenPinnedInput]::IslandHit($featureOwner,$featurePid,$x,$y)
        Feature-Require ([bool]$site) 'The exact private row is not in the owned WinUI island.'
        $before=Private-StageCount 7
        [AvenPinnedInput]::MoveOwnedPointer($featureOwner,$featurePid,$x,$y,$false)
        [AvenPinnedInput]::BeginSidebarDrag($featureOwner,$featurePid,$site,$x,$y)
        $null=Wait-For 'private pointer press admitted a new preparation ticket' {if((Private-StageCount 7) -gt $before){$true}}
        if($Threshold) {
            $step=[int][Math]::Ceiling(6*[AvenPinnedInput]::GetDpiForWindow($featureOwner)/96.0)
            [AvenPinnedInput]::MoveMediaDividerPointer($featureOwner,$featurePid,($x+$step),$y)
        }
    }
    try {
        foreach($case in $Cases) {
            Private-Block
            $before=Private-StageCount 5
            try {
                Private-Press $case -Threshold
                $drop=Find-Named $page 'Media file drop zone' $featureButton
                Feature-Require ($drop -and !$drop.Current.IsOffscreen) 'The synthetic trusted page drop zone must be visible.'
                $bounds=$drop.Current.BoundingRectangle
                $x=[int]($bounds.Left+$bounds.Width/2);$y=[int]($bounds.Top+$bounds.Height/2)
                Feature-Require ([AvenPinnedInput]::PageHit($featureOwner,$featurePid,$x,$y) -eq $Original.viewport) 'The drop zone moved outside the exact retained page.'
                [AvenPinnedInput]::MoveMediaDividerPointer($featureOwner,$featurePid,$x,$y)
                Start-Sleep -Milliseconds 150
                Feature-Require ((Private-StageCount 5) -eq $before) 'A blocked preparation began OLE.'
                Private-Unblock
                # Deliberately no further pointer movement: a stationary first
                # gesture over the target must continue after the keyed update.
                $null=Wait-For 'first private gesture starts while held stationary' {if((Private-StageCount 5) -gt $before){$true}}
                Private-NoGlobalFallback
                if($case.kind -ceq 'clipboard'){Feature-Require (@(Private-Staging).Count -eq 1) 'Protected PNG was not staged only in the mounted profile.'}
            } finally {[AvenPinnedInput]::ReleaseSidebarDrag();Private-Unblock}
            $received=Wait-For 'trusted first private drop has exact synthetic bytes' {
                $values=@{}
                foreach($name in @('name','bytes','SHA256')) {
                    $field=Find-Named $page ('Media dropped file '+$name) $featureEdit
                    if($field){$values[$name]=Field-Value $field}
                }
                $trusted=Find-Named $page 'Media trusted drop' $featureEdit
                $nameMatches=if($case.kind -ceq 'clipboard'){$values.name -match '^[0-9]+[.]png$'}else{$values.name -ceq $case.name}
                if($nameMatches -and $values.bytes -ceq [string]$case.bytes -and
                   $values.SHA256 -ceq $case.sha256 -and $trusted -and (Field-Value $trusted) -ceq 'true'){$true}
            }
            $null=Wait-For 'owned staging retired after first drop consumer release' {if(@(Private-Staging).Count -eq 0){$true}}
            Private-NoGlobalFallback
            $receipt.Add([ordered]@{case=$case.label;uncached_first_stationary_drop=$received})
        }
        # Release, then press again without reaching threshold. The old ready
        # reply must not borrow the new mouse pointer ID or threshold.
        Private-Block
        $before=Private-StageCount 5
        try {
            Private-Press $Cases[0] -Threshold
            [AvenPinnedInput]::ReleaseSidebarDrag()
            Private-Press $Cases[0]
            Private-Unblock
            Start-Sleep -Milliseconds 500
            Feature-Require ((Private-StageCount 5) -eq $before) 'An old ready reply revived a released/new-press gesture.'
        } finally {[AvenPinnedInput]::ReleaseSidebarDrag();Private-Unblock}
        if($close=Feature-One 'Close Media Preview' $featureButton){Feature-Key Escape ($close.GetRuntimeId()-join ',')}
        $receipt.Add([ordered]@{release_new_press_no_old_drag=$true})

        Private-Block
        $before=Private-StageCount 5
        try {
            Private-Press $Cases[0] -Threshold
            & $CloseOwner
            Private-Unblock
            Start-Sleep -Milliseconds 500
            Feature-Require ((Private-StageCount 5) -eq $before) 'An old ready reply started OLE after owner retirement.'
        } finally {[AvenPinnedInput]::ReleaseSidebarDrag();Private-Unblock}
        $receipt.Add([ordered]@{owner_retirement_cancels_pending_first_gesture=$true})
        $Original=& $RestoreOwner
        Feature-Require ($Original -and $Original.viewport) 'RestoreOwner must restore the Feature context and return its current retained page.'
        $page=[Windows.Automation.AutomationElement]::FromHandle($Original.viewport)

        # The external receiver keeps a real duplicated CF_HDROP medium after
        # OLE returns. Native lock must revoke access but retain the root lease.
        $nonce=[Guid]::NewGuid().ToString('N')
        $sink=[IntPtr]::Zero
        $sinkProcess=Start-Process -FilePath $MediaTestExe -ArgumentList @('--retain-browser-drop',$nonce) -PassThru
        try {
            $sink=Wait-For 'exact owned retained-medium receiver' {
                $sinkProcess.Refresh();$window=[AvenPrivateMediaPointer]::FindWindow('AvenOwnedPrivateMediaDrop',('Aven retained Media fixture '+$nonce))
                if($window -and [AvenPrivateMediaPointer]::ExactSink($window,$sinkProcess.Id,$nonce)){$window}
            }
            $work=[AvenPinnedInput]::WorkArea($featureOwner)
            $x=[int]($work.Right-250);$y=[int]($work.Bottom-170)
            Feature-Require ([AvenPrivateMediaPointer]::MoveWindow($sink,$x,$y,240,160,$true)) 'Cannot place the owned receiver.'
            Private-Block
            try {
                $before=Private-StageCount 5
                Private-Press $Cases[2] -Threshold
                Private-Unblock
                $null=Wait-For 'protected OLE begins before leaving source owner' {if((Private-StageCount 5) -gt $before){$true}}
                [AvenPrivateMediaPointer]::MoveHeldToSink($featureOwner,$featurePid,$sink,$sinkProcess.Id,$nonce,($x+120),($y+80))
            } finally {[AvenPinnedInput]::ReleaseSidebarDrag();Private-Unblock}
            $null=Wait-For 'real duplicated private medium retained after browser OLE returns' {
                if([AvenPrivateMediaPointer]::SendMessage($sink,0x8000,[IntPtr]::Zero,[IntPtr]::Zero).ToInt64() -eq 1){$true}
            }
            & $BeginSeal
            $null=Wait-For 'real Space sealing waits on retained external medium' {if((& $ReadSealState) -ceq 'sealing'){$true}}
            Start-Sleep -Milliseconds 300
            Feature-Require ((& $ReadSealState) -ceq 'sealing') 'The vault sealed while its copied medium was retained.'
            $null=[AvenPrivateMediaPointer]::SendMessage($sink,0x8001,[IntPtr]::Zero,[IntPtr]::Zero)
            $null=Wait-For 'Space finishes sealing after retained medium release and staging cleanup' {if((& $ReadSealState) -ceq 'locked'){$true}}
            $receipt.Add([ordered]@{real_medium_pin_blocks_seal=$true;release_allows_seal=$true})
        } finally {
            if($sink){$null=[AvenPrivateMediaPointer]::SendMessage($sink,0x10,[IntPtr]::Zero,[IntPtr]::Zero)}
            $sinkProcess.WaitForExit(5000)|Out-Null
            Feature-Require $sinkProcess.HasExited 'The owned drop receiver did not exit.'
        }
        return $receipt
    } finally {Private-Unblock;[AvenPinnedInput]::ReleaseSidebarDrag()}
}
