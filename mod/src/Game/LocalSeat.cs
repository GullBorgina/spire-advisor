using MegaCrit.Sts2.Core.Context;
using MegaCrit.Sts2.Core.Entities.Players;
using MegaCrit.Sts2.Core.Runs;
using MegaCrit.Sts2.Core.Multiplayer.Game;

namespace SpireAdvisor.Game;

internal static class LocalSeat
{
    // A host can be alone while another player connects or disconnects.
    private static bool Networked => RunManager.Instance?.NetService?.Type is NetGameType.Host or NetGameType.Client;
    public static bool Multiplayer => RunManager.Instance?.DebugOnlyGetState()?.Players.Count > 1 || Networked;

    // Never guess the host when a joining client's identity has not arrived.
    public static bool TryResolve(RunState? run, out Player player, out int index)
    {
        player = null!;
        index = -1;
        if (run == null || run.Players.Count is < 1 or > 4) return false;
        bool requireIdentity = run.Players.Count > 1 || Networked;
        ulong? id = LocalContext.NetId;
        for (int i = 0; i < run.Players.Count; i++)
        {
            Player candidate = run.Players[i];
            if (requireIdentity && candidate.NetId != id) continue;
            player = candidate;
            index = i;
            return true;
        }
        return false;
    }
}
