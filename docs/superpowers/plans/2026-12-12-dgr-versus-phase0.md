# DGR Versus — Фаза 0: стенд и спайки. План реализации

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Собрать стенд из двух копий игры на одном ПК и снять главные риски дизайна (раздел 9 спеки), получив проверенные кирпичи для следующих фаз: адресный мост, страховку сохранений, запуск бесконечного режима, программные действия, шлюз, навязывание случайности, корректную подмену стакана и сетевой C++-мод со Steam P2P.

**Architecture:** Две копии игры (обычная — аккаунт `<host>`; вторая — в Sandboxie Plus, аккаунт №2) управляются через мод-мост `DGRBridge`: каждая слушает свою папку `bridge/<instance>/`. Тесты — Python `unittest`, они шлют Lua-код в нужную копию и проверяют ответ. Игровые кирпичи — Lua-модули `mods/DGRVersus/Scripts/versus/*.lua` без побочных эффектов при загрузке (тесты подгружают их через `dofile`). Сетевой слой — C++-мод UE4SS `DGRNet`. Фаза 0 не собирает PvP целиком — это фазы 1–3, их план пишется по итогам этой фазы (задача 10).

**Tech Stack:** UE4SS v4.0.0-40-g69732ea2 (Lua 5.4), Python 3.14 (только stdlib: `unittest`, `hashlib`, `json`), RE-UE4SS C++ @ `69732ea2`, Visual Studio Build Tools 2026, Steamworks flat API v164 (`steam_api64.dll` игры), Sandboxie Plus 1.19.1.

**Spec:** `docs/specs/2026-12-12-dgr-versus-design.md`

## Global Constraints

- Игра 1.0.1.3088, Steam buildid 27263398, UE 5.8.4. UE4SS v4.0.0-40-g69732ea2; C++ собирается из коммита `69732ea2`.
- Lua — только в игровом потоке: `LoopInGameThreadWithDelay`, `ExecuteInGameThreadWithDelay`, `RegisterKeyBind`. Запрещены `LoopAsync`, `ExecuteAsync`, `ExecuteWithDelay`, `RegisterKeyBindAsync`. C++ передаёт данные в Lua только через очередь, которую Lua забирает в игровом потоке.
- Хуки Blueprint-функций срабатывают после тела функции; менять BP-аргументы в хуке бесполезно.
- Всё адресуется стабильными ID (`DrinkID`, ID навыков/карт, номер слота стакана 1/2/3 слева направо со стороны игрока), не названиями.
- Сохранения: хост — `C:\Users\<user>\AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\` (`GameData.sav`, `SystemData.sav`); песочница — `C:\Sandbox\<user>\DefaultBox\user\current\AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\` (+ `ChallengeData.sav`). Steam Cloud выгружает их — испорченный файл уйдёт в облако.
- Любой опыт, который может довести бой до конца, идёт **в копии из песочницы** (аккаунт №2), начинается с резервной копии и заканчивается проверкой, что хеши сохранений не изменились. На копии хоста — только при уже доказанной блокировке сохранений.
- Исходники модов — в `mods/`, установка — `tools/deploy_mods.ps1` (горячая перезагрузка включена). Lua-модули PvP возвращают таблицу и ничего не регистрируют при загрузке; хуки ставит явный `Install()`.

## Review Focus

1. Команда, адресованная одной копии, выполняется другой (общий мост) → тест `test_globals_are_isolated` в задаче 1.
2. Опыт тихо меняет настоящее сохранение (кампания/бесконечный режим) → `assert_saves_unchanged` из задачи 2 в каждом тесте, где идёт бой (задачи 3–7).
3. Шлюз так и не отпускается (данные не пришли) → игра зависает навсегда → `test_hold_times_out` в задаче 5.
4. В моды возвращаются фоновые Lua-API, уже ронявшие игру → `test_no_async_lua_apis` в задаче 1.
5. Имя профиля Steam с пробелами/кириллицей ломает путь папки моста → `test_instance_dir_is_ascii` в задаче 1.

---

### Task 1: Адресный мост для двух копий

**Files:**
- Modify: `mods/DGRBridge/Scripts/main.lua`
- Modify: `tools/bridge.py`
- Create: `tests/harness.py`, `tests/bench.json`, `tests/test_bench.py`, `tests/test_lua_rules.py`, `.gitignore`

**Interfaces:**
- Produces (Lua, глобально в состоянии моста): `DGR_InstanceDir(persona: string) -> string` — `[A-Za-z0-9_-]` (прочие символы → `_`) + `-` + FNV-1a-32 от UTF-8 байтов имени, 8 hex. Мост привязывается, когда `FindFirstOf("PlayerState")` валиден; папка `bridge/<DGR_InstanceDir(persona)>/` с `in.lua`, `out.txt` и `alive.json` (`{"persona": "<как есть>", "dir": "<папка>", "t": <os.time()>}`, обновляется раз в 2 с).
- Produces (Python `tools/bridge.py`): `send(code: str, instance: str, timeout: float = 15.0) -> str` (instance — имя профиля как есть); `instances(max_age_s: float = 10.0) -> dict[str, pathlib.Path]`. CLI: `python tools/bridge.py --list`, `python tools/bridge.py --to <persona> "<lua>"`, `-f file.lua`.
- Produces (`tests/harness.py`): `class Game(persona: str)` с `lua(code: str, timeout: float = 15.0) -> str` и `value(expr: str) -> str` (обёртка `out(tostring(<expr>))`, возвращает строку без хвоста `--done--`); `bench() -> tuple[Game, Game]` — (хост, гость) по `tests/bench.json` = `{"host": "<host>", "guest": "<имя профиля аккаунта №2>"}`.

- [ ] **Step 1: Открыть песочнице прямой доступ к папке проекта.** Выполнить `"C:\Program Files\Sandboxie-Plus\SbieIni.exe" set DefaultBox OpenFilePath "C:\Users\<user>\Documents\multi_fix"` и `"C:\Program Files\Sandboxie-Plus\Start.exe" /reload`. Если отказано в доступе — попросить пользователя добавить путь в настройках `DefaultBox` (Доступ к ресурсам → Файлы → Открытый доступ) и перезапустить копию в песочнице. Проверка: после перезапуска в `C:\Sandbox\<user>\DefaultBox\drive\C\Users\<user>\Documents\multi_fix\` не появляется новых файлов, а файлы копии из песочницы видны по обычному пути.
- [ ] **Step 2: Написать падающие тесты** в `tests/test_bench.py`:
  - `test_both_instances_alive`: `set(bridge.instances()) >= {bench_host, bench_guest}`.
  - `test_each_instance_reports_own_persona`: `host.value('FindFirstOf("PlayerState"):GetPlayerName():ToString()') == "<host>"`, у гостя — его имя из `bench.json`.
  - `test_globals_are_isolated`: `host.lua('DGR_T = "h"')`, `guest.lua('DGR_T = "g"')`, затем `host.value("DGR_T") == "h"` и `guest.value("DGR_T") == "g"`.
  - `test_instance_dir_is_ascii`: `re.fullmatch(r"[A-Za-z0-9_-]+-[0-9a-f]{8}", host.value('DGR_InstanceDir("Сере на")'))` и `host.value('DGR_InstanceDir("Сере на")') != host.value('DGR_InstanceDir("Сере_на")')`.
  И в `tests/test_lua_rules.py`: `test_no_async_lua_apis` — по всем `mods/**/*.lua`, без строк-комментариев (`^\s*--`), нет совпадений `\b(LoopAsync|ExecuteAsync|ExecuteWithDelay|RegisterKeyBindAsync)\s*\(`.
- [ ] **Step 3: Запустить** `python -m unittest tests.test_bench tests.test_lua_rules -v` (обе копии запущены). Ожидается: `test_bench` падает (нет `instances`/`alive.json`), `test_no_async_lua_apis` проходит.
- [ ] **Step 4: Реализовать привязку моста к копии** в `mods/DGRBridge/Scripts/main.lua` по Interfaces; опрос и `alive.json` — в одном `LoopInGameThreadWithDelay(250, …)`.
- [ ] **Step 5: Реализовать `send/instances`, CLI и `tests/harness.py`.** `send` ищет папку через `instances()`; при отсутствии копии — `TimeoutError` с именем копии.
- [ ] **Step 6: Установить и заполнить стенд:** `powershell -File tools/deploy_mods.ps1`; `python tools/bridge.py --list` → вписать имя гостя в `tests/bench.json`.
- [ ] **Step 7: Запустить** тесты из шага 3. Ожидается: все PASS.
- [ ] **Step 8: Commit** — `.gitignore` исключает `backups/ bridge/ logs/ dumps/ tools/UE4SS/ tools/FModel/ tools/_downloads/ tools/_backup/ native/third_party/ native/**/build/`. `git add mods/DGRBridge tools/bridge.py tests .gitignore && git commit -m "bench: per-instance bridge for two game copies"`

### Task 2: Страховка сохранений

**Files:**
- Create: `tools/saves.py`, `tests/test_saves.py`

**Interfaces:**
- Produces: `SAVE_DIRS: dict[str, pathlib.Path]` (`"host"`, `"sandbox"` — пути из Global Constraints); `snapshot() -> dict[str, str]` (ключ `"<host|sandbox>/<файл>"` → sha256); `backup(label: str) -> pathlib.Path` (копия в `backups/<YYYYmmdd-HHMMSS>-<label>/<host|sandbox>/`); `restore(backup_dir: pathlib.Path) -> None` — отказывается (`RuntimeError`), если запущен процесс `PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping`; `assert_saves_unchanged(before: dict[str, str]) -> None` (`AssertionError` со списком изменённых/новых/удалённых файлов). CLI: `python tools/saves.py backup <label> | snapshot | restore <dir>`.

- [ ] **Step 1: Падающие тесты:** `test_snapshot_covers_known_files` — в `snapshot()` есть `host/GameData.sav`, `host/SystemData.sav`, `sandbox/ChallengeData.sav`; `test_backup_roundtrip` — хеши файлов в папке `backup("t")` совпадают со `snapshot()`; `test_restore_refuses_while_game_running` — при запущенной игре `restore(...)` бросает `RuntimeError`; `test_assert_detects_new_file` — создать временный файл в папке песочницы, `assert_saves_unchanged(before)` бросает `AssertionError` с его именем (файл удалить в `finally`).
- [ ] **Step 2: Запустить** `python -m unittest tests.test_saves -v` → FAIL (нет модуля).
- [ ] **Step 3: Реализовать `tools/saves.py`** по Interfaces (`shutil.copy2`, `hashlib.sha256`, проверка процесса через `tasklist /FI`).
- [ ] **Step 4: Запустить** тесты → PASS.
- [ ] **Step 5: Сделать первую резервную копию:** `python tools/saves.py backup phase0-start`; путь записать в `docs/findings/phase0.md` (создать файл с заголовками разделов задач 3–9).
- [ ] **Step 6: Commit** — `git add tools/saves.py tests/test_saves.py docs/findings/phase0.md && git commit -m "bench: save snapshot/backup safety net"`

### Task 3: Бесконечный режим из мода и блокировка сохранений (спайк 4)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/saves.lua`, `mods/DGRVersus/Scripts/versus/challenge.lua`, `tools/watch_saves.py`, `tests/test_challenge.py`
- Modify: `docs/findings/phase0.md` (раздел «Сохранения и бесконечный режим»)

**Interfaces:**
- Consumes: `harness.bench()`, `saves.snapshot()/assert_saves_unchanged()`.
- Produces (Lua): `Saves.Install()`, `Saves.Block(on: boolean)`, `Saves.IsBlocked() -> boolean`, `Saves.Intercepted() -> integer` (сколько попыток записи заблокировано); `Challenge.StartNew() -> boolean` (с титульного экрана, даже при `IsChallengeUnlocked() == false`), `Challenge.InMode() -> boolean`, `Challenge.ToTitle() -> boolean`.

- [ ] **Step 1: Найти все пути записи.** `tools/watch_saves.py` печатает время и имя каждого изменения в обеих папках сохранений (опрос раз в 200 мс). В копии-госте при ручном бое пользователя (или через задачу 4 позже) — хуки-счётчики на `/Script/Bacchus.BCS_PlayerProgressSubsystem:AsyncSaveData`, `/Script/Engine.GameplayStatics:SaveGameToSlot`, `/Script/Engine.GameplayStatics:AsyncSaveGameToSlot`. Записать в findings: какая запись файла сопровождается каким хуком. Если файл меняется без единого сработавшего хука — блокировка делается на уровне файлов (атрибут «только чтение» на файлы слота на время PvP + проверка, что игра не падает и не теряет данные) либо C++-перехватом в `DGRNet` (задача 8); выбор записать.
- [ ] **Step 2: Падающие тесты** (предусловие: гость на титульном экране): `test_blocked_challenge_start_leaves_saves_untouched` — `before = snapshot()`; в госте `Saves.Install(); Saves.Block(true); Challenge.StartNew()`; ждать `Challenge.InMode() == true` (≤ 30 с), выждать 30 с, `Challenge.ToTitle()`; `assert_saves_unchanged(before)`. `test_challenge_starts_when_locked` — в госте (сохранения заблокированы) убрать в памяти концовку №10 из `SaveData.AchievedEndingIDs` у `UBCS_PlayerProgressSubsystem`, проверить `IsChallengeUnlocked() == false`, затем `Challenge.StartNew()` всё равно переводит в режим (`InMode() == true`); в `finally` вернуть концовку в массив и `Challenge.ToTitle()`; `assert_saves_unchanged(before)`.
- [ ] **Step 3: Запустить** `python -m unittest tests.test_challenge -v` → FAIL.
- [ ] **Step 4: Реализовать `saves.lua` и `challenge.lua`** способом, выбранным в шаге 1; старт — через `UBCS_PlayerProgressSubsystem::PrepareChallengeNewGameFromTitle` / `StartChallengeFromTitle` (последовательность уточнить трассировкой нажатия кнопки бесконечного режима в меню).
- [ ] **Step 5: Запустить** → PASS. Дописать findings (как стартует, что пишет, чем блокируется).
- [ ] **Step 6: Commit** — `git commit -m "spike: start challenge from mod with saves blocked"`

### Task 4: Программные действия человека (спайк 3)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/actions.lua`, `tests/test_actions.py`
- Modify: `docs/findings/phase0.md` (раздел «Действия человека»)

**Interfaces:**
- Consumes: `Saves`, `Challenge` (задача 3).
- Produces (Lua): `Actions.State() -> string` (короткое имя активного `GA_MainGameState_*`, например `"SelectGlassPlayer"`, или `"none"`); `Actions.ChooseDeck(index: integer) -> boolean`; `Actions.SkipTrick() -> boolean`; `Actions.PlayTrick(skillItemId: integer) -> boolean`; `Actions.SelectGlass(slot: integer) -> boolean`; `Actions.RuleAccept() -> boolean`; `Actions.RuleChange() -> boolean`; `Actions.ChooseReward(index: integer) -> boolean`; `Actions.AutoBout(maxTurns: integer) -> string` — играет бой простейшей политикой (первая колода, без трюков, стакан слота 1 или первый свободный, принять правило, первая награда), возвращает `"bust_player" | "bust_bartender" | "bust_both" | "timeout"`.

- [ ] **Step 1: Найти, как игра принимает каждое действие.** Для каждого состояния с вводом (`PlayDrinkToBoard`, `SelectTrickCard`, `SelectGlassPlayer`, `SuggestChangeRules`, `ChoiseSkillItem`) — трассировкой в игровом потоке (окно по созданию состояния, ≤ 3 записи на функцию, хуки снимаются после) записать цепочку вызовов при ручном вводе; найти функцию, вызов которой из Lua даёт тот же переход (кандидаты: `ABCS_Glass::Select(Player)`, `OnGlassSelected` состояния, `GA_MainGameState_SuggestChangeRules_C:Accept/Change`, обработчики виджетов). Записать в findings.
- [ ] **Step 2: Падающие тесты** (гость в бесконечном режиме, сохранения заблокированы). Ввести в `tests/harness.py` базовый класс `BoutTestCase(unittest.TestCase)`: `setUp` — `self.before = saves.snapshot()`, гость в бесконечном режиме с `Saves.Block(true)` (через `Challenge.StartNew()`, если не в режиме); `tearDown` — `saves.assert_saves_unchanged(self.before)`. Тесты задач 4–7 наследуют его. `test_select_glass_advances_state` — дождаться `State() == "SelectGlassPlayer"`, `SelectGlass(1)`; за ≤ 5 с `State()` ∈ {`SelectGlassBartender`, `SelectedGlassBoth`, `Cheer`} и стакан слота 1 выбран игроком; `test_rule_accept_advances_state` — в `SuggestChangeRules` (если правило предложено) `RuleAccept()` переводит в `PlayDrinkToBoard` ≤ 10 с; `test_full_bout_runs_unattended` — `AutoBout(40)` возвращает `bust_*` за ≤ 15 мин.
- [ ] **Step 3: Запустить** `python -m unittest tests.test_actions -v` → FAIL.
- [ ] **Step 4: Реализовать `actions.lua`** по найденным в шаге 1 функциям.
- [ ] **Step 5: Запустить** → PASS. Findings: для каждого действия — функция, побочные эффекты, ограничения.
- [ ] **Step 6: Commit** — `git commit -m "spike: drive human actions programmatically"`

### Task 5: Шлюз (спайк 1)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/gate.lua`, `tests/test_gate.py`
- Modify: `docs/findings/phase0.md` (раздел «Шлюз»)

**Interfaces:**
- Consumes: `Actions.State()`, `Actions.AutoBout` (для доведения до нужного состояния).
- Produces (Lua): `Gate.Hold(reason: string, timeoutMs: integer)`; `Gate.Release(reason: string)`; `Gate.IsHeld() -> boolean`. По истечении `timeoutMs` шлюз отпускается сам и пишет в лог `gate timeout: <reason>`.

- [ ] **Step 1: Падающие тесты** (гость, бой, сохранения заблокированы; `setUp`/`tearDown` со `snapshot()`/`assert_saves_unchanged` — как в задаче 4, общий базовый класс `tests/harness.py: BoutTestCase`): `test_hold_freezes_state_machine` — при создании `GA_MainGameState_SelectGlassBartender_C` вызвать `Gate.Hold("t", 60000)`; через 5 с `State() == "SelectGlassBartender"`; после `Gate.Release("t")` за ≤ 5 с `State() != "SelectGlassBartender"`. `test_hold_times_out` — `Gate.Hold("t", 2000)`, через 3 с `Gate.IsHeld() == false`. `test_media_resumes_after_release` — во время удержания и после него время воспроизведения видео богини (`ABCS_Drinker_Bartender.MediaPlayerHandlers`) соответственно стоит и снова идёт.
- [ ] **Step 2: Запустить** `python -m unittest tests.test_gate -v` → FAIL.
- [ ] **Step 3: Реализовать `gate.lua`.** Сравнить кандидатов: `UGameplayStatics::SetGamePaused` и `SetGlobalTimeDilation` (очень малое значение); критерии — цикл UE4SS продолжает работать, задачи способностей (`WaitDelay`, таймлайны) и видео стоят, после отпускания всё идёт как раньше. Выбранный — в `gate.lua`, сравнение — в findings.
- [ ] **Step 4: Запустить** → PASS.
- [ ] **Step 5: Commit** — `git commit -m "spike: gate that holds the match state machine"`

### Task 6: Точки случайности и навязывание результата (спайк 2)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/force.lua`, `tests/test_force.py`, `docs/findings/random-points.md`

**Interfaces:**
- Consumes: `Gate`, `Actions`, `Saves`, `Challenge`.
- Produces (Lua): `Force.Capture() -> table` — `{deck = {DrinkID…}, board = {DrinkID слота 1, 2, 3}, famSkill = <id|nil>, suggest = <bool|nil>, coin = <bool|nil>}` для текущего хода; `Force.SetDeckOrder(ids: integer[]) -> boolean`; `Force.SetBoard(ids: integer[]) -> boolean` (итог после перемешивания, по слотам); `Force.SetFamSkill(id: integer) -> boolean`; `Force.SetSuggest(on: boolean) -> boolean`; `Force.SetCoin(won: boolean) -> boolean`.

- [ ] **Step 1: Инвентаризация.** Трассировкой в игровом потоке (только `/Script/Bacchus.*`, окно по ходу, ≤ 3 записи на функцию, хуки снимаются после) на 3 боях в госте собрать все места, где входит случайность. В `random-points.md` — таблица: точка, функция/свойство, когда вызывается, как навязать результат, проверено ли. Стартовый список — раздел 7.3 спеки.
- [ ] **Step 2: Падающие тесты** (наследуют `BoutTestCase`): `test_board_matches_forced_ids` — перед `ShuffleDrinksOnBoard` `SetBoard({a, b, c})` (ID из текущей колоды); после перемешивания `Capture().board == {a, b, c}`; `test_deck_order_forced` — `SetDeckOrder(ids)` перед `PlayDrinkToBoard`, вытянутые напитки идут в этом порядке; `test_fam_skill_forced` — `SetFamSkill(id)` перед `SuggestChangeRules`, предложено именно правило `id`; `test_suggest_forced` — `SetSuggest(false)` → правило не предложено; `test_coin_forced` — `SetCoin(true)` → `bWonCoinFlip == true`.
- [ ] **Step 3: Запустить** `python -m unittest tests.test_force -v` → FAIL.
- [ ] **Step 4: Реализовать `force.lua`** по таблице из шага 1 (с `Gate`, если результат нужно навязать до того, как игра его использует).
- [ ] **Step 5: Запустить** → PASS. Для точек, которые навязать не удалось, — запись в `random-points.md` с причиной и предложением (выравнивание снимком после хода, спека 7.4).
- [ ] **Step 6: Commit** — `git commit -m "spike: capture and force random outcomes"`

### Task 7: Визуально корректная подмена стакана богини (спайк 6)

**Files:**
- Create: `mods/DGRVersus/Scripts/versus/goddess.lua`, `tests/test_goddess_glass.py`
- Modify: `mods/DGRVersus/Scripts/main.lua` (прототип использует `goddess.lua`)

**Interfaces:**
- Consumes: `Actions`, `Saves`, `Challenge`.
- Produces (Lua): `Goddess.Install()`; `Goddess.QueueGlass(slot: integer)`; `Goddess.LastResult() -> string` (`"override" | "agree" | "taken" | "ai"`).

- [ ] **Step 1: Выяснить, что делают `BP_Glass_C:Select/Deselect`.** Проверить, вызывает ли `aiGlass:Deselect()` из Lua BP-переопределение (счётчик-хук на `/Game/Bacchus/Gameplay/Prop/Glass/BP_Glass.BP_Glass_C:Deselect`); при необходимости вызвать BP-функцию явно. Если поведение неясно — открыть байткод `BP_Glass` в FModel с usmap из `dumps/` (пользователь или computer-use). Итог — в findings.
- [ ] **Step 2: Падающий тест** (наследует `BoutTestCase`): `test_swap_leaves_only_goddess_glass_selected` — `QueueGlass(s)` со слотом, отличным от выбора ИИ (ИИ определить по `LastResult()`; повторять ходы до `"override"`); сразу и через 300 мс: у стакана ИИ `IsSelected == false` и `SelectedBy` невалиден, у выбранного `IsSelected == true` и `SelectedBy` — бармен.
- [ ] **Step 3: Запустить** `python -m unittest tests.test_goddess_glass -v` → FAIL (это текущий баг).
- [ ] **Step 4: Реализовать `goddess.lua`** с корректным сбросом визуального состояния; прототип `DGRVersus` переводится на него.
- [ ] **Step 5: Запустить** → PASS.
- [ ] **Step 6: Commit** — `git commit -m "spike: visually correct goddess glass override"`

### Task 8: DGRNet — сборка C++-мода UE4SS (спайк 5, часть 1)

**Files:**
- Create: `native/DGRNet/` (проект по шаблону C++-мода RE-UE4SS на коммите `69732ea2`), `native/DGRNet/src/dllmain.cpp`, `tools/build_dgrnet.ps1`, `tests/test_dgrnet_load.py`
- Modify: `tools/deploy_mods.ps1` (кладёт `ue4ss/Mods/DGRNet/dlls/main.dll` и включает мод)

**Interfaces:**
- Produces (Lua, регистрируется C++-модом во всех Lua-состояниях): `DGRNet.Version() -> string` (`"0.1.0"`), `DGRNet.UE4SSCommit() -> string` (`"69732ea2"`).

- [ ] **Step 1: Получить исходники** (загрузка — с разрешения пользователя): `git clone --recurse-submodules https://github.com/UE4SS-RE/RE-UE4SS native/third_party/RE-UE4SS`, `git -C native/third_party/RE-UE4SS checkout 69732ea2 && git submodule update --init --recursive`. Проверка: подмодуль `UEPseudo` скачан (доступ через привязку GitHub к Epic). Требуемые инструменты сборки (xmake/CMake) — по документации этого коммита; доустановка — с разрешения.
- [ ] **Step 2: Собрать UE4SS `Game__Shipping__Win64`** скриптом `tools/build_dgrnet.ps1` (окружение — `vcvars64.bat` из Build Tools 2026). Заменить установленный `UE4SS.dll` своей сборкой (оригинал — в `tools/_backup/`), чтобы ABI мода и UE4SS совпадали. Проверка: обе копии стартуют, в `UE4SS.log` нет ошибок, тесты задачи 1 проходят.
- [ ] **Step 3: Падающий тест** `test_dgrnet_version`: в обеих копиях `value("DGRNet.Version()") == "0.1.0"` и `value("DGRNet.UE4SSCommit()") == "69732ea2"`.
- [ ] **Step 4: Запустить** `python -m unittest tests.test_dgrnet_load -v` → FAIL.
- [ ] **Step 5: Реализовать `dllmain.cpp`** — минимальный C++-мод, регистрирующий таблицу `DGRNet` в `on_lua_start`.
- [ ] **Step 6: Собрать, установить, запустить** тест → PASS.
- [ ] **Step 7: Commit** — `git add native/DGRNet tools/build_dgrnet.ps1 tools/deploy_mods.ps1 tests/test_dgrnet_load.py && git commit -m "spike: DGRNet C++ mod builds and loads"`

### Task 9: DGRNet — лобби и P2P между аккаунтами (спайк 0-Steam и 5, часть 2)

**Files:**
- Create: `native/DGRNet/src/steam_net.h`, `native/DGRNet/src/steam_net.cpp`, `tests/test_p2p.py`
- Modify: `native/DGRNet/src/dllmain.cpp`

**Interfaces:**
- Consumes: `DGRNet` из задачи 8; заголовки Steamworks v164 — из исходников UE 5.8 (`Engine/Source/ThirdParty/Steamworks/Steamv164`, разреженная выгрузка, доступ через Epic) или SDK пользователя; функции — через `GetProcAddress` из уже загруженного `steam_api64.dll` (Steam инициализирован игрой).
- Produces (Lua): `DGRNet.MySteamId() -> string`; `DGRNet.HostLobby() -> boolean` (асинхронно; готовность — `DGRNet.Lobby() -> string|nil`); `DGRNet.FriendLobbies() -> table` (`{[steamId] = lobbyId}` — друзья в этой игре с лобби); `DGRNet.JoinLobby(lobbyId: string) -> boolean`; `DGRNet.Peer() -> string|nil`; `DGRNet.Send(payload: string) -> boolean` (надёжно, канал 0); `DGRNet.Poll() -> table` (массив строк, забирает очередь; вызывается только из Lua в игровом потоке). Приём в C++ складывает сообщения в очередь под мьютексом и никогда не трогает Lua.

- [ ] **Step 1: Предусловие** — аккаунты `<host>` и №2 в друзьях Steam (проверить у пользователя).
- [ ] **Step 2: Падающие тесты** (обе копии на титульном экране): `test_host_and_join` — `host.lua("DGRNet.HostLobby()")`; за ≤ 20 с у гостя `FriendLobbies()` содержит Steam ID хоста; `JoinLobby` → за ≤ 20 с у обоих `Peer()` = Steam ID другого; `test_ping_pong` — 20 раз: хост `Send("ping:<n>")`, гость получает ровно его через `Poll()` за ≤ 5 с и отвечает `pong:<n>`; порядок и количество сохраняются; `test_poll_is_empty_without_traffic` — без отправки `Poll()` возвращает пустую таблицу у обоих.
- [ ] **Step 3: Запустить** `python -m unittest tests.test_p2p -v` → FAIL.
- [ ] **Step 4: Реализовать `steam_net.cpp`** (лобби — `ISteamMatchmaking`, результат асинхронных вызовов — опросом `ISteamUtils::IsAPICallCompleted/GetAPICallResult`, сообщения — `ISteamNetworkingMessages` с автопринятием сессии встречной отправкой) и привязку к Lua.
- [ ] **Step 5: Собрать, установить, запустить** → PASS. Если Steam P2P между двумя аккаунтами на одном ПК не работает — записать симптомы в findings и один раз прогнать `test_p2p` на втором ПК (спека 7.9).
- [ ] **Step 6: Commit** — `git commit -m "spike: Steam lobby and P2P messages between two accounts"`

### Task 10: Итоги фазы 0 и план фаз 1–3

**Files:**
- Modify: `docs/findings/phase0.md`, `docs/specs/2026-12-12-dgr-versus-design.md` (раздел 9 — итог каждого спайка)
- Create: `docs/superpowers/plans/<дата>-dgr-versus-phase1.md`

- [ ] **Step 1:** Для каждого спайка записать вердикт (работает / как / ограничения) и что меняется в дизайне; правки спеки показать пользователю.
- [ ] **Step 2:** Прогнать все тесты фазы: `python -m unittest discover -s tests -v` → PASS (тесты, которым нужен бой, — в госте).
- [ ] **Step 3:** Написать план следующей фазы (зеркальная партия: протокол, хост/гость, сверки и выравнивание; затем жизни и бои, интерфейс, релиз на Nexus) навыком superpowers:writing-plans.
- [ ] **Step 4: Commit** — `git commit -m "phase0: findings and next plan"`
