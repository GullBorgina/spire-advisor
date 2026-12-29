# Run in a fresh PowerShell 7.5+ process. No game process or user save is opened.
param([Parameter(Mandatory)][string]$GameData, [Parameter(Mandatory)][string]$ModDll)
$ErrorActionPreference = 'Stop'
foreach ($file in 'GodotSharp.dll','0Harmony.dll','sts2.dll') {
    [void][Reflection.Assembly]::LoadFrom((Resolve-Path (Join-Path $GameData $file)).Path)
}
$assembly = [Reflection.Assembly]::LoadFrom((Resolve-Path $ModDll).Path)
$seatType = $assembly.GetType('SpireAdvisor.Game.LocalSeat', $true)
$flags = [Reflection.BindingFlags]'Instance,NonPublic,Public'
function New-Uninitialized([type]$Type) {
    [Runtime.CompilerServices.RuntimeHelpers]::GetUninitializedObject($Type)
}
function Set-TestField($Object, [string]$Name, $Value, [type]$Owner = $Object.GetType()) {
    $Owner.GetField($Name, $flags).SetValue($Object, $Value)
}
function Assert-Test([bool]$Condition, [string]$Message) {
    if (!$Condition) { throw $Message }
}
$run = New-Uninitialized ([MegaCrit.Sts2.Core.Runs.RunState])
$roster = [Collections.Generic.List[MegaCrit.Sts2.Core.Entities.Players.Player]]::new()
Set-TestField $run '_players' $roster
$ctx = [SpireHost.Driver.RunContext]::new($run, [SpireHost.Driver.EpisodeCounters]::new())
$promptList = [SpireAdvisor.Game.SelectionCapture].GetField('_open','Static,NonPublic').GetValue($null)
$character = New-Uninitialized ([MegaCrit.Sts2.Core.Models.Characters.Ironclad])
Set-TestField $character '<Id>k__BackingField' ([MegaCrit.Sts2.Core.Models.ModelId]::new('CHARACTER','IRONCLAD')) ([MegaCrit.Sts2.Core.Models.AbstractModel])
$labels = [SpireAdvisor.Decisions.Labels]
$labels::Chinese = $false
foreach ($n in 1..4) {
    $player = New-Uninitialized ([MegaCrit.Sts2.Core.Entities.Players.Player])
    $creature = New-Uninitialized ([MegaCrit.Sts2.Core.Entities.Creatures.Creature])
    Set-TestField $player '<NetId>k__BackingField' ([uint64](100+$n))
    Set-TestField $player '<Character>k__BackingField' $character
    Set-TestField $player '<Creature>k__BackingField' $creature
    Set-TestField $creature '<Player>k__BackingField' $player
    $roster.Add($player)
    $prompt = [SpireAdvisor.Game.SelectionPrompt]::new()
    $prompt.Player = $player
    $prompt.Task = [Threading.Tasks.TaskCompletionSource[bool]]::new().Task
    $promptList.Add($prompt)
    [MegaCrit.Sts2.Core.Context.LocalContext]::NetId = $null
    $local = $null
    $index = -1
    $resolved = $seatType::TryResolve($run,[ref]$local,[ref]$index)
    Assert-Test ($resolved -eq ($n -eq 1)) "Unexpected missing identity behavior for $n"
    foreach ($s in 0..($n-1)) {
        [MegaCrit.Sts2.Core.Context.LocalContext]::NetId = $roster[$s].NetId
        Assert-Test ($seatType::TryResolve($run,[ref]$local,[ref]$index) -and $index -eq $s -and $local -eq $roster[$s]) "Identity $n/$s"
        [void]$ctx.BindLocal($s)
        Assert-Test (!$ctx.BindLocal($s)) "Unstable binding $n/$s"
        Assert-Test ([SpireAdvisor.Game.SelectionCapture]::Top($local).Player -eq $local) "Concurrent prompts $n/$s"
        $decision = [SpireHost.Driver.Decision]::new()
        $decision.Episode = $ctx
        [SpireAdvisor.Decisions.RoomDecisions]::Treasure($null, 'Chest', [MegaCrit.Sts2.Core.Models.RelicModel[]]@(), $false, [SpireHost.Driver.TreasureContext]::new(), $decision, $s)
        [void]$decision.SealForTest($false)
        Assert-Test ($decision.ActingSeat -eq $s -and $decision.SeatMask -eq (1 -shl $s) -and $decision.Actions[0].Seat -eq $s) "Chest seat $n/$s"
        [void]$decision.Reset('Combat',$null,$s,0,$null)
        foreach ($dest in 0..($n-1)) {
            $target = [SpireHost.Driver.GameRef]::OfCreature($roster[$dest].Creature,$dest)
            $src = [SpireHost.Driver.GameRef]::OfPotionSlot($local,0)
            $decision.Add('UsePotion',$s,$src,$target,0,0,$null)
            $expected = if ($s -eq $dest) { 'self' } else { "ally P$($dest+1)" }
            $action = $decision.Actions[$dest]
            $text = $labels.GetMethod('Target',[Reflection.BindingFlags]'Static,NonPublic').Invoke($null,@($decision,$action))
            Assert-Test ($text.Contains($expected)) "Target $n/$s/$dest got $text"
        }
        $mode = if ($n -eq 1) { 0 } else { 1 }
        $opt = [SpireHost.Obs.Encoding.EncoderOptions]::FromResetFlags(134216475,$mode,$s)
        foreach ($j in 0..($n-1)) {
            Assert-Test ($opt.SeesPrivate($j) -eq ($s -eq $j)) "Privacy $n/$s/$j"
        }
    }
    Write-Output "PASS $n player(s), all seats and player targets"
}


# Exercise real synchronizer getters on detached objects (no multiplayer network).
$manager = [MegaCrit.Sts2.Core.Runs.RunManager]::Instance
function New-TestSynchronizer([string]$Name) {
    $field = $manager.GetType().GetField("<${Name}>k__BackingField",$flags)
    $sync = New-Uninitialized $field.FieldType
    $field.SetValue($manager,$sync)
    return $sync
}
function New-TestList($Object,[string]$Name) {
    $field = $Object.GetType().GetField($Name,$flags)
    $list = [Activator]::CreateInstance($field.FieldType)
    $field.SetValue($Object,$list)
    return ,$list
}
$null = New-TestList $run '_currentRooms'
Set-TestField $manager '<State>k__BackingField' $run
$act = New-TestSynchronizer 'ActChangeSynchronizer'
$ready = New-TestList $act '_readyPlayers'
$map = New-TestSynchronizer 'MapSelectionSynchronizer'
Set-TestField $map '_runState' $run
$votes = New-TestList $map '_votes'
$point = [MegaCrit.Sts2.Core.Map.MapPoint]::new(1,2)
$eventSync = New-TestSynchronizer 'EventSynchronizer'
Set-TestField $eventSync '_playerCollection' $run
Set-TestField $eventSync '_canonicalEvent' (New-Uninitialized ([MegaCrit.Sts2.Core.Models.Events.DenseVegetation]))
$choices = New-TestList $eventSync '_playerVotes'
$treasure = New-TestSynchronizer 'TreasureRoomRelicSynchronizer'
Set-TestField $treasure '_runState' $run
Set-TestField $treasure '_localPlayerId' $roster[3].NetId
$picks = New-TestList $treasure '_votes'
$inputSync = New-TestSynchronizer 'InputSynchronizer'
$peers = New-TestList $inputSync '_inputStates'
foreach ($s in 0..3) {
    $ready.Add($s -eq 2)
    $v = [MegaCrit.Sts2.Core.Multiplayer.Game.MapVote]::new()
    $v.coord = $point.coord
    $v.mapGenerationCount = $s % 2
    $votes.Add($v)
    $choices.Add([uint32]($s % 2))
    $pick = New-Uninitialized ($picks.GetType().GenericTypeArguments[0])
    $pick.index = 0
    $pick.voteReceived = $s -eq 1
    $picks.Add($pick)
    $peer = New-Uninitialized ($peers.GetType().GenericTypeArguments[0])
    $peer.playerId = $roster[$s].NetId
    $peer.netScreenType = 'Map'
    $peers.Add($peer)
}
$mc = [SpireHost.Driver.MapContext]::new()
$mc.Travelable.Add($point)
[void]$decision.Reset('Map',$null,3,0,$mc)
$ctx.ReadPublicState($decision)
Assert-Test ($mc.SeatVotes.Count -eq 4 -and $mc.SeatVotes[0] -eq $point -and $null -eq $mc.SeatVotes[1]) 'Map generation filter'
Assert-Test ($ctx.SeatScreen(2) -eq 'Map' -and ($ctx.SeatStatusBits(2) -band 4)) 'Public peer states'
$ec = [SpireHost.Driver.EventContext]::new()
[void]$decision.Reset('Event',$null,3,0,$ec)
$ctx.ReadPublicState($decision)
Assert-Test (($ec.SeatVotes -join ',') -eq '0,1,0,1') 'Shared event votes'
$tc = [SpireHost.Driver.TreasureContext]::new()
$tc.Relics = [MegaCrit.Sts2.Core.Models.RelicModel[]]@((New-Uninitialized ([MegaCrit.Sts2.Core.Models.Relics.MassiveScroll])))
[void]$decision.Reset('Treasure',$null,3,0,$tc)
$ctx.ReadPublicState($decision)
Assert-Test (($tc.SeatVotes -join ',') -eq '-1,0,-1,-1') 'Treasure votes'
Assert-Test (($ctx.SeatStatusBits(1) -band 16) -and !($ctx.SeatStatusBits(1) -band 8)) 'Old votes cleared'
Assert-Test ($seatType::Multiplayer) 'Multiplayer mode'
[SpireAdvisor.Game.Assist]::Apply($decision,999)
Assert-Test (![SpireAdvisor.Game.Assist]::Running) 'Multiplayer assist guard'
Write-Output 'PASS map, event, treasure, peer states and assist guard'
$auto = New-Uninitialized ([SpireAdvisor.Game.AutoPlay])
$auto.Enabled = $true
$auto.Tick($null,0,$false)
Assert-Test (!$auto.Enabled) 'Multiplayer autoplay guard'
$source = New-Uninitialized ([SpireAdvisor.Advisor.FrameSource])
foreach ($name in 'Encoder','ClassProvider') {
    $encoder = New-Uninitialized ([SpireHost.Obs.Encoding.ObsEncoder])
    $encoder.Options = [SpireHost.Obs.Encoding.EncoderOptions]::new()
    Set-TestField $source $name $encoder
}
Set-TestField $source '_viewSeat' (-1)
$source.SetView(3)
[void]$source.SetResetFlags(134216475)
Assert-Test ($source.Encoder.Options.ViewSeat -eq 3 -and !$source.Encoder.Options.SeesPrivate(0)) 'View after checkpoint reset'
$source.SetView(1)
Assert-Test ($source.Encoder.Options.ViewSeat -eq 1 -and $source.ClassProvider.Options.ViewSeat -eq 1) 'Seat change'
$source.SetView(-1)
Assert-Test ($source.Encoder.Options.ViewMode -eq 0 -and $source.Encoder.Options.ViewSeat -eq -1 -and $source.ClassProvider.Options.ViewMode -eq 0) 'Restore solo encoder'
$roster.RemoveRange(1,3)
[MegaCrit.Sts2.Core.Context.LocalContext]::NetId = $null
Assert-Test (!$seatType::Multiplayer -and $seatType::TryResolve($run,[ref]$local,[ref]$index) -and $index -eq 0) 'Return to solo'
Write-Output 'PASS autoplay guard, view reset and solo restoration'
