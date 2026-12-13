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

## Шлюз (задача 5)

## Точки случайности (задача 6) — подробности в `random-points.md`

## Подмена стакана богини (задача 7)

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
