# Witchspire Dedicated Server + Co-op Overhaul

A headless, always-on Witchspire server you join by IP, plus a co-op progression overhaul
(per-player loot and gathering, shared quest/spire progress with late-joiner catch-up, catch-up XP, coven synergy,
co-owned sanctuaries).

Built against Witchspire **0.3.0-ea, build CL 32175 (UE 5.7.4)**. Every player *and* the server
need the same mod version, because the mod changes gameplay scripts.

## Setup programs

* **Witchspire Co-op Mod Setup.exe** - for players. Finds your Steam copy of Witchspire, installs the
  mod (original files are backed up) and can uninstall it again. It also installs the **Co-op Mod updater**
  (`WSCoopUpdater.exe`): when a new version is out, Witchspire offers it at the main menu, and the update
  takes one click (Witchspire closes, the mod updates, Witchspire can start again).
* **WSDS Setup.exe** - for the server machine. Downloads Witchspire with SteamCMD (one sign-in with an
  account that owns the game; the password is only passed to SteamCMD), installs the mod and **WSDS**,
  opens the firewall ports and registers a background service that starts with Windows.

## WSDS (Witchspire Dedicated Server control panel)

A small Windows app (Tauri + WebView2, about 6 MB) styled after the game's own UI:

* First-time setup wizard and a settings page for world, network, gameplay rates and co-op options.
* Dashboard: start / stop / restart / save, announcements, time of day, game updates through SteamCMD.
* Players: kick, ban, give any item in any amount, XP, heal, teleport a player to another player, private messages.
  Give items lists only items the released game gives; items that are only in the game files (cut familiars,
  unfinished weapons, test items) show with **Settings > Advanced > Show unreleased content** on. The list comes from
  wsdsmaps.com (`/data/unreleased.txt`, downloaded every 12 hours; WSDS has a built-in copy until then).
* Console tab with the live server log and an admin command line (`help` lists the commands).
* Backups tab: the world backups the server makes (every `Backups.IntervalMinutes`, the newest `Backups.Keep`
  kept), **Back Up Now**, and one-click **Restore**: the server saves and stops, the current world is kept as a
  "before restore" backup (so a restore can be undone), the backup is put in place and the server starts again.
  A backup is also made before every update.
* Restarts tab: optional scheduled restarts (off by default) at fixed times of day and/or every N hours of
  uptime, with on-screen warnings for players beforehand, optionally waiting until nobody is online.
  **Restart in 5 minutes** does the same by hand and can be cancelled.
* Message of the day shown to players when they join, and an optional **whitelist** (managed on the Bans
  page, or with the Whitelist button on the Players page). Both take effect without a restart.
* **Public server list** (opt-in): list the server with a short description and its player count on
  wsdsmaps.com/servers so other players can find it. Needs the live map, reachable from the internet.
* **Remote control:** manage a server on another machine. Enable it in Settings (or in WSDS Setup) with
  a password, then on your own PC choose **+ Add remote server** in the server selector at the top.
  Requests are signed with HMAC-SHA256 using a key derived from the password (the password itself
  never crosses the network and only a salted hash is stored), with timestamps and nonces against
  replay. The channel is authenticated but not encrypted: put it behind a VPN if the console output
  is sensitive to you.

`WSDS.exe --headless` runs the server and the remote-control API without a window (this is what the
background service does). Opening WSDS on that machine attaches to the running service.

## Install (every player, and the server machine)

1. Put the `WitchspireCoopMod` folder inside your Witchspire folder, next to `Hercules`
   (Steam: right-click Witchspire > Manage > Browse local files).
2. Run `Install.ps1` (right-click > Run with PowerShell).

After a Steam update or "Verify integrity of game files", run `Install.ps1` again. If it reports
`CHANGED BY GAME UPDATE`, the update changed scripts the mod edits. Nothing is modified in that case:
wait for an updated mod version.

`Uninstall.ps1` restores every original game file.

## Run the server

1. Edit `ServerConfig.json` (see below).
2. Double-click `StartServer.bat`. A console window shows the live, colour-coded server log:
   joins/leaves, saves, warnings, errors.
   * **S** saves now.
   * **Q** or **Ctrl+C** saves everything and shuts down cleanly.
   * Crashes restart automatically (it stops after 3 quick crashes in a row).
3. Players reach the server on **UDP port 7777** (or the port you set). For players outside your
   network, forward that UDP port on your router to the server PC and allow it in Windows Firewall.

The server runs without graphics or sound (it never compiles shaders). It does not need a Steam
login. Its world and characters live in `ServerData\Saved\SaveGames\<WorldSlot>\`; every player's
character is stored there as well.

It runs from `ServerInstall\`, a mirror of the game folder built automatically from links (no extra
disk space) that carries one server-only config file. Your own game install is not changed.

## Join a server

**From the game (recommended):** start Witchspire normally through Steam. On the main menu choose
**Join Dedicated Server**, enter the server's address and port (default 7777) and press **Join**.
The dialog remembers the last server you joined.

* Your character on that server is tied to your Steam account. The first join takes you through
  character creation.
* A direct IP connection is refused while the game is signed in to Epic Online Services, so the
  dialog signs out of EOS just before connecting. The game signs back in when you return to the
  main menu, so hosting and Join Friends keep working.

**Without Steam:** edit `ClientConfig.json` (`ServerAddress`, `Port`, `PlayerName`) and double-click
`JoinServer.bat` (or `JoinServer.bat -Server 203.0.113.5:7777 -Name Morgana`). The game starts and
connects automatically; the Steam overlay and achievements are unavailable in that session. If you
have joined from the menu on this PC before, you get the same character.

After a game or GPU-driver update, the first launch compiles shaders and can take a few minutes,
exactly as in normal play.

## ServerConfig.json

| Key | Default | Meaning |
|---|---|---|
| `WorldSlot` | `DedicatedWorld` | Save slot to host. Created on first start. |
| `WorldName` | | Display name of the world. |
| `Level` | `L_StarterIsland` | Map used when the world is first created. |
| `Difficulty` | `1` | New worlds: 0 Easy, 1 Standard, 2 Hard, 3 Impossible. |
| `AutoSaveSeconds` | `300` | Autosave interval. The world is also saved when a player leaves and on shutdown. |
| `Backups.IntervalMinutes` | `60` | How often the game copies the world and every player's save into `<world>\Backups`. |
| `Backups.Keep` | `48` | Automatic backups kept; older ones are deleted. Backups made with Back Up Now are kept until you delete them. |
| `HeartbeatSeconds` | `60` | How often the console prints a status line. |
| `Port` | `7777` | UDP port. |
| `ServerTickRate` | `30` | Simulation rate cap (Hz). |
| `AutoRestartOnCrash` | `true` | Restart the server process after a crash. |
| `ConsoleVerbosity` | `important` | `all` shows every engine log line in the console (the log file always has everything). |
| `ServerDataDir` | `ServerData` | Where saves, logs and server config live. |
| `ExtraArgs` | | Extra command-line arguments for the server process. |
| `Restarts.Enabled` | `false` | Restart the server on a schedule. |
| `Restarts.Times` | `["05:00"]` | Daily restart times in the server's local time (24-hour `HH:MM`). |
| `Restarts.EveryHours` | `0` | Also restart after every N hours the server has been up (0 = off). The earliest of all restarts comes next. |
| `Restarts.WarnMinutes` | `[15, 5, 1]` | Minutes before a restart at which every player gets a notice. |
| `Restarts.Message` | `The server restarts in {minutes}. Find a safe spot!` | The notice; `{minutes}` becomes e.g. `15 minutes` or `1 minute`. |
| `Restarts.SkipWhenEmpty` | `false` | Wait until nobody is online: at the planned time the server restarts only if it is empty, otherwise as soon as the last player leaves, and at the latest 2 hours later (after the usual warnings). |
| `Motd` | | Message of the day, shown to every player when they join (up to 500 characters). |
| `Whitelist.Enabled` | `false` | Only players on the whitelist (`ServerData\whitelist.json`, managed in WSDS) can join. |
| `PublicListing.Enabled` | `false` | List the server on wsdsmaps.com/servers (name, description, player count, join address). Needs `LiveMap.Enabled` and the live-map TCP port reachable from the internet. |
| `PublicListing.Description` | | Short description for the server list (up to 200 characters). |

### Coop

| Key | Default | Meaning |
|---|---|---|
| `InstancedLoot` | `true` | Each player can loot each chest once. The chest opens as usual on the looter's screen and the loot pops out as items only that player can see and pick up; then the chest disappears for them, while it stays closed and available for everyone else. Enemy and boss kills give every player within range their own roll. |
| `InstancedLootRange` | `6000` | Range (cm) for sharing kill drops. |
| `InstancedHarvest` | `true` | Items placed in the world (satchels, coin piles, branches, rocks, flowers, bushes) can be gathered by every player. Gathering plays the usual pickup sound and sparkle and the node disappears for that player only: it stays up for everyone else and comes back for that player on its usual regrow timer. One-time finds such as satchels are once per player and never come back for them. |
| `SharedObjectives` | `true` | When anyone completes an objective (story, spires, regions), it completes for everyone online, including its unlocks. |
| `RetroactiveMilestones` | `true` | Players who join later get every milestone already achieved in the world, so nobody is locked out of flight, regions or story steps. |
| `CatchUpXP` | `true` | Players below the highest-level player online earn more kill XP. |
| `CatchUpPerLevel` | `0.15` | +15% XP per level behind... |
| `CatchUpMaxMultiplier` | `2.5` | ...up to x2.5. |
| `CoOwnerPermissions` | `AllPlayers` | `AllPlayers`: everyone co-owns every sanctuary (vanilla behaviour). `AdminsOnly`: only `Admins` may place or destroy buildings and level hearths. |
| `Admins` | | Comma-separated player names or save ids for `AdminsOnly`. |
| `CovenSynergy` | `true` | Bonuses for playing together. |
| `CovenRange` | `5000` | Range (cm) for counting nearby coven members. |
| `CovenBonusPerMember` | `0.1` | +10% kill and skill XP per nearby member, and a 10% bonus-harvest chance per nearby member. |
| `CovenSkillShare` | `0.25` | Nearby members receive 25% of the skill XP (gathering, crafting, taming...) a member earns. |
| `BedSpawn` | `true` | Press interact on a bed to make it your spawn point: when you respawn after dying you wake up on that bed instead of at your last hearth. Each player has their own bed; any bed can be used by anyone. Dungeon checkpoints still come first, and a revive by a friend still happens on the spot. Destroying the bed clears the spawn point. |
| `MapMarkers` | `true` | Left-click the world map to mark a spot for everyone (R or the gamepad Reset button marks the centre of the view; click one of your own markers, or press R on it, to remove it). A bar at the bottom of the map picks the marker type: Meet here (in the owner's player colour), Danger (orange), Loot (gold) or Base (blue), each with its own icon. Each player can have `MaxMarkersPerPlayer` markers. Everyone sees each marker as a beam of light, on the world map and on the compass at any distance, with the owner's name. Markers are saved with the world. Teammates are always shown on the compass at any distance with their names, and the world map shows their names under their icons (client side, no setting). |
| `MaxMarkersPerPlayer` | `3` | How many map markers each player can have at once (1-10); placing another removes their oldest. |
| `DeathMarkers` | `true` | When a player goes down, everyone gets a notice and a crimson beam, map icon and compass marker ("Name is down") at that spot, so friends can come and revive them. A revive removes it. After a respawn elsewhere it moves to the grave holding the items they dropped ("Name's grave") and stays until the grave is emptied; the owner can also click it on the map to remove it. |
| `SleepThroughNight` | `true` | At night (20:00 to 6:00), pressing interact on a bed also lies you down to sleep (it still sets your spawn point). When every living player online is asleep, everyone's screen fades and the clock jumps to 7:00. Moving away from the bed gets you up. |
| `Pings` | `true` | The game's own ping (middle mouse button) only shows to players nearby. With this on, everyone also gets a short beam, a compass marker at any distance and a map icon for 10 seconds, labelled with who pinged what ("Name: Enemy", "Chest", "Resource", ...). A pinged creature is followed. |
| `QuickStack` | `true` | A **Quick Stack** button next to the inventory's Sort Inventory button moves items from your bag (not the hotbar) into chests within 15 m that already hold the same kind of item. |
| `WorldLayers` | `true` | Map layers. Buttons on the right of the world map show every chest, satchel, enemy, wild familiar and dungeon. Hovering one lists what it can drop: each item with its picture and drop chance, plus the chance with the player's Luck. Dungeons list the creatures inside and the loot in their chests. Clicking one (or a hearth) pins it to the compass at any distance until it is clicked again. Chests and satchels you already took are dimmed or hidden. The positions come from wsdsmaps.com (WSDS downloads them every 12 hours into `ServerData/Saved/WSDS/world.txt`); dungeons show either way. |
| `DungeonChestsRefill` | `true` | Repeatable dungeons (The Vault and others) give fresh reward chests every time they are cleared: each player can loot them again. Off: each player loots each dungeon chest once. Either way the mod fixes dungeons that the game leaves stuck after their first clear (no "completed", no chests until a server restart). |
| `Wardrobe` | `true` | Gear sets and cosmetics. Buttons above the character panel's equipment: **Set 1-3** are named gear sets (hat, robe, amulet, rings, trinkets, broom). Each set owns its items, separate from the bag: what you equip while a set is worn belongs to it, and picking another set puts that gear away with its set and equips the other set's gear, so an item is only ever in one set. A new set starts empty. Click the active set to rename it. **Cosmetic** shows a hat and a robe look slot: put an item from the bag there to wear its look instead of your gear (stats never change; the item stays in the bag); the eye button next to a slot shows your real gear again. Everyone sees the cosmetics. |
| `Chat` | `true` | Global text chat. A box at the bottom left of the screen shows the last messages; press **Enter** to type, **Enter** to send, **Esc** to cancel. Everyone online sees each message, and players who join see the last ones. The box also says who joined or left, who died and what was pinged, with how far away and in which direction. It hides while the inventory, map, a crafting station, the pause menu or another full-screen menu is open, and dims when nothing has happened for a while. Up to 5 messages per 10 seconds per player, 200 characters each. The admin command `say` also posts in the chat as "Server". |
| `WeaponReroll` | `true` | At the weapon enhancement station, a **Re-roll Stats** button under Upgrade rolls new random stat lines of the same rarity for a Master or Grandmaster weapon for 5 Brilliant Spirit Dust (from the bag or the hearth's shared storage, like upgrade costs). The dust is spent as soon as the roll is made; the player then sees the new roll next to the current stats and chooses **Take New Roll** or **Keep Current** (the dust is spent either way). Common weapons have no stat lines. |
| `FamiliarSalvage` | `true` | Familiars can be put into the salvage station. Salvaging one gives 1 Magick Essence and 2 Spirit Dust per rarity step (Common 1, Rare 2, Epic 3, Legendary 4); the familiar's level picks the tier of both: up to 9 Spirit Dust and Lesser Magick Essence, 10-19 Greater, 20 and above Brilliant. A summoned familiar has to be dismissed first. |
| `LuminaryRespec` | `true` | Take luminaries back for free, for yourself and for your familiars: right-click an allocated luminary to refund its point (gamepad: the menu's Undo action on the selected one); press R (the menu's Reset action) in a luminary menu and confirm to refund every luminary in it. A luminary that another one still depends on has to wait until that one is taken back. Free skill-reward luminaries are kept. |

World-wide effects of quests (key items, corruption events, global narration) happen once per
world, not once per player.

## What the mod changes

* New scripts: `Hercules\Script\Mods\WSDedicated\` (server bootstrap, Join Dedicated Server
  menu entry and dialog, direct connect, player identity) and `Hercules\Script\Mods\WSCoop\` (co-op systems, self-test).
* Edited game scripts (originals in `backup\`): see `payload\manifest.json`. Every edit is marked
  `[WSCoop]`.
* Game fixes needed for a hostless server: the time-of-day sync no longer floods joining clients
  with reliable RPCs, quest key items are granted without a local host, and map fog bookkeeping
  works without a GPU.
* Bed spawn points (`WSBedSpawn.as`): the server puts a small interactable marker on every loaded bed;
  the respawn checkpoint teleport (`TeleportComponent.as`) sends players to their bed; destroying a bed
  (`BuildingComponent.as`) clears it. Spawn points are saved in the world.
* Luminary respec (`WSLuminaryRespec.as`): the progression component remembers what each luminary
  granted (`ProgressionComponent.as`, `ProgressionUnlockDefinition.as`) so it can be taken back; the
  luminary menus get right-click, Undo and Reset (`ProgressionUnlockWidget.as`, `ProgressionWidget.as`,
  `ConfirmModalWidget.as`).
* Map markers and teammate compass (`WSMapMarkers.as`): markers are kept by the server and replicated to every
  game; each game draws the beam (the game's own light-beam effect, tinted), the map icon (`WorldMapManager.as`,
  `WorldMapWidget.as`, `WorldMapElementWidget.as`) and the compass icons with names (`CompassWidget.as`,
  `CompassIconWidget.as`, `CompassIconComponent.as`).
* Co-op notices (spawn point set, already looted, ...) use the quest banner with their own title and stay up
  longer (`OnScreenMessage.as`, `GlowingTextWidget.as`).
* Marker types, death markers and long-range pings (`WSMapMarkers.as`): the game's ping (`PlayerPingAbility.as`)
  also tells the server, which shares it with everyone; graves are the game's own grave chests.
* Weapon stat re-roll and familiar salvage (`WSWorkstationExtras.as`; hooks in `ItemCraftingWeaponCustomizationContentWidget.as`
  and `ItemUtils.as`).
* Split amount, gear compare and buff timers (`WSQoLExtras.as`, client side; hooks in `InventoryWidget.as`,
  `TooltipWidget.as`, `ConfirmModalWidget.as` and `ConsumeAbility.as`):
  * **Split** in an item's menu opens a dialog with a slider and a number box to choose how many to take (1 to all
    but one; starts at half; Enter confirms).
  * Item tooltips for weapons, hats, rings and trinkets show **Compared to equipped**: level, damage and rarity
    against the item in the same slot, and the stat lines you would gain or lose.
  * Food and potion buffs of 15 seconds or more show under the compass with the time left (orange in the last
    30 seconds).
* Gatherable tracker (`WSGatherTracker.as`, client side): **Track Gatherables** at the bottom right of the world map
  lists every kind of gatherable in the game (trees, stumps, deposits, flowers, roots, mushrooms, satchels...) with
  what they give and how many are nearby. Pick any number of them: the nearest of each are shown on the compass with
  the item's icon, name and distance, and ones you have already gathered are skipped. The choice is saved on your PC.
  On a WSDS server the compass finds them anywhere on the map: WSDS downloads the position of every gatherable
  (from a survey of the whole map, published on wsdsmaps.com) into `ServerData/Saved/WSDS/gatherables.txt` every
  12 hours, and players' games ask the server for the nearest ones (`WSGatherData.as`). Elsewhere (or while the
  download fails) only gatherables loaded around you (a few hundred metres) are found.
* Global text chat (`WSChat.as`): the server keeps the last 40 lines on `AWSCoopManager.ChatLines` (replicated, not
  saved); messages go to the server through `UWSIdentityComponent.WSServerChat`. Join, leave, death and ping lines
  are added by the server.
* Map layers (`WSWorldLayers.as`, `WSWorldLoot.as`): the server sends `world.txt` to each game in chunks on request
  (`UWSIdentityComponent.WSServerWorldData` / `WSWorldDataChunk`); each game works out drop chances from the game's own
  loot tables and its player's Luck attribute (every entry rolls on its own with chance x luck; satchels ignore luck).
  The world map widget looks its icons up by id and leaves layer icons alone while the zoom is unchanged, so a
  thousand icons stay cheap (`WorldMapWidget.as`). The data comes from the `mapsurvey` admin command (`WSMapSurvey.as`).
* Gear sets and cosmetics (`WSWardrobe.as`): the server swaps the items (`UWSIdentityComponent.WSServerWardrobe`).
  Gear of the sets that are not worn waits in a hidden chest far below the map (`AWSWardrobeVault`, saved like any
  chest; the manager's own properties only list which slot belongs to whom). Names and looks are in the world save
  (`AWSCoopManager.WardrobeRecords`); every game swaps the hat / outfit character part itself, the way the game shows
  equipment. With `Wardrobe` turned off, stored set items go back to their owner's bag. The eye icons are PNGs next to
  the script.
* Wiki tracking (`WSWikiTrack.as`): the wsdsmaps.com wiki's "Track in game" links open
  `wscoop-update://track/<kind>/<id>`; WSCoopUpdater.exe writes the request to
  `%LOCALAPPDATA%/Hercules/Saved/WSCoop/track.txt` and exits, the running game pins the nearest places with the map
  layers' compass pins (or tracks gatherable kinds). `WSWikiExport.as` (`-WSExportWiki` on a server) dumps the game
  data the wiki is built from.
* Sleep through the night (`WSSleep.as`), quick stack (`WSQuickStack.as`), and the player list: hold **P** to see
  everyone online with level, health, ping, distance and direction, and who is down or asleep (`WSPlayerList.as`).
* Joining with a big character: the game re-sends all six action-slot input bindings as separate reliable
  messages every time one action changes, which can overflow the connection while a character with many items
  and familiars loads (`Reliable buffer overflow`, the player is disconnected at once). The server now only
  sends real changes (`WSActionBinds.as`, `ActionComponent.as`).
* Version check (`WSVersion.as`): the server publishes its mod version and every game compares it with its own.
  A game with another version leaves and the main menu explains why, with an **Update now** button that starts
  the Co-op Mod updater. Games from before 0.0.50 get a notice that they need the new mod. Players the server
  turns away (whitelist, ban, full, wrong password) see the reason on the main menu.

## Troubleshooting

* **"The connection is not encrypted"**: the game was still signed in to Epic Online Services when it connected. Use the main menu's **Join Dedicated Server** (it signs out first) or `JoinServer.bat`.
* **Connection timed out**: check the address and port, the router forward and the firewall, and
  that the server console shows `Opening world as listen server`.
* **Server console shows errors**: the full log is in `ServerData\Logs\`.


## Building from source

Requirements: Windows, Rust (stable), the WebView2 runtime, and Witchspire installed with this folder
inside it.

* `source/wsds` - WSDS (`cargo build --release`).
* `source/installer` - both setup programs (`--features client` / `--features server`).
* `payload/Script/Mods` - the mod's own Angelscript code (`WSDedicated`, `WSCoop`).
* `payload/Patches` - the changes the mod makes to the game's own scripts, as exact line patches. Install.ps1
  applies them to your game files and checks the result against the expected SHA-256 (it refuses if a game
  update changed one of those files). Only the few original lines the mod replaces are included.
* `BuildPackage.ps1` - rebuilds `payload/` from an install where the mod is applied (`source/build/make_patches.py`).
  `BuildInstallers.ps1` - builds WSDS, both setup programs (`dist/`) and the GitHub release assets
  (`dist/github-release`: WSDS, the server update package used by the updater, SHA256SUMS.txt).

This repository does not contain Witchspire's own files, its fonts or Epic's Oodle library
(`tools/oo2core_9_win64.dll`). See `tools/README.md` for the third-party tools.

## Updates

WSDS keeps a server up to date by itself: every few hours it looks at the latest release of this repository.
When a newer version is out (and, by default, nobody is online) it downloads `WSDS-Server-Update-<version>.zip`,
checks it against `SHA256SUMS.txt`, saves and stops the server, installs it and restarts. Settings > Updates
has the options and "Check now" / "Update now", which also work for a remote server.

Players get updates through the Co-op Mod updater (installed by Witchspire Co-op Mod Setup 0.0.50 and later).
Each time Witchspire reaches the main menu it runs `wscoop-update://check`, which looks at the same releases
and stays silent unless there is a newer version. Updating downloads `WSCoop-Client-Update-<version>.zip`,
checks it against `SHA256SUMS.txt`, closes Witchspire, runs `Install.ps1` and offers to start the game again.
On a PC that runs a WSDS server the updater leaves the mod to WSDS.

Witchspire is a trademark of its respective owners. This is an unofficial fan project and is not
affiliated with or endorsed by the game's developers or publishers.
