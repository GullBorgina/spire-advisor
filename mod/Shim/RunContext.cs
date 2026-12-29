using System;
using MegaCrit.Sts2.Core.Entities.Multiplayer;
using MegaCrit.Sts2.Core.Entities.Players;
using MegaCrit.Sts2.Core.Rooms;
using MegaCrit.Sts2.Core.Entities.Creatures;
using MegaCrit.Sts2.Core.Models;
using MegaCrit.Sts2.Core.Runs;

namespace SpireHost.Driver;

// The members of the host's RunContext / EpisodeCounters that the encoder (HostSrc, unmodified) reads, implemented for
// the real client.

/// <summary>Public win history (obs O3, GLOBAL 44-48): the host counts CombatManager.CombatWon; see SpireAdvisor.Game.WinHistory.</summary>
public sealed class EpisodeCounters
{
    public long CombatsWon;
    public int ElitesWon;
    public int BossesWon;
    public int LastWonRoomType = -1;
    public int LastWonTotalFloor = -1;
}

public sealed class RunContext
{
    public RunContext(RunState run, EpisodeCounters counters)
    {
        Run = run;
        Counters = counters;
    }

    public RunState Run { get; }

    public RunManager RunManager => RunManager.Instance;

    public EpisodeCounters Counters { get; }

    /// <summary>Public draw-pile position knowledge maintained by read-only Harmony hooks (DrawKnowledgeTracker).</summary>
    public DrawPileKnowledge DrawKnowledge { get; } = new DrawPileKnowledge();

    public bool IntentPerformed(Creature enemy) => SpireAdvisor.Game.IntentTracker.IntentPerformed(enemy);

    /// <summary>Single seat: the local potion popup's view (RunContext.IsPotionQueued without a multi-seat run).</summary>
    public bool IsPotionQueued(PotionModel potion) => potion.IsQueued;

    private readonly Player?[] _players = new Player?[4];
    private readonly DecisionKind[] _screens = new DecisionKind[4];
    private readonly SeatStatus[] _status = new SeatStatus[4];
    private int _local = -1;

    public bool BindLocal(int seat)
    {
        bool changed = _local != seat;
        for (int s = 0; s < _players.Length; s++)
        {
            Player? current = s < Run.Players.Count ? Run.Players[s] : null;
            changed |= !ReferenceEquals(_players[s], current);
            _players[s] = current;
        }
        bool rebound = _local >= 0 && changed;
        _local = seat;
        return rebound;
    }

    public DecisionKind SeatScreen(int seat) => _screens[seat];
    public int SeatStatusBits(int seat) => (int)_status[seat];

    // Rebuild the snapshot for this exact page. Never open a remote screen
    // or create a missing peer input state on behalf of another player.
    public void ReadPublicState(Decision decision)
    {
        var rm = RunManager;
        for (int s = 0; s < Run.Players.Count; s++)
        {
            Player p = Run.Players[s];
            var screen = rm.InputSynchronizer?.GetStateForPlayer(p.NetId)?.netScreenType;
            _screens[s] = screen switch
            {
                NetScreenType.Map => DecisionKind.Map,
                NetScreenType.Rewards => DecisionKind.Reward,
                NetScreenType.CardSelection => DecisionKind.CardSelect,
                NetScreenType.SharedRelicPicking => DecisionKind.Treasure,
                _ => default
            };
            SeatStatus status = SeatStatus.None;
            if (s < rm.ActChangeSynchronizer._readyPlayers.Count && rm.ActChangeSynchronizer._readyPlayers[s])
                status |= SeatStatus.ActReady;
            if (Run.CurrentRoom is RestSiteRoom &&
                Run.CurrentMapPointHistoryEntry?.GetEntry(p.NetId).RestSiteChoices.Count > 0)
                status |= SeatStatus.RestDone;
            if (decision.Context is MapContext map)
            {
                var sync = rm.MapSelectionSynchronizer;
                var vote = sync.GetVote(p);
                var point = vote.HasValue && vote.Value.mapGenerationCount == sync.MapGenerationCount
                    ? map.Travelable.Find(x => x.coord == vote.Value.coord) : null;
                map.SeatVotes.Add(point);
                if (point != null) status |= SeatStatus.VotedMap | SeatStatus.Proceeded;
            }
            if (decision.Context is EventContext ev && !ev.Finished && rm.EventSynchronizer.IsShared)
            {
                var vote = rm.EventSynchronizer.GetPlayerVote(p);
                ev.SeatVotes.Add(vote.HasValue ? (int)vote.Value : -1);
                if (vote.HasValue) status |= SeatStatus.VotedSharedPage;
            }
            if (decision.Context is TreasureContext chest && chest.Relics.Count > 0)
            {
                var vote = rm.TreasureRoomRelicSynchronizer.GetPlayerVote(p);
                chest.SeatVotes.Add(vote.voteReceived && vote.index.HasValue ? (int)vote.index.Value : -1);
                if (vote.voteReceived) status |= SeatStatus.VotedTreasure;
            }
            _status[s] = status;
        }
    }
}
