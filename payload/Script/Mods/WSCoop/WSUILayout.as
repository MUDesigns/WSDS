// WitchspireCoopOverhaul - layout check for the widgets the mod adds to the game's screens.
//
// Every mod widget placed on a game screen is registered with WSUILayout::Track(Widget, Name, Kind). With the
// client switch -WSLayoutCheck the game measures them once a second (only while they are on screen) and logs
//   LAYOUT <viewport> <name> OK
//   LAYOUT <viewport> <name> OVERLAP <other widget> ...
//   LAYOUT <viewport> <name> OFFSCREEN ...
// Kinds: "button" and "hud" must not cover any of the game's own buttons, lists or texts on the same screen;
// "dialog" (a window shown on top on purpose) only has to stay on screen. Mod widgets are also checked against
// each other. Nothing runs without the switch.

namespace WSUILayout
{
    void Track(UWidget Widget, const FString& Label, const FString& Kind)
    {
        UWSUILayoutCheck Check = UWSUILayoutCheck::Get();
        if (Check != nullptr && Widget != nullptr)
            Check.Add(Widget, Label, Kind);
    }

    // The widget that holds Widget: its panel, or the user widget whose tree it is the root of.
    UWidget Up(UWidget Widget)
    {
        if (Widget == nullptr)
            return nullptr;
        UWidget Parent = Widget.GetParent();
        if (Parent != nullptr)
            return Parent;
        UObject Tree = Widget.GetOuter();
        return Cast<UUserWidget>(Tree != nullptr ? Tree.GetOuter() : nullptr);
    }

    bool IsAncestor(UWidget Ancestor, UWidget Widget)
    {
        UWidget W = Widget;
        int Guard = 0;
        while (W != nullptr && Guard++ < 200)
        {
            if (W == Ancestor)
                return true;
            W = Up(W);
        }
        return false;
    }

    bool SelfShown(UWidget Widget)
    {
        const ESlateVisibility Vis = Widget.GetVisibility();
        if (Vis == ESlateVisibility::Collapsed || Vis == ESlateVisibility::Hidden || Widget.GetRenderOpacity() <= 0.05)
            return false;
        // Faded out by colour (banners that wait invisible until they play).
        UUserWidget User = Cast<UUserWidget>(Widget);
        if (User != nullptr && User.ColorAndOpacity.A <= 0.05)
            return false;
        UTextBlock Text = Cast<UTextBlock>(Widget);
        if (Text != nullptr && Text.ColorAndOpacity.SpecifiedColor.A <= 0.05)
            return false;
        return true;
    }

    // Shown when it and every widget above it are visible.
    bool Shown(UWidget Widget)
    {
        UWidget W = Widget;
        int Guard = 0;
        while (W != nullptr && Guard++ < 200)
        {
            if (!SelfShown(W))
                return false;
            W = Up(W);
        }
        return true;
    }

    // Puts New where Old is (same slot settings) and takes Old out. Scripts can't insert at an index, so in a
    // vertical or horizontal box the children after Old are taken out and put back.
    bool ReplaceWith(UWidget Old, UWidget New)
    {
        UPanelWidget Parent = Old != nullptr ? Old.GetParent() : nullptr;
        if (Parent == nullptr || New == nullptr)
            return false;
        UContentWidget Content = Cast<UContentWidget>(Parent);
        if (Content != nullptr)
        {
            Content.SetContent(New);
            return true;
        }
        UCanvasPanelSlot OldC = Cast<UCanvasPanelSlot>(Old.Slot);
        if (OldC != nullptr)
        {
            const FAnchorData Layout = OldC.GetLayout();
            const bool bAuto = OldC.GetAutoSize();
            const int Z = OldC.GetZOrder();
            Parent.RemoveChild(Old);
            UCanvasPanelSlot NewC = Cast<UCanvasPanelSlot>(Parent.AddChild(New));
            if (NewC == nullptr)
                return false;
            NewC.SetLayout(Layout);
            NewC.SetZOrder(Z);
            // A fixed-size slot made for one widget: let the new box take the size it needs (the anchor keeps its
            // size inside it, see PlaceBeside).
            const bool bPointAnchor = Layout.Anchors.Minimum == Layout.Anchors.Maximum;
            NewC.SetAutoSize(bAuto || bPointAnchor);
            return true;
        }
        UOverlaySlot OldO = Cast<UOverlaySlot>(Old.Slot);
        if (OldO != nullptr)
        {
            const FMargin Pad = OldO.Padding;
            const EHorizontalAlignment HA = OldO.HorizontalAlignment;
            const EVerticalAlignment VA = OldO.VerticalAlignment;
            const int At = Parent.GetChildIndex(Old);
            // Keep the paint order: children after Old come back after New.
            TArray<UWidget> After;
            TArray<FMargin> APad;
            TArray<EHorizontalAlignment> AHA;
            TArray<EVerticalAlignment> AVA;
            while (Parent.GetChildrenCount() > At + 1)
            {
                UWidget Child = Parent.GetChildAt(At + 1);
                UOverlaySlot S = Cast<UOverlaySlot>(Child.Slot);
                After.Add(Child);
                APad.Add(S != nullptr ? S.Padding : FMargin());
                AHA.Add(S != nullptr ? S.HorizontalAlignment : EHorizontalAlignment::HAlign_Fill);
                AVA.Add(S != nullptr ? S.VerticalAlignment : EVerticalAlignment::VAlign_Fill);
                Parent.RemoveChildAt(At + 1);
            }
            Parent.RemoveChild(Old);
            UOverlaySlot NewO = Cast<UOverlaySlot>(Parent.AddChild(New));
            if (NewO != nullptr)
            {
                NewO.SetPadding(Pad);
                NewO.SetHorizontalAlignment(HA);
                NewO.SetVerticalAlignment(VA);
            }
            for (int i = 0; i < After.Num(); i++)
            {
                UOverlaySlot Back = Cast<UOverlaySlot>(Parent.AddChild(After[i]));
                if (Back == nullptr)
                    continue;
                Back.SetPadding(APad[i]);
                Back.SetHorizontalAlignment(AHA[i]);
                Back.SetVerticalAlignment(AVA[i]);
            }
            return NewO != nullptr;
        }
        UVerticalBoxSlot OldV = Cast<UVerticalBoxSlot>(Old.Slot);
        UHorizontalBoxSlot OldH = Cast<UHorizontalBoxSlot>(Old.Slot);
        if (OldV != nullptr || OldH != nullptr)
        {
            const int At = Parent.GetChildIndex(Old);
            TArray<UWidget> Moved;
            TArray<FMargin> Pad;
            TArray<EHorizontalAlignment> HA;
            TArray<EVerticalAlignment> VA;
            TArray<FSlateChildSize> Size;
            while (Parent.GetChildrenCount() > At)
            {
                UWidget Child = Parent.GetChildAt(At);
                UVerticalBoxSlot SV = Cast<UVerticalBoxSlot>(Child.Slot);
                UHorizontalBoxSlot SH = Cast<UHorizontalBoxSlot>(Child.Slot);
                FSlateChildSize Auto;
                Auto.SizeRule = ESlateSizeRule::Automatic;
                Moved.Add(Child == Old ? New : Child);
                if (SV != nullptr)
                {
                    Pad.Add(SV.Padding);
                    HA.Add(SV.HorizontalAlignment);
                    VA.Add(SV.VerticalAlignment);
                    Size.Add(SV.Size);
                }
                else if (SH != nullptr)
                {
                    Pad.Add(SH.Padding);
                    HA.Add(SH.HorizontalAlignment);
                    VA.Add(SH.VerticalAlignment);
                    Size.Add(SH.Size);
                }
                else
                {
                    Pad.Add(FMargin());
                    HA.Add(EHorizontalAlignment::HAlign_Fill);
                    VA.Add(EVerticalAlignment::VAlign_Fill);
                    Size.Add(Auto);
                }
                Parent.RemoveChildAt(At);
            }
            for (int i = 0; i < Moved.Num(); i++)
            {
                UPanelSlot S = Parent.AddChild(Moved[i]);
                UVerticalBoxSlot SV = Cast<UVerticalBoxSlot>(S);
                UHorizontalBoxSlot SH = Cast<UHorizontalBoxSlot>(S);
                if (SV != nullptr)
                {
                    SV.SetPadding(Pad[i]);
                    SV.SetHorizontalAlignment(HA[i]);
                    SV.SetVerticalAlignment(VA[i]);
                    SV.SetSize(Size[i]);
                }
                if (SH != nullptr)
                {
                    SH.SetPadding(Pad[i]);
                    SH.SetHorizontalAlignment(HA[i]);
                    SH.SetVerticalAlignment(VA[i]);
                    SH.SetSize(Size[i]);
                }
            }
            return true;
        }
        return false;
    }

    // Adds Widget to an overlay right after Anchor (a child of it), so it is drawn just above Anchor and below
    // everything that comes later (a screen opened on top covers it). Children after Anchor keep their settings.
    UOverlaySlot InsertAfterInOverlay(UOverlay Parent, UWidget Anchor, UWidget Widget)
    {
        const int At = Parent.GetChildIndex(Anchor);
        if (At < 0)
            return Parent.AddChildToOverlay(Widget);
        TArray<UWidget> After;
        TArray<FMargin> APad;
        TArray<EHorizontalAlignment> AHA;
        TArray<EVerticalAlignment> AVA;
        while (Parent.GetChildrenCount() > At + 1)
        {
            UWidget Child = Parent.GetChildAt(At + 1);
            UOverlaySlot S = Cast<UOverlaySlot>(Child.Slot);
            After.Add(Child);
            APad.Add(S != nullptr ? S.Padding : FMargin());
            AHA.Add(S != nullptr ? S.HorizontalAlignment : EHorizontalAlignment::HAlign_Fill);
            AVA.Add(S != nullptr ? S.VerticalAlignment : EVerticalAlignment::VAlign_Fill);
            Parent.RemoveChildAt(At + 1);
        }
        UOverlaySlot NewSlot = Parent.AddChildToOverlay(Widget);
        for (int i = 0; i < After.Num(); i++)
        {
            UOverlaySlot Back = Parent.AddChildToOverlay(After[i]);
            Back.SetPadding(APad[i]);
            Back.SetHorizontalAlignment(AHA[i]);
            Back.SetVerticalAlignment(AVA[i]);
        }
        return NewSlot;
    }

    // The child of Panel that holds Widget (Widget itself or a box above it), nullptr if Panel doesn't hold it.
    UWidget ChildHolding(UPanelWidget Panel, UWidget Widget)
    {
        UWidget W = Widget;
        int Guard = 0;
        while (W != nullptr && Guard++ < 200)
        {
            UWidget Above = Up(W);
            if (Above == Panel)
                return W;
            W = Above;
        }
        return nullptr;
    }

    // Puts Added next to Anchor (below it when bVertical, else to its right) in a new box that takes Anchor's place,
    // so the two can never overlap whatever the screen size. Returns the box (nullptr: not possible here).
    UPanelWidget PlaceBeside(UWidget Anchor, UWidget Added, bool bVertical, float Gap, EHorizontalAlignment AddedAlign)
    {
        if (Anchor == nullptr || Added == nullptr || Anchor.GetParent() == nullptr)
            return nullptr;
        UObject Outer = Anchor.GetOuter();
        UPanelWidget Box;
        if (bVertical)
            Box = NewObject(Outer, UVerticalBox);
        else
            Box = NewObject(Outer, UHorizontalBox);
        // An anchor in a fixed-size canvas slot keeps that size inside the box.
        UWidget Kept = Anchor;
        UCanvasPanelSlot AnchorC = Cast<UCanvasPanelSlot>(Anchor.Slot);
        FVector2D FixedSize = FVector2D(0, 0);
        if (AnchorC != nullptr && !AnchorC.GetAutoSize())
        {
            const FAnchorData Layout = AnchorC.GetLayout();
            if (Layout.Anchors.Minimum == Layout.Anchors.Maximum)
                FixedSize = FVector2D(Layout.Offsets.Right, Layout.Offsets.Bottom);
        }
        if (!ReplaceWith(Anchor, Box))
            return nullptr;
        if (FixedSize.X > 0 && FixedSize.Y > 0)
        {
            USizeBox Sized = NewObject(Outer, USizeBox);
            Sized.SetWidthOverride(FixedSize.X);
            Sized.SetHeightOverride(FixedSize.Y);
            Sized.SetContent(Anchor);
            Kept = Sized;
        }
        UPanelSlot First = Box.AddChild(Kept);
        UPanelSlot Second = Box.AddChild(Added);
        UVerticalBoxSlot V = Cast<UVerticalBoxSlot>(Second);
        if (V != nullptr)
        {
            V.SetPadding(FMargin(0, Gap, 0, 0));
            V.SetHorizontalAlignment(AddedAlign);
        }
        UHorizontalBoxSlot H = Cast<UHorizontalBoxSlot>(Second);
        if (H != nullptr)
        {
            H.SetPadding(FMargin(Gap, 0, 0, 0));
            H.SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
        }
        return Box;
    }

    // Gives Button the look of Model (a button of the same class placed by the game): its button style and the
    // text style of every text in it.
    void CopyButtonLook(UCommonButtonBase Button, UCommonButtonBase Model)
    {
        if (Button == nullptr || Model == nullptr)
            return;
        UCommonButtonStyle Style = Model.GetStyle();
        if (Style != nullptr)
            Button.SetStyle(Style.Class);
        TSubclassOf<UCommonTextStyle> TextStyle = Model.GetCurrentTextStyleClass();
        if (!TextStyle.IsValid())
            return;
        TArray<UWidget> All;
        Button.GetAllWidgets(All);
        for (UWidget W : All)
        {
            UCommonTextBlock T = Cast<UCommonTextBlock>(W);
            if (T != nullptr)
                T.SetStyle(TextStyle);
        }
    }

    // Top-most user widget above Widget whose tree reaches it through panels (the screen it is on). Screens
    // held by the game's layer stacks are not panel children, so the climb stops there.
    UUserWidget ScreenOf(UWidget Widget)
    {
        UUserWidget Top = Cast<UUserWidget>(Widget);
        UWidget W = Widget;
        int Guard = 0;
        while (W != nullptr && Guard++ < 200)
        {
            UWidget Parent = W.GetParent();
            if (Parent == nullptr)
            {
                UObject Tree = W.GetOuter();
                UUserWidget Owner = Cast<UUserWidget>(Tree != nullptr ? Tree.GetOuter() : nullptr);
                if (Owner == nullptr || Owner.GetRootWidget() != W)
                    break;
                Parent = Owner;
            }
            W = Parent;
            UUserWidget User = Cast<UUserWidget>(W);
            if (User != nullptr)
                Top = User;
        }
        return Top;
    }
}

struct FWSLayoutRect
{
    float X0 = 0;
    float Y0 = 0;
    float X1 = 0;
    float Y1 = 0;

    float W() const { return X1 - X0; }
    float H() const { return Y1 - Y0; }

    bool Valid() const { return W() > 1.0 && H() > 1.0; }

    float OverlapArea(const FWSLayoutRect& Other) const
    {
        const float OX = Math::Min(X1, Other.X1) - Math::Max(X0, Other.X0);
        const float OY = Math::Min(Y1, Other.Y1) - Math::Max(Y0, Other.Y0);
        if (OX <= 2.0 || OY <= 2.0)
            return 0;
        return OX * OY;
    }

    FString Text() const
    {
        const int IX = Math::RoundToInt(X0);
        const int IY = Math::RoundToInt(Y0);
        const int IW = Math::RoundToInt(W());
        const int IH = Math::RoundToInt(H());
        return f"({IX},{IY} {IW}x{IH})";
    }
};

struct FWSLayoutTracked
{
    UWidget Widget;
    FString Name;
    FString Kind;
    FString LastReport;
};

UCLASS()
class UWSUILayoutCheck : UScriptWorldSubsystem
{
    private TArray<FWSLayoutTracked> Tracked;
    private float Clock = 0;
    private int Checked = 0;

    void Add(UWidget Widget, const FString& Label, const FString& Kind)
    {
        for (int i = Tracked.Num() - 1; i >= 0; i--)
        {
            if (!IsValid(Tracked[i].Widget) || Tracked[i].Widget == Widget)
                Tracked.RemoveAt(i);
        }
        FWSLayoutTracked Entry;
        Entry.Widget = Widget;
        Entry.Name = Label;
        Entry.Kind = Kind;
        Tracked.Add(Entry);
    }

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (WSDS::IsHeadlessHost() || !System::ParseParam(System::GetCommandLine(), "WSLayoutCheck"))
            return;
        Clock += DeltaTime;
        if (Clock < 1.0)
            return;
        Clock = 0;
        CheckAll();
    }

    // Pixel rectangle of a widget on the viewport (from its last layout).
    FWSLayoutRect RectOf(UWidget Widget) const
    {
        FWSLayoutRect R;
        const FGeometry Geometry = Widget.GetCachedGeometry();
        const FVector2D Size = Geometry.GetLocalSize();
        if (Size.X <= 0 || Size.Y <= 0)
            return R;
        FVector2D Pixel0;
        FVector2D View0;
        FVector2D Pixel1;
        FVector2D View1;
        Slate::LocalToViewport(Geometry, FVector2D(0, 0), Pixel0, View0);
        Slate::LocalToViewport(Geometry, Size, Pixel1, View1);
        R.X0 = Pixel0.X;
        R.Y0 = Pixel0.Y;
        R.X1 = Pixel1.X;
        R.Y1 = Pixel1.Y;
        return R;
    }

    void CheckAll()
    {
        APlayerController PC = Gameplay::GetPlayerController(0);
        if (PC == nullptr)
            return;
        int VX = 0;
        int VY = 0;
        PC.GetViewportSize(VX, VY);
        const float Scale = WidgetLayout::GetViewportScale();
        const FString View = f"{VX}x{VY} dpi={Scale:.2}";
        for (int i = 0; i < Tracked.Num(); i++)
        {
            FWSLayoutTracked& Entry = Tracked[i];
            if (!IsValid(Entry.Widget) || !WSUILayout::Shown(Entry.Widget))
                continue;
            const FWSLayoutRect Mine = RectOf(Entry.Widget);
            if (!Mine.Valid())
                continue;
            TArray<FString> Problems;
            if (Mine.X0 < -1 || Mine.Y0 < -1 || Mine.X1 > VX + 1 || Mine.Y1 > VY + 1)
                Problems.Add(f"OFFSCREEN {Mine.Text()}");
            if (Entry.Kind != "dialog")
                FindOverlaps(Entry, Mine, float(VX) * float(VY), Problems);
            // Other mod widgets on screen.
            for (int j = 0; j < Tracked.Num(); j++)
            {
                if (j == i || !IsValid(Tracked[j].Widget) || !WSUILayout::Shown(Tracked[j].Widget))
                    continue;
                if (WSUILayout::IsAncestor(Tracked[j].Widget, Entry.Widget) || WSUILayout::IsAncestor(Entry.Widget, Tracked[j].Widget))
                    continue;
                if (Entry.Kind == "dialog" || Tracked[j].Kind == "dialog")
                    continue;
                const FWSLayoutRect Theirs = RectOf(Tracked[j].Widget);
                if (Theirs.Valid() && Mine.OverlapArea(Theirs) > 0)
                    Problems.Add(f"OVERLAP mod '{Tracked[j].Name}' {Theirs.Text()}");
            }
            FString Report = f"LAYOUT {View} {Entry.Name} {Mine.Text()} ";
            if (Problems.IsEmpty())
                Report += "OK";
            else
            {
                for (int p = 0; p < Problems.Num(); p++)
                {
                    if (p > 0)
                        Report += " | ";
                    Report += Problems[p];
                }
            }
            if (Report != Entry.LastReport)
            {
                Entry.LastReport = Report;
                WSCoop::Info(Report);
            }
        }
    }

    // The game's own buttons, lists and texts on the same screen that this widget covers.
    private void FindOverlaps(const FWSLayoutTracked& Entry, const FWSLayoutRect& Mine, float ViewArea, TArray<FString>& Problems)
    {
        UUserWidget Screen = WSUILayout::ScreenOf(Entry.Widget);
        if (Screen == nullptr)
            return;
        TArray<UWidget> Candidates;
        TArray<FWSLayoutRect> Rects;
        FWSLayoutRect NoClip;
        NoClip.X0 = -100000;
        NoClip.Y0 = -100000;
        NoClip.X1 = 100000;
        NoClip.Y1 = 100000;
        Collect(Screen.GetRootWidget(), Entry.Widget, Candidates, Rects, NoClip, 0);
        if (System::ParseParam(System::GetCommandLine(), "WSLayoutDebug"))
        {
            int Lists = 0;
            FString Near = "";
            for (UWidget C : Candidates)
            {
                if (Cast<UListViewBase>(C.GetParent()) != nullptr || C.GetParent() == nullptr)
                    Lists++;
                const FWSLayoutRect R = RectOf(C);
                if (R.Valid() && Math::Abs(R.Y0 - Mine.Y0) < 60 && Math::Abs(R.X0 - Mine.X0) < 160)
                    Near += f" {C.GetName()}{R.Text()}";
            }
            WSCoop::Info(f"LAYOUTDBG {Entry.Name} screen={Screen.GetName()} candidates={Candidates.Num()} parentless={Lists} near:{Near}");
        }
        int Count = 0;
        for (int c = 0; c < Candidates.Num(); c++)
        {
            UWidget Other = Candidates[c];
            const FWSLayoutRect Theirs = Rects[c];
            if (!Theirs.Valid() || Mine.OverlapArea(Theirs) <= 0)
                continue;
            if (Theirs.W() * Theirs.H() > ViewArea * 0.3)
                continue; // a background (click-outside button, full-screen list)
            if (Count++ >= 4)
                break;
            FString Label = "";
            UTextBlock Text = Cast<UTextBlock>(Other);
            if (Text != nullptr)
                Label = f" '{Text.GetText().ToString().Left(30)}'";
            Problems.Add(f"OVERLAP {Other.Class.GetName()} '{Other.GetName()}'{Label} {Theirs.Text()}");
        }
    }

    // Visible buttons, lists and non-empty texts that are not part of the mod widget (nor above it).
    private void Collect(UWidget Widget, UWidget Mod, TArray<UWidget>& Out, TArray<FWSLayoutRect>& OutRects, FWSLayoutRect InClip, int Depth)
    {
        FWSLayoutRect Clip = InClip;
        if (Widget == nullptr || Depth > 40 || !WSUILayout::SelfShown(Widget) || Widget == Mod)
            return;
        // Scroll boxes and clipping widgets hide what lies outside them.
        if (Cast<UScrollBox>(Widget) != nullptr || Widget.GetClipping() == EWidgetClipping::ClipToBounds)
            Clip = Intersect(Clip, RectOf(Widget));
        if (IsTracked(Widget))
            return; // other mod widgets are compared separately
        const bool bAboveMod = WSUILayout::IsAncestor(Widget, Mod);
        UListViewBase List = Cast<UListViewBase>(Widget);
        if (List != nullptr && !bAboveMod)
        {
            // The rows and tiles of a list are not in the widget tree: take the ones on screen.
            for (UUserWidget Entry : List.GetDisplayedEntryWidgets())
            {
                if (Entry != nullptr && WSUILayout::SelfShown(Entry))
                    AddCandidate(Entry, Clip, Out, OutRects);
            }
            return;
        }
        if (!bAboveMod)
        {
            UTextBlock Text = Cast<UTextBlock>(Widget);
            if (Cast<UCommonButtonBase>(Widget) != nullptr || Cast<UButton>(Widget) != nullptr
                || (Text != nullptr && !Text.GetText().ToString().TrimStartAndEnd().IsEmpty()))
            {
                AddCandidate(Widget, Clip, Out, OutRects);
                return; // a button's insides are part of it
            }
        }
        UUserWidget User = Cast<UUserWidget>(Widget);
        if (User != nullptr)
        {
            Collect(User.GetRootWidget(), Mod, Out, OutRects, Clip, Depth + 1);
            return;
        }
        // A switcher shows only its active page.
        UWidgetSwitcher Switcher = Cast<UWidgetSwitcher>(Widget);
        if (Switcher != nullptr)
        {
            Collect(Switcher.GetActiveWidget(), Mod, Out, OutRects, Clip, Depth + 1);
            return;
        }
        UPanelWidget Panel = Cast<UPanelWidget>(Widget);
        if (Panel != nullptr)
        {
            for (int i = 0; i < Panel.GetChildrenCount(); i++)
                Collect(Panel.GetChildAt(i), Mod, Out, OutRects, Clip, Depth + 1);
        }
    }

    private void AddCandidate(UWidget Widget, FWSLayoutRect Clip, TArray<UWidget>& Out, TArray<FWSLayoutRect>& OutRects)
    {
        const FWSLayoutRect R = Intersect(RectOf(Widget), Clip);
        if (!R.Valid())
            return;
        Out.Add(Widget);
        OutRects.Add(R);
    }

    private FWSLayoutRect Intersect(FWSLayoutRect A, FWSLayoutRect B) const
    {
        FWSLayoutRect R;
        R.X0 = Math::Max(A.X0, B.X0);
        R.Y0 = Math::Max(A.Y0, B.Y0);
        R.X1 = Math::Min(A.X1, B.X1);
        R.Y1 = Math::Min(A.Y1, B.Y1);
        return R;
    }

    private bool IsTracked(UWidget Widget) const
    {
        for (const FWSLayoutTracked& Entry : Tracked)
        {
            if (Entry.Widget == Widget)
                return true;
        }
        return false;
    }
}

namespace WSUITour
{
    // A screen the tour wants shown (read by mods that only show things while a key is held).
    bool Showing(const FString& What)
    {
        UWSUITour Tour = UWSUITour::Get();
        return Tour != nullptr && Tour.Current == What;
    }
}

// Developer tour (client switch -WSUITour, use with -WSLayoutCheck): opens every screen the mod adds to, one after
// the other, and logs "UITOUR SHOT <name>" once each has settled (for screenshots). With -WSAppearanceTest it also
// changes the hair in the appearance editor and saves.
UCLASS()
class UWSUITour : UScriptWorldSubsystem
{
    FString Current;
    private int Stage = 0;
    private float Clock = 0;
    private float Waited = 0;
    private bool bShot = false;
    private FString ShotName;
    private UFullscreenMenuWidget MapMenu;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (Stage < 0 || WSDS::IsHeadlessHost() || !System::ParseParam(System::GetCommandLine(), "WSUITour"))
            return;
        APlayerCharacter Player = Cast<APlayerCharacter>(Gameplay::GetPlayerPawn(0));
        AHercHUD HUD = Game::GetHUD();
        if (Player == nullptr || HUD == nullptr || HUD.Widget_PlayerInventory == nullptr)
            return;
        Waited += DeltaTime;
        if (Waited < 25)
            return;
        Clock += DeltaTime;
        if (!bShot && Clock >= 4.5 && !ShotName.IsEmpty())
        {
            bShot = true;
            WSCoop::Info(f"UITOUR SHOT {ShotName}");
        }
        if (Clock < 9)
            return;
        Clock = 0;
        bShot = false;
        Next(Player, HUD);
    }

    private void Shot(const FString& Label)
    {
        ShotName = Label;
        WSCoop::Info(f"UITOUR stage {Stage}: {Label}");
    }

    private TArray<FString> Stages;

    private void Next(APlayerCharacter Player, AHercHUD HUD)
    {
        if (Stages.IsEmpty())
        {
            Stages.Add("hud");
            Stages.Add("inventory");
            Stages.Add("character panel");
            Stages.Add("map");
            Stages.Add("gather dialog");
            Stages.Add("player list");
            Stages.Add("appearance editor");
            if (System::ParseParam(System::GetCommandLine(), "WSAppearanceTest"))
            {
                Stages.Add("appearance changed");
                Stages.Add("after save");
            }
            if (System::ParseParam(System::GetCommandLine(), "WSStationTour"))
            {
                Stages.Add("workstation");
                Stages.Add("workstation closed");
            }
        }
        UPlayerInventoryWidget Inventory = HUD.Widget_PlayerInventory;
        UCommonActivatableWidget CharPanel = Cast<UCommonActivatableWidget>(Inventory.GetWidgetFromName(n"Widget_CharacterPanel"));
        const int S = Stage++;
        const FString What = Stages.IsValidIndex(S) ? Stages[S] : "";
        if (What == "hud")
            Shot(What);
        else if (What == "inventory")
        {
            Inventory.ActivateWidget();
            Shot(What);
        }
        else if (What == "character panel")
        {
            if (CharPanel != nullptr)
                CharPanel.ActivateWidget();
            Shot(What);
        }
        else if (What == "map")
        {
            if (CharPanel != nullptr)
                CharPanel.DeactivateWidget();
            Inventory.DeactivateWidget();
            OpenMap(Player, HUD);
            Shot(What);
        }
        else if (What == "gather dialog")
        {
            UWSGatherTracker Tracker = UWSGatherTracker::Get();
            if (Tracker != nullptr)
                Tracker.OpenDialog();
            Shot(What);
        }
        else if (What == "player list")
        {
            UWSGatherTracker Tracker = UWSGatherTracker::Get();
            if (Tracker != nullptr)
                Tracker.CloseDialog();
            if (MapMenu != nullptr)
                MapMenu.DeactivateWidget();
            Current = "playerlist";
            Shot(What);
        }
        else if (What == "appearance editor")
        {
            Current = "";
            UWSAppearanceView View = UWSAppearanceView::Get();
            if (View != nullptr)
                View.Open();
            Shot(What);
        }
        else if (What == "appearance changed")
        {
            UCharacterCreationWidget Editor = EditorWidget(Player);
            WSCoop::Info(f"UITOUR appearance editor open={Editor != nullptr}");
            if (Editor != nullptr)
                Editor.WSTestChangeAndSave();
            Shot(What);
        }
        else if (What == "after save")
        {
            UCharacterCreationWidget Editor = EditorWidget(Player);
            if (Editor != nullptr)
                Editor.WSTestSave();
            Shot(What);
        }
        else if (What == "workstation")
        {
            // The nearest Weapon Enhancement Station (the test spawns one next to the player: markertest reroll).
            TArray<AItemCraftingWorkstation> Stations;
            GetAllActorsOfClass(Stations);
            AItemCraftingWorkstation Best = nullptr;
            for (AItemCraftingWorkstation St : Stations)
            {
                if (Best == nullptr || St.GetActorLocation().Distance(Player.GetActorLocation()) < Best.GetActorLocation().Distance(Player.GetActorLocation()))
                    Best = St;
            }
            StationUI = Best != nullptr ? UUserInterfaceComponent::Get(Best) : nullptr;
            if (StationUI != nullptr)
                StationUI.ActivateWidget();
            UItemStack Selected = Best != nullptr ? Best.GetItemStackCraftingComponent().GetCurrentCraftingItemStack() : nullptr;
            WSCoop::Info(f"UITOUR workstation station={Best != nullptr} ui={StationUI != nullptr} weapon={Selected != nullptr}");
            Shot(What);
        }
        else if (What == "workstation closed")
        {
            if (StationUI != nullptr)
                StationUI.DeactivateWidget();
            Shot(What);
        }
        else
        {
            WSCoop::Info("UITOUR done");
            Stage = -1;
        }
    }

    private UUserInterfaceComponent StationUI;

    private UCharacterCreationWidget EditorWidget(APlayerCharacter Player) const
    {
        AHercPlayerState State = Cast<AHercPlayerState>(Player.PlayerState);
        return State != nullptr && State.CharacterCreationComponent != nullptr ? State.CharacterCreationComponent.WSGetWidget() : nullptr;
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
}

// Developer checks for character looks:
// -WSAppearanceWatch logs every other player's look when it changes ("APPEARANCE WATCH"), to see that a change made
// by one player reaches the others. -WSCreationTest goes through the first character creation by itself (changes the
// hair, then confirms) and logs "CREATIONTEST" lines.
UCLASS()
class UWSAppearanceDevChecks : UScriptWorldSubsystem
{
    private TMap<FString, FString> Seen;
    private float Clock = 0;
    private float CreationWaited = 0;
    private int CreationStep = 0;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (WSDS::IsHeadlessHost())
            return;
        Clock += DeltaTime;
        if (Clock < 1.0)
            return;
        Clock = 0;
        if (System::ParseParam(System::GetCommandLine(), "WSAppearanceWatch"))
            Watch();
        if (System::ParseParam(System::GetCommandLine(), "WSCreationTest"))
            CreationTest(1.0);
    }

    FString Describe(APlayerCharacter P) const
    {
        UPlayerCustomizationComponent C = UPlayerCustomizationComponent::Get(P);
        if (C == nullptr)
            return "";
        return f"head {C.GetHead()} hair {C.GetHair()} hair colour {C.GetHairColor()} eyes {C.GetLeftEyeColor()}/{C.GetRightEyeColor()} skin {C.GetSkinTone()} {C.GetGender().ToString()}";
    }

    private void Watch()
    {
        APawn Mine = Gameplay::GetPlayerPawn(0);
        TArray<APlayerCharacter> All;
        GetAllActorsOfClass(All);
        for (APlayerCharacter P : All)
        {
            if (P == Mine || P.PlayerState == nullptr)
                continue;
            const FString Who = P.PlayerState.GetPlayerName();
            const FString Look = Describe(P);
            FString Old;
            if (Seen.Find(Who, Old) && Old == Look)
                continue;
            Seen.Add(Who, Look);
            WSCoop::Info(f"APPEARANCE WATCH '{Who}' {Look}");
        }
    }

    private void CreationTest(float Step)
    {
        APlayerController PC = Gameplay::GetPlayerController(0);
        AHercPlayerState State = PC != nullptr ? Cast<AHercPlayerState>(PC.PlayerState) : nullptr;
        UCharacterCreationComponent Comp = State != nullptr ? State.CharacterCreationComponent : nullptr;
        if (Comp == nullptr)
            return;
        APlayerCharacter Pawn = Cast<APlayerCharacter>(PC.GetControlledPawn());
        if (CreationStep == 3 && Pawn != nullptr)
        {
            CreationStep = 4;
            WSCoop::Info(f"CREATIONTEST spawned '{State.GetPlayerName()}' {Describe(Pawn)}");
            return;
        }
        UCharacterCreationWidget Widget = Comp.WSGetWidget();
        if (Widget == nullptr || !Widget.IsActivated())
            return;
        CreationWaited += Step;
        if (CreationStep == 0)
        {
            CreationStep = 1;
            WSCoop::Info(f"CREATIONTEST creation screen open (edit mode={Widget.WSIsEditMode()}, pawn={Pawn != nullptr})");
        }
        else if (CreationStep == 1 && CreationWaited > 10)
        {
            CreationStep = 2;
            Widget.WSTestChangeAndSave();
            WSCoop::Info("CREATIONTEST changed hair and hair colour");
        }
        else if (CreationStep == 2 && CreationWaited > 16)
        {
            CreationStep = 3;
            WSCoop::Info(f"CREATIONTEST confirming (wanted hair {Comp.WSGetInfo().HairStyle} hair colour {Comp.WSGetInfo().HairColor})");
            Widget.WSTestSave();
        }
    }
}
