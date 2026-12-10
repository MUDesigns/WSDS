// WitchspireCoopOverhaul - game data for the wsdsmaps.com wiki.
//
// A server started with -WSExportWiki logs one "[WSDS-WIKI] <kind>|<json>" line per record once the item and
// progression assets have loaded, then "[WSDS-WIKI] done|{}". wsdsmaps tools/build_wiki.py turns the log (plus the map
// survey's world data) into public/data/wiki.json. Kinds: item, table (an item table's entries, like the survey's
// loot strings), rarity (roll chances and passive pools), unlock (luminaries), recipe, building, skills, passive
// (familiar passives), keyitem, hearth, lore, gather (gatherable kinds and their loot), creature.

namespace WSJson
{
    FString S(const FString& Raw)
    {
        FString V = Raw.Replace("\\", "\\\\").Replace("\"", "\\\"").Replace("\r", "").Replace("\n", "\\n").Replace("\t", " ");
        return "\"" + V + "\"";
    }

    FString T(const FText& Text)
    {
        return S(Text.ToString());
    }

    FString B(bool bValue)
    {
        return bValue ? "true" : "false";
    }

    FString N(float Value)
    {
        return f"{Value :.4f}";
    }

    FString List(const TArray<FString>& Parts)
    {
        FString Out = "[";
        for (int i = 0; i < Parts.Num(); i++)
        {
            if (i > 0)
                Out += ",";
            Out += Parts[i];
        }
        return Out + "]";
    }

    FString Tags(const FGameplayTagContainer& Container)
    {
        TArray<FString> Parts;
        for (const FGameplayTag& Tag : Container.GameplayTags)
            Parts.Add(S(Tag.ToString()));
        return List(Parts);
    }
}

namespace WSWiki
{
    void Emit(const FString& Kind, const FString& Json)
    {
        Log(n"WSDS", f"[WSDS-WIKI] {Kind}|{Json}");
    }

    // The game's own effect text ("+10 Max Health"), without its asserts on effects it can't describe.
    FString EffectText(TSubclassOf<UGameplayEffect> EffectClass, float Magnitude)
    {
        if (!EffectClass.IsValid())
            return "";
        const UGameplayEffect Cdo = Cast<UGameplayEffect>(EffectClass.Get().DefaultObject);
        if (Cdo == nullptr || Cdo.Modifiers.Num() != 1)
            return "";
        const EGameplayModOp Op = Cdo.Modifiers[0].GetModifierOp();
        if (Op == EGameplayModOp::Max || Op == EGameplayModOp::Override)
            return "";
        return Localization::UserInterface::GameplayEffects::GetLocalizedStringsFromGameplayEffect(EffectClass, Magnitude).ToString();
    }

    FString EffectName(TSubclassOf<UGameplayEffect> EffectClass)
    {
        return EffectClass.IsValid() ? EffectClass.Get().GetName().ToString() : "";
    }

    FString StatusEffects(const TArray<FStatusEffect>& Effects)
    {
        TArray<FString> Out;
        for (const FStatusEffect& Effect : Effects)
        {
            if (Effect.bHideFromUI)
                continue;
            TArray<FString> Texts;
            for (UStatusEffectEntry Entry : Effect.Effects)
            {
                if (Entry == nullptr)
                    continue;
                Texts.Add(WSJson::S(Entry.GetLocalizedText(Effect.Duration, Effect.ApplicationChance).ToString()));
            }
            Out.Add(f"{{\"dur\":{WSJson::N(Effect.Duration)},\"chance\":{WSJson::N(Effect.ApplicationChance)},\"texts\":{WSJson::List(Texts)}}}");
        }
        return WSJson::List(Out);
    }

    FString Filter(const FItemStackFilter& F)
    {
        FString Rarity = "null";
        if (F.Rarity.IsSet())
            Rarity = f"{int(F.Rarity.Value)}";
        return f"{{\"req\":{WSJson::Tags(F.RequiredItemTag)},\"excl\":{WSJson::Tags(F.ExcludedItemTag)},\"cats\":{WSJson::Tags(F.Categories)},\"slots\":{WSJson::Tags(F.EquipmentSlotTags)},\"effectTypes\":{WSJson::Tags(F.RequiredEffectTypeTag)},\"melee\":{WSJson::B(F.bIsMelee.IsSet())},\"ranged\":{WSJson::B(F.bIsRanged.IsSet())},\"rarity\":{Rarity}}}";
    }

    FString FamiliarFilter(const FFamiliarFilter& F)
    {
        TArray<FString> Types;
        for (TSubclassOf<ANPCBase> C : F.RequiredTypes)
        {
            if (C.IsValid())
                Types.Add(WSJson::S(C.Get().GetPathName()));
        }
        return f"{{\"items\":{WSJson::Tags(F.ItemTag)},\"elements\":{WSJson::Tags(F.ElementalType)},\"descriptors\":{WSJson::Tags(F.RequiredDescriptorTags)},\"factions\":{WSJson::Tags(F.FamiliarFactionTags)},\"types\":{WSJson::List(Types)}}}";
    }

    FString Pool(const TArray<FItemRarityPassive>& Pool)
    {
        TArray<FString> Out;
        for (const FItemRarityPassive& P : Pool)
            Out.Add(f"{{\"text\":{WSJson::S(EffectText(P.Effect.GameplayEffectClass, P.Effect.Magnitude))},\"effect\":{WSJson::S(EffectName(P.Effect.GameplayEffectClass))},\"mag\":{WSJson::N(P.Effect.Magnitude)},\"weight\":{WSJson::N(P.RelativeRarity)},\"filter\":{Filter(P.Filter)}}}");
        return WSJson::List(Out);
    }

    FString FamiliarPool(const TArray<FFamiliarRarityPassive>& Pool)
    {
        TArray<FString> Out;
        for (const FFamiliarRarityPassive& P : Pool)
            Out.Add(f"{{\"text\":{WSJson::S(EffectText(P.Effect.GameplayEffectClass, P.Effect.Magnitude))},\"effect\":{WSJson::S(EffectName(P.Effect.GameplayEffectClass))},\"mag\":{WSJson::N(P.Effect.Magnitude)},\"weight\":{WSJson::N(P.RelativeRarity)},\"filter\":{FamiliarFilter(P.Filter)}}}");
        return WSJson::List(Out);
    }

    FString ActionInfo(TSubclassOf<UActionAbility> Action)
    {
        if (!Action.IsValid())
            return "null";
        const UActionAbility Cdo = Cast<UActionAbility>(Action.Get().DefaultObject);
        if (Cdo == nullptr)
            return "null";
        return f"{{\"class\":{WSJson::S(Action.Get().GetName().ToString())},\"name\":{WSJson::T(Cdo.DisplayName)},\"desc\":{WSJson::T(Cdo.Description)}}}";
    }
}

UCLASS()
class UWSWikiExport : UScriptWorldSubsystem
{
    private float Wait = 0;
    private bool bDone = false;
    private TArray<FString> Tables;
    private TSet<FString> Recipes;
    private TArray<const URecipeDefinition> RecipeList;
    private TMap<FString, FString> RecipeSources;
    private TArray<UClass> Buildings;
    private TArray<UClass> CreatureClasses;

    UFUNCTION(BlueprintOverride)
    void Tick(float DeltaTime)
    {
        if (bDone || !System::IsServer() || !System::ParseParam(System::GetCommandLine(), "WSExportWiki"))
            return;
        Wait += DeltaTime;
        UItemSubsystem Items = UItemSubsystem::Get();
        UProgressionSubsystem Progression = UProgressionSubsystem::Get();
        if (Wait < 15.0 || Items == nullptr || !Items.IsDoneLoading() || Progression == nullptr || !Progression.IsDoneLoading())
            return;
        bDone = true;
        WSDS::Info("Wiki export: start");
        ExportRarity();
        ExportItems(Items);
        ExportUnlocks();
        ExportSkills();
        ExportRecipes();
        ExportBuildings();
        ExportPassives();
        ExportMisc();
        ExportGather();
        ExportCreatures();
        ExportTables();
        WSWiki::Emit("done", "{}");
        WSDS::Info("Wiki export: done");
    }

    private void NoteLoot(const FString& Loot)
    {
        WSWorldLoot::TablesOf(Loot, Tables);
    }

    private FString TableLoot(const UItemTableDefinition Table)
    {
        if (Table == nullptr)
            return "";
        const FString Path = Table.GetPathName();
        if (!Tables.Contains(Path))
            Tables.Add(Path);
        NoteLoot(WSWorldLoot::EncodeEntries(Table.Items));
        return f"t~{Path}~0~100";
    }

    // ---------------------------------------------------------------- rarity

    void ExportRarity()
    {
        const UItemRaritySettings R = Game::GetGameInstance().ItemRaritySettings;
        if (R == nullptr)
            return;
        const float Rare = R.RareChance;
        const float Epic = R.EpicChance;
        const float Legendary = R.LegendaryChance;
        FString Json = f"{{\"rare\":{WSJson::N(Rare)},\"epic\":{WSJson::N(Epic)},\"legendary\":{WSJson::N(Legendary)}";
        Json += f",\"item\":[{WSWiki::Pool(R.ItemPassivePool_Rare)},{WSWiki::Pool(R.ItemPassivePool_Epic)},{WSWiki::Pool(R.ItemPassivePool_Legendary)}]";
        Json += f",\"equipment\":[{WSWiki::Pool(R.EquipmentPassivePool_Rare)},{WSWiki::Pool(R.EquipmentPassivePool_Epic)},{WSWiki::Pool(R.EquipmentPassivePool_Legendary)}]";
        Json += f",\"familiar\":[{WSWiki::FamiliarPool(R.FamiliarPassivePool_Rare)},{WSWiki::FamiliarPool(R.FamiliarPassivePool_Epic)},{WSWiki::FamiliarPool(R.FamiliarPassivePool_Legendary)}]}}";
        WSWiki::Emit("rarity", Json);
    }

    // ---------------------------------------------------------------- items

    void ExportItems(UItemSubsystem Items)
    {
        int N = 0;
        for (auto Pair : Items.Items)
        {
            if (Pair.Value == nullptr)
                continue;
            WSWiki::Emit("item", ItemJson(Pair.Key, Pair.Value));
            N++;
        }
        WSDS::Info(f"Wiki export: {N} items");
    }

    private FString ItemJson(const FGameplayTag& Tag, const UItemDefinition Def)
    {
        FString J = f"{{\"tag\":{WSJson::S(Tag.ToString())},\"name\":{WSJson::T(Def.DisplayName)},\"desc\":{WSJson::T(Def.Description)}";
        UItemDisplayCategorySubsystem Cats = UItemDisplayCategorySubsystem::Get();
        FString CatText = "";
        if (Cats != nullptr && Def.DisplayCategory.IsValid())
            CatText = Cats.GetDisplayTextFromTag(Def.DisplayCategory).ToString();
        J += f",\"cat\":{WSJson::S(CatText)},\"catTag\":{WSJson::S(Def.DisplayCategory.ToString())},\"cats\":{WSJson::Tags(Def.Categories)}";
        J += f",\"stack\":{Def.GetMaxStackSize()},\"rarity\":{int(Def.DefaultRarity)},\"icon\":{WSJson::B(!Def.Icon.Image.IsNull())}";

        // Equipment slot and stats.
        const UItemFragment_Equipment Eq = Def.GetFragment_Equipment();
        if (Eq != nullptr && Eq.EquipsToSlot.IsValid())
            J += f",\"slot\":{WSJson::S(Eq.EquipsToSlot.ToString())}";
        const UItemRuntimeFragment_Equipment REq = Def.GetRuntimeFragment(UItemRuntimeFragment_Equipment);
        if (REq != nullptr)
            J += f",\"equip\":{EquipJson(REq)}";

        // Effects (gear stats, food and potions).
        const UItemFragment_GameplayEffects Ge = Def.GetFragment(UItemFragment_GameplayEffects);
        if (Ge != nullptr)
        {
            TArray<FString> Effects;
            for (const FGameplayEffectFragEntry& E : Ge.Effects)
            {
                if (E.bHideFromUI || !E.Effect.IsValid())
                    continue;
                FString Grant = "equip";
                if (E.GrantedBy == EGameplayEffectGrantType::OnAbilityActivation)
                    Grant = "use";
                else if (E.GrantedBy == EGameplayEffectGrantType::OnPickup)
                    Grant = "pickup";
                const UGameplayEffect Cdo = Cast<UGameplayEffect>(E.Effect.Get().DefaultObject);
                const bool bInfinite = Cdo != nullptr && Cdo.DurationPolicy == EGameplayEffectDurationType::Infinite;
                const float Dur = bInfinite ? -1.0 : E.EffectDuration;
                Effects.Add(f"{{\"text\":{WSJson::S(WSWiki::EffectText(E.Effect, E.EffectMagnitude))},\"effect\":{WSJson::S(WSWiki::EffectName(E.Effect))},\"mag\":{WSJson::N(E.EffectMagnitude)},\"grant\":{WSJson::S(Grant)},\"dur\":{WSJson::N(Dur)}}}");
            }
            J += f",\"effects\":{WSJson::List(Effects)}";
        }
        const UItemFragment_StatusEffects Se = Def.GetFragment(UItemFragment_StatusEffects);
        if (Se != nullptr)
            J += f",\"status\":{WSWiki::StatusEffects(Se.Effects)}";

        // Rarity rolls.
        const UItemRuntimeFragment_Rarity Rar = Def.GetRuntimeFragment(UItemRuntimeFragment_Rarity);
        if (Rar != nullptr)
        {
            FString PoolName = "equipment";
            if (Def.GetFragment(UItemFragment_Familiar) != nullptr)
                PoolName = "familiar";
            else if (Def.GetFragment(UItemFragment_PlayerActions) != nullptr)
                PoolName = "item";
            J += f",\"roll\":{{\"random\":{WSJson::B(Rar.bRandomizeRarity)},\"effects\":{WSJson::B(Rar.bCanHaveRarityEffects)},\"pool\":{WSJson::S(PoolName)}}}";
        }

        // Tool / weapon actions.
        const UItemFragment_PlayerActions Pa = Def.GetFragment(UItemFragment_PlayerActions);
        if (Pa != nullptr)
            J += f",\"actions\":[{WSJson::S(Pa.ActionDisplayData_Main.Title.ToString())},{WSJson::S(Pa.ActionDisplayData_Main.Description.ToString())},{WSJson::S(Pa.ActionDisplayData_Secondary.Title.ToString())},{WSJson::S(Pa.ActionDisplayData_Secondary.Description.ToString())}]";

        const UItemFragment_Weapon W = Def.GetFragment(UItemFragment_Weapon);
        if (W != nullptr)
            J += f",\"weapon\":{WeaponJson(Def, W)}";

        const UItemFragment_Spell Sp = Def.GetFragment(UItemFragment_Spell);
        if (Sp != nullptr)
            J += f",\"spell\":{SpellJson(Sp.SpellDefinition)}";

        const UItemFragment_PlantSeed Seed = Def.GetFragment_PlantSeed();
        if (Seed != nullptr && Seed.PlantDefinition != nullptr)
            J += f",\"seed\":{SeedJson(Seed.PlantDefinition)}";

        const UItemFragment_Fuel Fuel = Def.GetFragment_Fuel();
        if (Fuel != nullptr)
            J += f",\"fuel\":{WSJson::N(Fuel.GetFuelData().BurnTime)}";

        const UItemFragment_Salvagable Salv = Def.GetFragment(UItemFragment_Salvagable);
        if (Salv != nullptr)
            J += f",\"salvage\":{SalvageJson(Salv)}";

        const UItemFragment_Familiar Fam = Def.GetFragment(UItemFragment_Familiar);
        if (Fam != nullptr)
            J += f",\"familiar\":{FamiliarJson(Def, Fam)}";

        return J + "}";
    }

    private FString EquipJson(const UItemRuntimeFragment_Equipment REq)
    {
        TArray<FString> Attrs;
        UCurveTable Table = UAbilityComponentSettings::GeEquipmentAttributesTable();
        FString TierName = REq.Tier.TagName.ToString();
        TierName.RemoveFromStart(f"{GameplayTags::ItemTier.ToString()}.");
        for (EEquipmentAttributeModifier Mod : REq.Attributes)
        {
            TArray<FString> Values;
            const FName Row = FName(f"{Mod :n}.{TierName}");
            for (int Lv = 1; Lv <= 60; Lv++)
            {
                if (Lv != 1 && Lv % 5 != 0 && Lv != REq.ItemLevel)
                    continue;
                EEvaluateCurveTableResult Result = EEvaluateCurveTableResult::RowNotFound;
                float32 Mag = 0;
                DataTable::EvaluateCurveTableRow(Table, Row, float32(Lv), Result, Mag, "wiki");
                if (Result == EEvaluateCurveTableResult::RowFound)
                    Values.Add(f"[{Lv},{WSJson::N(Mag)}]");
            }
            const FString ModName = f"{Mod :n}";
            Attrs.Add(f"{{\"mod\":{WSJson::S(ModName)},\"values\":{WSJson::List(Values)}}}");
        }
        return f"{{\"tier\":{WSJson::S(TierName)},\"level\":{REq.ItemLevel},\"crafterLevel\":{WSJson::B(REq.bSetItemLevelToCrafterLevel)},\"attrs\":{WSJson::List(Attrs)}}}";
    }

    private FString WeaponJson(const UItemDefinition Def, const UItemFragment_Weapon W)
    {
        FString Kind = "";
        if (Def.Categories.HasTagExact(GameplayTags::EntityCategories_Item_Weapon_Wand))
            Kind = "wand";
        else if (Def.Categories.HasTagExact(GameplayTags::EntityCategories_Item_Weapon_Spellblade))
            Kind = "spellblade";
        const FIntPoint Range = W.GetTierDefinition().LevelRange;
        const FString TypeName = f"{W.WeaponType :n}";
        const FString TierId = f"{W.Tier :n}";
        FString J = f"{{\"kind\":{WSJson::S(Kind)},\"type\":{WSJson::S(TypeName)},\"tier\":{WSJson::S(TierId)},\"tierName\":{WSJson::T(W.GetTierDisplayName())},\"lvMin\":{Range.X},\"lvMax\":{Range.Y}";
        TArray<FString> Dps;
        for (int Lv = Range.X; Lv <= Range.Y && Lv > 0; Lv++)
            Dps.Add(f"[{Lv},{Math::RoundToInt(UActionSettings.DefaultObject.GetAverageDamagePerSecond(Lv))}]");
        J += f",\"damage\":{WSJson::List(Dps)}";
        if (W.SpellPrimary.SpellItemTag.IsValid())
            J += f",\"primary\":{WSJson::S(W.SpellPrimary.SpellItemTag.ToString())}";
        if (W.SpellInvoked.SpellItemTag.IsValid())
            J += f",\"invoked\":{WSJson::S(W.SpellInvoked.SpellItemTag.ToString())}";
        if (W.PrimarySpellLootTable != nullptr)
            J += f",\"primaryTable\":{WSJson::S(TableLoot(W.PrimarySpellLootTable))}";
        if (W.InvokedSpellLootTable != nullptr)
            J += f",\"invokedTable\":{WSJson::S(TableLoot(W.InvokedSpellLootTable))}";
        return J + "}";
    }

    private FString SpellJson(const FSpellDefinition& Spell)
    {
        if (!Spell.Class.IsValid())
            return "null";
        const UPlayerActionSequence Cdo = Cast<UPlayerActionSequence>(Spell.Class.Get().DefaultObject);
        if (Cdo == nullptr)
            return "null";
        FString Element = "";
        const FGameplayTag ElementTag = Spell.GetElementTypeTag();
        if (ElementTag.IsValid())
            Element = Localization::UserInterface::GetElementLocalizedTextFromTag(ElementTag).ToString();
        const FString InputName = f"{Spell.SpellInputType :n}";
        TArray<FString> Levels;
        for (int Lv = 1; Lv <= 10; Lv++)
            Levels.Add(WSJson::S(Spell.GetLevelModifierDescription(Lv).ToString()));
        return f"{{\"name\":{WSJson::T(Cdo.DisplayName)},\"desc\":{WSJson::S(Spell.GetLocalizedDescription(1).ToString())},\"element\":{WSJson::S(Element)},\"mana\":{WSJson::N(Cdo.GetManaCost())},\"input\":{WSJson::S(InputName)},\"levels\":{WSJson::List(Levels)}}}";
    }

    private FString SeedJson(const UPlantDefinition Plant)
    {
        TArray<FString> Stages;
        float Grow = 0;
        bool bHarvest = false;
        for (const FPlantStage& Stage : Plant.Stages)
        {
            if (!bHarvest)
                Grow += Stage.StageDuration;
            if (Stage.bIsHarvestable)
                bHarvest = true;
            const FString Loot = WSWorldLoot::EncodeEntries(Stage.ItemTable);
            NoteLoot(Loot);
            Stages.Add(f"{{\"dur\":{WSJson::N(Stage.StageDuration)},\"harvest\":{WSJson::B(Stage.bIsHarvestable)},\"resetTo\":{Stage.ResetsToStage},\"loot\":{WSJson::S(Loot)}}}");
        }
        const FString SoilName = f"{Plant.SoilBed :n}";
        return f"{{\"soilBed\":{WSJson::B(Plant.bNeedsSoilBed)},\"soil\":{WSJson::S(SoilName)},\"dry\":{WSJson::N(Plant.DryDuration)},\"grow\":{WSJson::N(Grow)},\"stages\":{WSJson::List(Stages)}}}";
    }

    private FString SalvageJson(const UItemFragment_Salvagable Salv)
    {
        TArray<FString> Parts;
        for (auto Pair : Salv.SalvageLootTables.ItemTables)
        {
            TArray<FString> Loot;
            const FString Own = WSWorldLoot::EncodeEntries(Pair.Value.ItemTable);
            if (!Own.IsEmpty())
            {
                NoteLoot(Own);
                Loot.Add(Own);
            }
            for (const FLoot_ItemTableDefinitionEntry& T : Pair.Value.ItemTableDefinitions)
            {
                if (T.ItemTableDefinition == nullptr)
                    continue;
                TableLoot(T.ItemTableDefinition);
                const int Use = T.bUseDropChance ? 1 : 0;
                Loot.Add(f"t~{T.ItemTableDefinition.GetPathName()}~{Use}~{T.DropChance}");
            }
            const FString RarityKey = f"{int(Pair.Key)}";
            const FString LootText = WSWorldLoot::Join(Loot, "^");
            Parts.Add(f"{WSJson::S(RarityKey)}:{WSJson::S(LootText)}");
        }
        TArray<FString> Always;
        for (EItemRarity Rr : Salv.SalvageLootTables.RarityTablesToAlwaysInclude)
            Always.Add(f"{int(Rr)}");
        const FString TableList = WSWorldLoot::Join(Parts, ",");
        return f"{{\"always\":{WSJson::List(Always)},\"tables\":{{{TableList}}}}}";
    }

    private FString FamiliarJson(const UItemDefinition Def, const UItemFragment_Familiar Fam)
    {
        FString J = "{";
        UClass ActorClass = Fam.FamiliarParams.ActorClass.IsValid() ? Fam.FamiliarParams.ActorClass.Get() : nullptr;
        FString CreatureName = "";
        FString Descriptors = "[]";
        if (ActorClass != nullptr)
        {
            if (!CreatureClasses.Contains(ActorClass))
                CreatureClasses.Add(ActorClass);
            const ANPCBase Npc = Cast<ANPCBase>(ActorClass.DefaultObject);
            if (Npc != nullptr)
            {
                CreatureName = Npc.CharacterDisplayName.ToString();
                if (Npc.FamiliarComp != nullptr)
                    Descriptors = WSJson::Tags(Npc.FamiliarComp.DescriptorTags);
            }
        }
        FString ClassPath = ActorClass != nullptr ? ActorClass.GetPathName() : "";
        J += f"\"actor\":{WSJson::S(ClassPath)},\"creature\":{WSJson::S(CreatureName)},\"descriptors\":{Descriptors}";
        const UItemRuntimeFragment_FamiliarActions Acts = Def.GetRuntimeFragment(UItemRuntimeFragment_FamiliarActions);
        if (Acts != nullptr)
        {
            FString Element = "";
            if (Acts.ProgressionElementalType.IsValid())
                Element = Localization::UserInterface::GetElementLocalizedTextFromTag(Acts.ProgressionElementalType).ToString();
            J += f",\"element\":{WSJson::S(Element)},\"elementTag\":{WSJson::S(Acts.ProgressionElementalType.ToString())}";
            TArray<FString> Actions;
            for (auto A : Acts.ActionsToGrant)
            {
                const FString SlotName = f"{A.Key :n}";
                Actions.Add(f"{{\"slot\":{WSJson::S(SlotName)},\"action\":{WSWiki::ActionInfo(A.Value)}}}");
            }
            J += f",\"actions\":{WSJson::List(Actions)}";
        }
        return J + "}";
    }

    // ---------------------------------------------------------------- luminaries, recipes, buildings

    private void AddRecipe(const URecipeDefinition Recipe, const FString& Source)
    {
        if (Recipe == nullptr)
            return;
        const FString Id = Recipe.GetName().ToString();
        if (!Recipes.Contains(Id))
        {
            Recipes.Add(Id);
            RecipeList.Add(Recipe);
        }
        FString Existing;
        if (RecipeSources.Find(Id, Existing))
        {
            if (!Existing.Contains(Source))
                RecipeSources.Add(Id, Existing + "\n" + Source);
        }
        else
            RecipeSources.Add(Id, Source);
        if (Recipe.Output.IsBuilding() && Recipe.Output.GetBuilding().IsValid())
        {
            UClass B = Recipe.Output.GetBuilding().Get();
            if (!Buildings.Contains(B))
                Buildings.Add(B);
        }
    }

    void ExportUnlocks()
    {
        int N = 0;
        for (const UProgressionUnlockDefinition U : UProgressionSubsystem::GetUnlocks())
        {
            if (U == nullptr)
                continue;
            TArray<FString> RecipeIds;
            for (const URecipeDefinition R : U.GetRecipes())
            {
                if (R == nullptr)
                    continue;
                AddRecipe(R, f"unlock:{U.GetName().ToString()}");
                RecipeIds.Add(WSJson::S(R.GetName().ToString()));
            }
            TArray<FString> Skills;
            for (auto S : U.RequiredSkillLevels)
                Skills.Add(f"[{WSJson::S(S.Key.ToString())},{S.Value}]");
            TArray<FString> Stats;
            for (auto S : U.RequiredStatistics)
                Stats.Add(f"[{WSJson::S(Localization::UserInterface::Statistics::GetLocalizedTextForStatistic(S.Key).ToString())},{S.Value}]");
            FString Name = U.DisplayName.ToString();
            FString Desc = U.Description.ToString();
            const FString TypeName = f"{U.Type :n}";
            FString Json = f"{{\"id\":{WSJson::S(U.GetName().ToString())},\"name\":{WSJson::S(Name)},\"desc\":{WSJson::S(Desc)},\"type\":{WSJson::S(TypeName)}";
            Json += f",\"category\":{WSJson::S(Localization::UserInterface::Progression::UnlockCategory::GetText(U.UnlockDisplayCategory).ToString())}";
            Json += f",\"source\":{WSJson::S(Localization::UserInterface::Progression::CraftingSource::GetText(U.CraftingSource).ToString())}";
            Json += f",\"cost\":{U.Cost},\"level\":{U.RequiredLevel},\"hearth\":{U.RequiredHearthLevel},\"skills\":{WSJson::List(Skills)},\"stats\":{WSJson::List(Stats)},\"recipes\":{WSJson::List(RecipeIds)}}}";
            WSWiki::Emit("unlock", Json);
            N++;
        }
        WSDS::Info(f"Wiki export: {N} unlocks, {RecipeList.Num()} recipes so far");
    }

    void ExportSkills()
    {
        UClass PlayerClass = Game::GetGameInstance().DefaultPlayerCharacter.IsValid() ? Game::GetGameInstance().DefaultPlayerCharacter.Get() : nullptr;
        const APlayerCharacter Cdo = PlayerClass != nullptr ? Cast<APlayerCharacter>(PlayerClass.DefaultObject) : nullptr;
        if (Cdo == nullptr || Cdo.PlayerSkillsComp == nullptr || Cdo.PlayerSkillsComp.SkillTemplates == nullptr)
        {
            WSDS::Info("Wiki export: no skill templates");
            return;
        }
        const UPlayerSkillsDataAsset Data = Cdo.PlayerSkillsComp.SkillTemplates;
        TArray<FString> Skills;
        for (const FPlayerSkillTemplate& T : Data.SkillTemplates)
        {
            TArray<FString> Rewards;
            FLevelReward Reward;
            if (Data.InstantRewards.Find(T.PlayerSkillTag, Reward))
            {
                for (auto R : Reward.LevelRewards)
                {
                    if (R.Value == nullptr)
                        continue;
                    for (const URecipeDefinition Rec : R.Value.GetRecipes())
                        AddRecipe(Rec, f"skill:{T.Name.ToString()}:{R.Key}");
                    Rewards.Add(f"[{R.Key},{WSJson::S(R.Value.GetName().ToString())},{WSJson::T(R.Value.DisplayName)}]");
                }
            }
            Skills.Add(f"{{\"tag\":{WSJson::S(T.PlayerSkillTag.ToString())},\"name\":{WSJson::T(T.Name)},\"xpFactor\":{WSJson::N(T.XPModifierFactor)},\"rewards\":{WSJson::List(Rewards)}}}");
        }
        WSWiki::Emit("skills", f"{{\"scaling\":{WSJson::N(Data.LevelScalingFactor)},\"maxLevel\":{Cdo.PlayerSkillsComp.MaxLevel},\"skills\":{WSJson::List(Skills)}}}");
    }

    void ExportRecipes()
    {
        // Workstations offer recipe collections: station names per recipe.
        for (int b = 0; b < Buildings.Num(); b++)
        {
            const AWorkstation Station = Cast<AWorkstation>(Buildings[b].DefaultObject);
            if (Station == nullptr || Station.CraftingComp == nullptr)
                continue;
            const FString StationName = Station.CraftingComp.DisplayName.ToString();
            for (URecipeCollectionDefinition Col : Station.CraftingComp.RecipeCollections)
            {
                if (Col == nullptr)
                    continue;
                for (const URecipeDefinition R : Col.Recipes)
                    AddRecipe(R, f"station:{Buildings[b].GetPathName()}|{StationName}");
            }
        }
        for (const URecipeDefinition R : RecipeList)
        {
            TArray<FString> Inputs;
            for (const FRecipeInvocationContext& In : R.Inputs)
            {
                if (In.IsItem())
                    Inputs.Add(f"[{WSJson::S(In.GetItemTag().ToString())},{In.GetAmount()}]");
            }
            FString Out = "null";
            if (R.Output.IsItem())
                Out = f"{{\"item\":{WSJson::S(R.Output.GetItemTag().ToString())},\"amount\":{R.Output.GetAmount()}}}";
            else if (R.Output.IsBuilding() && R.Output.GetBuilding().IsValid())
                Out = f"{{\"building\":{WSJson::S(R.Output.GetBuilding().Get().GetPathName())},\"hearth\":{WSJson::B(R.Output.RequiresHearth())}}}";
            TArray<FString> Reqs;
            for (const URecipeRequirement Req : R.Requirements)
            {
                const URecipeRequirement_Level RL = Cast<URecipeRequirement_Level>(Req);
                const URecipeRequirement_HasItem RI = Cast<URecipeRequirement_HasItem>(Req);
                const URecipeRequirement_HasKeyItem RK = Cast<URecipeRequirement_HasKeyItem>(Req);
                if (RL != nullptr)
                    Reqs.Add(f"[\"level\",{RL.Level}]");
                else if (RI != nullptr)
                    Reqs.Add(f"[\"item\",{WSJson::S(RI.Item.ToString())},{RI.Amount}]");
                else if (RK != nullptr)
                    Reqs.Add(f"[\"keyitem\",{WSJson::S(RK.KeyItemTag.ToString())},{RK.Amount}]");
                else if (Cast<URecipeRequirement_Unlocked>(Req) != nullptr)
                    Reqs.Add("[\"unlock\"]");
            }
            FString Sources;
            RecipeSources.Find(R.GetName().ToString(), Sources);
            TArray<FString> SourceList;
            Sources.ParseIntoArray(SourceList, "\n", true);
            TArray<FString> SourceJson;
            for (const FString& S : SourceList)
                SourceJson.Add(WSJson::S(S));
            WSWiki::Emit("recipe", f"{{\"id\":{WSJson::S(R.GetName().ToString())},\"out\":{Out},\"in\":{WSJson::List(Inputs)},\"time\":{WSJson::N(R.RefineTime)},\"reqs\":{WSJson::List(Reqs)},\"sources\":{WSJson::List(SourceJson)}}}");
        }
        WSDS::Info(f"Wiki export: {RecipeList.Num()} recipes");
    }

    void ExportBuildings()
    {
        for (UClass B : Buildings)
        {
            const ABuilding Cdo = Cast<ABuilding>(B.DefaultObject);
            if (Cdo == nullptr)
                continue;
            FString Station = "";
            TArray<FString> Workers;
            const AWorkstation W = Cast<AWorkstation>(Cdo);
            if (W != nullptr && W.CraftingComp != nullptr)
                Station = W.CraftingComp.DisplayName.ToString();
            if (W != nullptr && W.FamiliarStationComp != nullptr)
            {
                for (auto Pair : W.FamiliarStationComp.AllowedFamiliarsTags)
                    Workers.Add(WSJson::S(Pair.Key.ToString()));
            }
            WSWiki::Emit("building", f"{{\"class\":{WSJson::S(B.GetPathName())},\"name\":{WSJson::T(Cdo.DisplayName)},\"desc\":{WSJson::T(Cdo.Description)},\"station\":{WSJson::S(Station)},\"workers\":{WSJson::List(Workers)}}}");
        }
    }

    // ---------------------------------------------------------------- familiars and the rest

    void ExportPassives()
    {
        for (auto Pair : UProgressionSubsystem::GetAllFamiliarPassives())
        {
            const FFamiliarPassiveUnlockDefinition& P = Pair.Value;
            WSWiki::Emit("passive", f"{{\"tag\":{WSJson::S(Pair.Key.ToString())},\"name\":{WSJson::T(P.DisplayName)},\"desc\":{WSJson::T(P.Description)},\"mag\":{WSJson::N(P.Magnitude)},\"stacks\":{P.Stacks},\"filter\":{WSWiki::FamiliarFilter(P.FamiliarFilter)}}}");
        }
    }

    void ExportMisc()
    {
        UHercGameInstance GI = Game::GetGameInstance();
        if (GI.KeyItemDefinitions != nullptr)
        {
            for (auto Pair : GI.KeyItemDefinitions.KeyItems)
                WSWiki::Emit("keyitem", f"{{\"tag\":{WSJson::S(Pair.Key.ToString())},\"name\":{WSJson::T(Pair.Value.DisplayText)}}}");
        }
        if (GI.HearthProgressionData != nullptr)
        {
            TArray<FString> Levels;
            for (const FHearthLevelDefinition& L : GI.HearthProgressionData.LevelDefinitions)
            {
                TArray<FString> Reqs;
                for (const FHearthRequirement& R : L.NextLevelRequirements)
                    Reqs.Add(f"[{WSJson::S(R.ItemTag.ToString())},{R.Amount}]");
                Levels.Add(f"{{\"range\":{WSJson::N(L.HearthRange)},\"familiarRegen\":{WSJson::N(L.FamiliarRegenAmount)},\"playerRegen\":{WSJson::N(L.PlayerRegenAmount)},\"next\":{WSJson::List(Reqs)}}}");
            }
            WSWiki::Emit("hearth", f"{{\"levels\":{WSJson::List(Levels)}}}");
        }
        const ULoreEntriesDataAsset Lore = Cast<ULoreEntriesDataAsset>(GI.LoreEntriesDataAsset);
        if (Lore != nullptr)
        {
            for (auto Pair : Lore.LoreEntries)
                WSWiki::Emit("lore", f"{{\"tag\":{WSJson::S(Pair.Key.ToString())},\"text\":{WSJson::T(Pair.Value.ReadableDescription)}}}");
        }
        // What a new character starts with: the chosen coven's items and the chosen starter familiar.
        const UCharacterCreationData Creation = Cast<UCharacterCreationData>(LoadObject(UCharacterCreationData, "/Game/UserInterface/CharacterCreation/DA_CharacterCreation.DA_CharacterCreation"));
        if (Creation != nullptr)
        {
            for (const FCharacterCreationCoven& C : Creation.Covens)
            {
                TArray<FString> Items;
                for (auto Pair : C.Items)
                    Items.Add(f"[{WSJson::S(Pair.Key.ToString())},{Pair.Value}]");
                WSWiki::Emit("coven", f"{{\"name\":{WSJson::T(C.Name)},\"items\":{WSJson::List(Items)},\"weapon\":{WSJson::S(C.DisplayStarterWeapon.ToString())}}}");
            }
            for (const FCharacterCreationFamiliar& F : Creation.Familiars)
                WSWiki::Emit("starterfamiliar", f"{{\"name\":{WSJson::T(F.Name)},\"item\":{WSJson::S(F.Item.ToString())}}}");
        }
        else
            WSDS::Info("Wiki export: character creation data not found");
    }

    void ExportGather()
    {
        UWSGatherTracker Tracker = UWSGatherTracker::Get();
        for (const FString& PackagePath : WSGatherTracker::ClassPackages())
        {
            FString Folder;
            FString AssetName;
            if (!PackagePath.Split("/", Folder, AssetName, ESearchCase::CaseSensitive, ESearchDir::FromEnd))
                continue;
            UClass NodeClass = Cast<UClass>(LoadObject(UClass, f"{PackagePath}.{AssetName}_C"));
            if (NodeClass == nullptr)
                continue;
            ULootComponent Loot = nullptr;
            FString Respawn = "null";
            AHarvestableActor Pickup = Cast<AHarvestableActor>(NodeClass.DefaultObject);
            AResourceNode Resource = Cast<AResourceNode>(NodeClass.DefaultObject);
            if (Pickup != nullptr)
            {
                Loot = Pickup.LootComponent;
                if (Pickup.bCanRespawn)
                    Respawn = f"[{WSJson::N(Pickup.RespawnCooldownRange.LowerBound.Value)},{WSJson::N(Pickup.RespawnCooldownRange.UpperBound.Value)}]";
            }
            else if (Resource != nullptr)
            {
                Loot = Resource.LootComponent;
                if (Resource.bCanRespawn)
                    Respawn = f"[{WSJson::N(Resource.RespawnCooldownRange.LowerBound.Value)},{WSJson::N(Resource.RespawnCooldownRange.UpperBound.Value)}]";
            }
            else
                continue;
            const FString Key = Tracker != nullptr ? Tracker.KindKeyFor(NodeClass, Loot) : "";
            const FString LootText = WSWorldLoot::EncodeLoot(Loot);
            NoteLoot(LootText);
            WSWiki::Emit("gather", f"{{\"class\":{WSJson::S(NodeClass.GetName().ToString())},\"key\":{WSJson::S(Key)},\"name\":{WSJson::S(WSGatherTracker::PrettyClassName(NodeClass.GetName().ToString()))},\"respawn\":{Respawn},\"loot\":{WSJson::S(LootText)}}}");
        }
    }

    void ExportCreatures()
    {
        const FGameplayTag PlayerFaction = WSWorldLoot::PlayerFaction();
        for (UClass C : CreatureClasses)
        {
            ANPCBase Npc = WSWorldLoot::CreatureDefaults(C);
            if (Npc == nullptr)
                continue;
            const FString Loot = WSWorldLoot::EncodeLoot(Npc.LootComp);
            NoteLoot(Loot);
            bool bHostile = false;
            if (Npc.FactionComp != nullptr)
                bHostile = UFactionSubsystem::GetAttitudeTowards(Npc.FactionComp.GetFaction(), PlayerFaction) == EFactionAttitude::Hostile;
            WSWiki::Emit("creature", f"{{\"class\":{WSJson::S(C.GetPathName())},\"name\":{WSJson::T(Npc.CharacterDisplayName)},\"hostile\":{WSJson::B(bHostile)},\"loot\":{WSJson::S(Loot)}}}");
        }
    }

    void ExportTables()
    {
        for (int i = 0; i < Tables.Num(); i++)
        {
            UItemTableDefinition Table = WSWorldLoot::LoadTable(Tables[i]);
            if (Table == nullptr)
                continue;
            const FString Entries = WSWorldLoot::EncodeEntries(Table.Items);
            NoteLoot(Entries);
            WSWiki::Emit("table", f"{{\"path\":{WSJson::S(Tables[i])},\"entries\":{WSJson::S(Entries)}}}");
        }
    }
}
