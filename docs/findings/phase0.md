# Фаза 0 — находки

План: `docs/superpowers/plans/2026-12-12-dgr-versus-phase0.md` · Спека: `docs/specs/2026-12-12-dgr-versus-design.md`

## Стенд (задачи 1–2)

- Обычная копия — профиль Steam `<host>`; копия в Sandboxie Plus (`DefaultBox`) — профиль `<guest>`. Мост адресует их по имени профиля (`bridge\<имя>-<fnv1a>.in.lua/.out.txt/.alive.json`).
- Песочнице открыт прямой доступ к папке проекта (`OpenFilePath`) — без прав администратора, через `SbieIni append` + `Start.exe /reload`; действует после перезапуска копии.
- Sandboxie переименовывает классы окон своих программ: `Sandbox:DefaultBox:UnrealWindow`.
- Сохранения: `AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\` (`GameData.sav` — кампания, `ChallengeData.sav` — бесконечный режим, `SystemData.sav`, `steam_autocloud.vdf`); у копии из песочницы — под `C:\Sandbox\<user>\DefaultBox\user\current\...`. У `<host>` бесконечного режима нет, у `<guest>` есть.
- Первая резервная копия обоих аккаунтов: `backups/20261212-014835-phase0-start` (вне git).

## Сохранения и бесконечный режим (задача 3)

- **Старт нового забега из мода работает:** BP-функция титульного экрана `WB_Title_C:StartChallengeNewGame` (то же, что кнопка бесконечного режима). Внутри — `BCS_PlayerProgressSubsystem:StartChallengeFromTitle` и `AsyncSaveData`; переход на стол ~4 с. Модуль `versus/challenge.lua`: `StartNew/InMode/InMainGame/AtTitle/ToTitle`.
- **Выход в меню:** `UGameplayStatics::OpenLevel(pc, "/Game/Bacchus/Maps/Boot")`; заставки повторно не играют. (Сама игра делает это Chobi-командой `ReturnToTitle` с флагом `SkipBootFlow`.)
- **Запись сохранений:** при старте забега меняется `ChallengeData.sav`, через перехват виден `AsyncSaveData`, через ~27 мс — `BCS_AutoSaveToastSubsystem:HandleAutoSaveCompleted`. `AsyncSaveGameToSlot` движка в этой версии как UFunction отсутствует. *Уточнено в задаче 8: `AsyncSaveData` — не единственный путь, файлы пишет и нативный код напрямую.*
- **Блокировка из Lua невозможна:** `RegisterHook` в UE4SS не умеет отменять исходный вызов (по документации отменять умеет только pre-hook `ULocalPlayer::Exec`). Решение — в C++ (`DGRNet.BlockSaves`), см. задачу 8.
- Побочный эффект опытов: забег бесконечного режима тестового аккаунта `<guest>` перезаписывался; восстановлен из `backups/20261212-014835-phase0-start` при закрытых играх (2026-12-13, хеши совпадают).

## Действия человека (задача 4)

Найдено трассировкой боя, сыгранного человеком (`tools/lua/trace.lua`, лог вне git: `logs/trace_task4_bout.txt`); модуль `versus/actions.lua`, тесты `tests/test_actions.py`. Хуки UE4SS на BP-функции срабатывают после тела, на нативные — до, поэтому в логе вложенный BP-вызов стоит раньше внешнего.

- **Ход боя:** `Start` → (`PlayDrinkToBoard` → `ShuffleDrinksOnBoard` → `SelectTrickCard` → `SelectGlassPlayer` → `SelectGlassBartender` → `SelectedGlassBoth` + `Cheer` → `DrawCard` → `SuggestChangeRules`)* → `BustPlayer` / `BustBartender` / `BustBoth`. Состояние — экземпляр `GA_MainGameState_*` с `bIsActive`; при `SelectedGlassBoth` + `Cheer` активны оба, текущее — самое новое (у новых объектов меньше числовой суффикс имени). Каждое состояние — новый объект; `TransitionToNextState` — общий переход.
- **Бутылки (`PlayDrinkToBoard`):** выбора колоды нет — выпавшие бутылки либо «Играть» (правая рука), либо «Замена» (левая; состояние вызывает свой `Reroll()`, первая замена бесплатна). Пока выбор открыт, `MainGameSubsystem.DrinkDeck` — ровно выпавшие бутылки (`PlayerDrinkHand` пуст). Виджет `WB_Choise_C`, нажатие = его `BndEvt__WB_Choise_NavButtonRight/Left_…_OnPressedEvent` (вызывается без аргументов).
- **Трюк (`SelectTrickCard`):** рука — `WB_MainGame_BeforeStart_V2_C`; нажатие карты = `WB_MainGame_SkillCard_C:Pressed()` → `OnSelected_Event` руки → `OnSelected_Card(SkillItem)` состояния → `NotifyTrickUsed`. Цель трюка (рюмка) выбирается так же, как рюмка хода. После трюка состояние делает `Restart V2` и снова показывает руку. Пропуск — правая рука `WB_ChoiseHandItem_Right_C:CustomEvent()` (её `BndEvt…OnButtonPressedEvent` без аргумента ничего не делает). Карт-виджетов в руке заготовлено на все размеры руки, «видимых» много: карта предмета — та, у которой `SkillData` — этот самый экземпляр (сравнение адресов); состав руки — `PlayerProgressSubsystem:GetCurrentSkillItems()`.
- **Рюмка (`SelectGlassPlayer`):** клик = `BCS_Glass:Select(Player)`; делегат `OnSelected` рюмки вызывает BP-событие состояния `OnGlassSelected`. Прямой вызов `OnGlassSelected` без `Select` ломает ход (рюмка не помечена, состояние висит). Ввод разрешён, пока `ActorSelectionSubsystem:IsSelectionEnabled()`. Слоты 1/2/3 = `GetGlassLeft/Center/Right` (с места игрока). Иногда (правило богини?) `SelectGlassPlayer` идёт дважды — игрок берёт две рюмки.
- **Правило (`SuggestChangeRules`):** предлагается не каждый ход (по шкале правил). Тот же `WB_Choise_C`: правая рука — `Accept()` → `ApplyFamSkill`, левая — смена за монеты (проверено тестом: монеты списываются).
- **Сброс (`DrawCard` при переполнении руки, «Превышен лимит руки»):** в трассе человека его не было. Рука в режиме сброса (`bDiscardMode`), выбор — `DiscardSelection` (`AvailableItems`, `Toggle`, `CanConfirm`, `GetRequiredCount`); клик по карте = `HandCardsWidget:HandleDiscardCardSelected(card)`, кнопка «Сбросить» = `ConfirmDiscard()`.
- **Не решения, но ждут клика:** диалоги скриптов Chobi (`CBS_ScriptInstance:SetFastForward(true)` проматывает), окно обучения (`BCS_ChobiCommand_ShowTutorial:HandleConfirmed()`), ролики трюков (`BCS_SkipButton:HandleButtonClicked()`). Всё это — `Actions.Advance()`.
- **Награды в бою нет:** после `Bust*` — экран итогов `WB_GameOver`, затем исследование бара; награды там. Для PvP не нужно (бой перезапускается).
- **Сохранения во время боя:** после ручного боя и автобоёв файлы не изменились. Журнал стража: все прямые записи файлов — только при старте забега (`StartChallengeFromTitle`, один стек вызова); бой и экран итогов сохраняются через `AsyncSaveData` (гейт проглотил 5 вызовов за ручной бой). Вопрос из задачи 3 закрыт: автосохранения боя идут через `AsyncSaveData`.
- **Трюк засчитывается** после выбора цели: карта уходит из руки (`GetCurrentSkillItems`); `MainGameSubsystem:WasTrickUsedThisRound(id)` при этом остаётся false — это про другое.
- **Интерфейс отличается от плана:** `ChooseDeck` → `PlayDrinks`/`RerollDrinks`; `ChooseReward` не нужен; добавлены `DiscardTrick`/`ConfirmDiscard`, `Advance`, `AutoStep`, `UsableTricks`, `RuleOffered`, `DrinksOffered`. `AutoBout` — в `tests/harness.py` (`auto_bout`): Lua-вызов не может ждать в игровом потоке. `UE4SS` отдаёт массив-результат функции как Lua-таблицу `RemoteUnrealParam` (нужен `:get()`).
- **Не проверено:** отмена трюка («Назад», `WB_Common_TrickCancelButton`), «Замена» за монеты (вторая и дальше), правило «две рюмки» (видели двойной `SelectGlassPlayer`, правило не опознано), состояния `CoinFlip`/`ChoiseSkillItem` (в бою бесконечного режима не встречались).

## Шлюз (задача 5)

Модуль `versus/gate.lua`, тесты `tests/test_gate.py`. Опыт — в госте, на ходу богини (`SelectGlassBartender` без шлюза длится ~1 с) и на старте боя.

| | `SetGamePaused(true)` | `SetGlobalTimeDilation(0.0001)` (минимум движка) |
|---|---|---|
| Цикл UE4SS (`LoopInGameThreadWithDelay`, мост) | работает | работает |
| Время мира (`GetTimeSeconds`) | стоит | почти стоит (0,00016 с за 1,6 с) |
| Ход богини | стоит 5 с, после отпускания уходит за ~1 с | то же |
| Видео богини (`UMediaPlayer`, `BCS_MediaPlayerHandler.Player`) | **идёт** | **идёт** |
| Тики актёров и компонентов, ожидания в кадрах (`PauseFrameCount` у роликов) | стоят | идут (кадры идут, только время мало) |
| Звук игры | по устройству UE встаёт (кроме UI-звуков) — не проверено | идёт |

- **Выбрано: пауза мира + остановка видео.** Пауза строже: стоит всё, что тикает, а не только то, что меряет время. Видео паузу игнорирует, а ролик, дошедший до конца, двигает способности дальше, поэтому шлюз ставит все играющие `MediaPlayer` на `SetRate(0)` и при отпускании возвращает каждому его скорость (если игра тем временем сама не остановила, не закрыла и не перезапустила ролик).
- **Пока держим, цикл каждые 50 мс заново ставит паузу и останавливает новые ролики:** собственное меню паузы игры при закрытии снимает паузу (тест `test_hold_survives_the_game_unpausing`; без повторной постановки мир шёл 1,07 с за 1 с).
- **Таймаут:** по `os.clock()` — в MSVC это время с запуска процесса по настенным часам, не процессорное; на таймауте шлюз отпускается и пишет `gate timeout: <reason>` в `UE4SS.log` копии (видно в логе гостя). Несколько причин держат одновременно; мир идёт, когда отпущены все.
- **Картинка:** при удержании два кадра с интервалом 1,5 с отличаются только слабым шумом (нет пикселей с разницей > 24/255), без удержания — богиня заметно движется. Текст диалога не печатается дальше.
- **Где ставить шлюз:** `NotifyOnNewObject` на класс состояния срабатывает при создании объекта, до того как ИИ богини успевает выбрать (ход держится). Удержит ли это результаты, которые игра считает мгновенно, в том же кадре (случайности), — вопрос задачи 6.

## Точки случайности (задача 6) — подробности в `random-points.md`

- Вся случайность боя, что нашлась, тянется из `rand()` UCRT внутри нативных функций, которые вызывает Blueprint (`SetupDrinkDeck`, `GlassPlacementHandler:Shuffle`, `GetAdditionalSkillRandom`, `SelectRandomFamSkillItem`, `AddDrinkToDeckRandom`), и в BP-узлах движка (`Array_Random` — выбор стакана ИИ богини). Навязана засевом `srand` в pre-хуке перед каждой точкой (`DGRNet.SeedRandom`, `versus/force.lua`): две копии с одной сессией тянут одинаково, пересылать результаты не нужно (тест-зеркало на двух копиях).
- **Поправка (задача 7): `Array_Random` и `Array_Shuffle` не засеваются и не хукаются вообще.** Хук UE4SS ломает их результат (см. ниже), и при первом прогоне зеркала богиня в обеих копиях не брала стакан. Её стакан в PvP — решение гостя (`versus/goddess.lua`), в зеркале обе копии получают один и тот же.
- Новый забег наследует прогресс аккаунта: пул напитков, монеты, руку трюков. Зеркалу нужен стартовый снимок хоста до первого хода (пул напитков уже переносится `Force.SetDrinkOptions`).
- Интерфейс отличается от плана: вместо `SetBoard/SetDeckOrder/SetFamSkill/SetSuggest/SetCoin` — `Install(session)`, `Uninstall`, `Capture`, `History`, `DrinkOptions/SetDrinkOptions`. Предлагать ли правило — не случайность (шкала правил), бросок монеты в бою бесконечного режима не встретился.

## Подмена стакана богини (задача 7)

Модуль `versus/goddess.lua`, тест `tests/test_goddess_glass.py`, байткод — `tools/bp_dump.py` (логи вне git: `logs/bp/`).

- **Как богиня выбирает (байткод `GA_Fam_SelectGlass`):** состояние `SelectGlassBartender` выдаёт бармену способность `GA_Fam_SelectGlass` и ждёт её конца (`WaitAbilityEnd`). Способность ждёт 0,5 с, складывает в `Target Glasses` все стаканы `GlassesOnBoard` без `SelectedBy`, берёт `Array_Random` и вызывает свой `Select(Glass)`: `Glass:Select(Bartender)` + сдвиг и скрытие. Ассет `DA_Fam_SelectGrassAlgorithm` (шансы амаретто, центрального стакана) этим Blueprint не используется: ИИ выбирает равновероятно из свободных. После конца способности состояние проверяет `IsSelectedByPlayerAndBartender()`: нет стакана у богини — снова `SelectGlassPlayer`.
- **Хук UE4SS на `KismetArrayLibrary:Array_Random` ломает её выбор.** Это wildcard-функция (CustomThunk), а обёртка UE4SS (`UnrealScriptFunctionHook`) пересобирает параметры по объявленным типам (`int32`), и стакан до ИИ не доходит. Даже пустой хук: богиня получает пустой стакан, ход возвращается к игроку, игрок берёт второй стакан. `UnregisterHook` снимает только обработчик, обёртка остаётся на функции до перезапуска игры. То же касается `Array_Shuffle`, `Array_Get` и прочих wildcard-узлов. Этим объясняется и двойной `SelectGlassPlayer` из задачи 4: тогда трассировка хукала `Array_Random`.
- **Подмена (выбрано):** post-хук на Blueprint `GA_Fam_SelectGlass_C:K2_ActivateAbility` (BP-хуки — не обёртка натива, безопасны). Остальным свободным стаканам на время ставится `SelectedBy = Player`, так что заказанный стакан — её единственный кандидат. Post-хук на её `Select` сразу возвращает пустых владельцев. Она берёт стакан сама, со своей задержкой, рукой и видом стакана; `Array_Random` не трогается. Если заказанный стакан занят, результат `"taken"`, выбирает её ИИ.
- **Проверено:** четыре хода подряд (стаканы 3, 2, 2, 3; случайно — 1 из 16) её стакан — заказанный, `IsSelected` только у него, у игрока ровно один стакан, остальные свободны и сразу, и через 300 мс. Ход доходит до `Cheer` как обычно.
- **Первый ход нового забега:** скрипт обучения Chobi показывает реплики, пока стаканы уже можно выбрать; его команда `WaitSelectGlass` ловит выбор только когда стала текущей. Выбор раньше — ход виснет (сдача стакана команде позже завершает скрипт, но не ход). `Actions.GlassPickable()` / `SelectGlass` ждут этого.
- **Отброшено:** засев `rand()` перед её `Array_Random` (нужен хук на сам `Array_Random`); замена после выбора (`Deselect`/`Select` — оставалась рука и вид стакана ИИ); `bSelectableByScript` (её цикл его не смотрит).
- **Интерфейс отличается от плана:** `LastResult()` — `"queued" | "steered" | "taken" | "missed" | "ai"` вместо `"override" | "agree" | …`.
- **Вылеты гостя 13.12** — мои отладочные сниппеты: `obj:GetClass()` / `GetFName()` на нулевом UObject в UE4SS не ошибка Lua, а падение игры (AV 0x10 / 0x18). PDB нашей сборки UE4SS расшифровывает такие дампы.

## DGRNet: сборка (задача 8)

- **Сборка:** свой `UE4SS.dll` из исходников `RE-UE4SS@69732ea2` (тот же коммит, что у установленной сборки, — ABI C++-модов совпадает) + `DGRNet.dll`. `tools/build_dgrnet.ps1` (VS Build Tools 2026 / MSVC 14.52, CMake 4.4, Ninja, Rust stable; конфигурация `Game__Shipping__Win64`), `tools/deploy_mods.ps1 -Native` — только при закрытых копиях; оригинальный `UE4SS.dll` в `tools/_backup`. Подмодуль UEPseudo требует членства в организации EpicGames на GitHub.
- **Lua-таблица C++-мода:** `lua.prepare_new_table()` по умолчанию ждёт userdata `self` первым аргументом — без `table.set_has_userdata(false)` любой вызов `DGRNet.X()` падает с «requiring userdata as param #1» (так же делает сам UE4SS для своих модульных таблиц).
- **Нативный код пишет сохранения в обход UFunction.** `StartChallengeFromTitle` синхронно переписывает `ChallengeData.sav` **и `GameData.sav` (кампанию)** через `CreateFileW(GENERIC_WRITE, CREATE_ALWAYS)` (вызов из `exe+0x1325837` ← `exe+0x157fa3d`), без единого вызова через отражение. Подмена `AsyncSaveData` этого не видит. Запись прямая, без временного файла и переименования. Чтение при загрузке — тоже `CreateFileW` из exe.
- **Блокировка — два слоя, оба включает `DGRNet.BlockSaves(true)`:**
  1. Подмена `Func` у UFunction `AsyncSaveData` — глушит отражённые вызовы (BP, `ProcessEvent`), счётчик `DGRNet.BlockedSaves()`.
  2. **Файловый страж** (`file_guard.cpp`): обходы PolyHook на `KernelBase!CreateFileW/CreateFile2/DeleteFileW/MoveFileExW/MoveFileWithProgressW/ReplaceFileW` и `kernel32!MoveFileW/ReplaceFileW` (exe импортирует их из kernel32, CRT — из KernelBase). Пока блокировка включена, любая запись в папку сохранений уходит в теневую `%TEMP%\DGRVersus\shadow-<pid>\`, чтение берёт теневую копию, если она есть (игра видит свои записи), удаления помечаются. Журнал всех операций с папкой сохранений (с блокировкой и без, со стеком вызова) — `DGRNet.FileJournal()`, счётчик перенаправлений — `DGRNet.RedirectedFiles()`. Работает и в песочнице Sandboxie.
- **Горячая перезагрузка UE4SS (Ctrl+R) выгружает C++-моды** (`FreeLibrary`). PolyHook снимал обходы в статических деструкторах, но подменённый `Func` у `AsyncSaveData` оставался указывать в выгруженную DLL, а флаг блокировки сбрасывался: Ctrl+R посреди PvP молча включил бы запись. `DGRNet.dll` закрепляется в памяти (`GET_MODULE_HANDLE_EX_FLAG_PIN`): состояние переживает перезагрузку, повторные `install()` ничего не делают. Тест `tests/test_dgrnet_reload.py` нажимает Ctrl+R в окне копии из песочницы (`tools/game_keys.ps1`, окно на долю секунды выходит на передний план).
- **Старт при закрытом режиме работает.** Проверка открытия живёт в BP `WB_Title_C:StartChallengeNewGame`; дальше BP делает `StartChallengeFromTitle` → `AsyncSaveData` → ролик `OpenDoor` → `GetChallengeStartMapOptions` → `OpenLevelBySoftObjectPtr`. Мод повторяет это без проверки, ролика и `AsyncSaveData`: `StartChallengeFromTitle` + `OpenLevel("/Game/Bacchus/Maps/Sandbox/MainGame/LV_Sandbox_MainGame", опции)`; переход ~2 с. `Challenge.StartNew()` отказывается работать без блокировки сохранений. Тест с концовкой 10, временно убранной из `NormalSaveData` в памяти, проходит; без стража нативная запись `GameData.sav` унесла бы эту концовку из настоящего сохранения кампании.
- **Проверено тестами** (`tests/test_save_block.py`, `tests/test_challenge.py`): после блокированных стартов (открытый и закрытый режим) и выхода в меню все файлы сохранений обоих аккаунтов совпадают с резервной копией по SHA-256; запись игры найдена в теневой папке.
- **На фазу 1:**
  - После PvP объекты сохранений в памяти (`NormalSaveData`/`ChallengeSaveData`) расходятся с диском. Первая же незаблокированная запись перенесёт на диск состояние PvP. Нужно либо держать блокировку до перезапуска игры, либо перечитать сохранения с диска (загрузчик ещё не найден).
  - Проверки существования (`GetFileAttributesExW`, `FindFirstFileExW`) не перенаправляются: файл, удалённый игрой во время блокировки, для них остаётся на месте. Пока игра так не делает.
  - У копии в песочнице в журнале нет чтений сохранений при загрузке. Предположение (не проверено): игра читает их раньше `on_unreal_init`, когда ставится страж.

## DGRNet: лобби и P2P (задача 9)

Код `native/DGRNet/src/steam_net.cpp`, тест `tests/test_p2p.py`.

- **Работает на одном ПК между двумя аккаунтами** (хост `<host>` и гость в Sandboxie). Лобби находится по коду, вход и 20 пар «пинг-понг» проходят без потерь и перестановок. Пустой `Poll()` без трафика.
- **Время** (один ПК): лобби создано за 0,5 с, найдено по коду за 1,8 с, вход за 0,5 с, хост видит гостя за 0,3 с, первое сообщение за 0,2 с. Всего около 3 с; ~0,4 с на сообщение в тесте — это опрос моста, а не Steam.
- **Как:** плоский C-API `steam_api64.dll`, которую игра уже загрузила и инициализировала (Steamworks v164: `SteamMatchmaking_v009`, `SteamUser_v023`, `SteamUtils_v010`, `SteamNetworkingMessages_SteamAPI_v002`, `SteamFriends_v018`). Функции берутся через `GetProcAddress`, SDK для сборки не нужен. Колбэки Steam не регистрируются: результаты асинхронных вызовов (`CreateLobby`, `JoinLobby`, `RequestLobbyList`) — опросом `IsAPICallCompleted` / `GetAPICallResult`. Сессия `ISteamNetworkingMessages` принимается встречной отправкой: каждая сторона шлёт собеседнику служебное сообщение и вызывает `AcceptSessionWithUser` только для участника лобби. Всё вызывается из игрового потока (Lua), отдельных потоков и очередей нет.
- **Отличие от плана:** вместо `FriendLobbies()` — `HostLobby(code)` и `FindLobbies(code)`. Это публичное лобби с тегами `dgr_versus` (версия протокола) и `dgr_code`, дружба в Steam не нужна. Для 0.0.1 игроки обмениваются кодом. Lua: `MySteamId`, `HostLobby`, `Lobby`, `FindLobbies`, `JoinLobby`, `LeaveLobby`, `Peer`, `Send`, `Poll`, `NetError`. Сообщения — текст (строки Lua через `const char*`, без нулевых байтов).
- **Не проверено:** два разных ПК и NAT (по спеке это проверка одним прогоном на втором ПК; пользователь от парных тестов отказался), выход собеседника посреди матча, приглашение через оверлей Steam.
