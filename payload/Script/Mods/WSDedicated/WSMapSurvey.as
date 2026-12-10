// WitchspireDedicatedServer - developer tools that produce the static data for wsdsmaps.com.
//
// Server: admin command `mapsurvey <stepCm>` walks the host's viewpoint over the island so every part of the
// world streams in once, and logs each chest, satchel, gatherable and landmark:
//     [WSDS-CATALOG] <kind>|<actorName>|<x>|<y>|<z>|<className>|<displayName>
// Gatherables are logged as kind "gather" with the gatherable tracker's kind key as the display name (they load
// only within ~350-550 m of the viewpoint on a server, so keep the step at 300 m or less).
// World layers (0.0.62, see WSWorldLoot for the loot strings):
//     [WSDS-LOOTOF] <actorName>|<loot string>                  (every chest and satchel)
//     [WSDS-SPAWNER] <actorName>|<class>|<x>|<y>|<z>|<radius cm>|<cooldown s>|<entries>
//                    entries joined by ";": <creature class path>,<level min>,<level max>,<count>,<time>
//                    (time: "" = always, "day", "night", "h<from>-<to>")
//     [WSDS-PORTAL] <actorName>|<x>|<y>|<z>|<dungeon tag>                  (dungeon portals, always loaded)
//     [WSDS-DUNGEON] <tag>|<name>|<subtitle>|<recommended level>|<entrance x,y,z>|<description>
//     [WSDS-DUNGEONAREA] <tag>|<x>|<y>|<z>|<extent x,y,z>                   (the dungeon's area, for its chests)
// and at the end of the survey, for everything seen:
//     [WSDS-CREATURE] <class path>|<name>|<faction tag>|<attitude to players>|<loot string>
//     [WSDS-ITD] <item table path>|<entries>
//     [WSDS-ITEMDEF] <item tag>|<display name>|<icon path>
// Client: started with -WSExportMap=<dir>, a rendering game writes the world map texture to <dir>/worldmap.png
// and logs the map bounds:
//     [WSDS-MAPINFO] {"upperLeft":[x,y],"levelSize":[w,h],"texture":[W,H]}

UCLASS()
class UWSMapSurveySubsystem : UScriptWorldSubsystem
{
    private bool bRunning = false;
    private TArray<FVector> Points;
    private int PointIndex = 0;
    private float PointTime = 0;
    private float CheckTime = 0;
    private int LastCount = -1;
    private int StableChecks = 0;
    private TSet<FString> Seen;
    private int Found = 0;
    private ATeleportPreloadBeacon Beacon;

    // Export (client)
    private FString ExportDir;
    private float ExportDelay = -1;

    UFUNCTION(BlueprintOverride)
    void OnWorldBeginPlay()
    {
        ExportDir = WSDS::Param("WSExportMap", "");
    }

    // Wide survey (admin `mapsurvey wide <radiusCm> <stepCm>`): the viewpoint loads everything within RadiusCm in 3D
    // (its own streaming shape instead of the grids' loading ranges), walked over the whole map square at two heights
    // (islands, and the areas far below them) - also finds islands and caves far from any landmark.
    private float WideRadius = 0;

    void StartWide(float RadiusCm, float StepCm)
    {
        TArray<AWorldMap> Maps;
        GetAllActorsOfClass(Maps);
        if (Maps.Num() == 0)
        {
            WSAdmin::Result(false, "mapsurvey", "no world map actor");
            return;
        }
        LogPortals();
        for (const FStaticWorldMapElement& Element : Maps[0].StaticMapElements)
            LogCatalog("landmark", Element.UniqueId.ToString(), Element.ActorTransform.GetLocation(), "StaticMapElement", Element.Info.Generic.Name.ToString());
        WideRadius = Math::Clamp(RadiusCm, 50000.0, 500000.0);
        const float Step = Math::Clamp(StepCm, 50000.0, 600000.0);
        const FVector Min = FVector(Maps[0].UpperLeftBound.X, Maps[0].UpperLeftBound.Y, 0);
        const FVector Max = Min + FVector(Maps[0].LevelSize.X, Maps[0].LevelSize.Y, 0);
        TArray<float> Heights;
        Heights.Add(80000);    // islands
        Heights.Add(-300000);  // caves and dungeons far below
        Points.Empty();
        int Row = 0;
        for (const float Z : Heights)
        {
            for (float Y = Min.Y + Step * 0.5; Y < Max.Y; Y += Step)
            {
                TArray<FVector> RowPoints;
                for (float X = Min.X + Step * 0.5; X < Max.X; X += Step)
                    RowPoints.Add(FVector(X, Y, Z));
                for (int i = 0; i < RowPoints.Num(); i++)
                    Points.Add(RowPoints[Row % 2 == 1 ? RowPoints.Num() - 1 - i : i]);
                Row++;
            }
        }
        PointIndex = -1;
        bRunning = true;
        WSDS::Info(f"mapsurvey wide: {Points.Num()} points, loading radius {int(WideRadius)} cm, step {int(Step)} cm");
        NextPoint();
    }

    void Start(float InStepCm, const TArray<float>& Area)
    {
        WideRadius = 0;
        const float StepCm = Math::Clamp(InStepCm, 5000.0, 200000.0); // 0 or junk would never finish
        TArray<AWorldMap> Maps;
        GetAllActorsOfClass(Maps);
        if (Maps.Num() == 0)
        {
            WSAdmin::Result(false, "mapsurvey", "no world map actor");
            return;
        }
        AWorldMap Map = Maps[0];
        // Survey only where the landmarks are (plus a margin): the rest of the map square is sea.
        FVector Min = FVector(1e12, 1e12, 0);
        FVector Max = FVector(-1e12, -1e12, 0);
        for (const FStaticWorldMapElement& Element : Map.StaticMapElements)
        {
            const FVector L = Element.ActorTransform.GetLocation();
            Min = FVector(Math::Min(Min.X, L.X), Math::Min(Min.Y, L.Y), 0);
            Max = FVector(Math::Max(Max.X, L.X), Math::Max(Max.Y, L.Y), 0);
            LogCatalog("landmark", Element.UniqueId.ToString(), L, "StaticMapElement", Element.Info.Generic.Name.ToString());
        }
        LogPortals();
        const float Margin = 40000;
        Min -= FVector(Margin, Margin, 0);
        Max += FVector(Margin, Margin, 0);
        Min = FVector(Math::Max(Min.X, Map.UpperLeftBound.X), Math::Max(Min.Y, Map.UpperLeftBound.Y), 0);
        Max = FVector(Math::Min(Max.X, Map.UpperLeftBound.X + Map.LevelSize.X), Math::Min(Max.Y, Map.UpperLeftBound.Y + Map.LevelSize.Y), 0);
        if (Area.Num() == 4)
        {
            Min = FVector(Area[0], Area[1], 0);
            Max = FVector(Area[2], Area[3], 0);
        }
        // The islands float at very different heights (and portals lead to areas far below), and the world
        // streams in 3D: every point takes the height of the nearest landmark, and each landmark also gets a
        // small cluster of points at its own height.
        TArray<FVector> Landmarks;
        for (const FStaticWorldMapElement& Element : Map.StaticMapElements)
            Landmarks.Add(Element.ActorTransform.GetLocation());
        Points.Empty();
        int Row = 0;
        for (float Y = Min.Y; Y <= Max.Y; Y += StepCm)
        {
            // Serpentine: every other row runs backwards so the viewpoint never jumps across the island.
            TArray<FVector> RowPoints;
            for (float X = Min.X; X <= Max.X; X += StepCm)
            {
                float Best = 150000;
                float Z = 0;
                bool bNear = false;
                for (const FVector& L : Landmarks)
                {
                    const float D = float(FVector(X, Y, 0).Dist2D(L));
                    if (D < Best && L.Z > -100000)
                    {
                        Best = D;
                        Z = float(L.Z);
                        bNear = true;
                    }
                }
                if (bNear)
                    RowPoints.Add(FVector(X, Y, Z));
            }
            for (int i = 0; i < RowPoints.Num(); i++)
                Points.Add(RowPoints[Row % 2 == 1 ? RowPoints.Num() - 1 - i : i]);
            Row++;
        }
        for (const FVector& L : Landmarks)
        {
            if (Area.Num() == 4)
                break; // an explicit area is surveyed on its own
            // Underground areas (through portals) are not under any island point: survey more around them.
            const int R = L.Z < -100000 ? 3 : 1;
            for (int dx = -R; dx <= R; dx++)
            {
                for (int dy = -R; dy <= R; dy++)
                {
                    const FVector P = L + FVector(dx * StepCm, dy * StepCm, 0);
                    bool bClose = false;
                    for (const FVector& Q : Points)
                    {
                        if (Q.Distance(P) < StepCm * 0.5)
                        {
                            bClose = true;
                            break;
                        }
                    }
                    if (!bClose)
                        Points.Add(P);
                }
            }
        }
        PointIndex = -1;
        bRunning = true;
        WSDS::Info(f"mapsurvey: {Points.Num()} points, step {int(StepCm)} cm, area {int(Min.X)},{int(Min.Y)} .. {int(Max.X)},{int(Max.Y)}");
        NextPoint();
    }

    private void NextPoint()
    {
        PointIndex++;
        if (PointIndex >= Points.Num())
        {
            bRunning = false;
            if (Beacon != nullptr)
                Beacon.DestroyActor();
            Beacon = nullptr;
            UWSGatherTracker Tracker = UWSGatherTracker::Get();
            if (Tracker != nullptr)
            {
                for (const FString& Line : Tracker.KindTable())
                    Log(n"WSDS", f"[WSDS-GATHERKIND] {Line}");
            }
            LogWorldTables();
            WSAdmin::Result(true, "mapsurvey", f"{Found} actors, {GatherFound} gatherables");
            return;
        }
        // The world streams in 3D: stand at the height of gatherables already seen around this spot (trees load
        // from ~400 m away, so the ground height is usually known), else the nearest landmark's.
        if (WideRadius <= 0)
            Points[PointIndex] = AtGroundHeight(Points[PointIndex]);
        // A headless host's own viewpoint does not stream the world; the game's teleport preload beacon does.
        if (Beacon == nullptr)
            Beacon = Cast<ATeleportPreloadBeacon>(SpawnActor(ATeleportPreloadBeacon, Points[PointIndex], FRotator::ZeroRotator));
        else
            Beacon.SetActorLocation(Points[PointIndex]);
        if (Beacon != nullptr && WideRadius > 0 && Beacon.StreamingSourceComp.Shapes.Num() != 1)
        {
            FStreamingSourceShape Shape;
            Shape.bUseGridLoadingRange = false;
            Shape.Radius = WideRadius;
            Beacon.StreamingSourceComp.Shapes.Empty();
            Beacon.StreamingSourceComp.Shapes.Add(Shape);
        }
        PointTime = 0;
        CheckTime = 0;
        LastCount = -1;
        StableChecks = 0;
        if (PointIndex % 25 == 0)
            WSDS::Info(f"mapsurvey: point {PointIndex}/{Points.Num()}, {Found} actors so far, beacon={Beacon != nullptr} at {Beacon != nullptr ? Beacon.GetActorLocation() : FVector::ZeroVector} streaming={Beacon != nullptr && Beacon.StreamingSourceComp.IsStreamingSourceEnabled()}");
    }

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        // Export starts once this (client) world has a player character, then waits a little for streaming.
        if (!bExportChecked)
        {
            bExportChecked = true;
            ExportDir = WSDS::Param("WSExportMap", "");
            ClientSurveyStep = float(WSDS::IntParam("WSSurvey", 0));
        }
        // Client-side survey (-WSSurvey=<stepCm>): a game client streams the world around any streaming source,
        // a headless server only around players.
        if (ClientSurveyStep > 0 && !System::IsServer() && !bRunning && PointIndex == 0 && Points.Num() == 0)
        {
            ClientSurveyWait += DeltaTime;
            if (Gameplay::GetPlayerPawn(0) != nullptr && ClientSurveyWait > 15.0)
            {
                TArray<float> NoArea;
                Start(ClientSurveyStep, NoArea);
            }
        }
        if (!ExportDir.IsEmpty() && !System::IsServer() && ExportDelay < 0 && ExportAttempts == 0 && Tiles.Num() == 0)
        {
            ExportWait += DeltaTime;
            if (Gameplay::GetPlayerPawn(0) != nullptr)
                ExportDelay = 10.0;
            else if (ExportWait > 10.0)
            {
                ExportWait = 0;
                Log(n"WSDS", f"[WSDS-EXPORT] waiting for a player character in {GetWorld().GetName()}");
            }
        }
        if (ExportDelay > 0)
        {
            ExportDelay -= DeltaTime;
            if (ExportDelay <= 0)
                ExportMap();
        }
        if (ExportAfterLoad > 0)
        {
            ExportAfterLoad -= DeltaTime;
            if (ExportAfterLoad <= 0)
                ExportTiles();
        }
        if (!bRunning)
            return;
        PointTime += DeltaTime;
        CheckTime += DeltaTime;
        if (CheckTime < 0.5)
            return;
        CheckTime = 0;
        const int Count = Collect();
        StableChecks = (Count == LastCount) ? StableChecks + 1 : 0;
        LastCount = Count;
        // Move on once the game reports this spot fully loaded and the loaded set has settled (max 25 s).
        const bool bReady = PointTime >= 1.0 && Loading::CheckPartition(this, Points[PointIndex]);
        if ((bReady && StableChecks >= 2) || PointTime >= (WideRadius > 0 ? 120.0 : 25.0))
        {
            Log(n"WSDS", f"[WSDS-SURVEYPT] {PointIndex} loaded={Count} maxDist={int(MaxDist)} t={PointTime:.1} gather={GatherFound}");
            NextPoint();
        }
    }

    // Logs every not-yet-seen chest / satchel currently loaded; returns how many are loaded.
    private float MaxDist = 0;

    private int Collect()
    {
        int Loaded = 0;
        MaxDist = 0;
        TArray<AWorldChestActor> Chests;
        GetAllActorsOfClass(Chests);
        for (AWorldChestActor A : Chests)
        {
            Loaded++;
            Note("chest", A);
        }
        TArray<AWorldLootChestActor> LootChests;
        GetAllActorsOfClass(LootChests);
        for (AWorldLootChestActor A : LootChests)
        {
            Loaded++;
            Note("chest", A);
        }
        TArray<AHarvestableActor> Harvestables;
        GetAllActorsOfClass(Harvestables);
        for (AHarvestableActor A : Harvestables)
        {
            Loaded++;
            if (A.Class.GetName().ToString().Contains("Satchel"))
                Note("satchel", A);
            NoteGather(A, A.LootComponent);
        }
        TArray<AResourceNode> Resources;
        GetAllActorsOfClass(Resources);
        for (AResourceNode A : Resources)
        {
            Loaded++;
            NoteGather(A, A.LootComponent);
        }
        Loaded += CollectSpawners();
        CollectPlacedItems();
        return Loaded;
    }

    // Items that are in the world without a loot string (for the wiki's "can you get it" check): pickups placed in
    // the level, vendors' stock and chests that start filled.
    //     [WSDS-PICKUP] <actorName>|<x>|<y>|<z>|<item tag>|<amount>
    //     [WSDS-VENDOR] <actorName>|<x>|<y>|<z>|<item tag>~<cost>~<amount>,...
    //     [WSDS-CHESTINV] <actorName>|<item tag>~<amount>,...
    //     [WSDS-BREAKABLE] <actorName>|<x>|<y>|<z>|<class>|<loot string>   (crates, pots and barrels that drop loot)
    private TSet<FString> SeenPlaced;

    private FString JoinParts(const TArray<FString>& Parts) const
    {
        FString Out;
        for (int i = 0; i < Parts.Num(); i++)
            Out += (i > 0 ? "," : "") + Parts[i];
        return Out;
    }

    private void CollectPlacedItems()
    {
        TArray<AItemPickup> Pickups;
        GetAllActorsOfClass(Pickups);
        for (AItemPickup P : Pickups)
        {
            const FString ActorName = P.GetName().ToString();
            if (SeenPlaced.Contains(ActorName))
                continue;
            FString Tag = P.ItemTag.ToString();
            int Amount = 1;
            if (P.ItemStack != nullptr)
            {
                Tag = P.ItemStack.GetItemTag().ToString();
                Amount = P.ItemStack.GetStackSize();
            }
            if (Tag.IsEmpty() || Tag == "None")
                continue;
            SeenPlaced.Add(ActorName);
            const FVector L = P.GetActorLocation();
            Log(n"WSDS", f"[WSDS-PICKUP] {ActorName}|{int(L.X)}|{int(L.Y)}|{int(L.Z)}|{Tag}|{Amount}");
        }
        TArray<ANPCVendor> Vendors;
        GetAllActorsOfClass(Vendors);
        for (ANPCVendor V : Vendors)
        {
            const FString ActorName = V.GetName().ToString();
            if (SeenPlaced.Contains(ActorName))
                continue;
            SeenPlaced.Add(ActorName);
            TArray<FString> Parts;
            for (const FVendorItemDescriptor& D : V.VendorItems)
            {
                if (D.Item != nullptr)
                    Parts.Add(f"{D.Item.ItemTag.ToString()}~{D.Cost}~{D.Ammount}");
            }
            const FVector L = V.GetActorLocation();
            Log(n"WSDS", f"[WSDS-VENDOR] {ActorName}|{int(L.X)}|{int(L.Y)}|{int(L.Z)}|{JoinParts(Parts)}");
        }
        TArray<ADestructableContainer> Breakables;
        GetAllActorsOfClass(Breakables);
        for (ADestructableContainer B : Breakables)
        {
            const FString ActorName = B.GetName().ToString();
            if (SeenPlaced.Contains(ActorName))
                continue;
            SeenPlaced.Add(ActorName);
            const FString Loot = WSWorldLoot::EncodeLoot(B.LootComponent);
            if (!Loot.IsEmpty())
                WSWorldLoot::TablesOf(Loot, SeenTables);
            const FVector L = B.GetActorLocation();
            Log(n"WSDS", f"[WSDS-BREAKABLE] {ActorName}|{int(L.X)}|{int(L.Y)}|{int(L.Z)}|{B.Class.GetName().ToString()}|{Loot}");
        }
        TArray<AWorldChestActor> Chests;
        GetAllActorsOfClass(Chests);
        for (AWorldChestActor C : Chests)
        {
            const FString Key = "inv:" + C.GetName().ToString();
            if (SeenPlaced.Contains(Key))
                continue;
            UInventoryComponent Inv = UInventoryComponent::Get(C);
            if (Inv == nullptr)
                continue;
            TArray<FString> Parts;
            for (int Slot = 0; Slot < Inv.GetCapacity(); Slot++)
            {
                UItemStack S = Inv.GetItemStackAtSlot(Slot);
                if (S != nullptr)
                    Parts.Add(f"{S.GetItemTag().ToString()}~{S.GetStackSize()}");
            }
            if (Parts.Num() == 0)
                continue;
            SeenPlaced.Add(Key);
            Log(n"WSDS", f"[WSDS-CHESTINV] {C.GetName().ToString()}|{JoinParts(Parts)}");
        }
    }

    private void Note(const FString& Kind, AActor A)
    {
        if (Points.IsValidIndex(PointIndex))
            MaxDist = Math::Max(MaxDist, float(A.GetActorLocation().Dist2D(Points[PointIndex])));
        const FString ActorName = A.GetName().ToString();
        if (Seen.Contains(ActorName))
            return;
        Seen.Add(ActorName);
        Found++;
        FString ClassName = A.Class.GetName().ToString();
        LogCatalog(Kind, ActorName, A.GetActorLocation(), ClassName, ClassName.Replace("BP_", "").Replace("_C", ""));
        const FString Loot = WSWorldLoot::EncodeLoot(ULootComponent::Get(A));
        if (!Loot.IsEmpty())
        {
            Log(n"WSDS", f"[WSDS-LOOTOF] {ActorName}|{Loot}");
            WSWorldLoot::TablesOf(Loot, SeenTables);
        }
    }

    // ---- world layers: creatures, dungeons, loot tables ----
    private TSet<FString> SeenSpawners;
    private TArray<UClass> Creatures;
    private TArray<FString> SeenTables;
    private TSet<FString> SeenAreas;
    int SpawnersFromSettings = 0;
    int PlacedCreatures = 0;

    private FString TimeOf(USpawnerCondition C) const
    {
        USpawnerCondition_TimeOfDay T = Cast<USpawnerCondition_TimeOfDay>(C);
        if (T == nullptr)
            return "";
        if (T.Condition == ETimeOfDayCondition::IsDay)
            return "day";
        if (T.Condition == ETimeOfDayCondition::IsNight)
            return "night";
        return f"h{T.HourRange.LowerBound.Value:.0}-{T.HourRange.UpperBound.Value:.0}";
    }

    private void NoteCreature(UClass CreatureClass)
    {
        if (CreatureClass != nullptr && !Creatures.Contains(CreatureClass))
            Creatures.Add(CreatureClass);
    }

    private int CollectSpawners()
    {
        int Loaded = 0;
        TArray<AManualSpawner> Manual;
        GetAllActorsOfClass(Manual);
        for (AManualSpawner S : Manual)
        {
            Loaded++;
            const FString ActorName = S.GetName().ToString();
            if (SeenSpawners.Contains(ActorName))
                continue;
            SeenSpawners.Add(ActorName);
            TArray<FString> Entries;
            float Radius = 0;
            TArray<FManualSpawnerEntry> All = S.SpawnerEntries;
            for (const FSpawnerEntryArray& Wave : S.Waves)
                All.Append(Wave.SpawnerEntries);
            for (const FManualSpawnerEntry& E : All)
            {
                UClass C = E.Class.Get();
                if (C == nullptr)
                    continue;
                NoteCreature(C);
                Radius = Math::Max(Radius, float(E.Transform.Location.Size2D()));
                FString Time = "";
                for (USpawnerCondition Cond : E.SpawningConditions)
                {
                    if (Time.IsEmpty())
                        Time = TimeOf(Cond);
                }
                Entries.Add(f"{C.GetPathName()},{E.Level.LowerBound.Value},{E.Level.UpperBound.Value},1,{Time}");
            }
            if (Entries.Num() == 0)
                continue;
            const FString Joined = WSWorldLoot::Join(Entries, ";");
            const FVector L = S.GetActorLocation();
            const float Cooldown = S.bUsesCooldown ? S.GetCooldownDuration() : 0;
            Log(n"WSDS", f"[WSDS-SPAWNER] {ActorName}|{S.Class.GetName()}|{int(L.X)}|{int(L.Y)}|{int(L.Z)}|{int(Radius)}|{int(Cooldown)}|{Joined}");
        }
        TArray<ARandomSpawner> Random;
        GetAllActorsOfClass(Random);
        for (ARandomSpawner S : Random)
        {
            Loaded++;
            const FString ActorName = S.GetName().ToString();
            if (SeenSpawners.Contains(ActorName))
                continue;
            SeenSpawners.Add(ActorName);
            const FSpawnerSettings Settings = S.GetSpawnerSettings();
            FString GlobalTime = "";
            for (USpawnerCondition Cond : Settings.GlobalSpawnerConditions)
            {
                if (GlobalTime.IsEmpty())
                    GlobalTime = TimeOf(Cond);
            }
            const int Offset = S.GetLevelOffset();
            TArray<FString> Entries;
            // The resolved budget can be empty until a player comes near: then use the spawner's own entries
            // (count = the entry's budget, 0 when it spawns by density).
            TMap<TSubclassOf<AActor>, int> Budgets = S.GetResolvedEntryBudget();
            bool bFromSettings = false;
            if (Budgets.Num() == 0)
            {
                for (auto Pair : Settings.Entries)
                {
                    const int Upper = Pair.Value.SpawnBudgetMethod == ESpawnBudgetMethod::Absolute ? Pair.Value.SpawnBudget.UpperBound.Value : 0;
                    Budgets.Add(Pair.Key, Math::Max(0, Upper));
                }
                bFromSettings = Budgets.Num() > 0;
            }
            for (auto Budget : Budgets)
            {
                UClass C = Budget.Key.Get();
                if (C == nullptr)
                    continue;
                NoteCreature(C);
                FSpawnerEntry Entry;
                FString Time = GlobalTime;
                int LvMin = 1;
                int LvMax = 1;
                if (Settings.Entries.Find(Budget.Key, Entry))
                {
                    LvMin = Entry.Level.LowerBound.Value + Offset;
                    LvMax = Entry.Level.UpperBound.Value + Offset;
                    for (USpawnerCondition Cond : Entry.EntryConditions)
                    {
                        const FString Own = TimeOf(Cond);
                        if (!Own.IsEmpty())
                            Time = Own;
                    }
                }
                Entries.Add(f"{C.GetPathName()},{LvMin},{LvMax},{Budget.Value},{Time}");
            }
            if (Entries.Num() == 0)
            {
                Log(n"WSDS", f"[WSDS-SPAWNSKIP] {ActorName}|{S.Class.GetName()}|{int(S.GetActorLocation().X)}|{int(S.GetActorLocation().Y)}|{int(S.GetActorLocation().Z)}|no entries");
                continue;
            }
            if (bFromSettings)
                SpawnersFromSettings++;
            // The spawn area is the spline outline: its centre and how far it reaches.
            FVector Center = S.GetActorLocation();
            float Radius = 0;
            USplineComponent Spline = USplineComponent::Get(S);
            if (Spline != nullptr && Spline.GetNumberOfSplinePoints() > 0)
            {
                FVector Sum = FVector::ZeroVector;
                const int N = Spline.GetNumberOfSplinePoints();
                for (int i = 0; i < N; i++)
                    Sum += Spline.GetLocationAtSplinePoint(i, ESplineCoordinateSpace::World);
                Center = Sum / float(N);
                for (int i = 0; i < N; i++)
                    Radius = Math::Max(Radius, float(Spline.GetLocationAtSplinePoint(i, ESplineCoordinateSpace::World).Dist2D(Center)));
            }
            const FString Joined = WSWorldLoot::Join(Entries, ";");
            Log(n"WSDS", f"[WSDS-SPAWNER] {ActorName}|{S.Class.GetName()}|{int(Center.X)}|{int(Center.Y)}|{int(Center.Z)}|{int(Radius)}|{int(S.GetCooldownDuration())}|{Joined}");
        }
        // Creatures placed in the level by hand (not by a spawner): one "spawner" each.
        TArray<ANPCBase> Npcs;
        GetAllActorsOfClass(Npcs);
        for (ANPCBase N : Npcs)
        {
            const FString ActorName = N.GetName().ToString();
            if (!ActorName.Contains("_UAID_") || SeenSpawners.Contains(ActorName))
                continue;
            SeenSpawners.Add(ActorName);
            NoteCreature(N.Class);
            const int Level = N.AbilityComp != nullptr ? N.AbilityComp.Level : 1;
            const FVector L = N.GetActorLocation();
            PlacedCreatures++;
            Log(n"WSDS", f"[WSDS-SPAWNER] {ActorName}|Placed|{int(L.X)}|{int(L.Y)}|{int(L.Z)}|0|0|{N.Class.GetPathName()},{Level},{Level},1,");
        }
        TArray<ADungeonArea> Areas;
        GetAllActorsOfClass(Areas);
        for (ADungeonArea A : Areas)
        {
            const FString Key = A.GetName().ToString();
            if (SeenAreas.Contains(Key) || !A.DungeonTag.IsValid())
                continue;
            SeenAreas.Add(Key);
            FVector Origin;
            FVector Extent;
            A.GetActorBounds(true, Origin, Extent, false);
            Log(n"WSDS", f"[WSDS-DUNGEONAREA] {A.DungeonTag.ToString()}|{int(Origin.X)}|{int(Origin.Y)}|{int(Origin.Z)}|{int(Extent.X)},{int(Extent.Y)},{int(Extent.Z)}");
        }
        return Loaded;
    }

    void LogPortals()
    {
        TArray<ADungeonPortal> Portals;
        GetAllActorsOfClass(Portals);
        for (ADungeonPortal P : Portals)
        {
            const FVector L = P.GetActorLocation();
            Log(n"WSDS", f"[WSDS-PORTAL] {P.GetName()}|{int(L.X)}|{int(L.Y)}|{int(L.Z)}|{P.DungeonTag.ToString()}");
        }
        UDungeonDataAsset Dungeons = WSWorldLoot::DungeonData();
        if (Dungeons == nullptr)
            return;
        for (auto Pair : Dungeons.DungeonDefinitions)
        {
            const FDungeonDefinition& D = Pair.Value;
            const FString Desc = D.Description.ToString().Replace("|", "/").Replace("\r", " ").Replace("\n", " ");
            const FString DName = D.DungeonName.ToString().Replace("|", "/");
            const FString DSub = D.DungeonSubtitle.ToString().Replace("|", "/");
            const FVector E = D.EntranceLocation;
            Log(n"WSDS", f"[WSDS-DUNGEON] {Pair.Key.ToString()}|{DName}|{DSub}|{D.RecommendedLevel}|{int(E.X)},{int(E.Y)},{int(E.Z)}|{Desc}");
        }
    }

    // The creature, item table and item lines for everything seen so far.
    void LogWorldTables()
    {
        TArray<FString> Items;
        const FGameplayTag PlayerFaction = WSWorldLoot::PlayerFaction();
        for (UClass C : Creatures)
        {
            ANPCBase Npc = WSWorldLoot::CreatureDefaults(C);
            if (Npc == nullptr)
                continue;
            const FString Loot = WSWorldLoot::EncodeLoot(Npc.LootComp);
            WSWorldLoot::TablesOf(Loot, SeenTables);
            FGameplayTag Faction;
            FString Attitude = "";
            if (Npc.FactionComp != nullptr)
            {
                Faction = Npc.FactionComp.GetFaction();
                Attitude = f"{UFactionSubsystem::GetAttitudeTowards(Faction, PlayerFaction)}/{UFactionSubsystem::GetFactionInfo(Faction).DefaultAttitude}";
            }
            const FString CName = Npc.CharacterDisplayName.ToString().Replace("|", "/");
            Log(n"WSDS", f"[WSDS-CREATURE] {C.GetPathName()}|{CName}|{Faction.ToString()}|{Attitude}|{Loot}");
            CollectItems(Loot, Items);
        }
        for (const FString& Path : SeenTables)
        {
            UItemTableDefinition Table = WSWorldLoot::LoadTable(Path);
            if (Table == nullptr)
                continue;
            const FString Entries = WSWorldLoot::EncodeEntries(Table.Items);
            Log(n"WSDS", f"[WSDS-ITD] {Path}|{Entries}");
            CollectItems(Entries, Items);
        }
        for (const FString& Tag : Items)
        {
            const UItemDefinition Item = UItemSubsystem::GetItemDefinition(FGameplayTag::RequestGameplayTag(FName(Tag)));
            if (Item == nullptr)
                continue;
            const FString IName = Item.DisplayName.ToString().Replace("|", "/");
            Log(n"WSDS", f"[WSDS-ITEMDEF] {Tag}|{IName}|{Item.Icon.Image.ToString()}");
        }
        WSDS::Info(f"world tables: {Creatures.Num()} creatures, {SeenTables.Num()} item tables, {Items.Num()} items; {SpawnersFromSettings} area spawners from their settings, {PlacedCreatures} placed creatures");
    }

    private void CollectItems(const FString& Loot, TArray<FString>& Items)
    {
        TArray<FString> Parts;
        Loot.ParseIntoArray(Parts, "^", true);
        for (const FString& P : Parts)
        {
            TArray<FString> F;
            P.ParseIntoArray(F, "~", false);
            if (F.Num() >= 2 && F[0] == "i" && !F[1].StartsWith("@") && !Items.Contains(F[1]))
                Items.Add(F[1]);
        }
    }

    // Admin `worldscan`: log what is loaded right now (no walking), then the tables.
    void ScanHere()
    {
        LogPortals();
        Collect();
        LogWorldTables();
    }

    private TSet<FString> SeenGather;
    int GatherFound = 0;

    // Height of the gatherables seen, per 100 m cell (2D), for placing the next survey points.
    private TMap<int64, float> CellHeight;
    const float HeightCell = 10000;

    private int64 CellOf(float X, float Y) const
    {
        const int64 IX = int64(Math::FloorToInt(X / HeightCell)) + 100000;
        const int64 IY = int64(Math::FloorToInt(Y / HeightCell)) + 100000;
        return IX * 1000000 + IY;
    }

    private FVector AtGroundHeight(FVector P) const
    {
        if (P.Z < -100000)
            return P; // underground clusters keep their landmark's height
        float Best = -1;
        float Z = 0;
        for (int dx = -2; dx <= 2; dx++)
        {
            for (int dy = -2; dy <= 2; dy++)
            {
                float H = 0;
                if (!CellHeight.Find(CellOf(float(P.X) + dx * HeightCell, float(P.Y) + dy * HeightCell), H))
                    continue;
                const float D = float(dx * dx + dy * dy);
                if (Best < 0 || D < Best)
                {
                    Best = D;
                    Z = H;
                }
            }
        }
        return Best < 0 ? P : FVector(P.X, P.Y, Z + 500);
    }

    private void NoteGather(AActor A, ULootComponent Loot)
    {
        const FString ActorName = A.GetName().ToString();
        if (SeenGather.Contains(ActorName))
            return;
        SeenGather.Add(ActorName);
        GatherFound++;
        const FVector L = A.GetActorLocation();
        if (L.Z > -100000)
            CellHeight.Add(CellOf(float(L.X), float(L.Y)), float(L.Z));
        UWSGatherTracker Tracker = UWSGatherTracker::Get();
        const FString Key = Tracker != nullptr ? Tracker.KindKeyFor(A.Class, Loot) : "";
        LogCatalog("gather", ActorName, A.GetActorLocation(), A.Class.GetName().ToString(), Key);
    }

    private void LogCatalog(const FString& Kind, const FString& Id, FVector L, const FString& ClassName, const FString& DisplayName)
    {
        const FString Shown = DisplayName.Replace("|", "/");
        Log(n"WSDS", f"[WSDS-CATALOG] {Kind}|{Id}|{int(L.X)}|{int(L.Y)}|{int(L.Z)}|{ClassName}|{Shown}");
    }

    // ---- client: export the map image ----
    // The in-game map is an 8x8 grid of tiles (WBP_WorldMap.SplitMapTextures, index = column + row * 8) cut
    // from one 8192x8192 image; each tile is exported as tile_NN.png and stitched together offline.
    private TArray<TSoftObjectPtr<UTexture2D>> Tiles;
    private int TilesLoaded = 0;
    private int ExportAttempts = 0;
    private bool bExportChecked = false;
    private float ClientSurveyStep = 0;
    private float ClientSurveyWait = 0;
    private float ExportWait = 0;
    private float ExportAfterLoad = -1;

    private void ExportMap()
    {
        APlayerCharacter Player = Cast<APlayerCharacter>(Gameplay::GetPlayerPawn(0));
        UWorldMapWidget MapWidget;
        int Specs = 0;
        int Toggles = 0;
        if (Player != nullptr && Player.AbilityComp != nullptr)
        {
            for (auto Spec : Player.AbilityComp.ActivatableAbilities.Items)
            {
                Specs++;
                UMapToggleAbility Toggle = Cast<UMapToggleAbility>(Spec.Ability);
                if (Toggle == nullptr)
                    continue;
                Toggles++;
                if (Toggle.WorldMapWidgetClass.Get() != nullptr)
                    MapWidget = Cast<UWorldMapWidget>(Toggle.WorldMapWidgetClass.DefaultObject);
            }
        }
        if (MapWidget == nullptr || MapWidget.SplitMapTextures.Num() == 0)
        {
            ExportAttempts++;
            Log(n"WSDS", f"[WSDS-EXPORT] attempt {ExportAttempts}: player={Player != nullptr} specs={Specs} toggles={Toggles} widget={MapWidget != nullptr}");
            if (ExportAttempts < 12)
                ExportDelay = 5.0;
            else
                Log(n"WSDS", "[WSDS-MAPINFO] {\"error\":\"map widget tiles not found\"}");
            return;
        }
        Tiles = MapWidget.SplitMapTextures;
        TilesLoaded = 0;
        for (TSoftObjectPtr<UTexture2D> Tile : Tiles)
            Tile.LoadAsync(FOnSoftObjectLoaded(this, n"OnTileLoaded"));
    }

    // Loaded tiles are held here (strong references) until they are exported.
    UPROPERTY()
    private TArray<UTexture2D> LoadedTiles;
    private TArray<FString> LoadedPaths;

    UFUNCTION()
    private void OnTileLoaded(UObject Loaded)
    {
        TilesLoaded++;
        UTexture2D Texture = Cast<UTexture2D>(Loaded);
        if (Texture != nullptr)
        {
            LoadedTiles.Add(Texture);
            LoadedPaths.Add(Texture.GetPathName());
        }
        if (TilesLoaded == Tiles.Num())
            ExportAfterLoad = 15.0; // give mip streaming time to bring in full resolution
    }

    private void ExportTiles()
    {
        int W = 0;
        int H = 0;
        int Exported = 0;
        for (int i = 0; i < Tiles.Num(); i++)
        {
            const int TileIndex = LoadedPaths.FindIndex(Tiles[i].ToString());
            if (TileIndex < 0)
            {
                Log(n"WSDS", f"[WSDS-EXPORT] tile {i} not loaded: {Tiles[i].ToString()}");
                continue;
            }
            UTexture2D Texture = LoadedTiles[TileIndex];
            Exported++;
            W = Texture.Blueprint_GetSizeX();
            H = Texture.Blueprint_GetSizeY();
            UTextureRenderTarget2D Target = Rendering::CreateRenderTarget2D(W, H, ETextureRenderTargetFormat::RTF_RGBA8_SRGB);
            UCanvas Canvas;
            FVector2D Size;
            FDrawToRenderTargetContext Context;
            Rendering::BeginDrawCanvasToRenderTarget(Target, Canvas, Size, Context);
            Canvas.DrawTexture(Texture, FVector2D(0, 0), Size, FVector2D(0, 0), FVector2D(1, 1), FLinearColor::White, EBlendMode::BLEND_Opaque);
            Rendering::EndDrawCanvasToRenderTarget(Context);
            const FString Index = i < 10 ? f"0{i}" : f"{i}";
            Rendering::ExportRenderTarget(Target, ExportDir, f"tile_{Index}.png");
        }
        TArray<AWorldMap> Maps;
        GetAllActorsOfClass(Maps);
        FString Bounds = "\"upperLeft\":null,\"levelSize\":null";
        if (Maps.Num() > 0)
            Bounds = f"\"upperLeft\":[{int(Maps[0].UpperLeftBound.X)},{int(Maps[0].UpperLeftBound.Y)}],\"levelSize\":[{int(Maps[0].LevelSize.X)},{int(Maps[0].LevelSize.Y)}]";
        const int Grid = int(Math::Sqrt(Tiles.Num()));
        Log(n"WSDS", f"[WSDS-MAPINFO] {{{Bounds},\"tiles\":{Tiles.Num()},\"grid\":{Grid},\"tile\":[{W},{H}]}}");
    }
};

// Client started with -WSExportItems=<dir>: writes every item's icon to <dir>/<item tag>.png (128 px, transparent
// background) for wsdsmaps.com's loot lists, then logs [WSDS-ICONS] <count>. Works in the main menu.
UCLASS()
class UWSItemIconExport : UScriptWorldSubsystem
{
    private FString Dir;
    private bool bChecked = false;
    private float Wait = 0;
    private bool bStarted = false;
    private float ExportIn = -1;
    private int Pending = 0;
    private TArray<FGameplayTag> Tags;
    private TArray<FString> Paths;
    private TArray<FColor> Tints;

    UPROPERTY()
    private TArray<UObject> Loaded;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (!bChecked)
        {
            bChecked = true;
            Dir = WSDS::Param("WSExportItems", "");
        }
        if (Dir.IsEmpty() || System::IsDedicatedServer())
            return;
        if (!bStarted)
        {
            Wait += DeltaTime;
            UItemSubsystem Items = UItemSubsystem::Get();
            if (Wait < 8.0 || Items == nullptr || !Items.IsDoneLoading())
                return;
            bStarted = true;
            for (auto Pair : Items.Items)
            {
                if (Pair.Value == nullptr)
                    continue;
                // Familiars show their portrait (the "Normal" icon override), as in the game's familiar UI.
                FHercImage Icon = Pair.Value.Icon;
                const UItemFragment_Familiar Fam = Pair.Value.GetFragment(UItemFragment_Familiar);
                FHercImage Portrait;
                if (Fam != nullptr && Fam.DefaultIconOverrides.Find(EFamiliarVisualVariant::Normal, Portrait) && !Portrait.Image.IsNull())
                    Icon = Portrait;
                if (Icon.Image.IsNull())
                    continue;
                Tags.Add(Pair.Key);
                Paths.Add(Icon.Image.ToString());
                Tints.Add(Icon.TintColor);
                Pending++;
                Icon.Image.LoadAsync(FOnSoftObjectLoaded(this, n"OnIconLoaded"));
            }
            Log(n"WSDS", f"[WSDS-ICONS] loading {Pending} item icons");
            return;
        }
        if (ExportIn > 0)
        {
            ExportIn -= DeltaTime;
            if (ExportIn <= 0)
                Export();
        }
    }

    UFUNCTION()
    private void OnIconLoaded(UObject Asset)
    {
        if (Asset != nullptr)
            Loaded.Add(Asset);
        Pending--;
        if (Pending <= 0)
            ExportIn = 12.0; // full-resolution mips stream in
    }

    private void Export()
    {
        int Done = 0;
        for (int i = 0; i < Tags.Num(); i++)
        {
            UTexture2D Texture = nullptr;
            UMaterialInterface Material = nullptr;
            UObject Asset = nullptr;
            for (UObject O : Loaded)
            {
                if (O != nullptr && O.GetPathName() == Paths[i])
                {
                    Asset = O;
                    Texture = Cast<UTexture2D>(O);
                    Material = Cast<UMaterialInterface>(O);
                    break;
                }
            }
            if (Texture == nullptr && Material == nullptr)
            {
                FString What = "not loaded";
                if (Asset != nullptr)
                    What = Asset.Class.GetName().ToString();
                Log(n"WSDS", f"[WSDS-ICONS] skipped {Tags[i].ToString()}: {Paths[i]} ({What})");
                continue;
            }
            UTextureRenderTarget2D Target = Rendering::CreateRenderTarget2D(128, 128, ETextureRenderTargetFormat::RTF_RGBA8_SRGB, FLinearColor(0, 0, 0, 0));
            Rendering::ClearRenderTarget2D(Target, FLinearColor(0, 0, 0, 0));
            UCanvas Canvas;
            FVector2D Size;
            FDrawToRenderTargetContext Context;
            Rendering::BeginDrawCanvasToRenderTarget(Target, Canvas, Size, Context);
            const FLinearColor Tint = FLinearColor(Tints[i].R / 255.0, Tints[i].G / 255.0, Tints[i].B / 255.0, Tints[i].A / 255.0);
            if (Texture != nullptr)
                Canvas.DrawTexture(Texture, FVector2D(0, 0), Size, FVector2D(0, 0), FVector2D(1, 1), Tint, EBlendMode::BLEND_Translucent);
            else
                Canvas.DrawMaterial(Material, FVector2D(0, 0), Size, FVector2D(0, 0), FVector2D(1, 1), 0, FVector2D(0.5, 0.5));
            Rendering::EndDrawCanvasToRenderTarget(Context);
            Rendering::ExportRenderTarget(Target, Dir, f"{Tags[i].ToString()}.png");
            Done++;
        }
        Log(n"WSDS", f"[WSDS-ICONS] {Done} of {Tags.Num()} item icons written to {Dir}");
    }
};
