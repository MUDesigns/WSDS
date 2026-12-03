// WitchspireCoopOverhaul - "Track in game" links on the wsdsmaps.com wiki.
//
// A wiki link opens wscoop-update://track/<kind>/<id>; WSCoopUpdater.exe writes "<unix seconds>|<kind>|<id>" to
// <Saved>/WSCoop/track.txt and exits. This game checks the file every second and hands a new request to the map
// layers (UWSWorldLayers.TrackRequest), which pin the nearest places on the compass. Kinds: item (item tag),
// creature (class path), point (chest/satchel id), dungeon (dungeon tag), gather (gatherable kind key).
// Requests older than two minutes are ignored (a link clicked while the game was closed).

namespace WSWikiTrack
{
    FString FilePath()
    {
        return f"{Paths::ProjectSavedDir()}WSCoop/track.txt";
    }
}

UCLASS()
class UWSWikiTrack : UScriptWorldSubsystem
{
    private float Clock = 0;
    private FString LastLine;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (WSDS::IsHeadlessHost())
            return;
        Clock += DeltaTime;
        if (Clock < 1.0)
            return;
        Clock = 0;
        APlayerController PC = Gameplay::GetPlayerController(0);
        if (PC == nullptr || PC.GetControlledPawn() == nullptr)
            return;
        FString Text;
        if (!Paths::FileExists(WSWikiTrack::FilePath()) || !FFileHelper::LoadFileToString(Text, WSWikiTrack::FilePath()))
            return;
        const FString Line = Text.TrimStartAndEnd();
        if (Line.IsEmpty() || Line == LastLine)
            return;
        LastLine = Line;
        TArray<FString> F;
        Line.ParseIntoArray(F, "|", false);
        if (F.Num() < 3)
            return;
        const int64 Stamp = String::Conv_StringToInt64(F[0]);
        const int64 Now = FDateTime::UtcNow().ToUnixTimestamp();
        if (Now - Stamp > 120)
            return;
        const FString Kind = F[1].ToLower();
        FString Value = F[2];
        for (int i = 3; i < F.Num(); i++)
            Value += "|" + F[i];
        WSCoop::Info(f"Wiki track: {Kind} {Value}");
        UWSWorldLayers Layers = UWSWorldLayers::Get();
        if (Layers != nullptr)
            Layers.TrackRequest(Kind, Value);
    }
}
