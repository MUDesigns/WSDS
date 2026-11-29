// WitchspireDedicatedServer - where every gatherable on the map is, for the gatherable tracker.
//
// The positions come from a survey of the whole map published on wsdsmaps.com; WSDS downloads them into
// <Saved>/WSDS/gatherables.txt (and sends `gatherreload` when they change). A player's game asks for the
// nearest gatherables of the kinds it tracks (WSServerGatherQuery) and gets them back (WSGatherPoints), without
// the pickups that player already gathered (still regrowing for them), so the compass can point at ones far
// away that the game has not loaded. Without the file the tracker shows only gatherables loaded nearby.
//
// File format, one entry per line:
//     K|<kind key>                                  (kind index = order of the K lines)
//     P|<kind index>|<x>|<y>|<z>|<actor name>

struct FWSGatherPoint
{
    UPROPERTY()
    FString Key;

    UPROPERTY()
    FString Id;

    UPROPERTY()
    FVector Location;
};

struct FWSGatherKindPoints
{
    TArray<FVector> Locations;
    TArray<FString> Ids;
};

namespace WSGatherData
{
    // Points sent per tracked kind (the game skips ones it sees are gathered and shows the nearest 3).
    const int PerKind = 6;
    const int MaxKinds = 30;
    const float MinQueryInterval = 1.5;
    // An unchanged answer is sent again only after this long (the answer is unreliable, so it is repeated).
    const float ResendUnchanged = 15.0;

    FString FilePath()
    {
        return f"{Paths::ProjectSavedDir()}WSDS/gatherables.txt";
    }

    // Server: answers a player's game (or the listen host's own tracker).
    void ServerQuery(APlayerController PC, const TArray<FString>& Keys)
    {
        UWSGatherDataSubsystem Data = UWSGatherDataSubsystem::Get();
        if (PC == nullptr || Data == nullptr)
            return;
        TArray<FWSGatherPoint> Points;
        bool bHasData = false;
        if (!Data.Answer(PC, Keys, Points, bHasData))
            return; // asked too often, or the same answer was sent a moment ago
        if (PC.IsLocalController())
        {
            UWSGatherTracker Tracker = UWSGatherTracker::Get();
            if (Tracker != nullptr)
                Tracker.ReceivePoints(Points, bHasData);
            return;
        }
        UWSIdentityComponent Channel = WSIdentity::GetComponent(PC);
        if (Channel != nullptr)
            Channel.WSGatherPoints(Points, bHasData);
    }
}

UCLASS()
class UWSGatherDataSubsystem : UScriptWorldSubsystem
{
    private TMap<FString, FWSGatherKindPoints> ByKind;
    private int NumPoints = 0;
    private bool bTriedLoad = false;
    private TMap<APlayerController, float> LastQuery;
    private TMap<APlayerController, FString> LastAnswer;
    private TMap<APlayerController, float> LastSent;

    bool HasData() const
    {
        return NumPoints > 0;
    }

    int PointCount() const
    {
        return NumPoints;
    }

    // Reads the file (again). Returns the number of points.
    int Load()
    {
        bTriedLoad = true;
        ByKind.Empty();
        NumPoints = 0;
        FString Text;
        if (!FFileHelper::LoadFileToString(Text, WSGatherData::FilePath()))
        {
            WSDS::Info("Gatherable positions: no gatherables.txt yet (the tracker shows only gatherables loaded nearby)");
            return 0;
        }
        TArray<FString> Lines;
        Text.ParseIntoArray(Lines, "
", true);
        TArray<FString> KindKeys;
        for (const FString& Line : Lines)
        {
            TArray<FString> F;
            Line.TrimStartAndEnd().ParseIntoArray(F, "|", false);
            if (F.Num() >= 2 && F[0] == "K")
            {
                KindKeys.Add(F[1]);
                continue;
            }
            if (F.Num() < 6 || F[0] != "P")
                continue;
            const int Kind = String::Conv_StringToInt(F[1]);
            if (!KindKeys.IsValidIndex(Kind))
                continue;
            const FVector L = FVector(String::Conv_StringToDouble(F[2]), String::Conv_StringToDouble(F[3]), String::Conv_StringToDouble(F[4]));
            FWSGatherKindPoints& List = ByKind.FindOrAdd(KindKeys[Kind]);
            List.Locations.Add(L);
            List.Ids.Add(F[5]);
            NumPoints++;
        }
        WSDS::Info(f"Gatherable positions: {NumPoints} gatherables of {ByKind.Num()} kinds loaded for the tracker");
        return NumPoints;
    }

    bool Answer(APlayerController PC, const TArray<FString>& Keys, TArray<FWSGatherPoint>& Out, bool& bHasData)
    {
        if (!bTriedLoad)
            Load();
        const float Now = float(System::GetGameTimeInSeconds());
        float Last = -100;
        if (LastQuery.Find(PC, Last) && Now - Last < WSGatherData::MinQueryInterval)
            return false;
        LastQuery.Add(PC, Now);
        bHasData = NumPoints > 0;
        APawn Pawn = PC.GetControlledPawn();
        if (!bHasData || Pawn == nullptr)
        {
            // "No positions" is worth telling only now and then.
            float SentAt = -100;
            if (LastSent.Find(PC, SentAt) && Now - SentAt < 60.0)
                return false;
            LastSent.Add(PC, Now);
            return true;
        }
        const FVector Here = Pawn.GetActorLocation();
        APlayerCharacter Player = Cast<APlayerCharacter>(Pawn);
        const FString PlayerKey = Player != nullptr ? WSCoop::PlayerKey(Player) : "";
        AWSCoopManager Manager = WSCoop::GetManager();
        const bool bPerPlayer = WSCoop::InstancedHarvest() && Manager != nullptr && !PlayerKey.IsEmpty();
        const int64 Unix = WSCoopLoot::NowUnix();
        for (int k = 0; k < Keys.Num() && k < WSGatherData::MaxKinds; k++)
        {
            FWSGatherKindPoints List;
            if (!ByKind.Find(Keys[k], List))
                continue;
            // Distances once, then pick the nearest PerKind (skipping pickups this player gathered).
            TArray<float> Dist;
            Dist.SetNum(List.Locations.Num());
            for (int i = 0; i < List.Locations.Num(); i++)
                Dist[i] = float(List.Locations[i].DistSquared(Here));
            TArray<int> Picked;
            for (int Pick = 0; Pick < WSGatherData::PerKind; Pick++)
            {
                int Best = -1;
                for (int i = 0; i < Dist.Num(); i++)
                {
                    if (Dist[i] < 0 || (Best >= 0 && Dist[i] >= Dist[Best]))
                        continue;
                    Best = i;
                }
                if (Best < 0)
                    break;
                Dist[Best] = -1;
                if (bPerPlayer && Manager.HasHarvested(List.Ids[Best], PlayerKey, Unix))
                {
                    Pick--;
                    continue;
                }
                FWSGatherPoint P;
                P.Key = Keys[k];
                P.Id = List.Ids[Best];
                P.Location = List.Locations[Best];
                Out.Add(P);
            }
        }
        // Skip an answer the game already has (it keeps showing it), but repeat it now and then.
        FString Signature = bHasData ? "1" : "0";
        for (const FWSGatherPoint& P : Out)
            Signature += P.Id;
        FString Previous;
        float SentAt = -100;
        LastSent.Find(PC, SentAt);
        if (LastAnswer.Find(PC, Previous) && Previous == Signature && Now - SentAt < WSGatherData::ResendUnchanged)
            return false;
        LastAnswer.Add(PC, Signature);
        LastSent.Add(PC, Now);
        return true;
    }

    UFUNCTION(BlueprintOverride)
    void OnWorldBeginPlay()
    {
        if (System::IsServer() && (System::IsDedicatedServer() || WSDS::IsHeadlessHost()))
            Load();
    }
};
