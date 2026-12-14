# Random points (task 6)

How they were found: `tools/trace_bouts.py` plays bouts on autopilot in the guest with `Trace.Start("random")` (`tools/lua/trace.lua`). It hooks every function of the game's classes (533 native ones in `/Script/Bacchus` and the Blueprints in `/Game/Bacchus` except widgets and anim BPs, 1546 in all), keeps 3 records per function and then removes that hook. It also hooks the engine's random nodes (`KismetMathLibrary:Random*`, `KismetArrayLibrary:Array_Random/Array_Shuffle`). Three normal bouts plus two bouts with a full rule gauge (`--coverage`); logs are not in git (`logs/trace_random_*.txt`). What each point changes was checked with a probe of pre and post hooks.

## What was found

| Point | Function | When | What it draws | Steered | Checked by |
|---|---|---|---|---|---|
| The turn's bottles | `BCS_MainGameSubsystem:SetupDrinkDeck` (native) | every turn, before the bottle choice; "Swap" draws again | creates 3 new drink instances: a template (`DrinkDeckTemplates`, by `Rate`) and drinks by type from `DrinkDeckOptionMap` | seed before the call | `test_seed_repeats_drink_draw`, the mirror |
| Deck order | `ShuffleDrinkDeck(5)` (native) | right after `SetupDrinkDeck` | the order of 3 bottles never changed | seed | the mirror |
| Glass layout | `BCS_GlassPlacementHandler:Shuffle(false)` (native) | in `ShuffleDrinksOnBoard`, **after** the shuffle cutscene (`LS_GlassShuffle`) | moves `DrinkData` between the three glass actors (the actors stay in place) | seed | `test_seed_repeats_glass_shuffle`, the mirror |
| Bottles going back | `AddDrinkToDeckRandom` (native) | `Cheer`, then "Back to Deck" | a random place in the deck; the next `SetupDrinkDeck` builds the deck again anyway | seed | the mirror |
| Trick draw | `BCS_DrinkDataAsset:GetAdditionalSkillRandom` (native) | `DrawCard`, per drink drunk | a trick by the `AdditionalSkills` weights (early drinks: 1×70, 2×20, 3×10) | seed | `test_seed_repeats_trick_draw`, the mirror |
| The goddess's rule | `BCS_MainGameSubsystem:SelectRandomFamSkillItem` (native) | `SuggestChangeRules`, when the rule gauge is full (the gauge is not chance: it grows when the goddess drinks) | `LastSuggestedFamSkill` (plus `...Partner` for a pair) | seed | `test_seed_repeats_rule_choice` |
| The goddess AI's glass | `Array_Random` in the `GA_Fam_SelectGlass` graph (uniform over the free glasses) | `SelectGlassBartender` | the glass | **not seeded**: in PvP it is the guest's decision, `versus/goddess.lua` (`phase0.md`, task 7) | `test_goddess_glass`, the mirror |
| Other `Array_Random` | in `SelectedGlassBoth`, `Cheer` | after both glasses are picked | the goddess's lines and animations | **not seeded** (see below) | none |
| Cosmetics | `RandomFloatInRange` in `BP_Drink`, `BP_Glass`, `BP_DrinkBoard` | bottles and glasses appearing | animation offsets | seed (`floatRange`) | none |

Never seen in an endless bout: the coin flip (`CoinFlip`, `bWonCoinFlip`), which comes from the trick `GA_SkillEffect_SelectGlass_ChangeDrinkByCoinflip`; random effects of tricks and rules (`BCS_SkillEffectSelector_Random/WeightedRandom`, `BCS_DrawCardEffect_Random`, `BP_SkillEffect_ReduceAlcoholResultRandom`, `BCS_FamSkillAbility_*Random*`), because the autopilot does not play tricks (see below). If they draw with `rand()` inside a native that a Blueprint calls, a seed on their function is added the same way. If they draw inside a native with no reflection, their result has to be aligned by a snapshot (spec 7.4).

## How it is steered: seeding `rand()` before each point

- The game imports `rand`/`srand` from the shared UCRT (`api-ms-win-crt-utility`), and so does DGRNet. UCRT keeps a separate `rand` state per thread. `DGRNet.SeedRandom(seed)` is `srand(seed)` on the game thread.
- A UE4SS pre-hook on a native function fires on the game thread right before its body, so a seed set there decides what that function draws, whatever else drew from `rand()` in between (cosmetics, other frames). Every point above is a native function a Blueprint calls (visible to hooks) or an engine Blueprint node.
- `Force.Install(session)`: seed = f(session, point name, call number of that point). Two copies with one session that take the same steps draw alike, so the host does not need to send results. The host is seeded too (the distribution stays the same).
- After `srand(s)`, MSVC's first `rand()` is about `s * 214013 >> 16`: close small seeds give almost the same first number (a weighted pick always landed in the first bucket). The seed goes through a 32-bit finalizer.
- A native's post-hook gets `(self, return value, parameters...)`. It writes the history (`Force.History()`), groundwork for a turn fingerprint (spec 7.4).
- **Wildcard nodes (`Array_Random`, `Array_Shuffle`) are not hooked at all** (task 7 correction). UE4SS's wrapper rebuilds their parameters from the declared `int32` and loses the result: the goddess AI got an empty glass. The wrapper stays until the game restarts. Lines and animations picked by their `Array_Random` may differ between the copies; this does not affect the turn.

**Why not "put the result in" (the plan's `SetBoard`, `SetDeckOrder`...):** the deck is not a permutation. `SetupDrinkDeck` creates new drink instances, and the guest would have to build them by hand (`DrinkID`, alcohol, effects, `AdditionalSkills`). Seeding gets the same result from the game itself. Putting results in stays as a fallback for a desync (aligning with a snapshot).

## The mirror and the starting state

`MirrorTest.test_same_seeds_same_bout`: both copies (the host `<host>` and the guest) with saves blocked, `Force.Install(4242)`, a new run, autopilot for up to 6 turns; the histories of the random points matched. After the task 7 correction both copies give the goddess the same glass every turn (`Goddess.QueueGlass(3)`). Then three turns matched in full, but the first rule did not: the same draw gave rule 14 on the host and rule 4 on the guest. **The goddess's rule set also comes from the account's progress** and must go into the start snapshot too; for now the test compares the bout up to the first rule.

**A new run takes data from the account's progress** (spike 4's question is closed: yes, it inherits):

| | host `<host>` | guest |
|---|---|---|
| Drink pool (`DrinkDeckOptionMap`) | strong 20, 80, 90, 110, 100; weak 10, 60, 50, 70, 120 | 20; 10 |
| Coins | 999 | 481 |
| Trick hand at the start | 7 cards | 2 cards |

Without aligning the pool, the very first deal differed (the host has the special 50). `Force.SetDrinkOptions(ids)` clears the lists and calls `AddDrinkToDeckOption` with the `DA_Drink_XXXX` assets in the host's order (`BanDrinkFromDeckOptionByDrinkID` does not remove a drink). After that the deck, the glasses, the bottles going back and the trick draw matched. But the bouts ended differently (the guest busted on turn 2, the host reached turn 6): the hand, the coins and probably the alcohol limits differ. **Phase 1 needs the host's full start snapshot** (spec 7.3), applied before the first turn.

Drink instance numbers (`DrinkData.ID`) are each copy's own (a session-wide counter); the history writes the layout as `DrinkID/n`, where n counts from the smallest number on the table.

## Tricks on autopilot

A "play every trick" policy looped forever: a trick waiting for a target glass silently ignores a glass it cannot take (peeking at one already open), yet `BCS_Glass:Select(Player)` still sets `SelectedBy = Player` on it, and after that no other target is accepted. `UsableTricks` now asks the game itself, `MainGameSubsystem:CanUseTrick(item, {})` (the card widget's `CanSelect` is wrong, see `phase0.md`, task 4). The "Check" trick leaves the hand when pressed, before a target is picked. In PvP the guest repeats only targets the host's game accepted, so this concerns the test policies only; the coverage runs play no tricks.

## The start snapshot (0.0.1 plan, task 3)

A new endless run is built from the account's progress, and the bench's two accounts start it very differently (a fresh run, `StartNew` with saves blocked):

| Field | `<host>` (host) | `<guest>` (guest) | How it is set |
|---|---|---|---|
| `PP.CurrentGameLevel` / `CurrentRound` / `ClearedRound` / `CurrentLevelWinCount` | 3 / 16 / 15 / 9 | 5 / 1 / 0 / 0 | property |
| `PP.CurrentLP` / `CurrentMaxLP` / `CurrentPlayerLevel` | 1 / 3 / 13 | 0 / 0 / 1 | property |
| `PP.CurrentAlcoholMax` / `PersistentAlcoholMaxBonus` / `CurrentRunAlcoholConsumed` | 27 / −13 / 44 | 15 / 0 / 0 | property |
| `PP.BaseHandLimit` (`GetHandLimit`) / `InitialActiveTrickCount` | 5 (7) / 1 | 2 (2) / 0 | property |
| `PP.CurrentSoulCapacity` / `CurrentSoulVariety` | 5 / 10 | 3 / 7 | property |
| Souls `BCS_SoulSubsystem.AcquiredSoulCounts` (bonuses: `GetHandLimitBonus` / `GetFreeChangeCount` / `GetPassiveAlcoholMaxBonus`) | 41 kinds (+2 / 3 / +40) | none (0 / 0 / 0) | `DebugClearAll` + `DebugSetSoulAcquiredCount` |
| Key items `BCS_SoulSubsystem.OwnedKeyItemIDs` | `KEY_SILVER`, `KEY_GOLD`, `KEY_GODDESS_FRAGMENT` | none | property (`GrantKeyItem` does nothing at the start of a run) |
| Coins | 999 | 300 | `SetCoin` |
| `PP.UnlockedSkillItems` | 1-10, 101-104 | 1-3 | an array of `DA_SkillItemV2_%04d` assets |
| `PP.UnlockedDrinks`, deck options | 10 drinks | 2 | an array of `DA_Drink_%04d` assets; `Force.SetDrinkOptions` |
| Trick ranks `SkillItemRanks` | 1-8: 3, 9: 1, 10: 2 | none | `SetSkillRank(id, rank)` |
| Hand | trick 1 | empty | `ClearCurrentSkillItems` + `AddCurrentSkillItemAllowOverLimit` |
| Human / goddess alcohol (`DrinkerStatus`) | 0/54, 0/78 | 0/15, 0/9 | `SetAlcoholMax`, `SetCurrentAlcohol` |

- The goddess's rule pool (`SelectRandomFamSkillItem()` with no parameters) needs no field of its own: once the progress was copied, the guest's rule matched the host's ("rule 2" in both copies).
- **Checked:** `MirrorTest` plays a bout to a bust; the history of every random point matches in full (rules included), and so does the outcome, two runs in a row.
- The host's hand limit of 7 is `BaseHandLimit` 5 plus the souls' bonus (+2), not a progress field: without souls the guest, holding the same 6 cards, waits to discard while the host goes on (the bout parts ways on turn 2). Souls also give free rule changes (3) and extra maximum alcohol (+40).
- Not copied (no effect on a bout, or not checked): `CurrentTotalXP`, `CurrentEachRoundWinCounts`, `SeenSkillRanks`, `MainGameSubsystem.bLevelAdvancedOnThisStart`.
