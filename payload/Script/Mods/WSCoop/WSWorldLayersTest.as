// Developer check for the map layers (-WSWorldTest): turns every layer on, opens the world map, hovers the nearest
// chest, satchel, enemy, wild familiar and dungeon portal icon (screenshots via "UITOUR SHOT" lines), pins the chest
// and the portal, closes the map so the compass shows the pins, then logs "UITOUR done". -WSWorldTestUnpin also
// clicks the pins again at the end (they should go away).

UCLASS()
class UWSWorldLayersTest : UScriptWorldSubsystem
{
    private bool bChecked = false;
    private bool bOn = false;
    private float Clock = 0;
    private float Wait = 0;
    private int Step = 0;
    private UFullscreenMenuWidget MapMenu;
    private TArray<FString> HoverKinds;
    private TArray<FName> Pinned;
    private bool bHoverShot = false;
    private int PerfPhase = 0;
    private int CollapsePhase = 0;
    private float FrameTime = 0;
    private int Frames = 0;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (!bChecked)
        {
            bChecked = true;
            bOn = System::ParseParam(System::GetCommandLine(), "WSWorldTest");
            HoverKinds.Add("chest");
            HoverKinds.Add("satchel");
            HoverKinds.Add("enemy");
            HoverKinds.Add("creature");
            HoverKinds.Add("portal");
        }
        if (!bOn || Step < 0)
            return;
        APlayerCharacter Player = Cast<APlayerCharacter>(Gameplay::GetPlayerPawn(0));
        AHercHUD HUD = Game::GetHUD();
        UWSWorldLayers Layers = UWSWorldLayers::Get();
        if (Player == nullptr || HUD == nullptr || Layers == nullptr)
            return;
        Clock += DeltaTime;
        FrameTime += DeltaTime;
        Frames++;
        if (Clock < Wait)
            return;
        Clock = 0;
        const float WSFrameTime = FrameTime;
        const int WSFrames = Frames;
        FrameTime = 0;
        Frames = 0;
        if (Step == 0)
        {
            // A listen host (new character in the tutorial) goes to the start island first.
            if (System::IsServer())
            {
                TArray<FString> F;
                WSDS::Param("WSWorldTestAt", "208084,83829,8700").ParseIntoArray(F, ",", true);
                if (F.Num() == 3)
                    WSAdmin::AdminTeleport(Player, FVector(String::Conv_StringToDouble(F[0]), String::Conv_StringToDouble(F[1]), String::Conv_StringToDouble(F[2])), Player.GetActorRotation());
            }
            Wait = 25.0;
            Step = 1;
            WSCoop::Info("WORLDTEST waiting for the world to settle");
            return;
        }
        if (Step == 1)
        {
            // Frame rate with the map open: no layers, then every layer (once its icons exist).
            if (PerfPhase == 0)
            {
                for (const FString& K : WSWorldLayers::Layers())
                    Layers.SetOn(K, false);
                OpenMap(Player, HUD);
                Wait = 8.0;
                PerfPhase = 1;
                return;
            }
            if (PerfPhase == 1)
            {
                WSCoop::Info(f"WORLDTEST fps with the map open, no layers: {WSFrames / Math::Max(WSFrameTime, 0.001):.1}");
                for (const FString& K : WSWorldLayers::Layers())
                    Layers.SetOn(K, true);
                Layers.SetOn("hideopened", false);
                Wait = 6.0;
                PerfPhase = 2;
                return;
            }
            WSCoop::Info(f"WORLDTEST fps while the layer icons are made: {WSFrames / Math::Max(WSFrameTime, 0.001):.1}");
            Wait = 8.0;
            Step = 2;
            return;
        }
        if (Step == 2 && CollapsePhase == 0 && System::ParseParam(System::GetCommandLine(), "WSWorldTestCollapse"))
        {
            WSCoop::Info(f"WORLDTEST fps all layers before collapsing: {WSFrames / Math::Max(WSFrameTime, 0.001):.1}");
            Layers.TestSetIconsVisible(false);
            CollapsePhase = 1;
            Wait = 6.0;
            return;
        }
        if (Step == 2 && CollapsePhase == 1)
        {
            WSCoop::Info(f"WORLDTEST fps with the layer icons collapsed: {WSFrames / Math::Max(WSFrameTime, 0.001):.1}");
            Layers.TestSetIconsVisible(true);
            CollapsePhase = 2;
            Wait = 6.0;
            return;
        }
        if (Step == 2)
        {
            Layers.DebugDump();
            WSCoop::Info(f"WORLDTEST fps with the map open, all layers: {WSFrames / Math::Max(WSFrameTime, 0.001):.1} ({WSFrames} frames)");
            WSCoop::Info("UITOUR SHOT map layers");
            Wait = 3.0;
            Step = 3;
            return;
        }
        // Hover one icon of each kind, nearest first.
        if (Step >= 3 && Step < 3 + HoverKinds.Num())
        {
            const FString Kind = HoverKinds[Step - 3];
            FName Id = Layers.NearestElement(Kind, Player.GetActorLocation());
            UWorldMapElementWidget Widget = Layers.MapFindWidget(Id);
            WSCoop::Info(f"WORLDTEST hover {Kind}: {Id} widget={Widget != nullptr}");
            if (Widget != nullptr && !bHoverShot)
            {
                Widget.OnHovered();
                if (Kind == "chest" || Kind == "portal")
                    Pinned.Add(Id);
                bHoverShot = true;
                Wait = 2.5; // the game's tooltip delay
                return;
            }
            if (Widget != nullptr)
            {
                Layers.DebugTooltip();
                WSCoop::Info(f"UITOUR SHOT hover {Kind}");
                Widget.OnUnhovered();
            }
            bHoverShot = false;
            Wait = 2.0;
            Step++;
            return;
        }
        if (Step == 3 + HoverKinds.Num())
        {
            AWorldMapManager MapManager = AGameManager::Get(AWorldMapManager);
            // A hearth: hover and pin it too.
            if (MapManager != nullptr)
            {
                for (const FRegisteredWorldMapElement& E : MapManager.GetRegisteredMapElements())
                {
                    if (E.Info.Generic.Category != GameplayTags::WorldMapElement_Hearth)
                        continue;
                    UWorldMapElementWidget HearthWidget = Layers.MapFindWidget(E.UniqueId);
                    if (HearthWidget != nullptr)
                        HearthWidget.OnHovered();
                    Pinned.Add(E.UniqueId);
                    WSCoop::Info(f"WORLDTEST hearth {E.UniqueId} '{E.Info.Generic.Name}' widget={HearthWidget != nullptr}");
                    break;
                }
            }
            for (FName Id : Pinned)
            {
                FRegisteredWorldMapElement Element;
                if (MapManager != nullptr && MapManager.FindRegisteredElementById(Id, Element))
                    WSCoop::Info(f"WORLDTEST click {Id}: handled={WSWorldLayers::OnElementClicked(Element, Player)}");
            }
            Wait = 3.0;
            Step++;
            return;
        }
        if (Step == 4 + HoverKinds.Num())
        {
            Layers.DebugTooltip();
            WSCoop::Info("UITOUR SHOT map pinned");
            Wait = 3.0;
            Step++;
            return;
        }
        if (Step == 5 + HoverKinds.Num())
        {
            if (MapMenu != nullptr)
                MapMenu.DeactivateWidget();
            Wait = 4.0;
            Step++;
            return;
        }
        if (Step == 6 + HoverKinds.Num())
        {
            WSCoop::Info(f"WORLDTEST fps with the map closed: {WSFrames / Math::Max(WSFrameTime, 0.001):.1}");
            WSCoop::Info("UITOUR SHOT compass pins");
            Wait = 3.0;
            Step++;
            return;
        }
        if (System::ParseParam(System::GetCommandLine(), "WSWorldTestUnpin"))
        {
            AWorldMapManager MapManager = AGameManager::Get(AWorldMapManager);
            for (FName Id : Pinned)
            {
                FRegisteredWorldMapElement Element;
                if (MapManager != nullptr && MapManager.FindRegisteredElementById(Id, Element))
                    WSCoop::Info(f"WORLDTEST unpin {Id}: handled={WSWorldLayers::OnElementClicked(Element, Player)}");
            }
        }
        WSCoop::Info("UITOUR done");
        Step = -1;
    }

    private void OpenMap(APlayerCharacter Player, AHercHUD HUD)
    {
        if (Player.AbilityComp == nullptr)
            return;
        for (auto Spec : Player.AbilityComp.ActivatableAbilities.Items)
        {
            UMapToggleAbility Toggle = Cast<UMapToggleAbility>(Spec.Ability);
            if (Toggle == nullptr)
                continue;
            MapMenu = Cast<UFullscreenMenuWidget>(HUD.PushWidgetToLayer(Toggle.FullscreenMenuWidgetClass, EUILayer::Menu));
            if (MapMenu != nullptr)
                MapMenu.SwitchToTarget(Toggle.WorldMapWidgetClass, true);
            return;
        }
    }
};
