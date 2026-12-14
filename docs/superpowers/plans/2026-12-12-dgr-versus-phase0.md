# DGR Versus, phase 0: test bench and spikes. Implementation plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Build a bench of two game copies on one PC and clear the design's main risks (section 9 of the spec), ending with tested building blocks for the next phases: an addressed bridge, a save safety net, starting endless mode, actions by code, the gate, forcing chance, a correct-looking glass swap and a C++ network mod with Steam P2P.

**Architecture:** Two game copies (the normal one on Steam account 1, the second in Sandboxie Plus on account 2) are driven through the `DGRBridge` bridge mod: each one listens to its own folder `bridge/<instance>/`. Tests are Python `unittest`; they send Lua code to the right copy and check the answer. The game building blocks are Lua modules `mods/DGRVersus/Scripts/versus/*.lua` with no side effects on load (tests load them with `dofile`). The network layer is the UE4SS C++ mod `DGRNet`. Phase 0 does not build the whole PvP; that is phases 1 to 3, whose plan is written from this phase's results (task 10).

**Tech Stack:** UE4SS v4.0.0-40-g69732ea2 (Lua 5.4), Python 3.14 (stdlib only: `unittest`, `hashlib`, `json`), RE-UE4SS C++ @ `69732ea2`, Visual Studio Build Tools 2026, the Steamworks flat API v164 (the game's `steam_api64.dll`), Sandboxie Plus 1.19.1.

**Spec:** `docs/specs/2026-12-12-dgr-versus-design.md`

## Global Constraints

- Game 1.0.1.3088, Steam buildid 27263398, UE 5.8.4. UE4SS v4.0.0-40-g69732ea2; the C++ is built from commit `69732ea2`.
- Lua only on the game thread: `LoopInGameThreadWithDelay`, `ExecuteInGameThreadWithDelay`, `RegisterKeyBind`. Forbidden: `LoopAsync`, `ExecuteAsync`, `ExecuteWithDelay`, `RegisterKeyBindAsync`. C++ hands data to Lua only through a queue that Lua drains on the game thread.
- Blueprint function hooks fire after the function body; changing BP arguments in a hook does nothing.
- Everything is addressed by stable IDs (`DrinkID`, skill and card IDs, glass slot 1/2/3 from left to right as the player sees it), not by names.
- Saves: host in `%USERPROFILE%\AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\` (`GameData.sav`, `SystemData.sav`); sandbox in `C:\Sandbox\<user>\DefaultBox\user\current\AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\` (plus `ChallengeData.sav`). Steam Cloud uploads them, so a damaged file goes to the cloud.
- Any experiment that may play a bout to its end runs **in the sandboxed copy** (account 2), starts with a backup and ends with a check that the save hashes did not change. On the host copy only once the save block is proven.
- Mod sources are in `mods/`, installed by `tools/deploy_mods.ps1` (hot reload on). PvP Lua modules return a table and register nothing on load; hooks are set by an explicit `Install()`.

## Review Focus

1. A command addressed to one copy runs in the other (a shared bridge) → test `test_globals_are_isolated` in task 1.
2. An experiment quietly changes a real save (campaign or endless mode) → `assert_saves_unchanged` from task 2 in every test that plays a bout (tasks 3 to 7).
3. The gate is never released (the data never arrives) and the game hangs forever → `test_hold_times_out` in task 5.
4. Background Lua APIs that already crashed the game come back into the mods → `test_no_async_lua_apis` in task 1.
5. A Steam profile name with spaces or Cyrillic breaks the bridge folder path → `test_instance_dir_is_ascii` in task 1.

---

### Task 1: An addressed bridge for two copies

**Files:**
- Modify: `mods/DGRBridge/Scripts/main.lua`
- Modify: `tools/bridge.py`
- Create: `tests/harness.py`, `tests/bench.json`, `tests/test_bench.py`, `tests/test_lua_rules.py`, `.gitignore`

**Interfaces:**
- Produces (Lua, global in the bridge's state): `DGR_InstanceDir(persona: string) -> string`: `[A-Za-z0-9_-]` (other characters become `_`) plus `-` plus FNV-1a-32 of the name's UTF-8 bytes, 8 hex digits. The bridge binds once `FindFirstOf("PlayerState")` is valid; the folder `bridge/<DGR_InstanceDir(persona)>/` holds `in.lua`, `out.txt` and `alive.json` (`{"persona": "<as is>", "dir": "<folder>", "t": <os.time()>}`, refreshed every 2 s).
- Produces (Python `tools/bridge.py`): `send(code: str, instance: str, timeout: float = 15.0) -> str` (instance is the profile name as is); `instances(max_age_s: float = 10.0) -> dict[str, pathlib.Path]`. CLI: `python tools/bridge.py --list`, `python tools/bridge.py --to <persona> "<lua>"`, `-f file.lua`.
- Produces (`tests/harness.py`): `class Game(persona: str)` with `lua(code: str, timeout: float = 15.0) -> str` and `value(expr: str) -> str` (wraps `out(tostring(<expr>))` and returns the string without the trailing `--done--`); `bench() -> tuple[Game, Game]`: (host, guest) from `tests/bench.json` = `{"host": "<account 1's profile name>", "guest": "<account 2's profile name>"}`.

- [ ] **Step 1: Give the sandbox direct access to the project folder.** Run `"C:\Program Files\Sandboxie-Plus\SbieIni.exe" set DefaultBox OpenFilePath "<project folder>"` and `"C:\Program Files\Sandboxie-Plus\Start.exe" /reload`. If access is denied, ask the user to add the path in the `DefaultBox` settings (Resource Access → Files → Open Access) and restart the sandboxed copy. Check: after the restart no new files appear under `C:\Sandbox\<user>\DefaultBox\drive\C\...\<project folder>\`, and the sandboxed copy's files are visible at the normal path.
- [ ] **Step 2: Write the failing tests** in `tests/test_bench.py`:
  - `test_both_instances_alive`: `set(bridge.instances()) >= {bench_host, bench_guest}`.
  - `test_each_instance_reports_own_persona`: `host.value('FindFirstOf("PlayerState"):GetPlayerName():ToString()')` is the host's name from `bench.json`, and the guest gives its own.
  - `test_globals_are_isolated`: `host.lua('DGR_T = "h"')`, `guest.lua('DGR_T = "g"')`, then `host.value("DGR_T") == "h"` and `guest.value("DGR_T") == "g"`.
  - `test_instance_dir_is_ascii`: `re.fullmatch(r"[A-Za-z0-9_-]+-[0-9a-f]{8}", host.value('DGR_InstanceDir("Сере на")'))` and `host.value('DGR_InstanceDir("Сере на")') != host.value('DGR_InstanceDir("Сере_на")')`.
  And in `tests/test_lua_rules.py`: `test_no_async_lua_apis`: across all `mods/**/*.lua`, skipping comment lines (`^\s*--`), no match for `\b(LoopAsync|ExecuteAsync|ExecuteWithDelay|RegisterKeyBindAsync)\s*\(`.
- [ ] **Step 3: Run** `python -m unittest tests.test_bench tests.test_lua_rules -v` (both copies running). Expected: `test_bench` fails (no `instances`/`alive.json`), `test_no_async_lua_apis` passes.
- [ ] **Step 4: Bind the bridge to its copy** in `mods/DGRBridge/Scripts/main.lua` as in Interfaces; polling and `alive.json` in one `LoopInGameThreadWithDelay(250, ...)`.
- [ ] **Step 5: Implement `send/instances`, the CLI and `tests/harness.py`.** `send` finds the folder through `instances()`; if the copy is missing, it raises `TimeoutError` with the copy's name.
- [ ] **Step 6: Install and fill in the bench:** `powershell -File tools/deploy_mods.ps1`; `python tools/bridge.py --list`, then write the guest's name into `tests/bench.json`.
- [ ] **Step 7: Run** the tests from step 3. Expected: all PASS.
- [ ] **Step 8: Commit.** `.gitignore` excludes `backups/ bridge/ logs/ dumps/ tools/UE4SS/ tools/FModel/ tools/_downloads/ tools/_backup/ native/third_party/ native/**/build/`. `git add mods/DGRBridge tools/bridge.py tests .gitignore && git commit -m "bench: per-instance bridge for two game copies"`

### Task 2: A save safety net

**Files:**
- Create: `tools/saves.py`, `tests/test_saves.py`

**Interfaces:**
- Produces: `SAVE_DIRS: dict[str, pathlib.Path]` (`"host"`, `"sandbox"`, the paths from Global Constraints); `snapshot() -> dict[str, str]` (key `"<host|sandbox>/<file>"` → sha256); `backup(label: str) -> pathlib.Path` (a copy in `backups/<YYYYmmdd-HHMMSS>-<label>/<host|sandbox>/`); `restore(backup_dir: pathlib.Path) -> None`, which refuses (`RuntimeError`) while a `PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping` process runs; `assert_saves_unchanged(before: dict[str, str]) -> None` (`AssertionError` listing the changed, new and deleted files). CLI: `python tools/saves.py backup <label> | snapshot | restore <dir>`.

- [ ] **Step 1: Failing tests:** `test_snapshot_covers_known_files`: `snapshot()` has `host/GameData.sav`, `host/SystemData.sav`, `sandbox/ChallengeData.sav`; `test_backup_roundtrip`: the hashes of the files in `backup("t")` match `snapshot()`; `test_restore_refuses_while_game_running`: with the game running, `restore(...)` raises `RuntimeError`; `test_assert_detects_new_file`: create a temporary file in the sandbox's folder, and `assert_saves_unchanged(before)` raises `AssertionError` naming it (delete the file in `finally`).
- [ ] **Step 2: Run** `python -m unittest tests.test_saves -v` → FAIL (no module).
- [ ] **Step 3: Implement `tools/saves.py`** as in Interfaces (`shutil.copy2`, `hashlib.sha256`, the process check through `tasklist /FI`).
- [ ] **Step 4: Run** the tests → PASS.
- [ ] **Step 5: Make the first backup:** `python tools/saves.py backup phase0-start`; write its path into `docs/findings/phase0.md` (create the file with section headings for tasks 3 to 9).
- [ ] **Step 6: Commit:** `git add tools/saves.py tests/test_saves.py docs/findings/phase0.md && git commit -m "bench: save snapshot/backup safety net"`

### Task 3: Endless mode from the mod and the save block (spike 4)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/saves.lua`, `mods/DGRVersus/Scripts/versus/challenge.lua`, `tools/watch_saves.py`, `tests/test_challenge.py`
- Modify: `docs/findings/phase0.md` (section "Saves and endless mode")

**Interfaces:**
- Consumes: `harness.bench()`, `saves.snapshot()/assert_saves_unchanged()`.
- Produces (Lua): `Saves.Install()`, `Saves.Block(on: boolean)`, `Saves.IsBlocked() -> boolean`, `Saves.Intercepted() -> integer` (how many write attempts were blocked); `Challenge.StartNew() -> boolean` (from the title screen, even when `IsChallengeUnlocked() == false`), `Challenge.InMode() -> boolean`, `Challenge.ToTitle() -> boolean`.

- [ ] **Step 1: Find every write path.** `tools/watch_saves.py` prints the time and name of every change in both save folders (polled every 200 ms). In the guest copy, during a bout the user plays by hand (or later through task 4), counter hooks on `/Script/Bacchus.BCS_PlayerProgressSubsystem:AsyncSaveData`, `/Script/Engine.GameplayStatics:SaveGameToSlot`, `/Script/Engine.GameplayStatics:AsyncSaveGameToSlot`. Write in the findings which hook comes with which file write. If a file changes without a single hook firing, the block is done at the file level (a read-only attribute on the slot's files during PvP, plus a check that the game neither crashes nor loses data) or by a C++ intercept in `DGRNet` (task 8); record the choice.
- [ ] **Step 2: Failing tests** (precondition: the guest is at the title screen): `test_blocked_challenge_start_leaves_saves_untouched`: `before = snapshot()`; in the guest `Saves.Install(); Saves.Block(true); Challenge.StartNew()`; wait for `Challenge.InMode() == true` (≤ 30 s), wait 30 s, `Challenge.ToTitle()`; `assert_saves_unchanged(before)`. `test_challenge_starts_when_locked`: in the guest (saves blocked) remove ending 10 from `SaveData.AchievedEndingIDs` of `UBCS_PlayerProgressSubsystem` in memory, check `IsChallengeUnlocked() == false`, then `Challenge.StartNew()` still enters the mode (`InMode() == true`); in `finally` put the ending back into the array and `Challenge.ToTitle()`; `assert_saves_unchanged(before)`.
- [ ] **Step 3: Run** `python -m unittest tests.test_challenge -v` → FAIL.
- [ ] **Step 4: Implement `saves.lua` and `challenge.lua`** the way chosen in step 1; the start goes through `UBCS_PlayerProgressSubsystem::PrepareChallengeNewGameFromTitle` / `StartChallengeFromTitle` (the exact sequence comes from tracing a press of the endless mode button in the menu).
- [ ] **Step 5: Run** → PASS. Add to the findings how it starts, what it writes and what blocks it.
- [ ] **Step 6: Commit:** `git commit -m "spike: start challenge from mod with saves blocked"`

### Task 4: The human's actions by code (spike 3)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/actions.lua`, `tests/test_actions.py`
- Modify: `docs/findings/phase0.md` (section "Human actions")

**Interfaces:**
- Consumes: `Saves`, `Challenge` (task 3).
- Produces (Lua): `Actions.State() -> string` (the short name of the active `GA_MainGameState_*`, for example `"SelectGlassPlayer"`, or `"none"`); `Actions.ChooseDeck(index: integer) -> boolean`; `Actions.SkipTrick() -> boolean`; `Actions.PlayTrick(skillItemId: integer) -> boolean`; `Actions.SelectGlass(slot: integer) -> boolean`; `Actions.RuleAccept() -> boolean`; `Actions.RuleChange() -> boolean`; `Actions.ChooseReward(index: integer) -> boolean`; `Actions.AutoBout(maxTurns: integer) -> string`, which plays a bout with the simplest policy (the first deck, no tricks, the slot 1 glass or the first free one, accept the rule, the first reward) and returns `"bust_player" | "bust_bartender" | "bust_both" | "timeout"`.

- [ ] **Step 1: Find how the game takes each action.** For each state with input (`PlayDrinkToBoard`, `SelectTrickCard`, `SelectGlassPlayer`, `SuggestChangeRules`, `ChoiseSkillItem`), trace on the game thread (a window opened when the state is created, ≤ 3 records per function, hooks removed afterwards) and write down the call chain for manual input; find a function that, called from Lua, makes the same transition (candidates: `ABCS_Glass::Select(Player)`, the state's `OnGlassSelected`, `GA_MainGameState_SuggestChangeRules_C:Accept/Change`, widget handlers). Write it in the findings.
- [ ] **Step 2: Failing tests** (the guest in endless mode, saves blocked). Add to `tests/harness.py` a base class `BoutTestCase(unittest.TestCase)`: `setUp` takes `self.before = saves.snapshot()` and puts the guest in endless mode with `Saves.Block(true)` (through `Challenge.StartNew()` if not in the mode); `tearDown` runs `saves.assert_saves_unchanged(self.before)`. The tests of tasks 4 to 7 inherit it. `test_select_glass_advances_state`: wait for `State() == "SelectGlassPlayer"`, `SelectGlass(1)`; within 5 s `State()` is one of {`SelectGlassBartender`, `SelectedGlassBoth`, `Cheer`} and the slot 1 glass is picked by the player; `test_rule_accept_advances_state`: in `SuggestChangeRules` (if a rule is offered) `RuleAccept()` leads to `PlayDrinkToBoard` within 10 s; `test_full_bout_runs_unattended`: `AutoBout(40)` returns `bust_*` within 15 min.
- [ ] **Step 3: Run** `python -m unittest tests.test_actions -v` → FAIL.
- [ ] **Step 4: Implement `actions.lua`** with the functions found in step 1.
- [ ] **Step 5: Run** → PASS. Findings: for each action, the function, its side effects, its limits.
- [ ] **Step 6: Commit:** `git commit -m "spike: drive human actions programmatically"`

### Task 5: The gate (spike 1)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/gate.lua`, `tests/test_gate.py`
- Modify: `docs/findings/phase0.md` (section "The gate")

**Interfaces:**
- Consumes: `Actions.State()`, `Actions.AutoBout` (to reach the state needed).
- Produces (Lua): `Gate.Hold(reason: string, timeoutMs: integer)`; `Gate.Release(reason: string)`; `Gate.IsHeld() -> boolean`. When `timeoutMs` runs out, the gate releases itself and logs `gate timeout: <reason>`.

- [ ] **Step 1: Failing tests** (the guest, a bout, saves blocked; `setUp`/`tearDown` with `snapshot()`/`assert_saves_unchanged` as in task 4, through the shared base class `tests/harness.py: BoutTestCase`): `test_hold_freezes_state_machine`: when `GA_MainGameState_SelectGlassBartender_C` is created, call `Gate.Hold("t", 60000)`; 5 s later `State() == "SelectGlassBartender"`; after `Gate.Release("t")`, within 5 s `State() != "SelectGlassBartender"`. `test_hold_times_out`: `Gate.Hold("t", 2000)`, 3 s later `Gate.IsHeld() == false`. `test_media_resumes_after_release`: the goddess's video play time (`ABCS_Drinker_Bartender.MediaPlayerHandlers`) stands still during the hold and runs again after it.
- [ ] **Step 2: Run** `python -m unittest tests.test_gate -v` → FAIL.
- [ ] **Step 3: Implement `gate.lua`.** Compare the candidates `UGameplayStatics::SetGamePaused` and `SetGlobalTimeDilation` (a very small value). The criteria: the UE4SS loop keeps running, ability tasks (`WaitDelay`, timelines) and videos stop, and after the release everything goes on as before. The chosen one goes into `gate.lua`, the comparison into the findings.
- [ ] **Step 4: Run** → PASS.
- [ ] **Step 5: Commit:** `git commit -m "spike: gate that holds the match state machine"`

### Task 6: Random points and forcing the result (spike 2)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/force.lua`, `tests/test_force.py`, `docs/findings/random-points.md`

**Interfaces:**
- Consumes: `Gate`, `Actions`, `Saves`, `Challenge`.
- Produces (Lua): `Force.Capture() -> table`, `{deck = {DrinkID...}, board = {DrinkID of slot 1, 2, 3}, famSkill = <id|nil>, suggest = <bool|nil>, coin = <bool|nil>}` for the current turn; `Force.SetDeckOrder(ids: integer[]) -> boolean`; `Force.SetBoard(ids: integer[]) -> boolean` (the result after the shuffle, by slot); `Force.SetFamSkill(id: integer) -> boolean`; `Force.SetSuggest(on: boolean) -> boolean`; `Force.SetCoin(won: boolean) -> boolean`.

- [ ] **Step 1: Inventory.** By tracing on the game thread (only `/Script/Bacchus.*`, a window per turn, ≤ 3 records per function, hooks removed afterwards) over 3 bouts in the guest, collect every place where chance enters. In `random-points.md`, a table: the point, the function or property, when it is called, how to force the result, whether it is checked. The starting list is section 7.3 of the spec.
- [ ] **Step 2: Failing tests** (inheriting `BoutTestCase`): `test_board_matches_forced_ids`: before `ShuffleDrinksOnBoard`, `SetBoard({a, b, c})` (IDs from the current deck); after the shuffle `Capture().board == {a, b, c}`; `test_deck_order_forced`: `SetDeckOrder(ids)` before `PlayDrinkToBoard`, and the drinks drawn come in that order; `test_fam_skill_forced`: `SetFamSkill(id)` before `SuggestChangeRules`, and exactly rule `id` is offered; `test_suggest_forced`: `SetSuggest(false)` means no rule is offered; `test_coin_forced`: `SetCoin(true)` gives `bWonCoinFlip == true`.
- [ ] **Step 3: Run** `python -m unittest tests.test_force -v` → FAIL.
- [ ] **Step 4: Implement `force.lua`** from the table of step 1 (with `Gate` if the result has to be forced before the game uses it).
- [ ] **Step 5: Run** → PASS. For points that could not be forced, an entry in `random-points.md` with the reason and a proposal (aligning with a snapshot after the turn, spec 7.4).
- [ ] **Step 6: Commit:** `git commit -m "spike: capture and force random outcomes"`

### Task 7: A visually correct swap of the goddess's glass (spike 6)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/goddess.lua`, `tests/test_goddess_glass.py`
- Modify: `mods/DGRVersus/Scripts/main.lua` (the prototype uses `goddess.lua`)

**Interfaces:**
- Consumes: `Actions`, `Saves`, `Challenge`.
- Produces (Lua): `Goddess.Install()`; `Goddess.QueueGlass(slot: integer)`; `Goddess.LastResult() -> string` (`"override" | "agree" | "taken" | "ai"`).

- [ ] **Step 1: Find out what `BP_Glass_C:Select/Deselect` do.** Check whether `aiGlass:Deselect()` from Lua calls the BP override (a counter hook on `/Game/Bacchus/Gameplay/Prop/Glass/BP_Glass.BP_Glass_C:Deselect`); call the BP function explicitly if needed. If the behaviour is unclear, open the `BP_Glass` bytecode in FModel with the usmap from `dumps/` (the user or computer use). The result goes into the findings.
- [ ] **Step 2: Failing test** (inheriting `BoutTestCase`): `test_swap_leaves_only_goddess_glass_selected`: `QueueGlass(s)` with a slot other than the AI's pick (the AI's pick is known from `LastResult()`; repeat turns until `"override"`); at once and 300 ms later the AI's glass has `IsSelected == false` and no valid `SelectedBy`, and the picked one has `IsSelected == true` with the bartender as `SelectedBy`.
- [ ] **Step 3: Run** `python -m unittest tests.test_goddess_glass -v` → FAIL (this is the current bug).
- [ ] **Step 4: Implement `goddess.lua`** with a correct reset of the visual state; the `DGRVersus` prototype moves to it.
- [ ] **Step 5: Run** → PASS.
- [ ] **Step 6: Commit:** `git commit -m "spike: visually correct goddess glass override"`

### Task 8: DGRNet, building the UE4SS C++ mod (spike 5, part 1)

**Files:**
- Create: `native/DGRNet/` (a project from the RE-UE4SS C++ mod template at commit `69732ea2`), `native/DGRNet/src/dllmain.cpp`, `tools/build_dgrnet.ps1`, `tests/test_dgrnet_load.py`
- Modify: `tools/deploy_mods.ps1` (puts `ue4ss/Mods/DGRNet/dlls/main.dll` in place and enables the mod)

**Interfaces:**
- Produces (Lua, registered by the C++ mod in every Lua state): `DGRNet.Version() -> string` (`"0.1.0"`), `DGRNet.UE4SSCommit() -> string` (`"69732ea2"`).

- [ ] **Step 1: Get the sources** (downloads with the user's permission): `git clone --recurse-submodules https://github.com/UE4SS-RE/RE-UE4SS native/third_party/RE-UE4SS`, `git -C native/third_party/RE-UE4SS checkout 69732ea2 && git submodule update --init --recursive`. Check: the `UEPseudo` submodule is downloaded (access through a GitHub account linked to Epic). The build tools needed (xmake or CMake) follow this commit's docs; installing more of them needs permission.
- [ ] **Step 2: Build UE4SS `Game__Shipping__Win64`** with `tools/build_dgrnet.ps1` (the environment comes from `vcvars64.bat` of Build Tools 2026). Replace the installed `UE4SS.dll` with our build (the original goes to `tools/_backup/`) so the mod's and UE4SS's ABI match. Check: both copies start, `UE4SS.log` has no errors, the task 1 tests pass.
- [ ] **Step 3: Failing test** `test_dgrnet_version`: in both copies `value("DGRNet.Version()") == "0.1.0"` and `value("DGRNet.UE4SSCommit()") == "69732ea2"`.
- [ ] **Step 4: Run** `python -m unittest tests.test_dgrnet_load -v` → FAIL.
- [ ] **Step 5: Implement `dllmain.cpp`**: a minimal C++ mod that registers the `DGRNet` table in `on_lua_start`.
- [ ] **Step 6: Build, install, run** the test → PASS.
- [ ] **Step 7: Commit:** `git add native/DGRNet tools/build_dgrnet.ps1 tools/deploy_mods.ps1 tests/test_dgrnet_load.py && git commit -m "spike: DGRNet C++ mod builds and loads"`

### Task 9: DGRNet, a lobby and P2P between accounts (spike 0 Steam part and spike 5, part 2)

**Files:**
- Create: `native/DGRNet/src/steam_net.h`, `native/DGRNet/src/steam_net.cpp`, `tests/test_p2p.py`
- Modify: `native/DGRNet/src/dllmain.cpp`

**Interfaces:**
- Consumes: `DGRNet` from task 8; the Steamworks v164 headers from the UE 5.8 sources (`Engine/Source/ThirdParty/Steamworks/Steamv164`, a sparse checkout, access through Epic) or the user's SDK; the functions through `GetProcAddress` from the already loaded `steam_api64.dll` (Steam is initialized by the game).
- Produces (Lua): `DGRNet.MySteamId() -> string`; `DGRNet.HostLobby() -> boolean` (asynchronous; ready when `DGRNet.Lobby() -> string|nil` gives one); `DGRNet.FriendLobbies() -> table` (`{[steamId] = lobbyId}`, friends in this game who have a lobby); `DGRNet.JoinLobby(lobbyId: string) -> boolean`; `DGRNet.Peer() -> string|nil`; `DGRNet.Send(payload: string) -> boolean` (reliable, channel 0); `DGRNet.Poll() -> table` (an array of strings; drains the queue; called only from Lua on the game thread). The C++ receiving side puts messages into a queue under a mutex and never touches Lua.

- [ ] **Step 1: Precondition:** account 1 and account 2 are Steam friends (check with the user).
- [ ] **Step 2: Failing tests** (both copies at the title screen): `test_host_and_join`: `host.lua("DGRNet.HostLobby()")`; within 20 s the guest's `FriendLobbies()` contains the host's Steam ID; `JoinLobby`, then within 20 s both have `Peer()` = the other's Steam ID; `test_ping_pong`: 20 times, the host does `Send("ping:<n>")`, the guest receives exactly that through `Poll()` within 5 s and answers `pong:<n>`; the order and count are kept; `test_poll_is_empty_without_traffic`: with nothing sent, `Poll()` returns an empty table on both.
- [ ] **Step 3: Run** `python -m unittest tests.test_p2p -v` → FAIL.
- [ ] **Step 4: Implement `steam_net.cpp`** (the lobby through `ISteamMatchmaking`, the results of async calls by polling `ISteamUtils::IsAPICallCompleted/GetAPICallResult`, messages through `ISteamNetworkingMessages` with the session accepted by sending back) and its Lua binding.
- [ ] **Step 5: Build, install, run** → PASS. If Steam P2P between two accounts on one PC does not work, write the symptoms in the findings and run `test_p2p` once on a second PC (spec 7.9).
- [ ] **Step 6: Commit:** `git commit -m "spike: Steam lobby and P2P messages between two accounts"`

### Task 10: Phase 0 results and the plan for phases 1 to 3

**Files:**
- Modify: `docs/findings/phase0.md`, `docs/specs/2026-12-12-dgr-versus-design.md` (section 9, the result of each spike)
- Create: `docs/superpowers/plans/<date>-dgr-versus-phase1.md`

- [ ] **Step 1:** For each spike write a verdict (works / how / limits) and what changes in the design; show the spec changes to the user.
- [ ] **Step 2:** Run every test of the phase: `python -m unittest discover -s tests -v` → PASS (tests that need a bout run in the guest).
- [ ] **Step 3:** Write the next phase's plan (the mirrored match: protocol, host and guest, checks and alignment; then lives and bouts, the interface, the Nexus release) with the superpowers:writing-plans skill.
- [ ] **Step 4: Commit:** `git commit -m "phase0: findings and next plan"`
