// WitchspireCoopOverhaul - global text chat.
//
// A chat box at the bottom left of the screen. Enter opens the chat line, Enter sends, Esc cancels; everyone online
// sees the message. The box also lists who joined or left, who died and what was pinged (with how far away it is
// from you). It hides while a full-screen menu is open (inventory, map, crafting stations, pause menu, character
// creator). The server keeps the last lines (AWSCoopManager.ChatLines, replicated, not saved), so a player who
// joins sees the recent ones. Setting: Coop.Chat. Admin `say <text>` also posts in the chat as "Server".

USTRUCT()
struct FWSChatLine
{
    UPROPERTY()
    int Id = 0;

    UPROPERTY()
    int Kind = 0;

    UPROPERTY()
    FString Name;

    UPROPERTY()
    FString Text;

    UPROPERTY()
    FVector Location;
};

// Server: a player the chat has announced (joined), for the "left" and "died" lines and the rate limits.
USTRUCT()
struct FWSChatPlayer
{
    UPROPERTY()
    APlayerState PS;

    UPROPERTY()
    FString Name;

    UPROPERTY()
    bool bAlive = true;

    UPROPERTY()
    float LastPing = -100;

    UPROPERTY()
    TArray<float> Sent;
};

namespace WSChat
{
    const int KindSay = 0;
    const int KindJoin = 1;
    const int KindLeave = 2;
    const int KindPing = 3;
    const int KindDeath = 4;
    const int KindServer = 5;

    const int MaxLength = 200;
    const int KeepLines = 40;
    const int MessagesPer10s = 5;
    const float PingLineEvery = 3.0;

    const FString TextStylePath = "/Game/UserInterface/Foundation/Text/Styles/Text/TextStyle_S4_Light.TextStyle_S4_Light_C";
    const FString NameStylePath = "/Game/UserInterface/Foundation/Text/Styles/Text/TextStyle_S4_Light_Bold.TextStyle_S4_Light_Bold_C";

    bool Enabled() { return WSCoop::Flag("Chat", true); }

    bool ServerAllows()
    {
        AWSCoopManager Manager = WSCoop::GetManager();
        return Manager != nullptr && Manager.bChatEnabled;
    }

    // One line of text, trimmed and cut to MaxLength.
    FString Clean(const FString& Raw)
    {
        FString S = Raw.Left(MaxLength * 2).Replace("\r", " ").Replace("\n", " ").Replace("\t", " ").TrimStartAndEnd();
        if (S.Len() > MaxLength)
            S = S.Left(MaxLength);
        return S;
    }

    // Server: adds a line everyone sees.
    void Post(int Kind, const FString& Name, const FString& Text, FVector Location = FVector::ZeroVector)
    {
        if (!System::IsServer() || !Enabled())
            return;
        AWSCoopManager Manager = WSCoop::GetManager();
        if (Manager == nullptr)
            return;
        Manager.AddChatLine(Kind, Name, Text, Location);
        WSCoop::Info(f"Chat: {Describe(Kind, Name, Text)}");
    }

    FString Describe(int Kind, const FString& Name, const FString& Text)
    {
        if (Kind == KindJoin)
            return f"{Name} joined";
        if (Kind == KindLeave)
            return f"{Name} left";
        if (Kind == KindDeath)
            return f"{Name} died";
        if (Kind == KindPing)
            return f"{Name} pinged {Text}";
        if (Kind == KindServer)
            return f"[Server] {Text}";
        return f"{Name}: {Text}";
    }

    // What a ping label reads like in a sentence.
    FString PingWords(const FString& Label)
    {
        if (Label == "Look here")
            return "a spot";
        if (Label == "Enemy")
            return "an enemy";
        if (Label == "Creature")
            return "a creature";
        return Label;
    }

    // Client: send a message (from the chat line).
    void Send(const FString& Raw)
    {
        const FString Text = Clean(Raw);
        APlayerController PC = Gameplay::GetPlayerController(0);
        if (Text.IsEmpty() || PC == nullptr)
            return;
        if (System::IsServer())
        {
            ServerSay(PC, Text);
            return;
        }
        UWSIdentityComponent Channel = WSIdentity::GetComponent(PC);
        if (Channel != nullptr)
            Channel.WSServerChat(Text);
        else
            WSCoop::Info("Chat: no channel to the server, message not sent");
    }

    // Server: a player sent a message.
    void ServerSay(APlayerController PC, const FString& Raw)
    {
        if (!System::IsServer() || PC == nullptr || !Enabled())
            return;
        APlayerCharacter Player = Cast<APlayerCharacter>(PC.GetControlledPawn());
        if (Player == nullptr)
            return; // still joining or creating a character
        const FString Text = Clean(Raw);
        if (Text.IsEmpty())
            return;
        UWSChatServer Server = UWSChatServer::Get();
        if (Server != nullptr && !Server.AllowMessage(PC.PlayerState))
        {
            WSCoop::Notify(Player, "You are sending messages too fast. Wait a few seconds.", "Chat");
            return;
        }
        Post(KindSay, WSCoop::PlayerName(Player), Text);
    }

    // Server: the game's own ping happened (from WSMapMarkers::OnVanillaPing).
    void OnPing(APlayerCharacter Player, AActor Target, FVector Location)
    {
        if (!System::IsServer() || Player == nullptr || !Enabled())
            return;
        UWSChatServer Server = UWSChatServer::Get();
        if (Server == nullptr || !Server.AllowPing(Player.PlayerState))
            return;
        Post(KindPing, WSCoop::PlayerName(Player), PingWords(WSMapMarkers::PingLabel(Player, Target, Location)), Location);
    }

    // Client: a full-screen menu is open (the chat box hides).
    bool MenuOpen()
    {
        return !OpenMenu().IsEmpty();
    }

    // Client: what is open that hides the chat box, "" if nothing.
    FString OpenMenu()
    {
        AHercHUD HUD = Game::GetHUD();
        if (HUD == nullptr || HUD.GameLayout == nullptr)
            return "no HUD";
        if (HUD.HUDWidget != nullptr && HUD.HUDWidget.GetVisibility() == ESlateVisibility::Hidden)
            return "HUD turned off";
        if (HUD.Widget_PlayerInventory != nullptr && HUD.Widget_PlayerInventory.IsActivated())
            return "inventory";
        TArray<EUILayer> Layers;
        Layers.Add(EUILayer::GameMenu);
        Layers.Add(EUILayer::GameModal);
        Layers.Add(EUILayer::Menu);
        Layers.Add(EUILayer::MenuModal);
        for (EUILayer Layer : Layers)
        {
            UHercActivatableWidget Widget = HUD.GetActiveWidgetInLayer(Layer);
            if (Widget != nullptr && Widget.IsActivated())
                return f"{Layer}: {Widget.Class.GetName()}";
        }
        UCharacterCreationWidget Creation = Cast<UCharacterCreationWidget>(HUD.GetActiveWidgetInLayer(EUILayer::Game));
        if (Creation != nullptr && Creation.IsActivated())
            return "character creator";
        return "";
    }

    // Client: Esc while typing closes the chat line instead of opening the pause menu (TogglePauseMenuAbility).
    bool ConsumeEscape()
    {
        UWSChatView View = UWSChatView::Get();
        return View != nullptr && View.CancelTyping();
    }

    bool Debug()
    {
        return System::ParseParam(System::GetCommandLine(), "WSChatTest") || System::ParseParam(System::GetCommandLine(), "WSLayoutCheck");
    }
}

// Server: joins, leaves and deaths, rate limits, and the setting for the games' UI.
UCLASS()
class UWSChatServer : UScriptWorldSubsystem
{
    UPROPERTY()
    TArray<FWSChatPlayer> Players;

    private float Clock = 0;
    private bool bFlagSet = false;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (!System::IsServer())
            return;
        AWSCoopManager Manager = WSCoop::GetManager();
        if (Manager == nullptr)
            return;
        if (!bFlagSet)
        {
            Manager.bChatEnabled = WSChat::Enabled();
            bFlagSet = true;
        }
        Clock += DeltaTime;
        if (Clock < 0.25)
            return;
        Clock = 0;
        if (Manager.bChatEnabled)
            Watch();
    }

    private int Find(const APlayerState PS) const
    {
        for (int i = 0; i < Players.Num(); i++)
        {
            if (Players[i].PS == PS)
                return i;
        }
        return -1;
    }

    private void Watch()
    {
        AGameStateBase GameState = Gameplay::GetGameState();
        if (GameState == nullptr)
            return;
        for (APlayerState PS : GameState.PlayerArray)
        {
            if (PS == nullptr || PS.IsSpectator())
                continue;
            APlayerCharacter Player = Cast<APlayerCharacter>(PS.GetPawn());
            if (Player == nullptr)
                continue; // joining, or in the character creator
            const FString PlayerName = PS.GetPlayerName();
            const bool bAlive = Player.IsAlive();
            const int i = Find(PS);
            if (i < 0)
            {
                FWSChatPlayer Entry;
                Entry.PS = PS;
                Entry.Name = PlayerName;
                Entry.bAlive = bAlive;
                Players.Add(Entry);
                // The host of a game it plays itself doesn't "join".
                APlayerController PC = PS.GetPlayerController();
                if (PC == nullptr || !PC.IsLocalController())
                    WSChat::Post(WSChat::KindJoin, PlayerName, "");
                continue;
            }
            if (!PlayerName.IsEmpty())
                Players[i].Name = PlayerName;
            if (Players[i].bAlive && !bAlive)
                WSChat::Post(WSChat::KindDeath, Players[i].Name, "", Player.GetActorLocation());
            Players[i].bAlive = bAlive;
        }
        for (int i = Players.Num() - 1; i >= 0; i--)
        {
            if (!IsValid(Players[i].PS) || !GameState.PlayerArray.Contains(Players[i].PS))
            {
                WSChat::Post(WSChat::KindLeave, Players[i].Name, "");
                Players.RemoveAt(i);
            }
        }
    }

    bool AllowMessage(const APlayerState PS)
    {
        const int i = Find(PS);
        if (i < 0)
            return true;
        const float Now = float(System::GetGameTimeInSeconds());
        for (int k = Players[i].Sent.Num() - 1; k >= 0; k--)
        {
            if (Now - Players[i].Sent[k] > 10.0)
                Players[i].Sent.RemoveAt(k);
        }
        if (Players[i].Sent.Num() >= WSChat::MessagesPer10s)
            return false;
        Players[i].Sent.Add(Now);
        return true;
    }

    bool AllowPing(const APlayerState PS)
    {
        const int i = Find(PS);
        if (i < 0)
            return true;
        const float Now = float(System::GetGameTimeInSeconds());
        if (Now - Players[i].LastPing < WSChat::PingLineEvery)
            return false;
        Players[i].LastPing = Now;
        return true;
    }
};

// Client: the chat box.
UCLASS()
class UWSChatView : UScriptWorldSubsystem
{
    private UHUDWidget BuiltFor;
    private UBorder Panel;
    private UVerticalBox Lines;
    private UBorder InputFrame;
    private UEditableText Input;
    private UTextBlock Hint;
    private TSubclassOf<UCommonTextStyle> TextStyle;
    private TSubclassOf<UCommonTextStyle> NameStyle;

    private bool bShown = false;
    private bool bTyping = false;
    private float TypingSince = 0;
    private int ShownLastId = -1;
    private bool bShownTyping = false;
    private float LastNewAt = -100;
    private float RefreshClock = 0;
    private float Opacity = 1.0;

    // Developer test (-WSChatTest): says hello once, 20 s after spawning.
    private float SpawnedFor = 0;
    private bool bTestSaid = false;

    const int LinesIdle = 8;
    const int LinesTyping = 14;
    const float BoxWidth = 430;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (WSDS::IsHeadlessHost())
            return;
        APlayerController PC = Gameplay::GetPlayerController(0);
        AWSCoopManager Manager = WSCoop::GetManager();
        const bool bPlaying = PC != nullptr && Cast<APlayerCharacter>(PC.GetControlledPawn()) != nullptr && Manager != nullptr && Manager.bChatEnabled;
        const FString Menu = bPlaying ? WSChat::OpenMenu() : "";
        const bool bWanted = bPlaying && Menu.IsEmpty();
        if (!bWanted)
        {
            if (bTyping)
                StopTyping();
            Hide(bPlaying ? f"menu open: {Menu}" : "not playing");
            if (!bPlaying)
                SpawnedFor = 0;
            return;
        }
        UHUDWidget HUD = Game::GetHUDWidget();
        if (HUD == nullptr)
            return;
        if (Panel == nullptr || !IsValid(Panel) || BuiltFor != HUD)
            Build(HUD);
        if (Panel == nullptr)
            return;
        Show();

        const float Now = float(System::GetGameTimeInSeconds());
        if (!bTyping && PC.WasInputKeyJustPressed(EKeys::Enter))
            StartTyping();
        else if (bTyping && Now - TypingSince > 0.3 && !Input.HasKeyboardFocus())
        {
            if (WSChat::Debug())
                WSCoop::Info("Chat: the chat line lost focus");
            StopTyping();
        }

        const int LastId = Manager.ChatLines.Num() > 0 ? Manager.ChatLines.Last().Id : 0;
        RefreshClock += DeltaTime;
        if (LastId != ShownLastId || bTyping != bShownTyping || RefreshClock > 1.0)
        {
            if (ShownLastId >= 0 && LastId != ShownLastId)
                LastNewAt = Now;
            if (WSChat::Debug() && LastId != ShownLastId)
            {
                for (const FWSChatLine& Line : Manager.ChatLines)
                {
                    if (Line.Id > ShownLastId)
                        WSCoop::Info(f"CHAT LINE {Line.Id} {WSChat::Describe(Line.Kind, Line.Name, Line.Text)}");
                }
            }
            const bool bLinesChanged = LastId != ShownLastId;
            if (bLinesChanged)
                Sync(Manager, PC);
            if (bLinesChanged || bTyping != bShownTyping)
                ApplyRowVisibility();
            if (RefreshClock > 1.0)
            {
                UpdatePingDistances(PC);
                RefreshClock = 0;
            }
            ShownLastId = LastId;
            bShownTyping = bTyping;
        }

        // Bright while typing or right after a new line, dimmer when nothing is happening.
        const float Target = (bTyping || Now - LastNewAt < 15.0) ? 1.0 : 0.55;
        Opacity = Math::FInterpConstantTo(Opacity, Target, DeltaTime, 1.5);
        Panel.SetRenderOpacity(Opacity);

        SpawnedFor += DeltaTime;
        if (!bTestSaid && SpawnedFor > 20.0 && System::ParseParam(System::GetCommandLine(), "WSChatTest"))
        {
            bTestSaid = true;
            const FString Me = PC.PlayerState != nullptr ? PC.PlayerState.GetPlayerName() : "?";
            WSCoop::Info("CHATTEST sending a message");
            WSChat::Send(f"Hello from {Me}! This is a longer test message to check that the chat box wraps long lines nicely.");
        }
    }

    private void Show()
    {
        if (bShown)
            return;
        Panel.SetVisibility(ESlateVisibility::HitTestInvisible);
        bShown = true;
        if (WSChat::Debug())
            WSCoop::Info("Chat: box shown");
    }

    private void Hide(const FString& Why)
    {
        if (!bShown)
            return;
        if (Panel != nullptr && IsValid(Panel))
            Panel.SetVisibility(ESlateVisibility::Collapsed);
        bShown = false;
        if (WSChat::Debug())
            WSCoop::Info(f"Chat: box hidden ({Why})");
    }

    private void Build(UHUDWidget HUD)
    {
        BuiltFor = HUD;
        Panel = nullptr;
        UPanelWidget Root = Cast<UPanelWidget>(HUD.GetRootWidget());
        if (Root == nullptr)
            return;
        TextStyle = Cast<UClass>(LoadObject(UClass, WSChat::TextStylePath));
        NameStyle = Cast<UClass>(LoadObject(UClass, WSChat::NameStylePath));
        if (TextStyle == nullptr)
            TextStyle = Cast<UClass>(LoadObject(UClass, WSMapMarkers::CompassLabelStylePath));
        if (NameStyle == nullptr)
            NameStyle = TextStyle;

        Panel = NewObject(HUD, UBorder);
        Panel.SetBrushColor(FLinearColor(0.03, 0.02, 0.07, 0.62));
        Panel.SetPadding(FMargin(14, 10, 14, 10));
        USizeBox Size = NewObject(HUD, USizeBox);
        Size.SetWidthOverride(BoxWidth);
        UVerticalBox Column = NewObject(HUD, UVerticalBox);
        Size.SetContent(Column);
        Panel.SetContent(Size);

        Lines = NewObject(HUD, UVerticalBox);
        Column.AddChildToVerticalBox(Lines);
        RowLines.Empty();
        RowWidgets.Empty();
        RowPings.Empty();

        InputFrame = NewObject(HUD, UBorder);
        InputFrame.SetBrushColor(FLinearColor(1, 1, 1, 0.1));
        InputFrame.SetPadding(FMargin(8, 4, 8, 4));
        Input = NewObject(HUD, UEditableText);
        Input.SetHintText(FText::FromString("Say something to everyone..."));
        Input.SetClearKeyboardFocusOnCommit(true);
        StyleInput();
        Input.OnTextCommitted.AddUFunction(this, n"OnCommitted");
        InputFrame.SetContent(Input);
        InputFrame.SetVisibility(ESlateVisibility::Collapsed);
        UVerticalBoxSlot InputSlot = Column.AddChildToVerticalBox(InputFrame);
        InputSlot.SetPadding(FMargin(0, 6, 0, 0));

        Hint = MakeText(Column, "Press Enter to chat", false, FLinearColor(0.75, 0.72, 0.85, 0.8));
        UVerticalBoxSlot HintSlot = Column.AddChildToVerticalBox(Hint);
        HintSlot.SetPadding(FMargin(0, 4, 0, 0));

        UPanelSlot PanelSlot = Root.AddChild(Panel);
        UCanvasPanelSlot AsCanvas = Cast<UCanvasPanelSlot>(PanelSlot);
        UOverlaySlot AsOverlay = Cast<UOverlaySlot>(PanelSlot);
        // Bottom left: the HUD has nothing there (the bottom right holds the hotbar and the familiar).
        if (AsCanvas != nullptr)
        {
            FAnchors Anchors;
            Anchors.Minimum = FVector2D(0.0, 1.0);
            Anchors.Maximum = FVector2D(0.0, 1.0);
            AsCanvas.SetAnchors(Anchors);
            AsCanvas.SetAlignment(FVector2D(0.0, 1.0));
            AsCanvas.SetAutoSize(true);
            AsCanvas.SetPosition(FVector2D(40, -36));
            AsCanvas.SetZOrder(90);
        }
        else if (AsOverlay != nullptr)
        {
            AsOverlay.SetHorizontalAlignment(EHorizontalAlignment::HAlign_Left);
            AsOverlay.SetVerticalAlignment(EVerticalAlignment::VAlign_Bottom);
            AsOverlay.SetPadding(FMargin(40, 0, 0, 36));
        }
        Panel.SetVisibility(ESlateVisibility::Collapsed);
        bShown = false;
        ShownLastId = -1;
        WSUILayout::Track(Panel, "chat box", "hud");
        WSCoop::Info(f"Chat: box added to the HUD ({Root.Class.GetName()})");
    }

    // The chat line in the same font and colour as the chat text.
    private void StyleInput()
    {
        UTextBlock Sample = NewObject(BuiltFor, UTextBlock);
        if (TextStyle != nullptr)
            Sample.ApplyStyle(TextStyle);
        FEditableTextStyle Style = Input.WidgetStyle;
        Style.Font = Sample.Font;
        Style.ColorAndOpacity = FSlateColor(FLinearColor(1, 1, 1, 1));
        Input.WidgetStyle = Style;
    }

    private UTextBlock MakeText(UWidget Within, const FString& Value, bool bName, FLinearColor Color)
    {
        UTextBlock T = NewObject(Within, UTextBlock);
        TSubclassOf<UCommonTextStyle> Style = bName ? NameStyle : TextStyle;
        if (Style != nullptr)
            T.ApplyStyle(Style);
        T.SetText(FText::FromString(Value));
        T.SetColorAndOpacity(FSlateColor(Color));
        T.SetShadowOffset(FVector2D(1, 1));
        T.SetShadowColorAndOpacity(FLinearColor(0, 0, 0, 0.85));
        return T;
    }

    private FLinearColor NameColor(const FString& Who, bool bMe)
    {
        if (bMe)
            return FLinearColor(0.6, 1.0, 0.65, 1);
        TArray<FLinearColor> Palette;
        Palette.Add(FLinearColor(1.0, 0.8, 0.45, 1));
        Palette.Add(FLinearColor(0.55, 0.85, 1.0, 1));
        Palette.Add(FLinearColor(1.0, 0.6, 0.85, 1));
        Palette.Add(FLinearColor(0.75, 0.65, 1.0, 1));
        Palette.Add(FLinearColor(0.6, 1.0, 0.9, 1));
        Palette.Add(FLinearColor(1.0, 0.7, 0.55, 1));
        int Hash = int(Who.GetHash() % 6);
        if (Hash < 0)
            Hash += 6;
        return Palette[Hash];
    }

    // Rows on screen, oldest first: the line each shows, and for a ping the text block whose distance is kept up to
    // date. Rows are only added and removed, never rebuilt, so the box doesn't flicker.
    private TArray<FWSChatLine> RowLines;
    private TArray<UWidget> RowWidgets;
    private TArray<UTextBlock> RowPings;

    private void Sync(AWSCoopManager Manager, APlayerController PC)
    {
        const int Num = Manager.ChatLines.Num();
        const int NewestShown = RowLines.Num() > 0 ? RowLines.Last().Id : 0;
        // Ids start again when the server restarts (and in a new world): start over.
        if (Num == 0 || Manager.ChatLines.Last().Id < NewestShown)
            ClearRows();
        const int FirstKept = Num > LinesTyping ? Manager.ChatLines[Num - LinesTyping].Id : 0;
        while (RowLines.Num() > 0 && RowLines[0].Id < FirstKept)
        {
            Lines.RemoveChild(RowWidgets[0]);
            RowLines.RemoveAt(0);
            RowWidgets.RemoveAt(0);
            RowPings.RemoveAt(0);
        }
        const int Newest = RowLines.Num() > 0 ? RowLines.Last().Id : 0;
        const FString MyName = PC.PlayerState != nullptr ? PC.PlayerState.GetPlayerName() : "";
        for (int i = Math::Max(0, Num - LinesTyping); i < Num; i++)
        {
            if (Manager.ChatLines[i].Id > Newest)
                AddLine(Manager.ChatLines[i], MyName, PC.GetControlledPawn());
        }
    }

    private void ClearRows()
    {
        Lines.ClearChildren();
        RowLines.Empty();
        RowWidgets.Empty();
        RowPings.Empty();
    }

    // The newest LinesIdle rows, or LinesTyping while typing.
    private void ApplyRowVisibility()
    {
        const int Count = bTyping ? LinesTyping : LinesIdle;
        for (int i = 0; i < RowWidgets.Num(); i++)
        {
            const ESlateVisibility Wanted = i >= RowWidgets.Num() - Count ? ESlateVisibility::HitTestInvisible : ESlateVisibility::Collapsed;
            if (RowWidgets[i].GetVisibility() != Wanted)
                RowWidgets[i].SetVisibility(Wanted);
        }
        const ESlateVisibility Box = RowWidgets.Num() > 0 ? ESlateVisibility::HitTestInvisible : ESlateVisibility::Collapsed;
        if (Lines.GetVisibility() != Box)
            Lines.SetVisibility(Box);
    }

    private FString PingText(const FWSChatLine& Line, APawn Me)
    {
        FString Text = WSChat::Describe(Line.Kind, Line.Name, Line.Text);
        if (Me != nullptr && !Line.Location.IsNearlyZero())
        {
            const int Meters = int(Me.GetActorLocation().Dist2D(Line.Location) / 100.0);
            const FString Dir = WSPlayerList::Direction(Me.GetActorLocation(), Line.Location);
            Text += Dir.IsEmpty() ? f" ({Meters} m)" : f" ({Meters} m {Dir})";
        }
        return Text;
    }

    private void UpdatePingDistances(APlayerController PC)
    {
        for (int i = 0; i < RowPings.Num(); i++)
        {
            if (RowPings[i] == nullptr)
                continue;
            const FString Text = PingText(RowLines[i], PC.GetControlledPawn());
            if (RowPings[i].GetText().ToString() != Text)
                RowPings[i].SetText(FText::FromString(Text));
        }
    }

    private void AddLine(const FWSChatLine& Line, const FString& MyName, APawn Me)
    {
        UWidget Added;
        UTextBlock Ping = nullptr;
        if (Line.Kind == WSChat::KindSay)
        {
            UHorizontalBox Row = NewObject(Lines, UHorizontalBox);
            UTextBlock Who = MakeText(Row, f"{Line.Name}: ", true, NameColor(Line.Name, Line.Name == MyName));
            UHorizontalBoxSlot NameSlot = Row.AddChildToHorizontalBox(Who);
            NameSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Top);
            UTextBlock Message = MakeText(Row, Line.Text, false, FLinearColor(1, 1, 1, 1));
            Message.AutoWrapText = true;
            UHorizontalBoxSlot MessageSlot = Row.AddChildToHorizontalBox(Message);
            FSlateChildSize Fill;
            Fill.SizeRule = ESlateSizeRule::Fill;
            MessageSlot.SetSize(Fill);
            Added = Row;
        }
        else
        {
            FString Text = WSChat::Describe(Line.Kind, Line.Name, Line.Text);
            FLinearColor Color = FLinearColor(0.8, 0.8, 0.85, 1);
            if (Line.Kind == WSChat::KindJoin)
                Color = FLinearColor(0.55, 0.95, 0.6, 1);
            else if (Line.Kind == WSChat::KindLeave)
                Color = FLinearColor(0.7, 0.7, 0.75, 1);
            else if (Line.Kind == WSChat::KindDeath)
                Color = FLinearColor(1.0, 0.45, 0.42, 1);
            else if (Line.Kind == WSChat::KindServer)
                Color = FLinearColor(1.0, 0.85, 0.4, 1);
            else if (Line.Kind == WSChat::KindPing)
            {
                Color = FLinearColor(1.0, 0.92, 0.55, 1);
                Text = PingText(Line, Me);
            }
            UTextBlock T = MakeText(Lines, Text, Line.Kind == WSChat::KindServer, Color);
            T.AutoWrapText = true;
            if (Line.Kind == WSChat::KindPing)
                Ping = T;
            Added = T;
        }
        UVerticalBoxSlot RowSlot = Lines.AddChildToVerticalBox(Added);
        RowSlot.SetPadding(FMargin(0, 1, 0, 1));
        RowLines.Add(Line);
        RowWidgets.Add(Added);
        RowPings.Add(Ping);
    }

    private void StartTyping()
    {
        bTyping = true;
        TypingSince = float(System::GetGameTimeInSeconds());
        Input.SetText(FText());
        InputFrame.SetVisibility(ESlateVisibility::Visible);
        Hint.SetVisibility(ESlateVisibility::Collapsed);
        Panel.SetVisibility(ESlateVisibility::SelfHitTestInvisible);
        Input.SetKeyboardFocus();
        if (WSChat::Debug())
            WSCoop::Info("Chat: typing");
    }

    private void StopTyping()
    {
        bTyping = false;
        if (Input != nullptr && IsValid(Input))
        {
            Input.SetText(FText());
            InputFrame.SetVisibility(ESlateVisibility::Collapsed);
            Hint.SetVisibility(ESlateVisibility::HitTestInvisible);
            if (bShown)
                Panel.SetVisibility(ESlateVisibility::HitTestInvisible);
        }
        AHercHUD HUD = Game::GetHUD();
        if (HUD != nullptr)
            HUD.ClearFocus();
    }

    // Esc (through the pause menu's input): closes the chat line. False when not typing.
    bool CancelTyping()
    {
        if (!bTyping)
            return false;
        if (WSChat::Debug())
            WSCoop::Info("Chat: cancelled with Esc");
        StopTyping();
        return true;
    }

    UFUNCTION()
    private void OnCommitted(const FText&in Text, ETextCommit Method)
    {
        if (!bTyping)
            return;
        const FString Typed = Text.ToString();
        if (WSChat::Debug())
            WSCoop::Info(f"Chat: line committed ({Method}, {Typed.Len()} characters)");
        if (Method == ETextCommit::OnEnter)
            WSChat::Send(Typed);
        if (Method == ETextCommit::OnEnter || Method == ETextCommit::OnCleared)
            StopTyping();
    }
};
