// WitchspireCoopOverhaul - gear sets and cosmetics.
//
// Gear sets: three named sets of the character panel's equipment (hat, robe, amulet, two rings, two trinkets and the
// broom). Each set owns its items, separate from the bag: what you equip while a set is worn belongs to that set.
// Picking another set stores the worn gear with its set (on the server, saved with the world) and equips the other
// set's gear, so an item is only ever in one set. A set picked for the first time is empty. Click the active set to
// rename it. Weapons (hotbar) and familiars are not part of a set.
//
// Cosmetics: a hat look and a robe look that show instead of the real ones; stats always come from the real gear.
// Put an item from the bag on a cosmetic slot to wear its look (the item stays in the bag); click the slot again to
// forget the look. The eye button next to a slot shows the real gear again without forgetting the look. Every player
// sees everyone's cosmetics (each game swaps the character part locally, like the game does for equipment).
//
// Server: per player records in AWSCoopManager.WardrobeRecords (saved with the world, by player key), the other sets'
// items in a hidden chest (AWSWardrobeVault), online players' state in AWSCoopManager.WardrobeStates (replicated). Requests: UWSIdentityComponent.WSServerWardrobe(Op, Index,
// Text). Setting Coop.Wardrobe.

struct FWSWardrobeState
{
    UPROPERTY()
    APlayerState Owner;

    UPROPERTY()
    int ActiveSet = 0;

    // Set names, then each set as "slot=fingerprint;..." ("-": never used), then per cosmetic slot the item tag of
    // the look ("" for none) and "1"/"0" for shown (one flat array keeps the struct simple to compare).
    UPROPERTY()
    TArray<FString> Fields;
};

struct FWSWardrobeRecord
{
    FString Key;
    int Active = 0;
    TArray<FString> Names;
    TArray<FString> Sets;
    TArray<FString> Looks;
    TArray<bool> Shown;
};


namespace WSWardrobe
{
    const int NumSets = 3;
    const int NumGear = 8;
    const int NumLooks = 2;
    const int MaxNameLength = 20;

    const int OpSwitch = 1;
    const int OpRename = 2;
    const int OpSetLook = 3;
    const int OpShowLook = 4;

    const FString EyeIconFile = "Script/Mods/WSCoop/Icons/eye.png";
    const FString EyeOffIconFile = "Script/Mods/WSCoop/Icons/eye-off.png";

    bool Enabled() { return WSCoop::Flag("Wardrobe", true); }

    bool ServerAllows()
    {
        AWSCoopManager Manager = WSCoop::GetManager();
        return Manager != nullptr && Manager.bWardrobeEnabled;
    }

    FGameplayTag GearSlot(int Index)
    {
        if (Index == 0)
            return GameplayTags::EquipmentSlot_Hat;
        if (Index == 1)
            return GameplayTags::EquipmentSlot_Outfit;
        if (Index == 2)
            return GameplayTags::EquipmentSlot_Amulet;
        if (Index == 3)
            return GameplayTags::EquipmentSlot_Ring_1;
        if (Index == 4)
            return GameplayTags::EquipmentSlot_Ring_2;
        if (Index == 5)
            return GameplayTags::EquipmentSlot_Trinket_1;
        if (Index == 6)
            return GameplayTags::EquipmentSlot_Trinket_2;
        if (Index == 7)
            return GameplayTags::EquipmentSlot_Broom;
        return FGameplayTag();
    }

    // The slot a ring or trinket can also go in (the other ring / trinket slot); -1 for the others.
    int TwinSlot(int Index)
    {
        if (Index == 3)
            return 4;
        if (Index == 4)
            return 3;
        if (Index == 5)
            return 6;
        if (Index == 6)
            return 5;
        return -1;
    }

    FString GearSlotName(int Index)
    {
        if (Index == 0)
            return "Hat";
        if (Index == 1)
            return "Robe";
        if (Index == 2)
            return "Amulet";
        if (Index == 3 || Index == 4)
            return "Ring";
        if (Index == 5 || Index == 6)
            return "Trinket";
        if (Index == 7)
            return "Broom";
        return "?";
    }

    // Cosmetic slots: the equipment slot they stand in for and the character part they change.
    FGameplayTag LookEquipSlot(int Index)
    {
        return Index == 0 ? GameplayTags::EquipmentSlot_Hat : GameplayTags::EquipmentSlot_Outfit;
    }

    FGameplayTag LookPartSlot(int Index)
    {
        return Index == 0 ? GameplayTags::CharacterVisual_Player_Slot_Hat : GameplayTags::CharacterVisual_Player_Slot_Outfit;
    }

    FString LookSlotName(int Index)
    {
        return Index == 0 ? "Hat" : "Robe";
    }

    FString JoinList(const TArray<FString>& Items)
    {
        FString Out;
        for (const FString& I : Items)
        {
            if (!Out.IsEmpty())
                Out += ", ";
            Out += I;
        }
        return Out;
    }

    FString DefaultName(int Index)
    {
        return f"Set {Index + 1}";
    }

    FString CleanName(const FString& Raw, int Index)
    {
        FString S = Raw.Replace("\t", " ").Replace("\n", " ").Replace("\r", " ").Replace("|", " ").Replace(";", " ");
        S = S.TrimStartAndEnd().Left(MaxNameLength).TrimStartAndEnd();
        return S.IsEmpty() ? DefaultName(Index) : S;
    }

    // ---------------- items ----------------

    // Identifies one item well enough to find it again after a restart: tag, level, rarity and rolled stats.
    FString Fingerprint(UItemStack Stack)
    {
        if (Stack == nullptr || Stack.ItemDefinition == nullptr)
            return "";
        const FString Tag = Stack.GetItemTag().ToString();
        int Level = 0;
        TOptional<int> L = Stack.GetItemLevel();
        if (L.IsSet())
            Level = L.GetValue();
        FString Effects;
        const UItemRuntimeFragment_Rarity Rarity = Stack.GetRuntimeFragment_Rarity();
        if (Rarity != nullptr)
        {
            for (const FPassiveEffect& Effect : Rarity.RarityEffects)
            {
                FString EffectName = "none";
                if (Effect.GameplayEffectClass.IsValid())
                    EffectName = Effect.GameplayEffectClass.Get().GetName().ToString();
                Effects += f"{EffectName}{Effect.Magnitude :.3f},";
            }
        }
        const int Hash = Effects.IsEmpty() ? 0 : int(Effects.GetHash());
        return f"{Tag}~{Level}~{int(Stack.GetItemRarity())}~{Hash}";
    }

    FString FingerprintTag(const FString& Fp)
    {
        TArray<FString> F;
        Fp.ParseIntoArray(F, "~", false);
        return F.Num() > 0 ? F[0] : "";
    }

    // 3 = the same item, 2 = same kind and rarity, 1 = same kind, 0 = no match.
    int MatchScore(const FString& Want, const FString& Have)
    {
        if (Want.IsEmpty() || Have.IsEmpty())
            return 0;
        if (Want == Have)
            return 3;
        TArray<FString> A;
        TArray<FString> B;
        Want.ParseIntoArray(A, "~", false);
        Have.ParseIntoArray(B, "~", false);
        if (A.Num() < 4 || B.Num() < 4 || A[0] != B[0])
            return 0;
        return A[2] == B[2] ? 2 : 1;
    }

    FString ItemName(const FString& TagText)
    {
        if (TagText.IsEmpty())
            return "";
        const FGameplayTag Tag = FGameplayTag::RequestGameplayTag(FName(TagText), false);
        const UItemDefinition Def = Tag.IsValid() ? UItemSubsystem::GetItemDefinition(Tag) : nullptr;
        if (Def == nullptr)
            return TagText.Replace("Items.", "");
        return Def.DisplayName.ToString();
    }

    // The look an item gives in a cosmetic slot (nullptr: the item has none for that slot).
    const UCharacterPartData PartOfItem(const UItemDefinition Def, int LookIndex)
    {
        if (Def == nullptr)
            return nullptr;
        const UItemFragment_CharacterPart Frag = Def.GetFragment_CharacterPart();
        if (Frag == nullptr || Frag.Part == nullptr || Frag.Part.Slot != LookPartSlot(LookIndex))
            return nullptr;
        return Frag.Part;
    }

    const UCharacterPartData PartOfTag(const FString& TagText, int LookIndex)
    {
        if (TagText.IsEmpty())
            return nullptr;
        const FGameplayTag Tag = FGameplayTag::RequestGameplayTag(FName(TagText), false);
        if (!Tag.IsValid())
            return nullptr;
        return PartOfItem(UItemSubsystem::GetItemDefinition(Tag), LookIndex);
    }

    // Which cosmetic slot an item's look fits (-1: none).
    int LookSlotOf(const UItemDefinition Def)
    {
        for (int i = 0; i < NumLooks; i++)
        {
            if (PartOfItem(Def, i) != nullptr)
                return i;
        }
        return -1;
    }

    // The part the real equipment shows in a cosmetic slot (what the game itself would show).
    const UCharacterPartData RealPart(APlayerCharacter Player, int LookIndex)
    {
        if (Player == nullptr || Player.EquipmentComp == nullptr)
            return nullptr;
        UHercEquipmentInstance Inst = Player.EquipmentComp.GetEquipmentAtSlot(LookEquipSlot(LookIndex));
        if (Inst == nullptr || Inst.ItemStack == nullptr)
            return nullptr;
        const UItemDefinition Def = Inst.ItemStack.GetItemDefinition();
        const UItemRuntimeFragment_CharacterPartOverride Override = Inst.ItemStack.GetRuntimeFragment_CharacterPartOverride();
        if (Override != nullptr && Override.CanApply(Def))
        {
            const UCharacterPartData Part = PartOfItem(UItemSubsystem::GetItemDefinition(Override.TargetItem), LookIndex);
            if (Part != nullptr)
                return Part;
        }
        return PartOfItem(Def, LookIndex);
    }

    // ---------------- records ----------------

    FWSWardrobeRecord NewRecord(const FString& Key)
    {
        FWSWardrobeRecord R;
        R.Key = Key;
        for (int i = 0; i < NumSets; i++)
        {
            R.Names.Add(DefaultName(i));
            R.Sets.Add("-");
        }
        for (int i = 0; i < NumLooks; i++)
        {
            R.Looks.Add("");
            R.Shown.Add(true);
        }
        return R;
    }

    // "key \t active \t name0 \t set0 \t name1 \t set1 \t name2 \t set2 \t look0 \t shown0 \t look1 \t shown1"
    FString FormatRecord(const FWSWardrobeRecord& R)
    {
        FString S = f"{R.Key}\t{R.Active}";
        for (int i = 0; i < NumSets; i++)
            S += f"\t{R.Names[i]}\t{R.Sets[i]}";
        for (int i = 0; i < NumLooks; i++)
        {
            const FString On = R.Shown[i] ? "1" : "0";
            S += f"\t{R.Looks[i]}\t{On}";
        }
        return S;
    }

    bool ParseRecord(const FString& Line, FWSWardrobeRecord& Out)
    {
        TArray<FString> F;
        Line.ParseIntoArray(F, "\t", false);
        if (F.Num() < 2 + NumSets * 2 + NumLooks * 2 || F[0].IsEmpty())
            return false;
        Out = NewRecord(F[0]);
        Out.Active = Math::Clamp(String::Conv_StringToInt(F[1]), 0, NumSets - 1);
        for (int i = 0; i < NumSets; i++)
        {
            Out.Names[i] = CleanName(F[2 + i * 2], i);
            Out.Sets[i] = F[3 + i * 2].IsEmpty() ? "" : F[3 + i * 2];
        }
        const int L = 2 + NumSets * 2;
        for (int i = 0; i < NumLooks; i++)
        {
            Out.Looks[i] = F[L + i * 2];
            Out.Shown[i] = F[L + i * 2 + 1] != "0";
        }
        return true;
    }

    // A set string as one fingerprint per gear slot ("" for empty). "-" (never used) gives all empty.
    TArray<FString> DecodeSet(const FString& Set)
    {
        TArray<FString> Out;
        for (int i = 0; i < NumGear; i++)
            Out.Add("");
        if (Set == "-")
            return Out;
        TArray<FString> Parts;
        Set.ParseIntoArray(Parts, ";", true);
        for (const FString& P : Parts)
        {
            FString L;
            FString R;
            if (!P.Split("=", L, R))
                continue;
            const int Index = String::Conv_StringToInt(L);
            if (Index >= 0 && Index < NumGear)
                Out[Index] = R;
        }
        return Out;
    }

    FString EncodeSet(const TArray<FString>& Slots)
    {
        FString S;
        for (int i = 0; i < Slots.Num(); i++)
        {
            if (Slots[i].IsEmpty())
                continue;
            if (!S.IsEmpty())
                S += ";";
            S += f"{i}={Slots[i]}";
        }
        return S;
    }

    FWSWardrobeState StateOf(const FWSWardrobeRecord& R, APlayerState Owner)
    {
        FWSWardrobeState State;
        State.Owner = Owner;
        State.ActiveSet = R.Active;
        for (int i = 0; i < NumSets; i++)
            State.Fields.Add(R.Names[i]);
        for (int i = 0; i < NumSets; i++)
            State.Fields.Add(R.Sets[i]);
        for (int i = 0; i < NumLooks; i++)
        {
            State.Fields.Add(R.Looks[i]);
            State.Fields.Add(R.Shown[i] ? "1" : "0");
        }
        return State;
    }

    bool SameState(const FWSWardrobeState& A, const FWSWardrobeState& B)
    {
        if (A.Owner != B.Owner || A.ActiveSet != B.ActiveSet || A.Fields.Num() != B.Fields.Num())
            return false;
        for (int i = 0; i < A.Fields.Num(); i++)
        {
            if (A.Fields[i].Compare(B.Fields[i], ESearchCase::CaseSensitive) != 0)
                return false;
        }
        return true;
    }

    // Readers for the replicated state.
    FString StateName(const FWSWardrobeState& S, int Set)
    {
        return S.Fields.IsValidIndex(Set) ? S.Fields[Set] : DefaultName(Set);
    }

    FString StateSet(const FWSWardrobeState& S, int Set)
    {
        return S.Fields.IsValidIndex(NumSets + Set) ? S.Fields[NumSets + Set] : "-";
    }

    FString StateLook(const FWSWardrobeState& S, int Look)
    {
        const int I = NumSets * 2 + Look * 2;
        return S.Fields.IsValidIndex(I) ? S.Fields[I] : "";
    }

    bool StateShown(const FWSWardrobeState& S, int Look)
    {
        const int I = NumSets * 2 + Look * 2 + 1;
        return !S.Fields.IsValidIndex(I) || S.Fields[I] != "0";
    }

    // The items of a set, one line each, for tooltips.
    FString SetSummary(const FString& Set)
    {
        if (Set == "-" || Set.IsEmpty())
            return "No gear in this set yet.";
        const TArray<FString> Slots = DecodeSet(Set);
        FString Out;
        for (int i = 0; i < NumGear; i++)
        {
            if (Slots[i].IsEmpty())
                continue;
            if (!Out.IsEmpty())
                Out += "\n";
            Out += f"{GearSlotName(i)}: {ItemName(FingerprintTag(Slots[i]))}";
        }
        return Out.IsEmpty() ? "No gear in this set yet." : Out;
    }

    // ---------------- requests ----------------

    // Server: from the player's request (UWSIdentityComponent.WSServerWardrobe) or the local host directly.
    void ServerHandle(APlayerController PC, int Op, int Index, const FString& Text)
    {
        UWSWardrobeServer Server = UWSWardrobeServer::Get();
        if (Server != nullptr)
            Server.Handle(PC, Op, Index, Text);
    }

    // Client: send a request to the server (or handle it here on a host / single player).
    bool Send(int Op, int Index, const FString& Text)
    {
        APlayerController PC = Gameplay::GetPlayerController(0);
        if (PC == nullptr)
            return false;
        if (System::IsServer())
        {
            ServerHandle(PC, Op, Index, Text);
            return true;
        }
        UWSIdentityComponent Channel = WSIdentity::GetComponent(PC);
        if (Channel == nullptr)
            return false;
        Channel.WSServerWardrobe(Op, Index, Text);
        return true;
    }

    // The local player's replicated state (false when the server has none for us yet).
    bool LocalState(FWSWardrobeState& Out)
    {
        APlayerController PC = Gameplay::GetPlayerController(0);
        AWSCoopManager Manager = WSCoop::GetManager();
        if (PC == nullptr || PC.PlayerState == nullptr || Manager == nullptr)
            return false;
        for (const FWSWardrobeState& S : Manager.WardrobeStates)
        {
            if (S.Owner == PC.PlayerState)
            {
                Out = S;
                return true;
            }
        }
        return false;
    }
}

// Server: gear set swaps, names and cosmetic choices; keeps the replicated state of online players current.
// Every set owns its items: the worn set is what the player has equipped, the other sets' items wait in
// a hidden chest, AWSWardrobeVault (saved with the world like any chest, never in the bag), so an item is only ever in one set.
UCLASS()
class UWSWardrobeServer : UScriptWorldSubsystem
{
    private TMap<APlayerController, float> LastSwitch;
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
            Manager.bWardrobeEnabled = WSWardrobe::Enabled();
            bFlagSet = true;
            WSCoop::Info(f"Wardrobe: gear sets and cosmetics {Manager.bWardrobeEnabled}; {Manager.WardrobeStoredCount()} stored set items");
        }
        Clock += DeltaTime;
        if (Clock < 1.0)
            return;
        Clock = 0;
        Checks++;
        if (Checks == 15)
        {
            UInventoryComponent Vault = Manager.WardrobeInventory(false);
            if (Vault != nullptr)
            {
                const int Pruned = Manager.WardrobePrune();
                WSCoop::Info(f"Wardrobe: vault holds {Vault.GetAllItemStacks().Num()} items (capacity {Vault.GetCapacity()}, {Manager.WardrobeStoredCount()} listed, {Pruned} stale entries dropped)");
            }
            else
                WSCoop::Info(f"Wardrobe: no vault yet ({Manager.WardrobeStoredCount()} listed)");
        }
        SyncStates();
    }

    private int Checks = 0;

    // The sets' contents as "gear=fingerprint;..." strings: the worn set from the equipment, the others from storage.
    private void FillSets(AWSCoopManager Manager, APlayerCharacter Player, const FString& Key, FWSWardrobeRecord& R)
    {
        for (int Set = 0; Set < WSWardrobe::NumSets; Set++)
        {
            TArray<FString> Slots;
            for (int g = 0; g < WSWardrobe::NumGear; g++)
            {
                UItemStack Stack = nullptr;
                if (Set == R.Active)
                {
                    UHercEquipmentInstance Inst = Player.EquipmentComp != nullptr ? Player.EquipmentComp.GetEquipmentAtSlot(WSWardrobe::GearSlot(g)) : nullptr;
                    Stack = Inst != nullptr ? Inst.ItemStack : nullptr;
                }
                else
                    Stack = Manager.WardrobeStoredStack(Key, Set, g);
                Slots.Add(WSWardrobe::Fingerprint(Stack));
            }
            R.Sets[Set] = WSWardrobe::EncodeSet(Slots);
        }
    }

    // Online players' state for every game (only entries that changed are touched).
    void SyncStates()
    {
        AWSCoopManager Manager = WSCoop::GetManager();
        AGameStateBase GameState = Gameplay::GetGameState();
        if (Manager == nullptr || GameState == nullptr)
            return;
        bool bChanged = false;
        TArray<APlayerState> Online;
        for (APlayerState PS : GameState.PlayerArray)
        {
            APlayerCharacter Player = PS != nullptr ? Cast<APlayerCharacter>(PS.GetPawn()) : nullptr;
            if (Player == nullptr)
                continue;
            const FString Key = WSCoop::PlayerKey(Player);
            if (Key.IsEmpty())
                continue;
            if (!Manager.bWardrobeEnabled)
            {
                // Turned off: stored set items go back to their owner's bag (as far as it has room).
                if (Manager.WardrobeHasStored(Key))
                    ReturnStored(Manager, Player, Key);
                continue;
            }
            Online.Add(PS);
            FWSWardrobeRecord R = Manager.GetWardrobeRecord(Key);
            FillSets(Manager, Player, Key, R);
            const FWSWardrobeState Want = WSWardrobe::StateOf(R, PS);
            bool bFound = false;
            for (int i = 0; i < Manager.WardrobeStates.Num(); i++)
            {
                if (Manager.WardrobeStates[i].Owner != PS)
                    continue;
                bFound = true;
                if (!WSWardrobe::SameState(Manager.WardrobeStates[i], Want))
                {
                    Manager.WardrobeStates[i] = Want;
                    bChanged = true;
                }
            }
            if (!bFound)
            {
                Manager.WardrobeStates.Add(Want);
                bChanged = true;
            }
        }
        for (int i = Manager.WardrobeStates.Num() - 1; i >= 0; --i)
        {
            if (!IsValid(Manager.WardrobeStates[i].Owner) || !Online.Contains(Manager.WardrobeStates[i].Owner))
            {
                Manager.WardrobeStates.RemoveAt(i);
                bChanged = true;
            }
        }
        if (bChanged)
            Manager.ForceNetUpdate();
    }

    private void ReturnStored(AWSCoopManager Manager, APlayerCharacter Player, const FString& Key)
    {
        int Returned = 0;
        int Left = 0;
        for (int Set = 0; Set < WSWardrobe::NumSets; Set++)
        {
            for (int g = 0; g < WSWardrobe::NumGear; g++)
            {
                UItemStack Stack = Manager.WardrobeStoredStack(Key, Set, g);
                if (Stack == nullptr)
                    continue;
                if (Player.InventoryComp == nullptr || !Player.InventoryComp.CanAddItemStack(Stack))
                {
                    Left++;
                    continue;
                }
                Manager.WardrobeInventory(false).RemoveItemStack(Stack);
                Manager.WardrobeForget(Key, Set, g);
                Manager.WardrobeDirty();
                Player.InventoryComp.AddItemStack(Stack);
                Returned++;
            }
        }
        if (Returned > 0)
        {
            FString Message = f"Gear sets are turned off on this server: {Returned} item(s) from your other sets are back in your bag.";
            if (Left > 0)
                Message += f" {Left} more come back when your bag has room.";
            WSCoop::Notify(Player, Message, "Gear sets");
            WSCoop::Info(f"Wardrobe: returned {Returned} stored set items to '{WSCoop::PlayerName(Player)}' ({Left} left)");
        }
    }

    void Handle(APlayerController PC, int Op, int Index, const FString& Text)
    {
        AWSCoopManager Manager = WSCoop::GetManager();
        APlayerCharacter Player = PC != nullptr ? Cast<APlayerCharacter>(PC.GetControlledPawn()) : nullptr;
        if (Manager == nullptr || Player == nullptr)
            return;
        if (!Manager.bWardrobeEnabled)
        {
            WSCoop::Notify(Player, "This server has gear sets and cosmetics turned off.", "Wardrobe");
            return;
        }
        const FString Key = WSCoop::PlayerKey(Player);
        if (Key.IsEmpty())
            return;
        FWSWardrobeRecord R = Manager.GetWardrobeRecord(Key);
        const FString Who = WSCoop::PlayerName(Player);
        if (Op == WSWardrobe::OpSwitch)
        {
            if (Index < 0 || Index >= WSWardrobe::NumSets || Index == R.Active)
                return;
            float Last = -10;
            const float Now = float(System::GetGameTimeInSeconds());
            if (LastSwitch.Find(PC, Last) && Now - Last < 0.5)
                return;
            LastSwitch.Add(PC, Now);
            if (!Player.IsAlive())
            {
                WSCoop::Notify(Player, "You can't change gear sets while you are down.", "Gear sets");
                return;
            }
            SwitchSet(Manager, Player, Key, R, Index);
        }
        else if (Op == WSWardrobe::OpRename)
        {
            if (Index < 0 || Index >= WSWardrobe::NumSets)
                return;
            R.Names[Index] = WSWardrobe::CleanName(Text, Index);
            WSCoop::Info(f"Wardrobe: '{Who}' named set {Index + 1} '{R.Names[Index]}'");
        }
        else if (Op == WSWardrobe::OpSetLook)
        {
            if (Index < 0 || Index >= WSWardrobe::NumLooks)
                return;
            if (Text.IsEmpty())
            {
                R.Looks[Index] = "";
                WSCoop::Info(f"Wardrobe: '{Who}' cleared the {WSWardrobe::LookSlotName(Index)} look");
            }
            else
            {
                const FGameplayTag Tag = FGameplayTag::RequestGameplayTag(FName(Text), false);
                const UItemDefinition Def = Tag.IsValid() ? UItemSubsystem::GetItemDefinition(Tag) : nullptr;
                if (WSWardrobe::PartOfItem(Def, Index) == nullptr)
                {
                    WSCoop::Notify(Player, f"That item has no {WSWardrobe::LookSlotName(Index).ToLower()} look.", "Cosmetics");
                    return;
                }
                if (!Owns(Manager, Player, Key, Tag))
                {
                    WSCoop::Notify(Player, "Only items you carry or wear can be used as a look.", "Cosmetics");
                    return;
                }
                R.Looks[Index] = Tag.ToString();
                R.Shown[Index] = true;
                WSCoop::Info(f"Wardrobe: '{Who}' wears the look of {Tag.ToString()} as {WSWardrobe::LookSlotName(Index).ToLower()}");
            }
        }
        else if (Op == WSWardrobe::OpShowLook)
        {
            if (Index < 0 || Index >= WSWardrobe::NumLooks)
                return;
            R.Shown[Index] = Text == "1";
            WSCoop::Info(f"Wardrobe: '{Who}' {WSWardrobe::LookSlotName(Index).ToLower()} look shown={R.Shown[Index]}");
        }
        else
            return;
        Manager.SetWardrobeRecord(R);
        SyncStates();
    }

    // In the bag, in the hand (an item picked up in the inventory screen is out of the bag until it is put down),
    // worn, or stored with one of the player's other sets.
    private bool Owns(AWSCoopManager Manager, APlayerCharacter Player, const FString& Key, const FGameplayTag& Tag)
    {
        if (Player.InventoryComp != nullptr && Player.InventoryComp.GetTotalItemCountByTag(Tag) > 0)
            return true;
        UItemStack Grabbed = Player.InventoryComp != nullptr ? Player.InventoryComp.GetGrabbedItemStack() : nullptr;
        if (Grabbed != nullptr && Grabbed.GetItemTag() == Tag)
            return true;
        for (int Set = 0; Set < WSWardrobe::NumSets; Set++)
        {
            for (int g = 0; g < WSWardrobe::NumGear; g++)
            {
                UItemStack Stored = Manager.WardrobeStoredStack(Key, Set, g);
                if (Stored != nullptr && Stored.GetItemTag() == Tag)
                    return true;
            }
        }
        if (Player.EquipmentComp != nullptr)
        {
            for (UHercEquipmentInstance Inst : Player.EquipmentComp.GetAllEquippedItems())
            {
                if (Inst != nullptr && Inst.ItemStack != nullptr && Inst.ItemStack.GetItemTag() == Tag)
                    return true;
            }
        }
        return false;
    }

    // Debug (-WSWardrobeDebug): every bag gear stack, every equipped item and every stored set item with its object.
    void DumpItems(AWSCoopManager Manager, APlayerCharacter Player, const FString& Key, const FString& When)
    {
        if (!System::ParseParam(System::GetCommandLine(), "WSWardrobeDebug"))
            return;
        FString Bag;
        for (UItemStack S : Player.InventoryComp.GetAllItemStacks())
        {
            if (S == nullptr || S.GetItemDefinition() == nullptr)
                continue;
            const UItemFragment_Equipment Eq = S.GetItemDefinition().GetFragment_Equipment();
            if (Eq == nullptr || !Eq.IsGenericEquipment())
                continue;
            const FString T = S.GetItemTag().ToString();
            Bag += f" [{S.GetSlot()}:{T}:{S.GetName()}]";
        }
        FString Worn;
        for (UHercEquipmentInstance Inst : Player.EquipmentComp.GetAllEquippedItems())
        {
            if (Inst == nullptr || Inst.ItemStack == nullptr)
                continue;
            const FString Where = Inst.GetEquippedSlot().ToString();
            const FString T = Inst.ItemStack.GetItemTag().ToString();
            Worn += f" [{Where}:{T}:{Inst.ItemStack.GetName()}]";
        }
        FString Stored;
        for (int Set = 0; Set < WSWardrobe::NumSets; Set++)
        {
            for (int g = 0; g < WSWardrobe::NumGear; g++)
            {
                UItemStack S = Manager.WardrobeStoredStack(Key, Set, g);
                if (S == nullptr)
                    continue;
                const FString T = S.GetItemTag().ToString();
                const int Shown = Set + 1;
                Stored += f" [set{Shown}/{g}:{T}:{S.GetName()}:slot{S.GetSlot()}]";
            }
        }
        WSCoop::Info(f"Wardrobe items {When}: bag{Bag} | worn{Worn} | stored{Stored}");
    }

    void SwitchSet(AWSCoopManager Manager, APlayerCharacter Player, const FString& Key, FWSWardrobeRecord& R, int To)
    {
        UEquipmentComponent Equipment = Player.EquipmentComp;
        UInventoryComponent Storage = Manager.WardrobeInventory(true);
        if (Equipment == nullptr || Storage == nullptr)
            return;
        const int From = R.Active;
        DumpItems(Manager, Player, Key, f"before switch {From + 1} -> {To + 1}");
        int Stored = 0;
        int Equipped = 0;
        int Failed = 0;
        for (int g = 0; g < WSWardrobe::NumGear; g++)
        {
            const FGameplayTag SlotTag = WSWardrobe::GearSlot(g);
            UHercEquipmentInstance Cur = Equipment.GetEquipmentAtSlot(SlotTag);
            UItemStack CurStack = Cur != nullptr ? Cur.ItemStack : nullptr;
            UItemStack NewStack = Manager.WardrobeStoredStack(Key, To, g);
            if (CurStack == nullptr && NewStack == nullptr)
                continue;
            int FreeAt = -1;
            if (NewStack != nullptr)
            {
                FreeAt = NewStack.GetSlot();
                Storage.RemoveItemStack(NewStack);
                Manager.WardrobeForget(Key, To, g);
                Manager.WardrobeDirty();
            }
            if (Cur != nullptr)
                Equipment.UnequipItem(Cur);
            if (NewStack != nullptr)
            {
                Equipment.EquipItem(NewStack, SlotTag);
                UHercEquipmentInstance Now = Equipment.GetEquipmentAtSlot(SlotTag);
                if (Now != nullptr && Now.ItemStack == NewStack)
                    Equipped++;
                else
                {
                    // Not equipped: keep it with its set.
                    Failed++;
                    WSCoop::Info(f"Wardrobe: could not equip {NewStack.GetItemTag().ToString()} from set {To + 1}");
                    if (!Manager.WardrobeStore(Key, To, g, NewStack, FreeAt))
                        Player.InventoryComp.DropItemStack(NewStack);
                    FreeAt = -1;
                }
            }
            if (CurStack != nullptr)
            {
                if (Manager.WardrobeStore(Key, From, g, CurStack, FreeAt))
                    Stored++;
                else
                {
                    // Never lose it: back in the bag, or on the ground if the bag is full.
                    Failed++;
                    if (Player.InventoryComp.CanAddItemStack(CurStack))
                        Player.InventoryComp.AddItemStack(CurStack);
                    else
                        Player.InventoryComp.DropItemStack(CurStack);
                }
            }
        }
        R.Active = To;
        // No notice for a normal switch (the set buttons show which set is worn); only when something went wrong.
        if (Failed > 0)
            WSCoop::Notify(Player, f"{Failed} item(s) could not be put away with {R.Names[From]} and went to your bag.", "Gear sets");
        WSCoop::Info(f"Wardrobe: '{WSCoop::PlayerName(Player)}' switched set {From + 1} -> {To + 1} ({Stored} stored, {Equipped} equipped, {Failed} failed)");
        DumpItems(Manager, Player, Key, f"after switch {From + 1} -> {To + 1}");
    }
}

// Every game: shows each player's cosmetic looks by swapping the character part locally (the game itself adds and
// removes equipment parts on every machine; it skips adding a part to an occupied slot and removing one that is not
// there, so it leaves a look alone).
UCLASS()
class UWSWardrobeVisuals : UScriptWorldSubsystem
{
    private float Clock = 0;
    private TSet<FString> Applied;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (WSDS::IsHeadlessHost())
            return;
        Clock += DeltaTime;
        if (Clock < 0.25)
            return;
        Clock = 0;
        AWSCoopManager Manager = WSCoop::GetManager();
        if (Manager == nullptr)
            return;
        TSet<FString> Seen;
        for (const FWSWardrobeState& S : Manager.WardrobeStates)
        {
            APlayerCharacter Player = S.Owner != nullptr ? Cast<APlayerCharacter>(S.Owner.GetPawn()) : nullptr;
            if (Player == nullptr)
                continue;
            for (int i = 0; i < WSWardrobe::NumLooks; i++)
            {
                const FString Id = f"{Player.GetName()}|{i}";
                const UCharacterPartData Look = WSWardrobe::StateShown(S, i) ? WSWardrobe::PartOfTag(WSWardrobe::StateLook(S, i), i) : nullptr;
                if (Look != nullptr)
                {
                    Show(Player, i, Look);
                    Applied.Add(Id);
                    Seen.Add(Id);
                }
            }
        }
        // Looks that were turned off (or whose player left the list): put the real gear's part back.
        TArray<FString> Gone;
        for (const FString& Id : Applied)
        {
            if (!Seen.Contains(Id))
                Gone.Add(Id);
        }
        for (const FString& Id : Gone)
        {
            Applied.Remove(Id);
            FString Name;
            FString Index;
            if (!Id.Split("|", Name, Index))
                continue;
            APlayerCharacter Player = FindPlayer(Name);
            if (Player != nullptr)
            {
                const int I = String::Conv_StringToInt(Index);
                Show(Player, I, WSWardrobe::RealPart(Player, I));
            }
        }
    }

    private APlayerCharacter FindPlayer(const FString& Name)
    {
        for (APlayerCharacter P : WSCoop::GetPlayers())
        {
            if (P.GetName() == Name)
                return P;
        }
        return nullptr;
    }

    private void Show(APlayerCharacter Player, int LookIndex, const UCharacterPartData Part)
    {
        UCharacterVisualsComponent Visuals = UCharacterVisualsComponent::Get(Player);
        if (Visuals == nullptr)
            return;
        const UCharacterPartData Current = Visuals.GetPart(WSWardrobe::LookPartSlot(LookIndex), false);
        if (Current == Part)
            return;
        if (Current != nullptr)
            Visuals.RemovePart(Current);
        if (Part != nullptr)
            Visuals.AddPart(Part);
        if (System::ParseParam(System::GetCommandLine(), "WSWardrobeWatch") || System::ParseParam(System::GetCommandLine(), "WSWardrobeTest"))
        {
            FString Was = "none";
            FString Now = "none";
            if (Current != nullptr)
                Was = Current.GetName().ToString();
            if (Part != nullptr)
                Now = Part.GetName().ToString();
            WSCoop::Info(f"Wardrobe look: {WSCoop::PlayerName(Player)} {WSWardrobe::LookSlotName(LookIndex)} {Was} -> {Now}");
        }
    }
}

// A click on one of the wardrobe's buttons, passed on with which button it was.
UCLASS()
class UWSWardrobeClick : UObject
{
    UWSWardrobeView View;
    FString Kind;
    int Index = 0;

    UFUNCTION()
    void Clicked()
    {
        if (View != nullptr)
            View.OnButton(Kind, Index);
    }
}

// Client: the set buttons above the character panel's equipment and the cosmetics view.
UCLASS()
class UWSWardrobeView : UScriptWorldSubsystem
{
    private UUserWidget AttachedTo;
    private UWidget Bar;
    private TArray<UButton> SetButtons;
    private TArray<UTextBlock> SetLabels;
    private UButton LooksButton;
    private UTextBlock LooksLabel;
    private UWidget EquipGrid;
    private UWidget LooksPanel;
    private TArray<UEquipmentSlot> LookSlots;
    private TArray<UButton> LookButtons;
    private TArray<UImage> EyeImages;
    private TArray<UButton> EyeButtons;
    private TArray<UWSWardrobeClick> Clicks;
    private UTexture2D EyeTexture;
    private UTexture2D EyeOffTexture;
    private TSubclassOf<UCommonTextStyle> LabelStyle;
    private TSubclassOf<UCommonTextStyle> SmallStyle;
    private bool bLooksView = false;
    private FString Shown;
    private float Clock = 0;

    // Rename dialog.
    private UConfirmModalWidget RenameModal;
    private UEditableTextBox RenameBox;
    private int RenameIndex = -1;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (WSDS::IsHeadlessHost())
            return;
        Clock += DeltaTime;
        if (Clock < 0.2)
            return;
        Clock = 0;
        AHercHUD HUD = Game::GetHUD();
        UPlayerInventoryWidget Inventory = HUD != nullptr ? HUD.Widget_PlayerInventory : nullptr;
        if (Inventory == nullptr)
            return;
        UCharacterPanelWidget Panel = Cast<UCharacterPanelWidget>(Inventory.GetWidgetFromName(n"Widget_CharacterPanel"));
        if (Panel == nullptr)
            return;
        if (AttachedTo != Panel || !IsValid(Bar))
            Attach(Panel);
        Refresh();
    }

    bool IsLooksView() const
    {
        return bLooksView;
    }

    private UTextBlock Label(UObject Owner, const FString& Value, bool bSmall)
    {
        UTextBlock T = NewObject(Owner, UTextBlock);
        TSubclassOf<UCommonTextStyle> Style = bSmall ? SmallStyle : LabelStyle;
        if (Style.IsValid())
            T.ApplyStyle(Style);
        T.SetText(FText::FromString(Value));
        T.SetColorAndOpacity(FSlateColor(FLinearColor(1, 1, 1, 1)));
        T.SetShadowOffset(FVector2D(1, 1));
        T.SetShadowColorAndOpacity(FLinearColor(0, 0, 0, 0.8));
        return T;
    }

    private UWSWardrobeClick Relay(const FString& Kind, int Index)
    {
        UWSWardrobeClick C = NewObject(this, UWSWardrobeClick);
        C.View = this;
        C.Kind = Kind;
        C.Index = Index;
        Clicks.Add(C);
        return C;
    }

    private UButton TextButton(UUserWidget Panel, const FString& Kind, int Index, const FString& Text, float Width, UTextBlock&out OutLabel)
    {
        UButton Button = NewObject(Panel, UButton);
        OutLabel = Label(Panel, Text, false);
        OutLabel.SetJustification(ETextJustify::Center);
        UScaleBox Scale = NewObject(Panel, UScaleBox);
        Scale.SetStretch(EStretch::ScaleToFit);
        Scale.SetStretchDirection(EStretchDirection::DownOnly);
        Scale.SetContent(OutLabel);
        USizeBox Size = NewObject(Panel, USizeBox);
        Size.SetWidthOverride(Width);
        Size.SetHeightOverride(26);
        Size.SetContent(Scale);
        // No padding around the label: four buttons must fit the panel's width.
        FButtonStyle Style = Button.WidgetStyle;
        Style.NormalPadding = FMargin(0);
        Style.PressedPadding = FMargin(0);
        Button.SetStyle(Style);
        UButtonSlot Inner = Cast<UButtonSlot>(Button.AddChild(Size));
        if (Inner != nullptr)
            Inner.SetPadding(FMargin(0));
        Button.OnClicked.AddUFunction(Relay(Kind, Index), n"Clicked");
        return Button;
    }

    private void Attach(UCharacterPanelWidget Panel)
    {
        AttachedTo = Panel;
        SetButtons.Empty();
        SetLabels.Empty();
        LookSlots.Empty();
        LookButtons.Empty();
        EyeImages.Empty();
        EyeButtons.Empty();
        Clicks.Empty();
        Shown = "";
        bLooksView = false;
        if (LabelStyle == nullptr)
            LabelStyle = Cast<UClass>(LoadObject(UClass, WSMapMarkers::MapLabelStylePath));
        if (SmallStyle == nullptr)
            SmallStyle = Cast<UClass>(LoadObject(UClass, WSMapMarkers::CompassLabelStylePath));
        if (EyeTexture == nullptr)
            EyeTexture = Rendering::ImportFileAsTexture2D(Paths::ProjectDir() + WSWardrobe::EyeIconFile);
        if (EyeOffTexture == nullptr)
            EyeOffTexture = Rendering::ImportFileAsTexture2D(Paths::ProjectDir() + WSWardrobe::EyeOffIconFile);

        EquipGrid = Panel.Grid_EquipmentSlots;
        UOverlay Shared = EquipGrid != nullptr ? Cast<UOverlay>(EquipGrid.GetParent()) : nullptr;
        if (Shared == nullptr)
        {
            WSCoop::Info("Wardrobe: no place for the gear sets in the character panel");
            return;
        }

        // Set buttons and the cosmetics switch, in a row above the stats and the equipment.
        UHorizontalBox Row = NewObject(Panel, UHorizontalBox);
        for (int i = 0; i < WSWardrobe::NumSets; i++)
        {
            UTextBlock L;
            UButton B = TextButton(Panel, "set", i, WSWardrobe::DefaultName(i), 116, L);
            Row.AddChildToHorizontalBox(B).SetPadding(FMargin(0, 0, 6, 0));
            SetButtons.Add(B);
            SetLabels.Add(L);
        }
        LooksButton = TextButton(Panel, "looks", 0, "Cosmetic", 116, LooksLabel);
        Row.AddChildToHorizontalBox(LooksButton);
        Bar = Row;
        UOverlaySlot RowSlot = Shared.AddChildToOverlay(Row);
        RowSlot.SetHorizontalAlignment(EHorizontalAlignment::HAlign_Center);
        RowSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Top);
        RowSlot.SetPadding(FMargin(0, -44, 0, 0));
        WSUILayout::Track(Row, "gear set buttons", "button");

        BuildLooksPanel(Panel, Shared);
        WSCoop::Info(f"Wardrobe: gear set buttons added to the character panel (eye icons {EyeTexture != nullptr}/{EyeOffTexture != nullptr})");
        if (System::ParseParam(System::GetCommandLine(), "WSDumpUI"))
            WSMenu::DumpUserWidget(Panel, "Character panel");
    }

    // The cosmetic slots: same place and look as the hat and robe slots, with an eye button beside each.
    private void BuildLooksPanel(UCharacterPanelWidget Panel, UOverlay Shared)
    {
        UGridPanel Grid = NewObject(Panel, UGridPanel);
        TArray<UEquipmentSlot> Models;
        Models.Add(Panel.Widget_HatSlot);
        Models.Add(Panel.Widget_RobeSlot);
        for (int i = 0; i < WSWardrobe::NumLooks; i++)
        {
            UEquipmentSlot Model = Models[i];
            // The slot-type icon (the hat / robe drawing) left of the real slot.
            UImage Icon = NewObject(Panel, UImage);
            UImage ModelIcon = SlotIcon(Panel, Model);
            if (ModelIcon != nullptr)
            {
                Icon.SetBrush(ModelIcon.Brush);
                Icon.SetColorAndOpacity(ModelIcon.ColorAndOpacity);
            }
            UGridSlot IconSlot = Grid.AddChildToGrid(Icon, i, 0);
            UGridSlot ModelIconSlot = ModelIcon != nullptr ? Cast<UGridSlot>(ModelIcon.Slot) : nullptr;
            if (ModelIconSlot != nullptr)
            {
                IconSlot.SetVerticalAlignment(ModelIconSlot.VerticalAlignment);
                IconSlot.SetHorizontalAlignment(ModelIconSlot.HorizontalAlignment);
                IconSlot.SetPadding(ModelIconSlot.Padding);
            }
            else
            {
                IconSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
                IconSlot.SetHorizontalAlignment(EHorizontalAlignment::HAlign_Center);
                IconSlot.SetPadding(FMargin(4, 4, 8, 4));
            }

            // A copy of the game's slot widget for the look (it takes no input; the button over it does).
            UOverlay Cell = NewObject(Panel, UOverlay);
            UEquipmentSlot Look = nullptr;
            if (Model != nullptr)
            {
                Look = Cast<UEquipmentSlot>(WidgetBlueprint::CreateWidget(Model.Class, Gameplay::GetPlayerController(0)));
                if (Look != nullptr)
                {
                    Look.SlotTag = Model.SlotTag;
                    Look.SetVisibility(ESlateVisibility::HitTestInvisible);
                    Cell.AddChildToOverlay(Look);
                }
            }
            LookSlots.Add(Look);
            UButton Over = NewObject(Panel, UButton);
            Over.SetBackgroundColor(FLinearColor(0, 0, 0, 0));
            Over.OnClicked.AddUFunction(Relay("look", i), n"Clicked");
            UOverlaySlot OverSlot = Cell.AddChildToOverlay(Over);
            OverSlot.SetHorizontalAlignment(EHorizontalAlignment::HAlign_Fill);
            OverSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Fill);
            LookButtons.Add(Over);
            USizeBox CellSize = NewObject(Panel, USizeBox);
            USizeBox ModelSize = Model != nullptr ? Cast<USizeBox>(Model.GetParent()) : nullptr;
            const float CellW = ModelSize != nullptr && ModelSize.WidthOverride > 1 ? ModelSize.WidthOverride : 56.0;
            const float CellH = ModelSize != nullptr && ModelSize.HeightOverride > 1 ? ModelSize.HeightOverride : 56.0;
            CellSize.SetWidthOverride(CellW);
            CellSize.SetHeightOverride(CellH);
            CellSize.SetContent(Cell);
            UGridSlot CellSlot = Grid.AddChildToGrid(CellSize, i, 1);
            UGridSlot ModelCell = ModelSize != nullptr ? Cast<UGridSlot>(ModelSize.Slot) : nullptr;
            CellSlot.SetPadding(ModelCell != nullptr ? ModelCell.Padding : FMargin(0, 2, 0, 2));

            // Eye: look shown / real gear shown.
            UButton Eye = NewObject(Panel, UButton);
            Eye.SetBackgroundColor(FLinearColor(0, 0, 0, 0));
            UImage EyeImage = NewObject(Panel, UImage);
            if (EyeTexture != nullptr)
                EyeImage.SetBrushFromTexture(EyeTexture);
            EyeImage.SetDesiredSizeOverride(FVector2D(26, 26));
            Eye.AddChild(EyeImage);
            Eye.OnClicked.AddUFunction(Relay("eye", i), n"Clicked");
            UGridSlot EyeSlot = Grid.AddChildToGrid(Eye, i, 2);
            EyeSlot.SetVerticalAlignment(EVerticalAlignment::VAlign_Center);
            EyeSlot.SetPadding(FMargin(8, 0, 0, 0));
            EyeImages.Add(EyeImage);
            EyeButtons.Add(Eye);
        }
        UVerticalBox Column = NewObject(Panel, UVerticalBox);
        Column.AddChildToVerticalBox(Grid);
        UTextBlock Hint = Label(Panel, "Put a hat or robe from your bag here to wear its look. Your stats still come from your gear. The eye shows your real gear.", true);
        Hint.AutoWrapText = true;
        Hint.SetColorAndOpacity(FSlateColor(FLinearColor(0.82, 0.78, 0.92, 1)));
        USizeBox HintSize = NewObject(Panel, USizeBox);
        HintSize.SetWidthOverride(215);
        HintSize.SetContent(Hint);
        Column.AddChildToVerticalBox(HintSize).SetPadding(FMargin(0, 10, 0, 0));
        LooksPanel = Column;
        UOverlaySlot Placed = Shared.AddChildToOverlay(Column);
        UOverlaySlot GridSlot = Cast<UOverlaySlot>(EquipGrid.Slot);
        if (GridSlot != nullptr)
        {
            Placed.SetHorizontalAlignment(GridSlot.HorizontalAlignment);
            Placed.SetVerticalAlignment(GridSlot.VerticalAlignment);
            Placed.SetPadding(GridSlot.Padding);
        }
        Column.SetVisibility(ESlateVisibility::Collapsed);
        WSUILayout::Track(Column, "cosmetic slots", "button");
    }

    // The slot-type drawing next to a slot: the image in the grid cell beside it (same row, outer column).
    private UImage SlotIcon(UCharacterPanelWidget Panel, UEquipmentSlot Model)
    {
        UWidget ModelCell = Model;
        if (Model != nullptr && Cast<USizeBox>(Model.GetParent()) != nullptr)
            ModelCell = Model.GetParent();
        UGridSlot ModelSlot = ModelCell != nullptr ? Cast<UGridSlot>(ModelCell.Slot) : nullptr;
        if (ModelSlot == nullptr)
            return nullptr;
        UImage Best = nullptr;
        int BestDistance = 100;
        for (UWidget W : Panel.Grid_EquipmentSlots.GetAllChildren())
        {
            UGridSlot S = Cast<UGridSlot>(W.Slot);
            if (S == nullptr || S.Row != ModelSlot.Row)
                continue;
            UImage Image = Cast<UImage>(W);
            if (Image == nullptr)
            {
                TArray<UWidget> Inner;
                UUserWidget AsUser = Cast<UUserWidget>(W);
                UPanelWidget AsPanel = Cast<UPanelWidget>(W);
                if (AsPanel != nullptr)
                {
                    for (UWidget C : AsPanel.GetAllChildren())
                    {
                        if (Image == nullptr)
                            Image = Cast<UImage>(C);
                    }
                }
            }
            if (Image == nullptr)
                continue;
            const int Distance = Math::Abs(S.Column - ModelSlot.Column);
            if (Distance < BestDistance)
            {
                Best = Image;
                BestDistance = Distance;
            }
        }
        return Best;
    }

    void OnButton(const FString& Kind, int Index)
    {
        FWSWardrobeState S;
        const bool bHave = WSWardrobe::LocalState(S);
        if (!WSWardrobe::ServerAllows())
        {
            WSCoop::ShowLocalNotice("Gear sets", "This server doesn't have gear sets and cosmetics turned on.");
            return;
        }
        if (Kind == "set")
        {
            if (bLooksView)
            {
                // From the cosmetic tab: back to the gear (and put that set on if it is another one).
                SetLooksView(false);
                if (bHave && S.ActiveSet != Index)
                    WSWardrobe::Send(WSWardrobe::OpSwitch, Index, "");
            }
            else if (bHave && S.ActiveSet == Index)
                OpenRename(Index, WSWardrobe::StateName(S, Index));
            else
                WSWardrobe::Send(WSWardrobe::OpSwitch, Index, "");
        }
        else if (Kind == "looks")
            SetLooksView(true);
        else if (Kind == "eye")
        {
            const bool bNow = !bHave || WSWardrobe::StateShown(S, Index);
            WSWardrobe::Send(WSWardrobe::OpShowLook, Index, bNow ? "0" : "1");
        }
        else if (Kind == "look")
            LookSlotClicked(Index, bHave ? WSWardrobe::StateLook(S, Index) : "");
    }

    void SetLooksView(bool bOn)
    {
        bLooksView = bOn;
        if (IsValid(EquipGrid))
            EquipGrid.SetVisibility(bOn ? ESlateVisibility::Hidden : ESlateVisibility::SelfHitTestInvisible);
        if (IsValid(LooksPanel))
            LooksPanel.SetVisibility(bOn ? ESlateVisibility::SelfHitTestInvisible : ESlateVisibility::Collapsed);
        Shown = "";
        Refresh();
    }

    // A grabbed bag item sets the look; an empty hand clears it. The item always goes back to the bag.
    void LookSlotClicked(int Index, const FString& Current)
    {
        AHercHUD HUD = Game::GetHUD();
        if (HUD != nullptr && HUD.HasGrabbedItem())
        {
            UItemStack Stack = HUD.GetGrabbedItem();
            const UItemDefinition Def = Stack != nullptr ? Stack.GetItemDefinition() : nullptr;
            if (WSWardrobe::PartOfItem(Def, Index) == nullptr)
            {
                WSCoop::ShowLocalNotice("Cosmetics", f"That item has no {WSWardrobe::LookSlotName(Index).ToLower()} look.");
                return;
            }
            WSWardrobe::Send(WSWardrobe::OpSetLook, Index, Stack.GetItemTag().ToString());
            if (HUD.Widget_GrabbedItem != nullptr)
                HUD.Widget_GrabbedItem.CancelGrab();
            return;
        }
        if (!Current.IsEmpty())
            WSWardrobe::Send(WSWardrobe::OpSetLook, Index, "");
    }

    void Refresh()
    {
        if (!IsValid(Bar))
            return;
        AWSCoopManager Manager = WSCoop::GetManager();
        const bool bAllowed = Manager != nullptr && Manager.bWardrobeEnabled;
        FWSWardrobeState S;
        const bool bHave = WSWardrobe::LocalState(S);
        FString Key = bAllowed ? "on" : "off";
        Key += bLooksView ? "|looks" : "|gear";
        if (bHave)
        {
            Key += f"|{S.ActiveSet}";
            for (const FString& F : S.Fields)
                Key += f"|{F}";
        }
        if (Key == Shown)
            return;
        Shown = Key;
        Bar.SetVisibility(bAllowed ? ESlateVisibility::SelfHitTestInvisible : ESlateVisibility::Collapsed);
        if (!bAllowed && bLooksView)
        {
            SetLooksView(false);
            return;
        }
        for (int i = 0; i < SetButtons.Num(); i++)
        {
            const bool bActive = bHave && S.ActiveSet == i;
            const FString Name = bHave ? WSWardrobe::StateName(S, i) : WSWardrobe::DefaultName(i);
            SetLabels[i].SetText(FText::FromString(Name));
            FLinearColor Color = FLinearColor(0.08, 0.06, 0.14, 0.85);
            if (bActive)
                Color = bLooksView ? FLinearColor(0.28, 0.18, 0.48, 1.0) : FLinearColor(0.55, 0.35, 0.95, 1.0);
            SetButtons[i].SetBackgroundColor(Color);
            FString Tip;
            const FString Items = bHave ? WSWardrobe::SetSummary(WSWardrobe::StateSet(S, i)) : "";
            if (bActive && bLooksView)
                Tip = f"{Name} (worn now)\nClick to go back to your gear.\n\n{Items}";
            else if (bActive)
                Tip = f"{Name} (worn now)\nWhat you equip belongs to this set. Click to rename it.";
            else
                Tip = f"{Name}\nClick to put this set on (your worn gear stays with its own set).\n\n{Items}";
            SetButtons[i].SetToolTipText(FText::FromString(Tip));
        }
        LooksButton.SetBackgroundColor(bLooksView ? FLinearColor(0.55, 0.35, 0.95, 1.0) : FLinearColor(0.08, 0.06, 0.14, 0.85));
        LooksButton.SetToolTipText(FText::FromString("Cosmetic set: the hat and robe looks you show instead of your gear. They never change your stats."));
        for (int i = 0; i < WSWardrobe::NumLooks; i++)
        {
            const FString LookTag = bHave ? WSWardrobe::StateLook(S, i) : "";
            const bool bOn = !bHave || WSWardrobe::StateShown(S, i);
            UEquipmentSlot Look = LookSlots.IsValidIndex(i) ? LookSlots[i] : nullptr;
            if (Look != nullptr && Look.EquipmentImage != nullptr)
            {
                if (LookTag.IsEmpty())
                    Look.EquipmentImage.Clear();
                else
                {
                    const FGameplayTag Tag = FGameplayTag::RequestGameplayTag(FName(LookTag), false);
                    if (Tag.IsValid())
                        Look.EquipmentImage.SetImage(Tag);
                }
                Look.SetRenderOpacity(bOn ? 1.0 : 0.45);
            }
            if (EyeImages.IsValidIndex(i))
            {
                UTexture2D Tex = bOn ? EyeTexture : EyeOffTexture;
                if (Tex != nullptr)
                    EyeImages[i].SetBrushFromTexture(Tex);
                EyeImages[i].SetDesiredSizeOverride(FVector2D(26, 26));
                EyeImages[i].SetColorAndOpacity(bOn ? FLinearColor(1, 0.9, 0.6, 1) : FLinearColor(0.6, 0.58, 0.68, 1));
            }
            const FString SlotName = WSWardrobe::LookSlotName(i).ToLower();
            FString LookTip;
            if (LookTag.IsEmpty())
                LookTip = f"Cosmetic {SlotName}: none.\nPut a {SlotName} from your bag here to wear its look.";
            else
                LookTip = f"Cosmetic {SlotName}: {WSWardrobe::ItemName(LookTag)}\nClick to forget this look, or put another {SlotName} here.";
            if (LookButtons.IsValidIndex(i))
                LookButtons[i].SetToolTipText(FText::FromString(LookTip));
            if (EyeButtons.IsValidIndex(i))
            {
                FString EyeTip;
                if (bOn)
                    EyeTip = f"Showing the cosmetic {SlotName}. Click to show your real {SlotName}.";
                else
                    EyeTip = f"Showing your real {SlotName}. Click to show the cosmetic one.";
                EyeButtons[i].SetToolTipText(FText::FromString(EyeTip));
            }
        }
    }

    // ---------------- rename ----------------

    void OpenRename(int Index, const FString& Current)
    {
        UClass ModalClass = Cast<UClass>(LoadObject(UClass, WSLuminaryRespec::ConfirmModalClassPath));
        if (ModalClass == nullptr || Game::GetHUD() == nullptr)
            return;
        TSubclassOf<UHercActivatableWidget> WidgetClass = ModalClass;
        UConfirmModalWidget Modal = Cast<UConfirmModalWidget>(Game::GetHUD().PushWidgetToLayer(WidgetClass, EUILayer::MenuModal));
        if (Modal == nullptr)
            return;
        RenameModal = Modal;
        RenameIndex = Index;
        Modal.WSSetTexts(FText::FromString("Rename gear set"), FText::FromString(f"A name for set {Index + 1} (up to {WSWardrobe::MaxNameLength} letters)."),
            FText::FromString("Rename"), FText::FromString("Cancel"));
        RenameBox = NewObject(Modal, UEditableTextBox);
        RenameBox.SetText(FText::FromString(Current));
        RenameBox.SetJustification(ETextJustify::Center);
        RenameBox.SetForegroundColor(FLinearColor(0.05, 0.04, 0.08, 1));
        RenameBox.OnTextCommitted.AddUFunction(this, n"RenameCommitted");
        USizeBox BoxSize = NewObject(Modal, USizeBox);
        BoxSize.SetWidthOverride(320);
        BoxSize.SetContent(RenameBox);
        UWidget Secondary = Modal.WSSecondaryText();
        UPanelWidget Parent = Secondary != nullptr ? Secondary.GetParent() : nullptr;
        if (Parent == nullptr)
        {
            Modal.DeactivateWidget();
            Modal.RemoveFromParent();
            return;
        }
        UPanelSlot NewSlot = WSQoL::InsertAfter(Parent, Secondary, BoxSize);
        Modal.WSAddExtra(BoxSize);
        UVerticalBoxSlot V = Cast<UVerticalBoxSlot>(NewSlot);
        if (V != nullptr)
        {
            V.SetPadding(FMargin(0, 14, 0, 6));
            V.SetHorizontalAlignment(EHorizontalAlignment::HAlign_Center);
        }
        Modal.OnConfirmClickedDelegate.AddUFunction(this, n"RenameConfirmed");
        RenameBox.SetKeyboardFocus();
        WSCoop::Info(f"Wardrobe: rename dialog for set {Index + 1}");
    }

    UFUNCTION()
    private void RenameCommitted(const FText&in Text, ETextCommit CommitMethod)
    {
        if (CommitMethod == ETextCommit::OnEnter && IsValid(RenameModal))
        {
            UConfirmModalWidget Modal = RenameModal;
            RenameConfirmed(nullptr);
            Modal.DeactivateWidget();
            Modal.RemoveFromParent();
        }
    }

    UFUNCTION()
    private void RenameConfirmed(UCommonButtonBase Button)
    {
        if (RenameIndex < 0 || RenameBox == nullptr)
            return;
        WSWardrobe::Send(WSWardrobe::OpRename, RenameIndex, RenameBox.GetText().ToString());
        RenameIndex = -1;
        RenameModal = nullptr;
    }

    void CloseRename()
    {
        if (IsValid(RenameModal))
        {
            RenameModal.DeactivateWidget();
            RenameModal.RemoveFromParent();
        }
        RenameModal = nullptr;
        RenameIndex = -1;
    }

    // Test hooks (-WSWardrobeTest).
    void TestRename(int Index, const FString& Name)
    {
        WSWardrobe::Send(WSWardrobe::OpRename, Index, Name);
    }
}

// The hidden chest that holds the items of everyone's sets that are not worn. A chest, because chests keep their items
// in the world save (graves are the same kind of actor and are also placed while the game runs). Far below the map,
// hidden and without a mesh, so nobody can see or open it.
UCLASS()
class AWSWardrobeVault : AWorldChestActor
{
    default InventoryComponent.BaseCapacity = 2000;
    default bHidden = true;
    default SetActorEnableCollision(false);

    UInventoryComponent Storage()
    {
        return InventoryComponent;
    }

    UFUNCTION(BlueprintOverride)
    void BeginPlay()
    {
        SetActorHiddenInGame(true);
        SetActorEnableCollision(false);
    }

    UFUNCTION(BlueprintOverride)
    void ActorLoaded()
    {
        Super::ActorLoaded();
        WSCoop::Info(f"Wardrobe: vault loaded with {InventoryComponent.GetAllItemStacks().Num()} items");
    }
}

namespace AWSWardrobeVault
{
    FVector Spot()
    {
        return FVector(0, 0, -900000);
    }
}
