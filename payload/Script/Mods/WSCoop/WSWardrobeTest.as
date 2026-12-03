// Developer test (client switch -WSWardrobeTest, needs the server to give the player Items.Hat_Common01_Blue,
// Items.Hat_RareSpooky_Purple and Items.Outfit_RareSpooky_Purple first): opens the character panel, makes set 2 with
// another hat, swaps sets back and forth, renames a set, sets cosmetic looks and turns them off and on with the eye.
// Logs "WTEST ..." lines and "UITOUR SHOT <name>" when a screenshot should be taken.
UCLASS()
class UWSWardrobeTest : UScriptWorldSubsystem
{
    private int Stage = 0;
    private float Clock = 0;
    private float Waited = 0;
    private FString ShotName;
    private bool bShot = false;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (Stage < 0 || WSDS::IsHeadlessHost() || !System::ParseParam(System::GetCommandLine(), "WSWardrobeTest"))
            return;
        APlayerCharacter Player = Cast<APlayerCharacter>(Gameplay::GetPlayerPawn(0));
        AHercHUD HUD = Game::GetHUD();
        if (Player == nullptr || HUD == nullptr || HUD.Widget_PlayerInventory == nullptr)
            return;
        Waited += DeltaTime;
        if (Waited < 20)
            return;
        if (Stage == 0 && !HasItem(Player, "Items.Hat_RareSpooky_Purple") && !HasItem(Player, "Items.Trinket_LuckyCharm") && !System::ParseParam(System::GetCommandLine(), "WSWardrobeRestartTest"))
            return; // waiting for the test items
        Clock += DeltaTime;
        if (!bShot && Clock >= 3.5 && !ShotName.IsEmpty())
        {
            bShot = true;
            WSCoop::Info(f"UITOUR SHOT {ShotName}");
        }
        if (Clock < 6.5)
            return;
        Clock = 0;
        bShot = false;
        ShotName = "";
        Next(Player, HUD);
    }

    private bool HasItem(APlayerCharacter Player, const FString& Tag)
    {
        return FindItem(Player, Tag) != nullptr;
    }

    private UItemStack FindItem(APlayerCharacter Player, const FString& Tag)
    {
        for (UItemStack S : Player.InventoryComp.GetAllItemStacks())
        {
            if (S != nullptr && S.GetItemTag().ToString() == Tag)
                return S;
        }
        return nullptr;
    }

    private void LogWorn(APlayerCharacter Player, const FString& When)
    {
        FString Out;
        for (int i = 0; i < WSWardrobe::NumGear; i++)
        {
            UHercEquipmentInstance Inst = Player.EquipmentComp.GetEquipmentAtSlot(WSWardrobe::GearSlot(i));
            FString Tag = "-";
            if (Inst != nullptr && Inst.ItemStack != nullptr)
                Tag = Inst.ItemStack.GetItemTag().ToString().Replace("Items.", "");
            Out += f" {i}={Tag}";
        }
        FWSWardrobeState S;
        FString State = "none";
        if (WSWardrobe::LocalState(S))
        {
            State = f"active={S.ActiveSet}";
            for (const FString& F : S.Fields)
                State += f" [{F}]";
        }
        UCharacterVisualsComponent Visuals = UCharacterVisualsComponent::Get(Player);
        FString Parts;
        for (int i = 0; i < WSWardrobe::NumLooks; i++)
        {
            const UCharacterPartData P = Visuals != nullptr ? Visuals.GetPart(WSWardrobe::LookPartSlot(i), false) : nullptr;
            FString PN = "none";
            if (P != nullptr)
                PN = P.GetName().ToString();
            Parts += f" {WSWardrobe::LookSlotName(i)}={PN}";
        }
        WSCoop::Info(f"WTEST {When}: worn{Out} | parts{Parts} | state {State}");
    }

    // Equips a bag item the way the inventory does (the game sends it to the server).
    private void EquipFromBag(APlayerCharacter Player, const FString& Tag, FGameplayTag SlotTag)
    {
        UItemStack Stack = FindItem(Player, Tag);
        if (Stack == nullptr)
        {
            WSCoop::Info(f"WTEST no {Tag} in the bag");
            return;
        }
        UHercEquipmentInstance Inst = Player.EquipmentComp.GetEquipmentAtSlot(SlotTag);
        const int ExistingSlot = Stack.GetSlot();
        Player.InventoryComp.RemoveItemStack(Stack);
        UItemStack Old = Inst != nullptr ? Inst.ItemStack : nullptr;
        if (Inst != nullptr)
            Player.EquipmentComp.UnequipItem(Inst);
        Player.EquipmentComp.EquipItem(Stack, SlotTag);
        if (Old != nullptr)
        {
            Old.SetSlot(ExistingSlot);
            Player.InventoryComp.AddItemStack(Old);
        }
        WSCoop::Info(f"WTEST equipped {Tag}");
    }

    // Item counts as this game sees them (bag + worn), by tag.
    private void LogCounts(APlayerCharacter Player, const FString& When)
    {
        TMap<FString, int> Counts;
        for (UItemStack S : Player.InventoryComp.GetAllItemStacks())
        {
            if (S == nullptr)
                continue;
            const FString T = S.GetItemTag().ToString();
            if (!T.Contains("Ring") && !T.Contains("Hat") && !T.Contains("Outfit") && !T.Contains("Trinket"))
                continue;
            int N = 0;
            Counts.Find(T, N);
            Counts.Add(T, N + 1);
        }
        for (UHercEquipmentInstance Inst : Player.EquipmentComp.GetAllEquippedItems())
        {
            if (Inst == nullptr || Inst.ItemStack == nullptr)
                continue;
            const FString T = Inst.ItemStack.GetItemTag().ToString();
            if (!T.Contains("Ring") && !T.Contains("Hat") && !T.Contains("Outfit") && !T.Contains("Trinket"))
                continue;
            int N = 0;
            Counts.Find(T, N);
            Counts.Add(T, N + 1);
        }
        FString Out;
        for (auto Pair : Counts)
            Out += f" {Pair.Key}={Pair.Value}";
        WSCoop::Info(f"WTEST counts {When}:{Out}");
    }

    private void NextDupe(APlayerCharacter Player, AHercHUD HUD)
    {
        const int S = Stage++;
        LogWorn(Player, f"before dupe stage {S}");
        LogCounts(Player, f"before dupe stage {S}");
        const bool bAfterRestart = System::ParseParam(System::GetCommandLine(), "WSWardrobeRestartTest");
        if (bAfterRestart)
        {
            // Second run on the same character after a server restart: the stored sets must come back intact.
            if (S == 0)
                WSWardrobe::Send(WSWardrobe::OpSwitch, 1, "");
            else if (S == 1)
                WSWardrobe::Send(WSWardrobe::OpSwitch, 0, "");
            else if (S == 2)
                WSWardrobe::Send(WSWardrobe::OpSwitch, 1, "");
            else
            {
                WSCoop::Info("WTEST done");
                Stage = -1;
            }
            return;
        }
        if (S == 0)
        {
            EquipFromBag(Player, "Items.RingCommon1", GameplayTags::EquipmentSlot_Ring_1);
            EquipFromBag(Player, "Items.Trinket_LuckyCharm", GameplayTags::EquipmentSlot_Trinket_1);
        }
        else if (S == 1)
            WSWardrobe::Send(WSWardrobe::OpSwitch, 1, "");
        else if (S == 2)
        {
            EquipFromBag(Player, "Items.RingCommon2", GameplayTags::EquipmentSlot_Ring_1);
            EquipFromBag(Player, "Items.Hat_Common01_Blue", GameplayTags::EquipmentSlot_Hat);
        }
        else if (S == 3 || S == 5 || S == 7)
            WSWardrobe::Send(WSWardrobe::OpSwitch, 0, "");
        else if (S == 4 || S == 8)
            WSWardrobe::Send(WSWardrobe::OpSwitch, 1, "");
        else if (S == 6)
            WSWardrobe::Send(WSWardrobe::OpSwitch, 2, "");
        else
        {
            WSCoop::Info("WTEST done");
            Stage = -1;
        }
    }

    private void Next(APlayerCharacter Player, AHercHUD HUD)
    {
        if (System::ParseParam(System::GetCommandLine(), "WSWardrobeDupeTest"))
        {
            NextDupe(Player, HUD);
            return;
        }
        UPlayerInventoryWidget Inventory = HUD.Widget_PlayerInventory;
        UCommonActivatableWidget CharPanel = Cast<UCommonActivatableWidget>(Inventory.GetWidgetFromName(n"Widget_CharacterPanel"));
        UWSWardrobeView View = UWSWardrobeView::Get();
        const int S = Stage++;
        LogWorn(Player, f"before stage {S}");
        if (S == 0)
        {
            Inventory.ActivateWidget();
            if (CharPanel != nullptr)
                CharPanel.ActivateWidget();
            ShotName = "sets";
        }
        else if (S == 1)
            WSWardrobe::Send(WSWardrobe::OpSwitch, 1, "");
        else if (S == 2)
            EquipFromBag(Player, "Items.Hat_Common01_Blue", GameplayTags::EquipmentSlot_Hat);
        else if (S == 3)
        {
            WSWardrobe::Send(WSWardrobe::OpSwitch, 0, "");
            ShotName = "set1";
        }
        else if (S == 4)
        {
            WSWardrobe::Send(WSWardrobe::OpSwitch, 1, "");
            ShotName = "set2";
        }
        else if (S == 5)
        {
            View.TestRename(1, "Blue hat");
            View.OpenRename(1, "Blue hat");
            ShotName = "rename";
        }
        else if (S == 6)
        {
            View.CloseRename();
            View.SetLooksView(true);
            // The real path: pick the hat up in the bag (as a click does), then click the cosmetic hat slot.
            UItemStack Hat = FindItem(Player, "Items.Hat_RareSpooky_Purple");
            if (Hat != nullptr)
            {
                Player.InventoryComp.GrabItemStack(Hat);
                HUD.SetGrabbedItem(Hat);
            }
            View.LookSlotClicked(0, "");
            WSWardrobe::Send(WSWardrobe::OpSetLook, 1, "Items.Outfit_RareSpooky_Purple");
            ShotName = "looks";
        }
        else if (S == 7)
        {
            WSWardrobe::Send(WSWardrobe::OpShowLook, 0, "0");
            ShotName = "hat eye off";
        }
        else if (S == 8)
        {
            if (CharPanel != nullptr)
                CharPanel.DeactivateWidget();
            Inventory.DeactivateWidget();
            ShotName = "character real hat";
        }
        else if (S == 9)
        {
            WSWardrobe::Send(WSWardrobe::OpShowLook, 0, "1");
            ShotName = "character cosmetic";
        }
        else if (S == 10)
        {
            // Lose the blue hat from the bag while set 1 is on: set 2 must then say it is missing and keep it.
            WSWardrobe::Send(WSWardrobe::OpSwitch, 0, "");
        }
        else if (S == 11)
        {
            UItemStack Blue = FindItem(Player, "Items.Hat_Common01_Blue");
            if (Blue != nullptr)
                Player.InventoryComp.DropItemStack(Blue);
            WSCoop::Info(f"WTEST dropped the blue hat: {Blue != nullptr}");
        }
        else if (S == 12)
            WSWardrobe::Send(WSWardrobe::OpSwitch, 1, "");
        else if (S == 13)
            WSWardrobe::Send(WSWardrobe::OpSwitch, 2, "");
        else
        {
            WSCoop::Info("WTEST done");
            Stage = -1;
        }
    }
}
