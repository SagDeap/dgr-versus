# DGR Versus: online PvP "human vs goddess" for Drunken Goddess Reflux

Date: 2026-12-12 · Status: draft for approval · Game version: 1.0.1.3088 (Steam buildid 27263398), UE 5.8.4

## 1. Why

Drunken Goddess Reflux is a single-player duel, "human vs goddess (Fam)", in the style of Russian roulette with drinks. The mod lets two people play it over the network: one plays the human as in the normal game, the other plays the goddess and makes the decisions her AI makes now. First for ourselves and friends, then published on Nexus Mods.

The prototype has already proven the main point: the goddess's decision (picking a glass) can be handed to a living person, and the game applies its consequences faithfully (`mods/DGRVersus`, checked over Parsec).

## 2. Goals, non-goals, anti-goals

**v1 goals**
- Two players on two PCs, each with their own copy of the game and their own screen; connected through Steam with no port forwarding (a lobby found by code; inviting a friend comes after 0.0.1).
- Host = the human, guest = the goddess. The match is played in endless mode (Challenge) under the "3 lives" rules (section 4).
- The goddess's player makes her decisions: picking a glass (including a second pick from her skill), whether to offer a new rule and which one.
- Each screen shows only what that side knows.
- No PvP match saves anything: not the campaign, not endless mode, not on the host, not on the guest.
- The mod refuses to play if the players' game or mod versions differ.

**v1 non-goals**
- Swapping roles within a session (if you want to be the human, host the match yourself).
- Spectators, more than two players, matchmaking with strangers.
- A rematch without going back to the menu, statistics, ratings.
- Custom rules and content (new drinks, skills).
- Fixing the "both glasses selected" visual bug of the Parsec prototype as a task of its own. But see section 7.6: in a mirrored match a correct-looking glass pick is required.

**Anti-goals (a failure even if it "technically works")**
- The mod damages the host's or guest's campaign or endless mode save.
- The guest sees what is hidden from the goddess (the cards in the human's hand, the human's decisions before they are revealed).
- The host's and guest's matches quietly part ways, and the players see different tables without knowing it.
- The mod crashes the game (UE4SS mods have crashed it once already, section 5).

## 3. What each player sees and does

**The human (host).** The normal game with the same screens, cards, coins and animations. The human learns the goddess's decisions when she makes them in the game (takes a glass, offers a rule), as with the AI now. In addition: a lives indicator for both sides and the connection status.

**The goddess (guest).** The same table from the same camera (the game has no other camera), the same goddess with her own animations and voice. Differences from the normal game:
- Hints about what is in the glasses: only those the game gives the bartender (`ABCS_Glass::bIsKnownToBartender`), not the player.
- The human's interface (the hand of trick cards, coins, rule choices, buttons) is hidden: those are the other side's decisions.
- The goddess's decision panel appears on her turn: "pick a glass", "offer a rule? / which one".
- A lives indicator for both sides and the connection status.

**Timeout for the goddess's decision (default):** 60 seconds, after which the game's own AI decides; both players see the timer.

## 4. v1 match rules

- The human and the goddess have **3 lives** each. Whoever loses all three loses the match. *(the user's decision)*
- A life is lost on a bust (throwing up): the states `GA_MainGameState_BustPlayer` / `BustBartender` / `BustBoth`. On `BustBoth` both lose one; if it was the last life for both, the match is a draw.
- After a life is lost, the next bout starts at once: alcohol resets, with no bar exploration. Difficulty grows between bouts as in the normal endless mode.
- The end of the match: a "Victory / Defeat / Draw" screen for both, then back to the main menu. No saves are written.

## 5. Constraints (known and binding)

- **UE4SS v4.0.0 experimental** (the only build that supports UE 5.8). A game update may break the mod for a while, so the game version is checked strictly when the players connect.
- **Lua only on the game thread.** `LoopAsync`/`ExecuteWithDelay` next to hooks in one Lua state corrupted the `lua_State` and crashed the game (dump from 2026-12-12). Only `LoopInGameThreadWithDelay`, `ExecuteInGameThreadWithDelay` and `RegisterKeyBind` (not the Async one). C++ code that receives network messages on a background thread must hand them to Lua only through a queue drained on the game thread. *(Phase 0: `DGRNet` starts no threads of its own. Steam is polled from Lua on the game thread, so no queue is needed.)*
- **UE4SS hooks on Blueprint functions fire after the function body.** Changing a BP function's arguments in a hook does nothing; the mod has to step in through native functions or after the BP body.
- **The goddess's AI is the Blueprint `GA_Fam_SelectGlass`:** after 0.5 s it takes one of the free glasses, uniformly (`Array_Random`); the asset `DA_Fam_SelectGrassAlgorithm` is not used by it. Steering is in section 7.6. *(Corrected after phase 0: it used to be thought that C++ called the AI directly.)*
- **A bout's chance is UCRT's `rand()` inside native functions** that a Blueprint calls. Seeding `srand` with one seed before each such point gives both copies the same results (phase 0). Exceptions: the engine's wildcard nodes (`Array_Random`, `Array_Shuffle`, `Array_Get`, ...) must not be hooked, because the UE4SS wrapper breaks their result until the game restarts; lines and delays still depend on frames. *(Corrected after phase 0: it used to be thought that a shared seed was impossible.)*
- **Calling a method on a null UObject in UE4SS crashes the game** (an access violation) instead of raising a Lua error: call `IsValid()` before `GetClass()`/`GetFName()` and any other method.
- **Endless mode** (`Challenge` in the code) is a separate save slot, `UBCS_PlayerProgressSubsystem::ChallengeSaveData`, started with `StartChallengeFromTitle` / `PrepareChallengeNewGameFromTitle`. It unlocks after ending 10 (`UBCS_MainGameRuleDataAsset::ChallengeUnlockEndingID`) and starts with 300 coins. Most Nexus users will not have it unlocked.
- Steam is already initialized by the game (`steam_api64.dll`, Steamworks v164, OnlineSubsystemSteam). Both players must own the game.
- The game does not use UE's network replication (no `OnRep_` or RPCs in the game's code), and neither do we.

## 6. Approaches considered

**Synchronization**
- **A. A mirrored match (chosen).** The guest runs a real endless-mode match; the mod puts the host's results into it at every random point and repeats the human's actions, and sends the goddess's decisions to the host. Pro: the guest gets the full picture without replaying it by hand. Con: every random point has to be found; the risk of a desync is covered by checks and alignment (7.4).
- B. The guest as a "display": the guest's logic is off and the mod draws the table from the host's commands. Rejected: all the "life" (lines, animations, skill effects) would have to be triggered by hand, and the picture would be poorer.
- C. A shared random seed as an approach of its own was rejected (lines and delays depend on frames). But **within A**, seeding with the session seed replaced putting results in at every random point found (phase 0).

**Connection**
- **A UE4SS C++ mod plus Steam (lobbies, invites, P2P messages through Steam Datagram Relay), chosen.** It needs a UE4SS C++ mod build (the RE-UE4SS sources, which need a GitHub account linked to Epic Games; the user does this). The network functions are exposed to Lua.
- A fallback while there is no access to the UE4SS sources: our own DLL (the Steamworks flat API from the already loaded `steam_api64.dll`) loaded with `package.loadlib(path, "*")`, talking to Lua through files polled about every 100 ms on the game thread. The protocol and the Lua side stay the same; moving to the C++ mod changes only the transport. *(Not needed: the C++ mod was built in phase 0.)*
- A direct IP connection. Rejected: port forwarding is not acceptable for Nexus users.

## 7. How it works

### 7.1 Components

| Component | Language | Responsibility |
|---|---|---|
| `DGRNet` | C++ (UE4SS C++ mod) | Steam: a lobby found by code, P2P messages (polled from Lua on the game thread); blocking saves (`AsyncSaveData` plus a file guard); seeding `rand()` |
| `DGRVersus` | Lua | All of the PvP game logic: roles, the version handshake, sync points, seeding, the start snapshot, the goddess's decisions, lives, the interface |
| Protocol | none | Structured text messages over Steam's reliable channel; the protocol version is in every message |

The research mods (`DGRBridge`, `DGRMatchLog`, `DGRProbe`) are not part of the release.

- `DGRNet` is built from the RE-UE4SS sources **of the same commit as the installed build** (`v4.0.0-40-g69732ea2`); otherwise the C++ mod ABI may not match.
- For development the transport has a second, local mode: files exchanged between two game instances on one PC (if the game allows two instances; to be checked by a spike), so the mirrored match can run without two computers. The release uses Steam only. *(Not needed: the Steam lobby and P2P work between two accounts on one PC.)*
- On Nexus the mod is published with UE4SS as a separate requirement (the usual practice; UE4SS updates on its own), not in one archive. *Open for 0.0.1:* `DGRNet` is built against our `UE4SS.dll` build of the same commit; check it with the stock build or put ours in the archive.

### 7.2 Session
1. At the main menu the host presses the mod's key, and `DGRNet` creates a public Steam lobby tagged `dgr_versus` (the protocol version) and `dgr_code`; the host gives the code to the guest.
2. The guest types the code; the mod finds the lobby by the code, joins it and opens the P2P channel (phase 0: about 3 s on one PC). Invites through the Steam overlay come after 0.0.1.
3. The handshake: protocol version, mod version, the game's Steam buildid. Any mismatch shows a clear message to both, and the session does not start.
4. Both start a new endless run (bypassing the unlock check) with a "PvP" flag; from that moment saves are blocked (7.5). (`Challenge.StartNew` does not start without the block.)
5. The end of the match or a lost connection leads to a result screen, then the main menu. No saves are written.

### 7.3 The sync model
- **The host is the source of truth.** The host's game makes every random decision and every decision of the human; the goddess's decisions come from the guest.
- **The starting state.** PvP starts from a new endless run's defaults (not the host's personal progress). At the start the host still sends a full start snapshot (unlocked drinks, trick cards and their ranks, souls, coins, alcohol limits, level), and the guest applies it in memory. This covers the differences in case a new run inherits something from a particular player's saves. *(Phase 0: it does inherit the drink pool, the coins and the trick hand; the two accounts' rule pools differ. The snapshot is required and includes the rule pool.)*
- **Everything by stable IDs** (`DrinkID`, skill and card IDs, glass slot indexes), never by localized names: the host and the guest may run the game in different languages.
- **The sync points are the match states** (`GA_MainGameState_*` and nested abilities such as `GA_Fam_SelectGlass`). On entering a state the host sends "state N started" plus whatever the guest needs for its copy to get the same result; on leaving it, the outcome.
- **The gate on the guest.** The guest's copy does not pass a sync point until the host's data arrives; the host does not pass the goddess's decision points until her decision arrives (or the timeout). The mechanism (phase 0): a world pause plus stopped videos (`MediaPlayer:SetRate(0)`), repeated every 50 ms; it is set when the state object is created (`NotifyOnNewObject`), before the AI decides.
- **Seeding instead of putting results in (phase 0).** Both copies seed `srand` with the session seed before each random point (`versus/force.lua`) and draw alike; no results are sent. Where seeding is not possible or the result depends on the account, a snapshot aligns it (7.4). The full list of points is in `docs/findings/random-points.md`. The original idea was **putting the host's results in on the guest:** at each random point the guest's mod would not let the game choose and would apply the host's result instead. The points known then (an incomplete list, to be completed by tracing): dealing and shuffling the drink deck (`SetupDrinkDeck`, `ShuffleDrinkDeck`, `TakeDrinkFromDeck`, `AddDrinkToDeckRandom`), shuffling the glasses (`ABCS_GlassPlacementHandler::Shuffle`), the goddess's skill pick (`SelectRandomFamSkillItem`, `SuggestRuleChallengeRand`), random effects of skills and cards (`BCS_SkillEffectSelector_Random/WeightedRandom`, `BCS_DrawCardEffect_Random`, `BCS_FamSkillAbility_*Random*`), the coin flip (`GA_MainGameState_CoinFlip`), the drinks' additional skills (`GetAdditionalSkillRandom`).
- **The human's actions on the guest** are repeated by code (`versus/actions.lua`): bottles (play / swap), a trick card and its target, the glass, accepting or changing a rule, discarding cards. There is no deck choice and no reward within a bout. The guest's own input to these places is blocked.
- **The goddess's decisions** (the glass) are applied alike in both copies, queued before her pick (`Goddess.QueueGlass`, 7.6). On the host her turn is held by the gate until the guest's decision arrives (or the timeout).

### 7.4 Guarding against desync
- At the end of each turn both sides compute a fingerprint of the state: the drinks and their order in the deck, the glasses on the table (drink, position, who picked it, known flags), both sides' alcohol and limits, coins, the human's hand, the goddess's active skills, the turn and phase number, lives.
- On a mismatch the guest is forced into line with the host's snapshot (writing values through the game's functions: `SetCurrentAlcohol`, `SetAlcoholMax`, the deck's contents and so on), and the log gets a full snapshot of both sides for debugging.
- A second mismatch within one turn stops the match with a clear message (better to stop honestly than to play on different tables).

### 7.5 Saves
- During PvP every save write path is blocked on both sides (`UBCS_PlayerProgressSubsystem::AsyncSaveData` and the other write points, to be found by tracing; check that autosave does not go around them). *(Phase 0: two layers, replacing `AsyncSaveData` and the `DGRNet` file guard; the native run start also writes `GameData.sav`, bypassing reflection.)*
- After PvP the block stays until the game restarts: the save objects in memory no longer match the disk.
- The endless run for PvP is created without writing to `ChallengeSaveData`; a player's own run is left alone.
- Before the first tests, back up both test accounts' save files.

### 7.6 The goddess's decisions and the glass pick
- **The glass pick (phase 0): "stand-in owners".** A post-hook on `GA_Fam_SelectGlass_C:K2_ActivateAbility` marks the other free glasses as picked by the player for the duration of her pick, so the queued glass is her only candidate; a post-hook on her `Select` clears the marks at once. She takes the glass herself, with her own delay, animation and glass look; `Array_Random` is not touched (`versus/goddess.lua`). The earlier plan, replacing the glass after the AI picks (`Deselect` plus `Select(bartender)`), left the AI's hand and glass look and was dropped.
- A second pick (`GA_SkillEffect_SelectGlassTwice_Fam`) uses the same mechanism if it goes through `GA_Fam_SelectGlass` (to be checked).
- Offering a rule (`GA_MainGameState_SuggestChangeRules`): the goddess decides whether to offer one and which, from the rules available at the current level (the same list the AI picks from). Accepting or changing it is still the human's decision.

### 7.7 Lives and bouts
- The host keeps the lives count; the guest shows what it receives.
- After `Bust*`, instead of the normal continuation (exploration or the end of the run), the mod restarts the bout (candidates: `UBCS_ChobiCommand_RestartMainGame`, `UBCS_MainGameSubsystem::Start/Reset`) and keeps the endless mode's difficulty growth.

### 7.8 Interface
- Both sides' lives, the connection status, the goddess's decision timer, her decision panel, the result screen, error messages (versions, lost connection, desync).
- How to draw it (reusing the game's widgets or a UMG widget of our own created at runtime) is the developer's call after a spike.

### 7.9 Test bench
- One PC, two copies of the game: the normal one (Steam account 1) and a second one in **Sandboxie Plus** with a second Steam client (account 2). This tests the release's real path: the lobby, the invite, P2P between two accounts. *(the user's decision: no paired tests on a second PC)*
- The sandbox has direct access to the project folder so the bridge and the logs work; each copy has its own bridge folder (a copy identifies itself, for example, by its Steam ID).
- Both copies are driven through the bridge (calls into the game's functions) and, when needed, by clicks and keys sent to a specific window.
- A second PC is a fallback only for the Steam part, if it does not work in the sandbox.
- Before the two copies first run together, back up both accounts' saves.

## 8. What is decided and what is left to the developer

**Decided by the user:** PvP human vs goddess at one table; on different PCs, each with their own screen; host = human, guest = goddess; 3 lives each; the match in endless mode with no effect on the campaign; publishing on Nexus; synchronization by option A; a UE4SS C++ mod (the user links GitHub to Epic); the test bench is one PC with a second game copy under a second account in Sandboxie Plus.

**Decided by me (open to challenge):** a Steam lobby and P2P instead of IP; a draw when both lose their last life at once; the next bout at once, without bar exploration; difficulty growth as in endless mode; bypassing the endless mode unlock (with a spoiler warning in the mod's description); a full save block during PvP; a 60 s timeout for the goddess's decision, then the AI; hiding the human's interface on the guest; stopping the match on a repeated desync; a fallback transport through our own DLL until there is access to the UE4SS sources; building `DGRNet` from commit `69732ea2`; a local file transport for development; starting PvP from a new run's defaults plus the host's start snapshot; a protocol of stable IDs only; UE4SS as a separate requirement on Nexus.

**Left to the developer:** the message format; the gate mechanism (after the spike); how to draw the interface; the full list of random points and save write points; the specific functions that repeat the human's actions by code.

## 9. Main risks, to be cleared first (spikes)

The phase 0 result (2026-12-14) follows each arrow; details are in `docs/findings/phase0.md`, "Phase 0 results".

0. **The bench:** the second copy with the second Steam account in Sandboxie Plus starts, sees the bridge, and two accounts on one PC can create a lobby and exchange P2P messages. → **Works** (a lobby found by code, about 3 s to the first message); two PCs not checked.
1. **The gate:** can the guest's match state machine be held until the host's data arrives without breaking animations and timers? → **Works:** a world pause plus stopped videos.
2. **Putting chance in:** for each point, can the host's result be forced before the game uses it (given that a BP function hook fires after the body)? → **Works differently:** seeding with the session seed instead of putting results in; the goddess's glass and the rule pool come from the guest's decision and the snapshot.
3. **The human's actions by code on the guest:** the glass, a trick card, accepting or changing a rule, the deck choice. → **Works** (`versus/actions.lua`); taking a trick back and the "two glasses" rule are not checked.
4. **Starting endless mode from the mod** while the mode is locked, and a reliable save block. → **Works:** both accounts' files stay unchanged (SHA-256).
5. **Building a UE4SS v4.0.0 experimental C++ mod** that calls Steamworks inside the game process; delivering messages to Lua only on the game thread. → **Works:** our own UE4SS build `69732ea2` plus `DGRNet`, everything on the game thread.
6. **A visually correct swap of the picked glass** (7.6). → **Works differently:** "stand-in owners" before her pick.
