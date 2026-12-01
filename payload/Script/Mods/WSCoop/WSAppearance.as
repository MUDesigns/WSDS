// WitchspireCoopOverhaul - change appearance after character creation.
//
// The character panel (inventory -> character) gets a "Change Appearance" button. It opens the game's own
// character creation screen again with the character's current look: body type, head, skin, eyes, hair and voice
// can be changed and are previewed as usual. "Save Appearance" applies only the look and the voice to the character
// (saved with it like any other change); coven, starting items and name are never touched. "Cancel" keeps the old
// look. The server does the change (CharacterCreationComponent.WSBeginEdit / WSEndEdit), so every player sees it.

namespace WSAppearance
{
    const int OpBegin = 1;
    const int OpSave = 2;
    const int OpCancel = 3;

    // Server: from the player's request (UWSIdentityComponent.WSServerAppearance) or the listen host directly.
    void ServerHandle(APlayerController PC, int Op)
    {
        if (PC == nullptr || !System::IsServer())
            return;
        AHercPlayerState State = Cast<AHercPlayerState>(PC.PlayerState);
        APlayerCharacter Pawn = Cast<APlayerCharacter>(PC.GetControlledPawn());
        UCharacterCreationComponent Comp = State != nullptr ? State.CharacterCreationComponent : nullptr;
        if (Comp == nullptr)
            return;
        const FString Who = State.GetPlayerName();
        if (Op == OpBegin)
        {
            if (Pawn == nullptr)
            {
                WSCoop::Info(f"Appearance: '{Who}' has no character to change");
                return;
            }
            const bool bStarted = Comp.WSBeginEdit(Pawn);
            WSCoop::Info(f"Appearance: '{Who}' opened the appearance editor (started={bStarted})");
        }
        else if (Op == OpSave || Op == OpCancel)
        {
            if (!Comp.WSIsEditing())
                return;
            Comp.WSEndEdit(Pawn, Op == OpSave);
            UPlayerCustomizationComponent Custom = Pawn != nullptr ? UPlayerCustomizationComponent::Get(Pawn) : nullptr;
            FString Look = "";
            if (Custom != nullptr)
                Look = f" (now head {Custom.GetHead()}, hair {Custom.GetHair()}, hair colour {Custom.GetHairColor()}, eyes {Custom.GetLeftEyeColor()}/{Custom.GetRightEyeColor()}, skin {Custom.GetSkinTone()}, {Custom.GetGender().ToString()})";
            const FString What = Op == OpSave ? "saved a new appearance" : "cancelled the appearance editor";
            WSCoop::Info(f"Appearance: '{Who}' {What}{Look}");
        }
    }

    // Client: send an appearance request to the server (or handle it here on a listen host / single player).
    bool Send(int Op)
    {
        APlayerController PC = Gameplay::GetPlayerController(0);
        if (PC == nullptr)
            return false;
        if (System::IsServer())
        {
            ServerHandle(PC, Op);
            return true;
        }
        UWSIdentityComponent Channel = WSIdentity::GetComponent(PC);
        if (Channel == nullptr)
            return false;
        Channel.WSServerAppearance(Op);
        return true;
    }

    // The game can change the look: single player, a host, or a WSDS server (players there have the mod's channel).
    bool Available()
    {
        APlayerController PC = Gameplay::GetPlayerController(0);
        return PC != nullptr && (System::IsServer() || WSIdentity::GetComponent(PC) != nullptr);
    }

    // From the creation screen (CharacterCreationComponent.WSOnCreationWidgetDeactivated) when it closes.
    void ClientFinish(bool bSave)
    {
        Send(bSave ? OpSave : OpCancel);
    }

    // Collapses the part of the creation screen that holds Start (the coven choice), up to the largest box that
    // holds none of Keep.
    void HideArea(UWidget Start, const TArray<UWidget>& Keep)
    {
        if (Start == nullptr)
            return;
        UWidget Best = Start;
        UWidget W = Start.GetParent();
        int Guard = 0;
        while (W != nullptr && Guard++ < 30)
        {
            bool bHoldsKept = false;
            for (UWidget K : Keep)
            {
                if (K != nullptr && WSUILayout::IsAncestor(W, K))
                    bHoldsKept = true;
            }
            if (bHoldsKept)
                break;
            Best = W;
            W = W.GetParent();
        }
        Best.SetVisibility(ESlateVisibility::Collapsed);
        WSCoop::Info(f"Appearance: coven choice hidden ({Best.Class.GetName()} '{Best.GetName()}')");
    }
}

// Client: the "Change Appearance" button in the character panel.
UCLASS()
class UWSAppearanceView : UScriptWorldSubsystem
{
    private UHercButtonBase Button;
    private UUserWidget AttachedTo;
    private float Clock = 0;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (WSDS::IsHeadlessHost())
            return;
        Clock += DeltaTime;
        if (Clock < 0.3)
            return;
        Clock = 0;
        AHercHUD HUD = Game::GetHUD();
        UPlayerInventoryWidget Inventory = HUD != nullptr ? HUD.Widget_PlayerInventory : nullptr;
        if (Inventory == nullptr)
            return;
        UUserWidget Panel = Cast<UUserWidget>(Inventory.GetWidgetFromName(n"Widget_CharacterPanel"));
        if (Panel == nullptr)
            return;
        if (AttachedTo != Panel || !IsValid(Button))
            Attach(Inventory, Panel);
        if (IsValid(Button))
        {
            Button.SetVisibility(WSAppearance::Available() ? ESlateVisibility::Visible : ESlateVisibility::Collapsed);
            SetLabel();
        }
    }

    private void Attach(UPlayerInventoryWidget Inventory, UUserWidget Panel)
    {
        AttachedTo = Panel;
        if (System::ParseParam(System::GetCommandLine(), "WSDumpUI"))
            WSMenu::DumpUserWidget(Panel, "Character panel");
        // The stats list (left) and the equipment slots (right) share an overlay; the space under the slots, right
        // of the stat values, is empty. The button goes there at a fixed size (scaled down to fit, never larger).
        UWidget Grid = Panel.GetWidgetFromName(n"Grid_EquipmentSlots");
        UOverlay Shared = Grid != nullptr ? Cast<UOverlay>(Grid.GetParent()) : nullptr;
        UHercButtonBase Sort = Inventory.Button_SortInventory;
        if (Shared == nullptr || Sort == nullptr)
        {
            WSCoop::Info("Appearance: no place for the button in the character panel");
            return;
        }
        Button = Cast<UHercButtonBase>(WidgetBlueprint::CreateWidget(Sort.Class, Gameplay::GetPlayerController(0)));
        if (Button == nullptr)
            return;
        USizeBox Size = NewObject(Panel, USizeBox);
        Size.SetWidthOverride(210);
        Size.SetHeightOverride(40);
        UScaleBox Scale = NewObject(Panel, UScaleBox);
        Scale.SetStretch(EStretch::ScaleToFit);
        Scale.SetStretchDirection(EStretchDirection::DownOnly);
        Scale.SetContent(Button);
        Size.SetContent(Scale);
        UOverlaySlot Placed = Shared.AddChildToOverlay(Size);
        Placed.SetHorizontalAlignment(EHorizontalAlignment::HAlign_Right);
        Placed.SetVerticalAlignment(EVerticalAlignment::VAlign_Bottom);
        Placed.SetPadding(FMargin(0, 0, 18, 6)); // clear of the panel frame
        SetLabel();
        WSUILayout::CopyButtonLook(Button, Sort);
        Button.SetToolTipText(FText::FromString("Change your character's body type, head, skin, eyes, hair and voice"));
        Button.OnButtonBaseClicked.AddUFunction(this, n"OnClicked");
        WSUILayout::Track(Button, "appearance button", "button");
        WSCoop::Info("Appearance: button added to the character panel (under the equipment slots)");
    }

    private void SetLabel()
    {
        const FText Text = FText::FromString("Change Appearance");
        UFoundationButtonBase Labelled = Cast<UFoundationButtonBase>(Button);
        if (Labelled != nullptr)
            Labelled.SetText(Text);
        TArray<UWidget> All;
        Button.GetAllWidgets(All);
        for (UWidget W : All)
        {
            UTextBlock T = Cast<UTextBlock>(W);
            if (T != nullptr && T.GetText().ToString() != Text.ToString())
                T.SetText(Text);
        }
    }

    UFUNCTION()
    private void OnClicked(UCommonButtonBase Clicked)
    {
        Open();
    }

    void Open()
    {
        AHercHUD HUD = Game::GetHUD();
        if (HUD != nullptr && HUD.Widget_PlayerInventory != nullptr && HUD.Widget_PlayerInventory.IsActivated())
            HUD.Widget_PlayerInventory.DeactivateWidget();
        if (!WSAppearance::Send(WSAppearance::OpBegin))
            WSCoop::ShowLocalMessage(FText::FromString("Changing your appearance needs the co-op mod on the server."));
    }
}
