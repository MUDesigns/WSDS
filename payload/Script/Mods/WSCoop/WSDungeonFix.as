// WitchspireCoopOverhaul - repeatable dungeons that really repeat.
//
// A dungeon that is not one-off resets when its last player leaves: ADungeonArea.ResetDungeon puts the actors in its
// DungeonManagedActors list back. When the wave spawner is cleared it switches on its ActorsToActivateOnCompletion
// (reward chests, exit portal, the dungeon area that marks the dungeon complete). Some dungeons (The Vault) leave those
// out of the reset list, so they stay switched on: every later clear changed nothing (no "completed", no chests) until
// the server restarted. This also resets them: on the reset and when the first player enters (which covers worlds
// where they were left on before this fix).
//
// Chests: resetting a chest lets everyone loot it again (WSCoopLoot::ResetContainer), so dungeon chests refill every
// run. Setting Coop.DungeonChestsRefill (default on); off: the chests come back but each player still loots each
// chest once.

namespace WSDungeonFix
{
    bool ChestsRefill() { return WSCoop::Flag("DungeonChestsRefill", true); }

    bool IsManaged(ADungeonArea Area, AHercActor Actor)
    {
        for (const FDefaultDungeonActor& M : Area.DungeonManagedActors)
        {
            if (M.Actor == Actor)
                return true;
        }
        return false;
    }

    // From ADungeonArea.ResetDungeon (after the vanilla reset) and when the first player enters.
    void ResetCompletionTargets(ADungeonArea Area, const FString& Why)
    {
        if (Area == nullptr || !System::IsServer())
            return;
        TArray<AHercActor> Done;
        int Chests = 0;
        int Others = 0;
        for (const FDefaultDungeonActor& M : Area.DungeonManagedActors)
        {
            AManualSpawner Spawner = Cast<AManualSpawner>(M.Actor);
            if (Spawner == nullptr)
                continue;
            for (AHercActor Target : Spawner.ActorsToActivateOnCompletion)
            {
                if (Target == nullptr || Done.Contains(Target) || IsManaged(Area, Target))
                    continue;
                Done.Add(Target);
                if (Target == Area)
                {
                    // The area itself: switched off again so the next clear marks the dungeon complete.
                    if (Area.IsActivated())
                    {
                        Area.Deactivate();
                        Others++;
                    }
                    continue;
                }
                const bool bChest = Cast<AWorldChestActor>(Target) != nullptr || Cast<AWorldLootChestActor>(Target) != nullptr;
                if (bChest)
                {
                    if (ChestsRefill())
                        Target.Reset(); // closes it and lets everyone loot it again
                    Chests++;
                }
                else
                    Others++;
                if (Target.IsActivated())
                    Target.Deactivate();
            }
        }
        if (Done.Num() > 0)
            WSCoop::Info(f"Dungeon {Area.DungeonTag.ToString()}: reset {Chests} reward chest(s) and {Others} other completion target(s) ({Why}; chests refill={ChestsRefill()})");
    }
}
