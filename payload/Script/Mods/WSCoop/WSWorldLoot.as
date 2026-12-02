// WitchspireCoopMod - what a chest, satchel or creature can drop, and how likely each item is.
//
// A loot component (or an item table) is written as a "loot string" so it can travel in survey logs, in the
// world data file WSDS downloads from wsdsmaps.com and over the network:
//     entries joined by "^"
//     i~<item tag | @item table path>~<drop chance %>~<amount>~<level min>~<level max>~<abundance 0/1>
//                                     (level 0~0 = no level limit; abundance 1 = amount scales with loot abundance)
//     t~<item table path>~<use chance 0/1>~<chance %>     (a whole item table, rolled entry by entry)
//
// Chances follow the game's rolls (ItemTable.as): every entry is rolled on its own with
// Math::RandChance(DropChance / 100, Luck), i.e. min(1, chance x luck); an "@table" entry that hits gives ONE item
// of that table, picked by weight (luck doesn't change the pick); a "t" table is rolled once with its own chance and
// then each of its entries. Luck is the player's Luck attribute (1.0 = no bonus; the game shows it as +0%).

struct FWSLootEntry
{
    FString Tag;        // item tag, or "@<table path>" for one item picked from a table
    float Chance = 100; // %
    int Amount = 1;
    int LevelMin = 0;
    int LevelMax = 0;
    bool bAbundance = false;
}

struct FWSLootGroup
{
    FString Table;      // item table path ("" = the loot component's own entries)
    bool bGated = false;
    float GateChance = 100;
    TArray<FWSLootEntry> Entries;
}

struct FWSDrop
{
    FGameplayTag ItemTag;
    FString Name;
    float Chance = 0;   // 0..1, chance to get at least one
    int AmountMin = 0;
    int AmountMax = 0;
    bool bLevelLimited = false; // only drops at some of the levels the creature can have
}

namespace WSWorldLoot
{
    bool ShowDebug()
    {
        return System::ParseParam(System::GetCommandLine(), "WSWorldDebug");
    }

    FString Join(const TArray<FString>& Parts, const FString& Sep)
    {
        FString Out;
        for (int i = 0; i < Parts.Num(); i++)
            Out += i == 0 ? Parts[i] : Sep + Parts[i];
        return Out;
    }

    FString EncodeEntry(const FItemTableEntry& E)
    {
        FString What = E.ItemTag.IsValid() ? E.ItemTag.ToString() : (E.SubLootTable != nullptr ? "@" + E.SubLootTable.GetPathName() : "");
        if (What.IsEmpty())
            return "";
        const int LvMin = E.bHasLevelRestriction ? E.LevelRange.LowerBound.Value : 0;
        const int LvMax = E.bHasLevelRestriction ? E.LevelRange.UpperBound.Value : 0;
        const int Abund = E.bIgnoreLootAbundance ? 0 : 1;
        return f"i~{What}~{E.DropChance}~{E.Amount}~{LvMin}~{LvMax}~{Abund}";
    }

    FString EncodeEntries(const TArray<FItemTableEntry>& Items)
    {
        TArray<FString> Parts;
        for (const FItemTableEntry& E : Items)
        {
            const FString S = EncodeEntry(E);
            if (!S.IsEmpty())
                Parts.Add(S);
        }
        return Join(Parts, "^");
    }

    FString EncodeLoot(const ULootComponent Loot)
    {
        if (Loot == nullptr)
            return "";
        TArray<FString> Parts;
        const FString Own = EncodeEntries(Loot.ItemTable);
        if (!Own.IsEmpty())
            Parts.Add(Own);
        for (const FLoot_ItemTableDefinitionEntry& T : Loot.ItemTableDefinitions)
        {
            if (T.ItemTableDefinition == nullptr)
                continue;
            const int Use = T.bUseDropChance ? 1 : 0;
            Parts.Add(f"t~{T.ItemTableDefinition.GetPathName()}~{Use}~{T.DropChance}");
        }
        return Join(Parts, "^");
    }

    // Every item table a loot string uses, directly or through other tables (for the survey's table dump).
    void TablesOf(const FString& Loot, TArray<FString>& Out)
    {
        TArray<FString> Parts;
        Loot.ParseIntoArray(Parts, "^", true);
        for (const FString& P : Parts)
        {
            TArray<FString> F;
            P.ParseIntoArray(F, "~", false);
            FString Path;
            if (F.Num() >= 2 && F[0] == "t")
                Path = F[1];
            else if (F.Num() >= 2 && F[0] == "i" && F[1].StartsWith("@"))
                Path = F[1].RightChop(1);
            if (Path.IsEmpty() || Out.Contains(Path))
                continue;
            Out.Add(Path);
            UItemTableDefinition Table = LoadTable(Path);
            if (Table != nullptr)
                TablesOf(EncodeEntries(Table.Items), Out);
        }
    }

    UItemTableDefinition LoadTable(const FString& Path)
    {
        if (Path.IsEmpty())
            return nullptr;
        return Cast<UItemTableDefinition>(LoadObject(UObject, Path));
    }

    bool ParseEntry(const FString& P, FWSLootEntry& Out)
    {
        TArray<FString> F;
        P.ParseIntoArray(F, "~", false);
        if (F.Num() < 7 || F[0] != "i")
            return false;
        Out.Tag = F[1];
        Out.Chance = float(String::Conv_StringToDouble(F[2]));
        Out.Amount = String::Conv_StringToInt(F[3]);
        Out.LevelMin = String::Conv_StringToInt(F[4]);
        Out.LevelMax = String::Conv_StringToInt(F[5]);
        Out.bAbundance = F[6] == "1";
        return true;
    }

    TArray<FWSLootEntry> TableEntries(const FString& Path)
    {
        TArray<FWSLootEntry> Out;
        UItemTableDefinition Table = LoadTable(Path);
        if (Table == nullptr)
            return Out;
        TArray<FString> Parts;
        EncodeEntries(Table.Items).ParseIntoArray(Parts, "^", true);
        for (const FString& P : Parts)
        {
            FWSLootEntry E;
            if (ParseEntry(P, E))
                Out.Add(E);
        }
        return Out;
    }

    TArray<FWSLootGroup> Decode(const FString& Loot)
    {
        TArray<FWSLootGroup> Groups;
        FWSLootGroup Own;
        TArray<FString> Parts;
        Loot.ParseIntoArray(Parts, "^", true);
        for (const FString& P : Parts)
        {
            if (P.StartsWith("i~"))
            {
                FWSLootEntry E;
                if (ParseEntry(P, E))
                    Own.Entries.Add(E);
                continue;
            }
            TArray<FString> F;
            P.ParseIntoArray(F, "~", false);
            if (F.Num() < 4 || F[0] != "t")
                continue;
            FWSLootGroup G;
            G.Table = F[1];
            G.bGated = F[2] == "1";
            G.GateChance = float(String::Conv_StringToDouble(F[3]));
            G.Entries = TableEntries(G.Table);
            Groups.Add(G);
        }
        if (Own.Entries.Num() > 0)
            Groups.Insert(Own, 0);
        return Groups;
    }

    float Roll(float ChancePercent, float Luck)
    {
        return Math::Clamp(ChancePercent * 0.01 * Luck, 0.0, 1.0);
    }

    // Items one entry can give with probability Hit: a tag, or one item picked by weight from a table.
    void Spread(const FString& Tag, float Hit, int Depth, TMap<FString, float>& Out)
    {
        if (!Tag.StartsWith("@"))
        {
            float Have = 0;
            Out.Find(Tag, Have);
            Out.Add(Tag, Have + Hit); // the same entry gives one item: its picks are exclusive
            return;
        }
        if (Depth > 4)
            return;
        TArray<FWSLootEntry> Sub = TableEntries(Tag.RightChop(1));
        float Sum = 0;
        for (const FWSLootEntry& S : Sub)
            Sum += S.Chance;
        if (Sum <= 0)
            return;
        for (const FWSLootEntry& S : Sub)
            Spread(S.Tag, Hit * S.Chance / Sum, Depth + 1, Out);
    }

    bool LevelOverlaps(const FWSLootEntry& E, int LvMin, int LvMax, bool& bPartial)
    {
        bPartial = false;
        if (E.LevelMin <= 0 && E.LevelMax <= 0)
            return true;
        if (LvMax < E.LevelMin || LvMin > E.LevelMax)
            return false;
        bPartial = LvMin < E.LevelMin || LvMax > E.LevelMax;
        return true;
    }

    FString ItemName(const FString& Tag)
    {
        const UItemDefinition Item = UItemSubsystem::GetItemDefinition(FGameplayTag::RequestGameplayTag(FName(Tag)));
        if (Item != nullptr && !Item.DisplayName.IsEmptyOrWhitespace())
            return Item.DisplayName.ToString();
        FString Short = Tag;
        Short.RemoveFromStart("Items.");
        return Short;
    }

    // Drops of a loot string for a creature of level LvMin..LvMax (chests and satchels: 1..1), with the given luck,
    // most likely first.
    TArray<FWSDrop> Drops(const FString& Loot, float Luck, int LvMin, int LvMax)
    {
        TMap<FString, float> Miss;     // tag -> chance to get none of it
        TMap<FString, int> AmountMin;
        TMap<FString, int> AmountMax;
        TSet<FString> Limited;
        const float Abundance = CVar::Loot::Abundance.Float;
        for (const FWSLootGroup& G : Decode(Loot))
        {
            // Within a group the entries roll independently; the group itself rolls once.
            TMap<FString, float> GroupMiss;
            for (const FWSLootEntry& E : G.Entries)
            {
                bool bPartial = false;
                if (!LevelOverlaps(E, LvMin, LvMax, bPartial))
                    continue;
                TMap<FString, float> Gives;
                Spread(E.Tag, Roll(E.Chance, Luck), 0, Gives);
                const int Amount = Math::Max(1, E.bAbundance ? int(E.Amount * Abundance) : E.Amount);
                for (auto Pair : Gives)
                {
                    float M = 1.0;
                    GroupMiss.Find(Pair.Key, M);
                    GroupMiss.Add(Pair.Key, M * (1.0 - Math::Clamp(Pair.Value, 0.0, 1.0)));
                    int Lo = Amount;
                    int Hi = Amount;
                    if (AmountMin.Find(Pair.Key, Lo))
                        Lo = Math::Min(Lo, Amount);
                    if (AmountMax.Find(Pair.Key, Hi))
                        Hi = Math::Max(Hi, Amount);
                    AmountMin.Add(Pair.Key, Lo);
                    AmountMax.Add(Pair.Key, Hi);
                    if (bPartial)
                        Limited.Add(Pair.Key);
                }
            }
            const float Gate = G.bGated ? Roll(G.GateChance, Luck) : 1.0;
            for (auto Pair : GroupMiss)
            {
                float M = 1.0;
                Miss.Find(Pair.Key, M);
                const float GroupHit = Gate * (1.0 - Pair.Value);
                Miss.Add(Pair.Key, M * (1.0 - GroupHit));
            }
        }
        TArray<FWSDrop> Out;
        for (auto Pair : Miss)
        {
            FWSDrop D;
            D.ItemTag = FGameplayTag::RequestGameplayTag(FName(Pair.Key));
            D.Name = ItemName(Pair.Key);
            D.Chance = 1.0 - Pair.Value;
            AmountMin.Find(Pair.Key, D.AmountMin);
            AmountMax.Find(Pair.Key, D.AmountMax);
            D.bLevelLimited = Limited.Contains(Pair.Key);
            if (D.Chance <= 0.00001)
                continue;
            int At = 0;
            while (At < Out.Num() && (Out[At].Chance > D.Chance || (Out[At].Chance == D.Chance && Out[At].Name < D.Name)))
                At++;
            Out.Insert(D, At);
        }
        return Out;
    }

    FString Percent(float Chance)
    {
        const float P = Chance * 100.0;
        if (P >= 99.95)
            return "100%";
        if (P >= 10)
            return f"{P:.0}%";
        if (P >= 1)
            return f"{P:.1}%";
        return f"{P:.2}%";
    }

    // The local player's luck multiplier (1.0 = none).
    float LocalLuck()
    {
        APlayerCharacter Player = Cast<APlayerCharacter>(Gameplay::GetPlayerPawn(0));
        if (Player == nullptr || Player.AbilityComp == nullptr)
            return 1.0;
        return Math::Max(0.0, Player.AbilityComp.GetAttributeCurrentValue(UPlayerModifierAttributeSet::GetLuckAttribute(), 1.0));
    }

    UDungeonDataAsset DungeonData()
    {
        UHercGameInstance GI = Game::GetGameInstance();
        return GI != nullptr ? GI.DungeonSettings : nullptr;
    }

    // The players' faction (from the default player character).
    FGameplayTag PlayerFaction()
    {
        UHercGameInstance GI = Game::GetGameInstance();
        UClass PlayerClass = GI != nullptr ? GI.DefaultPlayerCharacter.Get() : nullptr;
        AHercCharacter Player = PlayerClass != nullptr ? Cast<AHercCharacter>(PlayerClass.DefaultObject) : nullptr;
        if (Player == nullptr || Player.FactionComp == nullptr)
            return FGameplayTag();
        return Player.FactionComp.GetFaction();
    }

    // A creature class's name, loot, faction and attitude towards players (from its class default object).
    ANPCBase CreatureDefaults(UClass CreatureClass)
    {
        return CreatureClass != nullptr ? Cast<ANPCBase>(CreatureClass.DefaultObject) : nullptr;
    }
}
