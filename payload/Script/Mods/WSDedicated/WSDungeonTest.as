// Developer test (WSTest server with -WSDevTools -WSDungeonTest): runs The Vault twice with the first player online.
// Teleports them in, starts the waves, kills the shudders, records the reward chests as looted, teleports them out
// (dungeon reset), and repeats. Logs "WDTEST ..." lines: the dungeon must complete both times and the chests must be
// lootable again after the reset.
UCLASS()
class UWSDungeonTest : UScriptWorldSubsystem
{
    private int Stage = 0;
    private float Clock = 0;
    private float StageTime = 0;
    private int Run = 1;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (Stage < 0 || !System::IsServer() || !System::ParseParam(System::GetCommandLine(), "WSDungeonTest"))
            return;
        Clock += DeltaTime;
        if (Clock < 1.0)
            return;
        Clock = 0;
        StageTime += 1.0;
        TArray<APlayerCharacter> Players = WSCoop::GetPlayers();
        if (Players.Num() == 0)
            return;
        APlayerCharacter Player = Players[0];
        ADungeonArea Area = FindArea();
        AManualSpawner Spawner = FindSpawner();
        if (Stage == 0)
        {
            if (StageTime < 15)
                return;
            WSAdmin::AdminTeleport(Player, FVector(-186009, -475371, -351500), Player.GetActorRotation());
            Next("teleported in");
        }
        else if (Stage == 1)
        {
            if (Area == nullptr || Spawner == nullptr || Area.PlayersInDungeon.Num() == 0)
            {
                if (StageTime > 60)
                    Fail("player never reached the Vault");
                return;
            }
            Report(Area, Spawner, "inside before the waves");
            Spawner.Activate();
            Next("waves started");
        }
        else if (Stage == 2)
        {
            int Killed = 0;
            TArray<ANPCBase> Npcs;
            GetAllActorsOfClass(Npcs);
            for (ANPCBase N : Npcs)
            {
                if (N == nullptr || !N.IsAlive() || !N.Class.GetName().ToString().Contains("Shudder"))
                    continue;
                if (N.GetActorLocation().Distance(Spawner.GetActorLocation()) > 20000)
                    continue;
                N.Kill();
                Killed++;
            }
            if (Killed > 0)
                WSCoop::Info(f"WDTEST run {Run}: killed {Killed} shudder(s), wave {Spawner.CurrentWaveIdx}");
            if (Area.IsActivated())
            {
                Report(Area, Spawner, f"run {Run} cleared");
                // Loot both chests (as the per-player loot records them).
                AWSCoopManager Manager = WSCoop::GetManager();
                for (AHercActor T : Spawner.ActorsToActivateOnCompletion)
                {
                    if (T != nullptr && T.GetName().ToString().Contains("Chest"))
                        Manager.MarkLooted(T.GetName().ToString(), WSCoop::PlayerKey(Player));
                }
                Report(Area, Spawner, f"run {Run} chests looted");
                Next("cleared");
            }
            else if (StageTime > 90)
                Fail(f"run {Run}: the dungeon never completed");
        }
        else if (Stage == 3)
        {
            if (StageTime < 4)
                return;
            WSAdmin::AdminTeleport(Player, FVector(-177000, -482200, 125750), Player.GetActorRotation());
            Next("teleported out");
        }
        else if (Stage == 4)
        {
            if (StageTime < 8)
                return;
            Report(Area, Spawner, f"after leaving (run {Run})");
            if (Run >= 2)
            {
                WSCoop::Info("WDTEST done");
                Stage = -1;
                return;
            }
            Run++;
            Stage = 0;
            StageTime = 10; // teleport back in after ~5 s
        }
    }

    private void Next(const FString& What)
    {
        WSCoop::Info(f"WDTEST stage {Stage} -> {Stage + 1}: {What}");
        Stage++;
        StageTime = 0;
    }

    private void Fail(const FString& Why)
    {
        WSCoop::Info(f"WDTEST FAIL {Why}");
        Stage = -1;
    }

    private ADungeonArea FindArea()
    {
        TArray<ADungeonArea> Areas;
        GetAllActorsOfClass(Areas);
        for (ADungeonArea A : Areas)
        {
            if (A.DungeonTag.ToString() == "Dungeon.TheVault")
                return A;
        }
        return nullptr;
    }

    private AManualSpawner FindSpawner()
    {
        TArray<AManualSpawner> Spawners;
        GetAllActorsOfClass(Spawners);
        for (AManualSpawner S : Spawners)
        {
            if (S.GetName().ToString().Contains("FC3497E223FAEED702_1143382434"))
                return S;
        }
        return nullptr;
    }

    private void Report(ADungeonArea Area, AManualSpawner Spawner, const FString& When)
    {
        AWSCoopManager Manager = WSCoop::GetManager();
        FString Targets;
        for (AHercActor T : Spawner.ActorsToActivateOnCompletion)
        {
            if (T == nullptr)
                continue;
            FString Short = T.Class.GetName().ToString();
            const FString Key = T.GetName().ToString();
            const int Looters = Manager != nullptr ? Manager.CountLooters(Key) : -1;
            Targets += f" [{Short} on={T.IsActivated()} looters={Looters}]";
        }
        ADungeonManager Dungeons = AGameManager::Get(ADungeonManager);
        const bool bDone = Dungeons != nullptr && Dungeons.IsCompleted(Area.DungeonTag);
        WSCoop::Info(f"WDTEST {When}: area on={Area.IsActivated()} completedState={bDone} spawner on={Spawner.IsActivated()} wave={Spawner.CurrentWaveIdx} targets:{Targets}");
    }
}
