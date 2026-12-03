// WitchspireCoopOverhaul - the luminary tree for the wsdsmaps.com wiki.
//
// A client started with -WSExportLuminaries=<dir> builds the game's luminary panel (WBP_TechnologyPanel) at the main
// menu and logs every node as "[WSDS-WIKI] lumnode|<json>" (unlock id, widget name, position and size on the
// panel's canvas, forward connections, single-connection rule, points needed) plus "[WSDS-WIKI] lumcanvas|<json>",
// and writes each luminary's icon to <dir>/<unlock id>.png. wsdsmaps tools/build_wiki.py reads the same log.

UCLASS()
class UWSWikiTreeExport : UScriptWorldSubsystem
{
    private FString Dir;
    private bool bChecked = false;
    private bool bDone = false;
    private float Wait = 0;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (!bChecked)
        {
            bChecked = true;
            Dir = WSDS::Param("WSExportLuminaries", "");
        }
        if (Dir.IsEmpty() || bDone || System::IsDedicatedServer())
            return;
        Wait += DeltaTime;
        UProgressionSubsystem Progression = UProgressionSubsystem::Get();
        if (Wait < 10.0 || Progression == nullptr || !Progression.IsDoneLoading() || Gameplay::GetPlayerController(0) == nullptr)
            return;
        bDone = true;
        Export();
    }

    private void Export()
    {
        UClass PanelClass = Cast<UClass>(LoadObject(UClass, "/Game/UserInterface/Progression/WBP_TechnologyPanel.WBP_TechnologyPanel_C"));
        UUserWidget Panel = PanelClass != nullptr ? WidgetBlueprint::CreateWidget(PanelClass, Gameplay::GetPlayerController(0)) : nullptr;
        UCanvasPanel Canvas = Panel != nullptr ? Cast<UCanvasPanel>(Panel.GetWidgetFromName(n"CanvasPanel_Unlocks")) : nullptr;
        if (Canvas == nullptr)
        {
            Log(n"WSDS", f"[WSDS-WIKI] lumerror|{{\"panel\":{WSJson::B(Panel != nullptr)}}}");
            return;
        }
        int Nodes = 0;
        int Icons = 0;
        for (UWidget W : Canvas.GetAllChildren())
        {
            UProgressionUnlockWidget Node = Cast<UProgressionUnlockWidget>(W);
            UCanvasPanelSlot Slot = W != nullptr ? Cast<UCanvasPanelSlot>(W.Slot) : nullptr;
            if (Slot == nullptr)
                continue;
            const FVector2D Pos = Slot.GetPosition();
            const FVector2D Size = Slot.GetSize();
            const FVector2D Align = Slot.GetAlignment();
            if (Node == nullptr)
            {
                // Decorations (frames, titles): logged so the page can show section labels.
                FString Text = "";
                UTextBlock T = Cast<UTextBlock>(W);
                if (T != nullptr)
                    Text = T.GetText().ToString();
                Log(n"WSDS", f"[WSDS-WIKI] lumdeco|{{\"name\":{WSJson::S(W.GetName().ToString())},\"class\":{WSJson::S(W.Class.GetName().ToString())},\"x\":{WSJson::N(Pos.X)},\"y\":{WSJson::N(Pos.Y)},\"w\":{WSJson::N(Size.X)},\"h\":{WSJson::N(Size.Y)},\"text\":{WSJson::S(Text)}}}");
                continue;
            }
            const UProgressionUnlockDefinition U = Node.WSGetUnlock();
            FString Id = U != nullptr ? U.GetName().ToString() : "";
            TArray<FString> Links;
            for (FName L : Node.WSGetConnections())
                Links.Add(WSJson::S(L.ToString()));
            Log(n"WSDS", f"[WSDS-WIKI] lumnode|{{\"name\":{WSJson::S(Node.GetName().ToString())},\"id\":{WSJson::S(Id)},\"x\":{WSJson::N(Pos.X)},\"y\":{WSJson::N(Pos.Y)},\"w\":{WSJson::N(Size.X)},\"h\":{WSJson::N(Size.Y)},\"ax\":{WSJson::N(Align.X)},\"ay\":{WSJson::N(Align.Y)},\"links\":{WSJson::List(Links)},\"single\":{WSJson::B(Node.WSRequiresSingleConnection())},\"points\":{Node.RequiredSpentPoints}}}");
            Nodes++;
            if (U != nullptr && U.GetImage() != nullptr && WriteIcon(U.GetImage(), Id))
                Icons++;
        }
        UCanvasPanelSlot CanvasSlot = Cast<UCanvasPanelSlot>(Canvas.Slot);
        FVector2D CanvasSize = Canvas.GetDesiredSize();
        if (CanvasSlot != nullptr && CanvasSlot.GetSize().X > 1)
            CanvasSize = CanvasSlot.GetSize();
        Log(n"WSDS", f"[WSDS-WIKI] lumcanvas|{{\"w\":{WSJson::N(CanvasSize.X)},\"h\":{WSJson::N(CanvasSize.Y)},\"nodes\":{Nodes},\"icons\":{Icons}}}");
        WSDS::Info(f"Luminary tree export: {Nodes} nodes, {Icons} icons to {Dir}");
    }

    private bool WriteIcon(UTexture2D Texture, const FString& Id)
    {
        UTextureRenderTarget2D Target = Rendering::CreateRenderTarget2D(128, 128, ETextureRenderTargetFormat::RTF_RGBA8_SRGB, FLinearColor(0, 0, 0, 0));
        Rendering::ClearRenderTarget2D(Target, FLinearColor(0, 0, 0, 0));
        UCanvas Canvas;
        FVector2D Size;
        FDrawToRenderTargetContext Context;
        Rendering::BeginDrawCanvasToRenderTarget(Target, Canvas, Size, Context);
        Canvas.DrawTexture(Texture, FVector2D(0, 0), Size, FVector2D(0, 0), FVector2D(1, 1), FLinearColor(1, 1, 1, 1), EBlendMode::BLEND_Translucent);
        Rendering::EndDrawCanvasToRenderTarget(Context);
        Rendering::ExportRenderTarget(Target, Dir, f"{Id}.png");
        return true;
    }
}
