// WitchspireCoopMod - map layers: chests, satchels, enemies, wild familiars and dungeon portals on the world map.
//
// Buttons on the right of the world map turn each layer on or off (saved per player). Hovering an icon shows what
// it can give: every item with its picture and drop chance, and the chance with this player's Luck (the game's
// Luck attribute multiplies drop chances). Enemies and wild familiars show what spawns there (level range, how
// many, day/night) and each creature's drops; a dungeon portal shows the dungeon's name, recommended level, the
// creatures inside and the loot in its chests. Chests and satchels this player already took are dimmed (or hidden).
//
// Clicking a chest, satchel, enemy, familiar, portal or hearth icon pins it: it shows on the compass at any
// distance with its name and distance until clicked again (chests and satchels unpin themselves once taken).
// Clicking a hearth while standing in a hearth still travels there, as in the base game.
//
// Where everything is comes from the server (WSWorldData: a survey of the whole map published on wsdsmaps.com,
// downloaded by WSDS); what it drops is read from the game's own loot tables on this machine. Dungeon portals come
// from the game itself, so they show on any server. Server setting Coop.WorldLayers.

class UWSWorldLayersSave : USaveGame
{
    UPROPERTY()
    TArray<FString> On;

    // "id|kind|label|x|y|z"
    UPROPERTY()
    TArray<FString> Pins;
};

struct FWSWorldPoint
{
    FString Kind;       // chest, satchel, enemy, creature, portal
    FString Id;
    FVector Location;
    FString Title;
    FString Loot;       // chests and satchels
    FString Spawns;     // enemies and creatures: "class path,lv min,lv max,count,time" joined by ";"
    float Radius = 0;
    int Cooldown = 0;
    FString Dungeon;    // dungeon tag of a point inside a dungeon (shown on the dungeon's portal, not on its own)
    FName ElementId;
}

struct FWSWorldPin
{
    FString Id;
    FString Kind;
    FString Label;
    FVector Location;
    UCompassIconWidget Icon;
}

struct FWSCreatureInfo
{
    FString Name;
    FString Loot;
}

struct FWSSpawnEntry
{
    FString ClassPath;
    int LvMin = 1;
    int LvMax = 1;
    int Count = 1;
    FString Time;
}

namespace WSWorldLayers
{
    const FString SaveSlot = "WSWorldLayers";
    const FString ElementPrefix = "WSWorld_";
    const int MaxPins = 10;
    const int RowsPerCreature = 6;
    const int MaxRows = 14;

    const FString ChestIconPath = "/Game/Art/UI/Icons/Placeholder/Items/FlatIcons/lorc/gems.gems";
    const FString SatchelIconPath = "/Game/Art/UI/Icons/Placeholder/Items/FlatIcons/delapouite/backpack.backpack";
    const FString EnemyIconPath = "/Game/Art/UI/Icons/Placeholder/Items/FlatIcons/lorc/crossed-swords.crossed-swords";
    const FString CreatureIconPath = "/Game/Art/UI/Icons/Placeholder/Items/FlatIcons/skoll/fangs.fangs";
    const FString PortalIconPath = "/Game/Art/UI/Icons/Map/FinalIcons/64x64_Dungeon_01.64x64_Dungeon_01";
    const FString HearthIconPath = "/Game/Art/UI/Icons/Map/FinalIcons/MapIcon_Hearth03.MapIcon_Hearth03";
    const FString PinIconPath = "/Game/Art/UI/Icons/Map/T_Icon_map_ping.T_Icon_map_ping";

    bool ServerEnabled() { return WSCoop::Flag("WorldLayers", true); }

    UWSWorldLayers Get()
    {
        return UWSWorldLayers::Get();
    }

    TArray<FString> Layers()
    {
        TArray<FString> L;
        L.Add("chest");
        L.Add("satchel");
        L.Add("enemy");
        L.Add("creature");
        L.Add("portal");
        return L;
    }

    FString LayerTitle(const FString& Kind)
    {
        if (Kind == "chest")
            return "Chests";
        if (Kind == "satchel")
            return "Satchels";
        if (Kind == "enemy")
            return "Enemies";
        if (Kind == "creature")
            return "Wild familiars";
        if (Kind == "portal")
            return "Dungeons";
        if (Kind == "hideopened")
            return "Hide opened";
        return Kind;
    }

    FLinearColor KindColor(const FString& Kind)
    {
        if (Kind == "chest")
            return FLinearColor(1.0, 0.78, 0.2, 1);
        if (Kind == "satchel")
            return FLinearColor(0.85, 0.6, 0.35, 1);
        if (Kind == "enemy")
            return FLinearColor(1.0, 0.3, 0.25, 1);
        if (Kind == "creature")
            return FLinearColor(0.45, 0.95, 0.55, 1);
        if (Kind == "portal")
            return FLinearColor(0.75, 0.55, 1.0, 1);
        if (Kind == "hearth")
            return FLinearColor(1.0, 0.6, 0.3, 1);
        return FLinearColor(1, 1, 1, 1);
    }

    FLinearColor PinColor() { return FLinearColor(1.0, 0.95, 0.35, 1); }

    FString IconPath(const FString& Kind)
    {
        if (Kind == "chest")
            return ChestIconPath;
        if (Kind == "satchel")
            return SatchelIconPath;
        if (Kind == "enemy")
            return EnemyIconPath;
        if (Kind == "creature")
            return CreatureIconPath;
        if (Kind == "portal")
            return PortalIconPath;
        if (Kind == "hearth")
            return HearthIconPath;
        return PinIconPath;
    }

    bool IsOurElement(FName Id)
    {
        return Id.ToString().StartsWith(ElementPrefix);
    }

    // ---- hooks from the game's map widgets ----

    void NoteHovered(FName ElementId)
    {
        UWSWorldLayers L = Get();
        if (L != nullptr)
            L.HoveredElement = ElementId;
    }

    // UWorldMapElementTooltipWidget.SetUserData: our loot section under the description (or hidden).
    void DecorateTooltip(UUserWidget Tooltip, UWidget Description)
    {
        UWSWorldLayers L = Get();
        if (L != nullptr)
            L.DecorateTooltip(Tooltip, Description);
    }

    // UWorldMapElementWidget.OnClicked. True = handled (pinned or unpinned).
    bool OnElementClicked(const FRegisteredWorldMapElement& Element, APawn Pawn)
    {
        UWSWorldLayers L = Get();
        return L != nullptr && L.OnElementClicked(Element, Pawn);
    }

    // UWorldMapWidget.Tick: elements whose screen position only changes with the zoom.
    bool IsStaticLayerElement(FName Id)
    {
        UWSWorldLayers L = Get();
        return L != nullptr && L.HasElement(Id);
    }

    // ---- server ----

    void ServerQuery(APlayerController PC, int From)
    {
        UWSWorldDataServer Data = UWSWorldDataServer::Get();
        if (PC == nullptr || Data == nullptr)
            return;
        TArray<FString> Lines;
        int Total = 0;
        if (!Data.Answer(PC, From, Lines, Total))
            return;
        if (PC.IsLocalController())
        {
            UWSWorldLayers L = Get();
            if (L != nullptr)
                L.ReceiveChunk(Lines, From, Total);
            return;
        }
        UWSIdentityComponent Channel = WSIdentity::GetComponent(PC);
        if (Channel != nullptr)
            Channel.WSWorldDataChunk(Lines, From, Total);
    }

    FString FilePath()
    {
        return f"{Paths::ProjectSavedDir()}WSDS/world.txt";
    }
}

// Server: the survey data file, sent to players' games in chunks on request.
UCLASS()
class UWSWorldDataServer : UScriptWorldSubsystem
{
    private TArray<FString> Lines;
    private bool bTriedLoad = false;
    private TMap<APlayerController, int> Requests;
    private TMap<APlayerController, float> WindowStart;
    const int MaxChars = 6000;
    const int MaxRequestsPerMinute = 600;

    bool HasData() const
    {
        return Lines.Num() > 0;
    }

    void Reload()
    {
        bTriedLoad = true;
        Lines.Empty();
        FString Text;
        if (!FFileHelper::LoadFileToString(Text, WSWorldLayers::FilePath()))
        {
            WSCoop::Info(f"World layers: no data file at {WSWorldLayers::FilePath()} (players see dungeon portals only)");
            return;
        }
        TArray<FString> All;
        Text.Replace("\r", "").ParseIntoArray(All, "\n", true);
        for (const FString& Raw : All)
        {
            const FString Line = Raw.TrimStartAndEnd();
            TArray<FString> F;
            Line.ParseIntoArray(F, "|", false);
            if (F.Num() >= 5 && F[0].Len() == 1 && F[0] != "W")
                Lines.Add(Line);
        }
        WSCoop::Info(f"World layers: {Lines.Num()} entries loaded from {WSWorldLayers::FilePath()} ({Text.Len()} characters, {All.Num()} lines)");
    }

    // Lines from From on (up to MaxChars); Total = all lines, -1 = layers turned off on this server.
    bool Answer(APlayerController PC, int From, TArray<FString>& OutLines, int& OutTotal)
    {
        if (!bTriedLoad)
            Reload();
        if (!WSWorldLayers::ServerEnabled())
        {
            OutTotal = -1;
            return true;
        }
        // Each answer is asked for by the game that got the previous one: limit a misbehaving client.
        const float Now = float(System::GetGameTimeInSeconds());
        float Start = 0;
        int Count = 0;
        WindowStart.Find(PC, Start);
        Requests.Find(PC, Count);
        if (Now - Start > 60.0)
        {
            WindowStart.Add(PC, Now);
            Count = 0;
        }
        if (Count >= MaxRequestsPerMinute)
            return false;
        Requests.Add(PC, Count + 1);
        OutTotal = Lines.Num();
        int Chars = 0;
        for (int i = Math::Max(0, From); i < Lines.Num(); i++)
        {
            if (Chars > 0 && Chars + Lines[i].Len() > MaxChars)
                break;
            OutLines.Add(Lines[i]);
            Chars += Lines[i].Len();
        }
        return true;
    }
};

UCLASS()
class UWSWorldLayers : UScriptWorldSubsystem
{
    // Data
    private TArray<FWSWorldPoint> Points;
    private TMap<FName, int> PointByElement;
    private TArray<FString> PendingLines;
    private int ExpectedTotal = 0;
    private bool bRequested = false;
    private bool bComplete = false;
    private bool bServerOff = false;
    private bool bNoChannel = false;
    private bool bPortalsBuilt = false;
    private float RequestClock = 0;
    private int NextFrom = 0;

    // Settings
    private TSet<FString> On;
    private TArray<FWSWorldPin> Pins;
    private bool bLoaded = false;

    // Map elements we registered
    private TSet<FName> Registered;
    private TMap<FName, int> RegisteredState; // element -> state it was drawn with (1 = taken, 2 = pinned)
    private float SyncClock = 0;
    private bool bDirty = true;

    // UI
    FName HoveredElement;
    private TMap<UObject, UWidget> Bars;
    private TMap<FString, UButton> Buttons;
    private TMap<UObject, UVerticalBox> TooltipBoxes;
    private TMap<FString, UTexture2D> Textures;
    private TMap<FString, FWSCreatureInfo> Creatures;
    private UTextBlock StatusText;
    private TSubclassOf<UCommonTextStyle> RowStyle;
    private TSubclassOf<UCommonTextStyle> HeadStyle;

    bool HasElement(FName Id) const
    {
        return Registered.Contains(Id);
    }

    // ---------------------------------------------------------------- settings

    private void Load()
    {
        bLoaded = true;
        UWSWorldLayersSave SaveData = Cast<UWSWorldLayersSave>(Gameplay::LoadGameFromSlot(WSWorldLayers::SaveSlot, 0));
        if (SaveData == nullptr)
        {
            On.Add("portal");
            return;
        }
        for (const FString& K : SaveData.On)
            On.Add(K);
        for (const FString& Entry : SaveData.Pins)
        {
            TArray<FString> F;
            Entry.ParseIntoArray(F, "|", false);
            if (F.Num() < 6)
                continue;
            FWSWorldPin Pin;
            Pin.Id = F[0];
            Pin.Kind = F[1];
            Pin.Label = F[2];
            Pin.Location = FVector(String::Conv_StringToDouble(F[3]), String::Conv_StringToDouble(F[4]), String::Conv_StringToDouble(F[5]));
            Pins.Add(Pin);
        }
    }

    private void Save()
    {
        UWSWorldLayersSave SaveData = Cast<UWSWorldLayersSave>(Gameplay::CreateSaveGameObject(UWSWorldLayersSave));
        for (const FString& K : On)
            SaveData.On.Add(K);
        for (const FWSWorldPin& P : Pins)
        {
            const FString CleanLabel = P.Label.Replace("|", "/");
            SaveData.Pins.Add(f"{P.Id}|{P.Kind}|{CleanLabel}|{P.Location.X:.0}|{P.Location.Y:.0}|{P.Location.Z:.0}");
        }
        Gameplay::SaveGameToSlot(SaveData, WSWorldLayers::SaveSlot, 0);
    }

    bool IsOn(const FString& Kind)
    {
        if (!bLoaded)
            Load();
        return On.Contains(Kind);
    }

    void SetOn(const FString& Kind, bool bOn)
    {
        if (!bLoaded)
            Load();
        if (bOn)
            On.Add(Kind);
        else
            On.Remove(Kind);
        Save();
        bDirty = true;
        RefreshButtons();
        const FString State = bOn ? "on" : "off";
        WSCoop::Info(f"World layers: {Kind} {State}");
    }

    // ---------------------------------------------------------------- data

    private void Request(int From)
    {
        APlayerController PC = Gameplay::GetPlayerController(0);
        if (PC == nullptr)
            return;
        bRequested = true;
        RequestClock = 0;
        NextFrom = From;
        if (System::IsServer())
        {
            WSWorldLayers::ServerQuery(PC, From);
            return;
        }
        UWSIdentityComponent Channel = WSIdentity::GetComponent(PC);
        if (Channel == nullptr)
        {
            bNoChannel = true;
            return;
        }
        Channel.WSServerWorldData(From);
    }

    void ReceiveChunk(const TArray<FString>& Lines, int From, int Total)
    {
        if (Total < 0)
        {
            bServerOff = true;
            bComplete = true;
            WSCoop::Info("World layers: this server has map layers turned off");
            RefreshButtons();
            return;
        }
        if (From != PendingLines.Num())
            return; // an old answer
        PendingLines.Append(Lines);
        ExpectedTotal = Total;
        if (PendingLines.Num() < Total && Lines.Num() > 0)
        {
            Request(PendingLines.Num());
            return;
        }
        bComplete = true;
        Parse(PendingLines);
        PendingLines.Empty();
        WSCoop::Info(f"World layers: {Points.Num()} points received from the server");
        bDirty = true;
        RefreshButtons();
    }

    private void Parse(const TArray<FString>& Lines)
    {
        // Keep the portals (built from the game's own dungeon list).
        for (int i = Points.Num() - 1; i >= 0; i--)
        {
            if (Points[i].Kind != "portal")
                Points.RemoveAt(i);
        }
        for (const FString& Line : Lines)
        {
            TArray<FString> F;
            Line.ParseIntoArray(F, "|", false);
            if (F.Num() < 5)
                continue;
            FWSWorldPoint P;
            P.Id = F[1];
            P.Location = FVector(String::Conv_StringToDouble(F[2]), String::Conv_StringToDouble(F[3]), String::Conv_StringToDouble(F[4]));
            if ((F[0] == "C" || F[0] == "S") && F.Num() >= 8)
            {
                P.Kind = F[0] == "C" ? "chest" : "satchel";
                P.Title = F[5];
                P.Loot = F[6];
                P.Dungeon = F[7];
            }
            else if ((F[0] == "E" || F[0] == "F") && F.Num() >= 9)
            {
                P.Kind = F[0] == "E" ? "enemy" : "creature";
                P.Radius = float(String::Conv_StringToDouble(F[5]));
                P.Cooldown = String::Conv_StringToInt(F[6]);
                P.Spawns = F[7];
                P.Dungeon = F[8];
                P.Title = SpawnTitle(P);
            }
            else
                continue;
            P.ElementId = FName(WSWorldLayers::ElementPrefix + P.Id);
            Points.Add(P);
        }
        RebuildIndex();
    }

    private void RebuildIndex()
    {
        PointByElement.Empty();
        for (int i = 0; i < Points.Num(); i++)
            PointByElement.Add(Points[i].ElementId, i);
    }

    // Dungeon portals from the game's own dungeon list: they show on any server.
    private void BuildPortals()
    {
        bPortalsBuilt = true;
        UDungeonDataAsset Dungeons = WSWorldLoot::DungeonData();
        if (Dungeons == nullptr)
            return;
        for (auto Pair : Dungeons.DungeonDefinitions)
        {
            const FDungeonDefinition& D = Pair.Value;
            if (D.EntranceLocation.IsNearlyZero())
                continue;
            FWSWorldPoint P;
            P.Kind = "portal";
            P.Id = Pair.Key.ToString();
            P.Location = D.EntranceLocation;
            P.Title = D.DungeonName.ToString();
            P.Dungeon = Pair.Key.ToString();
            P.ElementId = FName(WSWorldLayers::ElementPrefix + P.Id);
            Points.Add(P);
        }
        RebuildIndex();
    }

    TArray<FWSSpawnEntry> SpawnEntries(const FString& Spawns) const
    {
        TArray<FWSSpawnEntry> Out;
        TArray<FString> Parts;
        Spawns.ParseIntoArray(Parts, ";", true);
        for (const FString& Part : Parts)
        {
            TArray<FString> F;
            Part.ParseIntoArray(F, ",", false);
            if (F.Num() < 4)
                continue;
            FWSSpawnEntry E;
            E.ClassPath = F[0];
            E.LvMin = String::Conv_StringToInt(F[1]);
            E.LvMax = String::Conv_StringToInt(F[2]);
            E.Count = String::Conv_StringToInt(F[3]);
            E.Time = F.Num() >= 5 ? F[4] : "";
            Out.Add(E);
        }
        return Out;
    }

    FWSCreatureInfo Creature(const FString& ClassPath)
    {
        FWSCreatureInfo Info;
        if (Creatures.Find(ClassPath, Info))
            return Info;
        UClass C = Cast<UClass>(LoadObject(UClass, ClassPath));
        ANPCBase Npc = WSWorldLoot::CreatureDefaults(C);
        if (Npc != nullptr)
        {
            Info.Name = Npc.CharacterDisplayName.ToString();
            Info.Loot = WSWorldLoot::EncodeLoot(Npc.LootComp);
        }
        if (Info.Name.IsEmpty())
        {
            TArray<FString> Parts;
            ClassPath.ParseIntoArray(Parts, ".", true);
            const FString Short = Parts.Num() > 0 ? Parts.Last() : ClassPath;
            Info.Name = Short.Replace("BP_Familiar", "").Replace("BP_", "").Replace("_C", "");
        }
        Creatures.Add(ClassPath, Info);
        return Info;
    }

    private FString LevelText(int LvMin, int LvMax) const
    {
        return LvMin == LvMax ? f"Lv {LvMin}" : f"Lv {LvMin}-{LvMax}";
    }

    private FString TimeText(const FString& Time) const
    {
        if (Time == "day")
            return "by day";
        if (Time == "night")
            return "at night";
        if (Time.StartsWith("h"))
            return f"{Time.RightChop(1)} h";
        return "";
    }

    private FString SpawnTitle(const FWSWorldPoint& P)
    {
        TArray<FWSSpawnEntry> Entries = SpawnEntries(P.Spawns);
        TArray<FString> Names;
        int LvMin = 1000;
        int LvMax = 0;
        for (const FWSSpawnEntry& E : Entries)
        {
            const FString CName = Creature(E.ClassPath).Name;
            if (!Names.Contains(CName))
                Names.Add(CName);
            LvMin = Math::Min(LvMin, E.LvMin);
            LvMax = Math::Max(LvMax, E.LvMax);
        }
        FString Joined = WSWorldLoot::Join(Names, ", ");
        if (Names.Num() > 3)
            Joined = f"{Names[0]}, {Names[1]} and {Names.Num() - 2} more";
        return Entries.Num() > 0 ? f"{Joined} ({LevelText(LvMin, LvMax)})" : "Creatures";
    }

    // ---------------------------------------------------------------- ticking

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (System::IsDedicatedServer() || WSDS::IsHeadlessHost())
            return;
        APlayerController PC = Gameplay::GetPlayerController(0);
        if (PC == nullptr || PC.GetControlledPawn() == nullptr)
            return;
        if (!bLoaded)
            Load();
        if (!bPortalsBuilt)
            BuildPortals();
        // An answer got lost (or the server is old): ask again after a while.
        if (bRequested && !bComplete && !bNoChannel)
        {
            RequestClock += DeltaTime;
            if (RequestClock > 10.0)
                Request(PendingLines.Num());
        }
        if (!PendingTrackKind.IsEmpty() && bComplete)
        {
            const FString K = PendingTrackKind;
            PendingTrackKind = "";
            DoTrack(K, PendingTrackValue);
        }
        SyncClock += DeltaTime;
        if (SyncClock < 0.5 && !bDirty)
            return;
        SyncClock = 0;
        SyncElements();
        SyncPins(PC);
    }

    private bool IsTaken(const FWSWorldPoint& P) const
    {
        if (P.Kind != "chest" && P.Kind != "satchel")
            return false;
        UWSCoopLootView View = UWSCoopLootView::Get();
        return View != nullptr && View.IsTakenKey(P.Id);
    }

    private bool IsPinned(const FString& Id) const
    {
        for (const FWSWorldPin& P : Pins)
        {
            if (P.Id == Id)
                return true;
        }
        return false;
    }

    private bool Wanted(const FWSWorldPoint& P)
    {
        if (!P.Dungeon.IsEmpty() && P.Kind != "portal")
            return IsPinned(P.Id); // inside a dungeon: on the portal's tooltip
        if (IsPinned(P.Id))
            return true;
        if (!IsOn(P.Kind))
            return false;
        if (IsOn("hideopened") && IsTaken(P))
            return false;
        return true;
    }

    private void SyncElements()
    {
        AWorldMapManager MapManager = AGameManager::Get(AWorldMapManager);
        if (MapManager == nullptr)
            return;
        bDirty = false;
        // The game rebuilds its element list now and then (when discoveries replicate), dropping ours: checking one
        // of ours is enough (a search per icon would cost ~N^2 every half second).
        for (FName Any : Registered)
        {
            if (!MapManager.WSHasElement(Any))
            {
                Registered.Empty();
                RegisteredState.Empty();
            }
            break;
        }
        TArray<FRegisteredWorldMapElement> Add;
        TSet<FName> Seen;
        for (const FWSWorldPoint& P : Points)
        {
            if (!Wanted(P))
                continue;
            Seen.Add(P.ElementId);
            const bool bTaken = IsTaken(P);
            const bool bPinned = IsPinned(P.Id);
            const int State = (bTaken ? 1 : 0) + (bPinned ? 2 : 0);
            int Drawn = -1;
            const bool bHave = Registered.Contains(P.ElementId) && RegisteredState.Find(P.ElementId, Drawn);
            if (bHave && Drawn == State)
                continue;
            FRegisteredWorldMapElement Element = MakeElement(P, bTaken, bPinned);
            RegisteredState.Add(P.ElementId, State);
            if (bHave)
                MapManager.WSSetLocalElement(Element);
            else
                Add.Add(Element);
            Registered.Add(P.ElementId);
        }
        if (Add.Num() > 0)
            MapManager.WSAddLocalElements(Add);
        TSet<FName> Remove;
        for (FName Id : Registered)
        {
            if (!Seen.Contains(Id))
                Remove.Add(Id);
        }
        if (Remove.Num() > 0)
        {
            MapManager.WSRemoveLocalElements(Remove);
            for (FName Id : Remove)
            {
                Registered.Remove(Id);
                RegisteredState.Remove(Id);
            }
        }
        if (Add.Num() > 0 || Remove.Num() > 0)
            WSCoop::Info(f"World layers: {Add.Num()} map icons added, {Remove.Num()} removed, {Registered.Num()} shown");
    }

    UTexture2D Texture(const FString& Kind)
    {
        UTexture2D T;
        if (Textures.Find(Kind, T))
            return T;
        T = Cast<UTexture2D>(LoadObject(UTexture2D, WSWorldLayers::IconPath(Kind)));
        Textures.Add(Kind, T);
        return T;
    }

    private FRegisteredWorldMapElement MakeElement(const FWSWorldPoint& P, bool bTaken, bool bPinned)
    {
        FLinearColor Color = bPinned ? WSWorldLayers::PinColor() : WSWorldLayers::KindColor(P.Kind);
        if (bTaken && !bPinned)
            Color.A = 0.4;
        UTexture2D Icon = Texture(P.Kind);
        FRegisteredWorldMapElement Element;
        Element.UniqueId = P.ElementId;
        Element.ActorTransform = FTransform(P.Location);
        Element.Info.Generic.UpdateType = EWorldMapElementUpdateType::Static;
        Element.Info.Generic.Name = FText::FromString(P.Title);
        Element.Info.Generic.Description = FText::FromString(ShortDescription(P, bTaken));
        Element.Info.Generic.Icon = Icon;
        Element.Info.Generic.IconColor = Color;
        Element.Info.Generic.UndiscoveredIcon = Icon;
        Element.Info.Generic.UndiscoveredIconColor = Color;
        Element.Info.Generic.bHideTooltipUntilDiscovered = false;
        float Size = P.Kind == "portal" ? 17 : (P.Kind == "satchel" ? 12 : 11);
        if (bPinned)
            Size += 5;
        Element.Info.Generic.WidgetSize = FVector2D(Size, Size);
        Element.Info.Discovery.bIsDiscoverable = false;
        Element.Info.Discovery.CurrentState = EWorldMapElementState::Discovered;
        return Element;
    }

    private FString ShortDescription(const FWSWorldPoint& P, bool bTaken) const
    {
        if (P.Kind == "chest")
            return bTaken ? "You opened this chest." : "";
        if (P.Kind == "satchel")
            return bTaken ? "You took this satchel (it may refill later)." : "";
        if (P.Kind == "portal")
        {
            UDungeonDataAsset Dungeons = WSWorldLoot::DungeonData();
            FDungeonDefinition D;
            if (Dungeons != nullptr && Dungeons.DungeonDefinitions.Find(FGameplayTag::RequestGameplayTag(FName(P.Dungeon), false), D))
            {
                const FString Sub = D.DungeonSubtitle.ToString();
                return Sub.IsEmpty() ? f"Dungeon - recommended level {D.RecommendedLevel}" : f"{Sub}\nDungeon - recommended level {D.RecommendedLevel}";
            }
            return "Dungeon";
        }
        if (P.Cooldown > 0)
            return f"Comes back {int(P.Cooldown / 60.0 + 0.5)} min after being cleared.";
        return "";
    }

    // ---------------------------------------------------------------- wiki "Track in game"

    private FString PendingTrackKind;
    private FString PendingTrackValue;

    // From UWSWikiTrack: pins the nearest places for an item, creature, chest/satchel or dungeon, or tracks a
    // gatherable kind. Waits for the server's map data first.
    void TrackRequest(const FString& Kind, const FString& Value)
    {
        if (Kind == "gather")
        {
            TrackGather(Value);
            return;
        }
        if (!bLoaded)
            Load();
        if (!bPortalsBuilt)
            BuildPortals();
        if (!bComplete && Kind != "dungeon")
        {
            PendingTrackKind = Kind;
            PendingTrackValue = Value;
            if (!bRequested)
                Request(0);
            WSCoop::Info(f"Wiki track: waiting for the map data ({Kind} {Value})");
            return;
        }
        DoTrack(Kind, Value);
    }

    private void TrackGather(const FString& Key)
    {
        UWSGatherTracker Tracker = UWSGatherTracker::Get();
        if (Tracker == nullptr || !Tracker.HasKind(Key))
        {
            WSCoop::ShowLocalNotice("Tracking", "That gatherable is not known to this game version.");
            return;
        }
        Tracker.SetTracked(Key, true);
        WSCoop::ShowLocalNotice("Tracking", f"{Tracker.KindName(Key)}: the nearest ones show on your compass.");
    }

    private bool PointGives(const FWSWorldPoint& P, const FString& ItemTag)
    {
        if (P.Kind == "chest" || P.Kind == "satchel")
        {
            if (IsTaken(P) || P.Loot.IsEmpty())
                return false;
            for (const FWSDrop& D : WSWorldLoot::Drops(P.Loot, 1.0, 1, 1))
            {
                if (D.ItemTag.ToString() == ItemTag)
                    return true;
            }
            return false;
        }
        if (P.Kind == "enemy" || P.Kind == "creature")
        {
            for (const FWSSpawnEntry& E : SpawnEntries(P.Spawns))
            {
                for (const FWSDrop& D : WSWorldLoot::Drops(Creature(E.ClassPath).Loot, 1.0, E.LvMin, E.LvMax))
                {
                    if (D.ItemTag.ToString() == ItemTag)
                        return true;
                }
            }
        }
        return false;
    }

    private bool PointSpawns(const FWSWorldPoint& P, const FString& ClassPath)
    {
        if (P.Kind != "enemy" && P.Kind != "creature")
            return false;
        for (const FWSSpawnEntry& E : SpawnEntries(P.Spawns))
        {
            if (E.ClassPath == ClassPath)
                return true;
        }
        return false;
    }

    // A point inside a dungeon is reached through its portal: pin the portal instead.
    private int Reachable(int Index)
    {
        if (Points[Index].Dungeon.IsEmpty() || Points[Index].Kind == "portal")
            return Index;
        for (int i = 0; i < Points.Num(); i++)
        {
            if (Points[i].Kind == "portal" && Points[i].Dungeon == Points[Index].Dungeon)
                return i;
        }
        return Index;
    }

    private void PinPoint(int Index)
    {
        for (const FWSWorldPin& Existing : Pins)
        {
            if (Existing.Id == Points[Index].Id)
                return;
        }
        FWSWorldPin Pin;
        Pin.Id = Points[Index].Id;
        Pin.Kind = Points[Index].Kind;
        Pin.Label = Pin.Kind == "enemy" || Pin.Kind == "creature" ? FirstCreatureName(Points[Index]) : Points[Index].Title;
        Pin.Location = Points[Index].Location;
        if (Pins.Num() >= WSWorldLayers::MaxPins)
            Unpin(0);
        Pins.Add(Pin);
    }

    private void DoTrack(const FString& Kind, const FString& Value)
    {
        APawn Pawn = Gameplay::GetPlayerPawn(0);
        const FVector From = Pawn != nullptr ? Pawn.GetActorLocation() : FVector::ZeroVector;
        TArray<int> Found;
        FString Name = Value;
        if (Kind == "item")
        {
            const FGameplayTag Tag = FGameplayTag::RequestGameplayTag(FName(Value), false);
            const UItemDefinition Def = Tag.IsValid() ? UItemSubsystem::GetItemDefinition(Tag) : nullptr;
            if (Def != nullptr)
                Name = Def.DisplayName.ToString();
            for (int i = 0; i < Points.Num(); i++)
            {
                if (PointGives(Points[i], Value))
                    Found.AddUnique(Reachable(i));
            }
            UWSGatherTracker Tracker = UWSGatherTracker::Get();
            if (Tracker != nullptr && Tag.IsValid())
            {
                for (const FString& Key : Tracker.KindsGiving(Tag))
                    Tracker.SetTracked(Key, true);
            }
        }
        else if (Kind == "creature")
        {
            Name = Creature(Value).Name;
            for (int i = 0; i < Points.Num(); i++)
            {
                if (PointSpawns(Points[i], Value))
                    Found.AddUnique(Reachable(i));
            }
        }
        else if (Kind == "point" || Kind == "dungeon")
        {
            for (int i = 0; i < Points.Num(); i++)
            {
                const bool bMatch = (Kind == "point" && Points[i].Id == Value) || (Kind == "dungeon" && Points[i].Kind == "portal" && Points[i].Dungeon == Value);
                if (bMatch)
                {
                    Name = Points[i].Title;
                    Found.AddUnique(Reachable(i));
                }
            }
        }
        // The nearest few (pins are limited).
        TArray<int> Order;
        for (int i : Found)
        {
            int At = 0;
            const float D = Points[i].Location.Distance(From);
            while (At < Order.Num() && Points[Order[At]].Location.Distance(From) <= D)
                At++;
            Order.Insert(i, At);
        }
        const int Take = Math::Min(Order.Num(), 5);
        for (int k = Take - 1; k >= 0; k--)
            PinPoint(Order[k]);
        Save();
        bDirty = true;
        if (Take == 0 && Kind != "item")
            WSCoop::ShowLocalNotice("Tracking", f"{Name}: not found on this server's map.");
        else if (Take == 0)
            WSCoop::ShowLocalNotice("Tracking", f"{Name}: no chest, satchel or enemy on this server's map gives it (gatherables that give it are tracked).");
        else
        {
            FString More = "";
            if (Order.Num() > Take)
                More = f" (nearest {Take} of {Order.Num()})";
            WSCoop::ShowLocalNotice("Tracking", f"{Name}: {Take} place(s) pinned on your compass{More}.");
        }
        WSCoop::Info(f"Wiki track: {Kind} {Value} -> {Order.Num()} places, pinned {Take}");
    }

    // ---------------------------------------------------------------- pins

    bool OnElementClicked(const FRegisteredWorldMapElement& Element, APawn Pawn)
    {
        const bool bHearth = Element.Info.Generic.Category == GameplayTags::WorldMapElement_Hearth;
        int Index = -1;
        const bool bOurs = PointByElement.Find(Element.UniqueId, Index);
        if (!bOurs && !bHearth)
            return false;
        if (bHearth)
        {
            // Standing in a hearth: the click travels there (base game).
            AHearthManager Hearths = AGameManager::Get(AHearthManager);
            if (Pawn != nullptr && Hearths != nullptr && Hearths.IsLocationInHearth(Pawn.GetActorLocation()))
                return false;
        }
        const FString Id = bOurs ? Points[Index].Id : f"hearth:{Element.UniqueId}";
        for (int i = 0; i < Pins.Num(); i++)
        {
            if (Pins[i].Id == Id)
            {
                Unpin(i);
                return true;
            }
        }
        FWSWorldPin Pin;
        Pin.Id = Id;
        if (bOurs)
        {
            Pin.Kind = Points[Index].Kind;
            Pin.Label = Points[Index].Kind == "enemy" || Points[Index].Kind == "creature" ? FirstCreatureName(Points[Index]) : Points[Index].Title;
            Pin.Location = Points[Index].Location;
        }
        else
        {
            Pin.Kind = "hearth";
            Pin.Label = Element.Info.Generic.Name.IsEmptyOrWhitespace() ? "Hearth" : Element.Info.Generic.Name.ToString();
            Pin.Location = Element.ActorTransform.Location;
        }
        if (Pins.Num() >= WSWorldLayers::MaxPins)
            Unpin(0);
        Pins.Add(Pin);
        Save();
        bDirty = true;
        WSCoop::Info(f"World layers: pinned {Pin.Kind} '{Pin.Label}' ({Pin.Id})");
        return true;
    }

    private FString FirstCreatureName(const FWSWorldPoint& P)
    {
        TArray<FWSSpawnEntry> Entries = SpawnEntries(P.Spawns);
        return Entries.Num() > 0 ? Creature(Entries[0].ClassPath).Name : P.Title;
    }

    private void Unpin(int i)
    {
        UWSMapMarkerView View = WSMapMarkers::View();
        if (View != nullptr && Pins[i].Icon != nullptr)
            View.RemoveCompassIcon(Pins[i].Icon, Game::GetHUDWidget());
        WSCoop::Info(f"World layers: unpinned '{Pins[i].Label}'");
        Pins.RemoveAt(i);
        Save();
        bDirty = true;
    }

    private void SyncPins(APlayerController PC)
    {
        UWSMapMarkerView View = WSMapMarkers::View();
        UHUDWidget HUD = Game::GetHUDWidget();
        if (View == nullptr || HUD == nullptr || HUD.Widget_Compass == nullptr)
            return;
        for (int i = Pins.Num() - 1; i >= 0; i--)
        {
            // A chest or satchel taken: its pin is done.
            int Index = -1;
            if (PointByElement.Find(FName(WSWorldLayers::ElementPrefix + Pins[i].Id), Index) && IsTaken(Points[Index]))
            {
                Unpin(i);
                continue;
            }
            FWSWorldPin& Pin = Pins[i];
            if (Pin.Icon == nullptr && View.MarkerIconClass != nullptr)
                Pin.Icon = View.MakeCompassIcon(View.MarkerIconClass, Pin.Location, PC, HUD);
            if (Pin.Icon == nullptr)
                continue;
            Pin.Icon.WSSetTargetLocation(Pin.Location + FVector(0, 0, 150));
            View.ColorCompassIcon(Pin.Icon, WSWorldLayers::PinColor(), Texture(Pin.Kind));
            View.SetCompassLabel(Pin.Icon, Pin.Label, PC);
        }
    }

    // ---------------------------------------------------------------- tooltip

    void DecorateTooltip(UUserWidget Tooltip, UWidget Description)
    {
        UVerticalBox Box = TooltipBox(Tooltip, Description);
        if (Box == nullptr)
            return;
        Box.ClearChildren();
        Box.SetVisibility(ESlateVisibility::Collapsed);
        int Index = -1;
        const bool bOurs = PointByElement.Find(HoveredElement, Index);
        AWorldMapManager MapManager = AGameManager::Get(AWorldMapManager);
        FRegisteredWorldMapElement Hovered;
        const bool bHearth = !bOurs && MapManager != nullptr && MapManager.FindRegisteredElementById(HoveredElement, Hovered)
            && Hovered.Info.Generic.Category == GameplayTags::WorldMapElement_Hearth;
        if (!bOurs && !bHearth)
            return;
        LoadStyles();
        if (bOurs)
        {
            const FWSWorldPoint P = Points[Index];
            if (P.Kind == "chest" || P.Kind == "satchel")
                AddLootRows(Box, P.Loot, P.Kind == "chest", 1, 1, WSWorldLayers::MaxRows);
            else if (P.Kind == "enemy" || P.Kind == "creature")
                AddSpawnRows(Box, P.Spawns, WSWorldLayers::MaxRows);
            else if (P.Kind == "portal")
                AddPortalRows(Box, P);
        }
        const FString Id = bOurs ? Points[Index].Id : f"hearth:{HoveredElement}";
        AddHint(Box, IsPinned(Id) ? "Click to unpin it from your compass." : (bHearth ? "Click to pin it to your compass (in a hearth: travel there)." : "Click to pin it to your compass."));
        Box.SetVisibility(ESlateVisibility::HitTestInvisible);
    }

    private void LoadStyles()
    {
        if (RowStyle == nullptr)
            RowStyle = Cast<UClass>(LoadObject(UClass, WSMapMarkers::CompassLabelStylePath));
        if (HeadStyle == nullptr)
            HeadStyle = Cast<UClass>(LoadObject(UClass, WSMapMarkers::MapLabelStylePath));
    }

    private UVerticalBox TooltipBox(UUserWidget Tooltip, UWidget Description)
    {
        UVerticalBox Box;
        if (TooltipBoxes.Find(Tooltip, Box) && IsValid(Box))
            return Box;
        UPanelWidget Parent = Description != nullptr ? Description.GetParent() : nullptr;
        if (Parent == nullptr)
            return nullptr;
        Box = NewObject(Tooltip, UVerticalBox);
        UPanelSlot NewSlot = WSQoL::InsertAfter(Parent, Description, Box);
        UVerticalBoxSlot V = Cast<UVerticalBoxSlot>(NewSlot);
        if (V != nullptr)
            V.SetPadding(FMargin(0, 8, 0, 0));
        TooltipBoxes.Add(Tooltip, Box);
        WSCoop::Info(f"World layers: tooltip section added ({Parent.Class.GetName()})");
        return Box;
    }

    private UTextBlock Text(UObject Owner, const FString& Value, bool bHead, FLinearColor Color)
    {
        UTextBlock T = NewObject(Owner, UTextBlock);
        TSubclassOf<UCommonTextStyle> Style = bHead ? HeadStyle : RowStyle;
        if (Style != nullptr)
            T.ApplyStyle(Style);
        T.SetText(FText::FromString(Value));
        T.SetColorAndOpacity(FSlateColor(Color));
        T.SetShadowOffset(FVector2D(1, 1));
        T.SetShadowColorAndOpacity(FLinearColor(0, 0, 0, 0.8));
        return T;
    }

    private void AddHead(UVerticalBox Box, const FString& Value, FLinearColor Color)
    {
        UVerticalBoxSlot S = Box.AddChildToVerticalBox(Text(Box, Value, true, Color));
        S.SetPadding(FMargin(0, 6, 0, 2));
    }

    private void AddNote(UVerticalBox Box, const FString& Value)
    {
        UTextBlock T = Text(Box, Value, false, FLinearColor(0.75, 0.72, 0.85, 1));
        T.AutoWrapText = true;
        Box.AddChildToVerticalBox(T).SetPadding(FMargin(0, 1, 0, 1));
    }

    private void AddHint(UVerticalBox Box, const FString& Value)
    {
        UTextBlock T = Text(Box, Value, false, FLinearColor(1.0, 0.92, 0.55, 1));
        T.AutoWrapText = true;
        Box.AddChildToVerticalBox(T).SetPadding(FMargin(0, 8, 0, 0));
    }

    private FString LuckText(float Luck) const
    {
        const float Bonus = (Luck - 1.0) * 100.0;
        if (Math::Abs(Bonus) < 0.5)
            return "+0%";
        return Bonus > 0 ? f"+{Bonus:.0}%" : f"{Bonus:.0}%";
    }

    // Item rows of one loot string. bLucky: the player's luck changes the chances (chests and creatures).
    private int AddLootRows(UVerticalBox Box, const FString& Loot, bool bLucky, int LvMin, int LvMax, int MaxRows)
    {
        const float Luck = bLucky ? WSWorldLoot::LocalLuck() : 1.0;
        TArray<FWSDrop> Base = WSWorldLoot::Drops(Loot, 1.0, LvMin, LvMax);
        TArray<FWSDrop> WithLuck = Math::Abs(Luck - 1.0) > 0.005 ? WSWorldLoot::Drops(Loot, Luck, LvMin, LvMax) : Base;
        if (Base.Num() == 0)
        {
            AddNote(Box, "Nothing listed.");
            return 0;
        }
        if (bLucky && Math::Abs(Luck - 1.0) > 0.005)
            AddNote(Box, f"Chance  ->  with your luck ({LuckText(Luck)})");
        else if (bLucky)
            AddNote(Box, "Drop chance (Luck raises it)");
        else
            AddNote(Box, "Chance (luck doesn't change satchels)");
        int Shown = 0;
        for (const FWSDrop& D : Base)
        {
            if (Shown >= MaxRows)
            {
                AddNote(Box, f"... and {Base.Num() - Shown} more");
                break;
            }
            float Lucky = D.Chance;
            for (const FWSDrop& L : WithLuck)
            {
                if (L.ItemTag == D.ItemTag)
                {
                    Lucky = L.Chance;
                    break;
                }
            }
            AddItemRow(Box, D, Lucky);
            Shown++;
        }
        return Shown;
    }

    private void AddItemRow(UVerticalBox Box, const FWSDrop& D, float Lucky)
    {
        UHorizontalBox Row = NewObject(Box, UHorizontalBox);
        USizeBox IconBox = NewObject(Box, USizeBox);
        IconBox.SetWidthOverride(26);
        IconBox.SetHeightOverride(26);
        const UItemDefinition Item = UItemSubsystem::GetItemDefinition(D.ItemTag);
        if (Item != nullptr)
        {
            UCommonLazyImage Image = NewObject(Box, UCommonLazyImage);
            Image.SetBrushFromLazyDisplayAsset(Item.Icon.Image);
            Image.SetBrushTintColor(Item.Icon.TintColor);
            IconBox.SetContent(Image);
        }
        Row.AddChildToHorizontalBox(IconBox).SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
        FString RowName = D.Name;
        if (D.AmountMax > 1)
            RowName += D.AmountMin == D.AmountMax ? f" x{D.AmountMax}" : f" x{D.AmountMin}-{D.AmountMax}";
        if (D.bLevelLimited)
            RowName += " *";
        UHorizontalBoxSlot NameSlot = Row.AddChildToHorizontalBox(Text(Box, RowName, false, FLinearColor(1, 1, 1, 1)));
        NameSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
        NameSlot.SetPadding(FMargin(6, 0, 12, 0));
        FSlateChildSize Fill;
        Fill.SizeRule = ESlateSizeRule::Fill;
        NameSlot.SetSize(Fill);
        FString Chance = WSWorldLoot::Percent(D.Chance);
        if (Math::Abs(Lucky - D.Chance) > 0.0005)
            Chance += f"  ->  {WSWorldLoot::Percent(Lucky)}";
        const FLinearColor ChanceColor = D.Chance >= 0.999 ? FLinearColor(0.6, 0.95, 0.6, 1) : FLinearColor(1.0, 0.85, 0.45, 1);
        UHorizontalBoxSlot ChanceSlot = Row.AddChildToHorizontalBox(Text(Box, Chance, false, ChanceColor));
        ChanceSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
        Box.AddChildToVerticalBox(Row).SetPadding(FMargin(0, 1, 0, 1));
    }

    // Creatures of a spawner (merged by kind), each with its drops.
    private void AddSpawnRows(UVerticalBox Box, const FString& Spawns, int MaxRows)
    {
        TArray<FWSSpawnEntry> Entries = SpawnEntries(Spawns);
        int Rows = 0;
        bool bLimited = false;
        int Kinds = 0;
        for (const FWSSpawnEntry& E : Entries)
        {
            if (Kinds >= 4 || Rows >= MaxRows)
            {
                AddNote(Box, f"... and {Entries.Num() - Kinds} more kinds");
                break;
            }
            Kinds++;
            const FWSCreatureInfo Info = Creature(E.ClassPath);
            FString Head = f"{Info.Name}  -  {LevelText(E.LvMin, E.LvMax)}";
            if (E.Count > 1)
                Head += f"  -  {E.Count} of them";
            const FString When = TimeText(E.Time);
            if (!When.IsEmpty())
                Head += f"  -  {When}";
            AddHead(Box, Head, FLinearColor(1.0, 0.9, 0.7, 1));
            const int Per = Entries.Num() == 1 ? MaxRows : Math::Min(WSWorldLayers::RowsPerCreature, MaxRows - Rows);
            Rows += AddLootRows(Box, Info.Loot, true, E.LvMin, E.LvMax, Math::Max(2, Per));
            for (const FWSDrop& D : WSWorldLoot::Drops(Info.Loot, 1.0, E.LvMin, E.LvMax))
            {
                if (D.bLevelLimited)
                    bLimited = true;
            }
        }
        if (bLimited)
            AddNote(Box, "* only at some of these levels");
    }

    private void AddPortalRows(UVerticalBox Box, const FWSWorldPoint& Portal)
    {
        // What lives inside, and what its chests hold (chances for at least one from all of them).
        TArray<FString> CreatureNames;
        TArray<int> CreatureMin;
        TArray<int> CreatureMax;
        TArray<FString> ChestLoots;
        int Chests = 0;
        for (const FWSWorldPoint& P : Points)
        {
            if (P.Dungeon != Portal.Dungeon || P.Kind == "portal")
                continue;
            if (P.Kind == "chest" || P.Kind == "satchel")
            {
                Chests++;
                ChestLoots.Add(P.Loot);
            }
            else
            {
                for (const FWSSpawnEntry& E : SpawnEntries(P.Spawns))
                {
                    const FString CName = Creature(E.ClassPath).Name;
                    const int At = CreatureNames.FindIndex(CName);
                    if (At < 0)
                    {
                        CreatureNames.Add(CName);
                        CreatureMin.Add(E.LvMin);
                        CreatureMax.Add(E.LvMax);
                    }
                    else
                    {
                        CreatureMin[At] = Math::Min(CreatureMin[At], E.LvMin);
                        CreatureMax[At] = Math::Max(CreatureMax[At], E.LvMax);
                    }
                }
            }
        }
        if (!bComplete && Points.Num() <= 12)
        {
            AddNote(Box, bServerOff || bNoChannel ? "This server doesn't share what is inside." : "Loading what is inside...");
            return;
        }
        if (CreatureNames.Num() > 0)
        {
            AddHead(Box, "Inside", FLinearColor(1.0, 0.9, 0.7, 1));
            for (int i = 0; i < CreatureNames.Num() && i < 6; i++)
                AddNote(Box, f"{CreatureNames[i]}  -  {LevelText(CreatureMin[i], CreatureMax[i])}");
            if (CreatureNames.Num() > 6)
                AddNote(Box, f"... and {CreatureNames.Num() - 6} more");
        }
        if (Chests == 0)
            return;
        AddHead(Box, Chests == 1 ? "Reward chest" : f"Rewards ({Chests} chests)", FLinearColor(1.0, 0.9, 0.7, 1));
        // One loot string standing for all the chests: each chest rolls on its own.
        AddLootRows(Box, WSWorldLoot::Join(ChestLoots, "^"), true, 1, 1, 10);
    }

    // ---------------------------------------------------------------- map buttons

    void ShowMapControls(UWorldMapWidget Widget)
    {
        if (!bLoaded)
            Load();
        if (!bRequested && !bComplete)
            Request(0);
        UWidget Existing;
        if (Bars.Find(Widget, Existing) && IsValid(Existing))
        {
            RefreshButtons();
            return;
        }
        UPanelWidget Root = WSMapMarkers::MapCanvas(Widget);
        if (Root == nullptr)
            return;
        LoadStyles();
        UVerticalBox Column = NewObject(Widget, UVerticalBox);
        UTextBlock Title = Text(Widget, "Map layers", true, FLinearColor(1.0, 0.85, 0.45, 1));
        Column.AddChildToVerticalBox(Title).SetPadding(FMargin(4, 0, 0, 4));
        Buttons.Empty();
        AddLayerButton(Widget, Column, "chest", n"ToggleChest");
        AddLayerButton(Widget, Column, "satchel", n"ToggleSatchel");
        AddLayerButton(Widget, Column, "enemy", n"ToggleEnemy");
        AddLayerButton(Widget, Column, "creature", n"ToggleCreature");
        AddLayerButton(Widget, Column, "portal", n"TogglePortal");
        AddLayerButton(Widget, Column, "hideopened", n"ToggleHideOpened");
        StatusText = Text(Widget, "", false, FLinearColor(0.75, 0.72, 0.85, 1));
        StatusText.AutoWrapText = true;
        USizeBox StatusBox = NewObject(Widget, USizeBox);
        StatusBox.SetWidthOverride(190);
        StatusBox.SetContent(StatusText);
        Column.AddChildToVerticalBox(StatusBox).SetPadding(FMargin(4, 4, 0, 0));

        UPanelSlot NewSlot = Root.AddChild(Column);
        UCanvasPanelSlot AsCanvas = Cast<UCanvasPanelSlot>(NewSlot);
        UOverlaySlot AsOverlay = Cast<UOverlaySlot>(NewSlot);
        if (AsCanvas != nullptr)
        {
            FAnchors Anchors;
            Anchors.Minimum = FVector2D(1, 0.5);
            Anchors.Maximum = FVector2D(1, 0.5);
            AsCanvas.SetAnchors(Anchors);
            AsCanvas.SetAlignment(FVector2D(1, 0.5));
            AsCanvas.SetAutoSize(true);
            AsCanvas.SetPosition(FVector2D(-24, 0));
            AsCanvas.SetZOrder(55);
        }
        else if (AsOverlay != nullptr)
        {
            AsOverlay.SetHorizontalAlignment(EHorizontalAlignment::HAlign_Right);
            AsOverlay.SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
            AsOverlay.SetPadding(FMargin(0, 0, 24, 0));
        }
        Bars.Add(Widget, Column);
        WSUILayout::Track(Column, "map layers", "button");
        RefreshButtons();
        WSCoop::Info("World layers: map buttons added");
    }

    private void AddLayerButton(UWorldMapWidget Widget, UVerticalBox Column, const FString& Kind, FName Handler)
    {
        UButton Button = NewObject(Widget, UButton);
        UHorizontalBox Content = NewObject(Widget, UHorizontalBox);
        if (Kind != "hideopened")
        {
            UImage Image = NewObject(Widget, UImage);
            Image.SetBrushFromTexture(Texture(Kind));
            Image.SetDesiredSizeOverride(FVector2D(20, 20));
            Image.SetColorAndOpacity(WSWorldLayers::KindColor(Kind));
            Content.AddChildToHorizontalBox(Image).SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
        }
        UTextBlock Label = Text(Widget, WSWorldLayers::LayerTitle(Kind), true, FLinearColor(1, 1, 1, 1));
        UHorizontalBoxSlot TextSlot = Content.AddChildToHorizontalBox(Label);
        TextSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
        TextSlot.SetPadding(FMargin(6, 0, 4, 0));
        Button.AddChild(Content);
        Button.OnClicked.AddUFunction(this, Handler);
        Column.AddChildToVerticalBox(Button).SetPadding(FMargin(0, 2, 0, 2));
        Buttons.Add(Kind, Button);
    }

    private void RefreshButtons()
    {
        for (auto Pair : Buttons)
        {
            if (!IsValid(Pair.Value))
                continue;
            const bool bOn = IsOn(Pair.Key);
            Pair.Value.SetBackgroundColor(bOn ? FLinearColor(0.55, 0.35, 0.95, 1.0) : FLinearColor(0.08, 0.06, 0.14, 0.85));
            const bool bNeedsServer = Pair.Key != "portal";
            const bool bMissing = bNeedsServer && bComplete && CountOf(Pair.Key) == 0 && Pair.Key != "hideopened";
            Pair.Value.SetToolTipText(FText::FromString(bMissing ? "This server has no map data for this layer." : f"Show or hide {WSWorldLayers::LayerTitle(Pair.Key).ToLower()} on the map"));
        }
        if (IsValid(StatusText))
        {
            FString Status = "Hover an icon for its loot; click it to pin it to your compass.";
            if (bServerOff)
                Status = "This server has map layers turned off (dungeons only).";
            else if (bNoChannel)
                Status = "This server can't send map layers (dungeons only).";
            else if (!bComplete && bRequested)
                Status = "Loading map layers...";
            else if (bComplete && Points.Num() <= 12)
                Status = "This server has no map data yet (dungeons only).";
            StatusText.SetText(FText::FromString(Status));
        }
    }

    int CountOf(const FString& Kind) const
    {
        int N = 0;
        for (const FWSWorldPoint& P : Points)
        {
            if (P.Kind == Kind || (Kind == "hideopened" && P.Kind == "chest"))
                N++;
        }
        return N;
    }

    private void Toggle(const FString& Kind)
    {
        SetOn(Kind, !IsOn(Kind));
    }

    UFUNCTION()
    void ToggleChest() { Toggle("chest"); }

    UFUNCTION()
    void ToggleSatchel() { Toggle("satchel"); }

    UFUNCTION()
    void ToggleEnemy() { Toggle("enemy"); }

    UFUNCTION()
    void ToggleCreature() { Toggle("creature"); }

    UFUNCTION()
    void TogglePortal() { Toggle("portal"); }

    UFUNCTION()
    void ToggleHideOpened() { Toggle("hideopened"); }

    // ---------------------------------------------------------------- map widget element lookup

    private UObject CacheOwner;
    private TMap<FName, UWorldMapElementWidget> CachedWidgets;
    private TSet<FName> FrameIds;
    private float CacheZoom = -1;
    private bool bZoomChanged = true;
    private FVector2D CacheTranslation = FVector2D(1e9, 1e9);
    private FVector2D CacheViewSize;
    private FVector2D HalfView = FVector2D(1e9, 1e9);

    // UWorldMapWidget.Tick, before its element loop.
    void MapTickBegin(UObject Widget, UPanelWidget Overlay, float Zoom, FVector2D Translation, FVector2D ViewSize)
    {
        if (CacheOwner != Widget || CachedWidgets.Num() == 0)
        {
            CacheOwner = Widget;
            CachedWidgets.Empty();
            // Element widgets made before (another map instance, a script reload): find them once.
            for (UWidget Child : Overlay.GetAllChildren())
            {
                UWorldMapElementWidget E = Cast<UWorldMapElementWidget>(Child);
                if (E != nullptr)
                    CachedWidgets.Add(E.RegisteredElement.UniqueId, E);
            }
        }
        // Zoomed, panned or resized: layer icons are placed and culled again this frame.
        bZoomChanged = Math::Abs(Zoom - CacheZoom) > 0.0001 || CacheTranslation.Distance(Translation) > 0.5 || CacheViewSize.Distance(ViewSize) > 0.5;
        CacheZoom = Zoom;
        CacheTranslation = Translation;
        CacheViewSize = ViewSize;
        HalfView = ViewSize * 0.5 + FVector2D(60, 60);
        FrameIds.Empty();
    }

    // A layer icon: shown only when it is inside the visible part of the map (CenterOffset: from the view centre).
    void MapCull(FName Id, UWorldMapElementWidget W, FVector2D CenterOffset)
    {
        if (!Registered.Contains(Id) || W == nullptr)
            return;
        const bool bOnScreen = Math::Abs(CenterOffset.X) < HalfView.X && Math::Abs(CenterOffset.Y) < HalfView.Y;
        const ESlateVisibility Wanted = bOnScreen ? ESlateVisibility::Visible : ESlateVisibility::Collapsed;
        if (W.GetVisibility() != Wanted)
            W.SetVisibility(Wanted);
    }

    UWorldMapElementWidget MapFindWidget(FName Id) const
    {
        UWorldMapElementWidget W;
        if (CachedWidgets.Find(Id, W) && IsValid(W) && W.GetParent() != nullptr)
            return W;
        return nullptr;
    }

    void MapAddWidget(FName Id, UWorldMapElementWidget W)
    {
        CachedWidgets.Add(Id, W);
    }

    void MapSeen(FName Id)
    {
        FrameIds.Add(Id);
    }

    // Map layer icons, map markers and pings: drawn smaller and grow less with the zoom (UWorldMapWidget.Tick).
    bool IsSmallIcon(FName Id) const
    {
        return Registered.Contains(Id) || Id.ToString().StartsWith(WSMapMarkers::ElementPrefix);
    }

    // A layer icon whose place on the map can't have changed since the last frame.
    bool MapCanSkip(FName Id) const
    {
        return !bZoomChanged && Registered.Contains(Id);
    }

    bool MapStillRegistered(FName Id) const
    {
        return FrameIds.Contains(Id);
    }

    void MapForget(FName Id)
    {
        CachedWidgets.Remove(Id);
    }

    // ---------------------------------------------------------------- tests

    // -WSWorldTest: what the tooltip section shows right now (screenshots miss the tooltip's popup).
    void DebugTooltip()
    {
        for (auto Pair : TooltipBoxes)
        {
            if (!IsValid(Pair.Value))
                continue;
            TArray<FString> Texts;
            CollectTexts(Pair.Value, Texts);
            WSCoop::Info(f"WORLDTEST tooltip ({Texts.Num()} texts, visible={Pair.Value.IsVisible()}):");
            for (const FString& T : Texts)
                WSCoop::Info(f"WORLDTEST   | {T}");
        }
    }

    private void CollectTexts(UWidget W, TArray<FString>& Out)
    {
        UTextBlock T = Cast<UTextBlock>(W);
        if (T != nullptr)
        {
            Out.Add(T.GetText().ToString());
            return;
        }
        UPanelWidget P = Cast<UPanelWidget>(W);
        if (P != nullptr)
        {
            // Rows: name and chance on one line.
            UHorizontalBox Row = Cast<UHorizontalBox>(P);
            if (Row != nullptr)
            {
                TArray<FString> Parts;
                for (int i = 0; i < Row.GetChildrenCount(); i++)
                    CollectTexts(Row.GetChildAt(i), Parts);
                Out.Add(WSWorldLoot::Join(Parts, "  |  "));
                return;
            }
            for (int i = 0; i < P.GetChildrenCount(); i++)
                CollectTexts(P.GetChildAt(i), Out);
            return;
        }
        UContentWidget C = Cast<UContentWidget>(W);
        if (C != nullptr && C.GetContent() != nullptr)
            CollectTexts(C.GetContent(), Out);
    }

    // -WSWorldTest: hide or show every layer icon widget (to tell drawing cost from script cost).
    void TestSetIconsVisible(bool bVisible)
    {
        for (FName Id : Registered)
        {
            UWorldMapElementWidget W = MapFindWidget(Id);
            if (W != nullptr)
                W.SetVisibility(bVisible ? ESlateVisibility::Visible : ESlateVisibility::Collapsed);
        }
    }

    // -WSWorldTest: the shown icon of a kind nearest to a spot.
    FName NearestElement(const FString& Kind, FVector Spot) const
    {
        FName Best;
        float BestD = MAX_flt;
        for (const FWSWorldPoint& P : Points)
        {
            if (P.Kind != Kind || !Registered.Contains(P.ElementId))
                continue;
            const float D = float(P.Location.Dist2D(Spot));
            if (D < BestD)
            {
                BestD = D;
                Best = P.ElementId;
            }
        }
        return Best;
    }

    // -WSWorldTest: log the layers and one tooltip's worth of each kind.
    void DebugDump()
    {
        TMap<FString, int> Counts;
        for (const FWSWorldPoint& P : Points)
        {
            int N = 0;
            Counts.Find(P.Kind, N);
            Counts.Add(P.Kind, N + 1);
        }
        for (auto Pair : Counts)
            WSCoop::Info(f"WORLDTEST {Pair.Key}: {Pair.Value}");
        TSet<FString> Done;
        const float Luck = WSWorldLoot::LocalLuck();
        WSCoop::Info(f"WORLDTEST luck {Luck}");
        for (const FWSWorldPoint& P : Points)
        {
            if (Done.Contains(P.Kind))
                continue;
            Done.Add(P.Kind);
            WSCoop::Info(f"WORLDTEST {P.Kind} '{P.Title}' at {P.Location} dungeon={P.Dungeon}");
            FString Loot = P.Loot;
            int LvMin = 1;
            int LvMax = 1;
            if (!P.Spawns.IsEmpty())
            {
                TArray<FWSSpawnEntry> Entries = SpawnEntries(P.Spawns);
                if (Entries.Num() > 0)
                {
                    Loot = Creature(Entries[0].ClassPath).Loot;
                    LvMin = Entries[0].LvMin;
                    LvMax = Entries[0].LvMax;
                }
            }
            for (const FWSDrop& D : WSWorldLoot::Drops(Loot, Luck, LvMin, LvMax))
                WSCoop::Info(f"WORLDTEST   {D.Name} x{D.AmountMin}-{D.AmountMax} {WSWorldLoot::Percent(D.Chance)}");
        }
    }
};
