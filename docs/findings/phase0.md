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
- **Запись сохранений:** при старте забега пишется только `ChallengeData.sav` через `AsyncSaveData` (виден перехватом), через ~27 мс — `BCS_AutoSaveToastSubsystem:HandleAutoSaveCompleted`. `AsyncSaveGameToSlot` движка в этой версии как UFunction отсутствует.
- **Блокировка из Lua невозможна:** `RegisterHook` в UE4SS не умеет отменять исходный вызов (по документации отменять умеет только pre-hook `ULocalPlayer::Exec`). Решение: блокировка в C++ (`DGRNet.BlockSaves`, подмена нативной `AsyncSaveData` на пустую) — вместе с задачей 8; в задаче 4 проверить, что автосохранения после боя тоже идут через `AsyncSaveData`.
- Побочный эффект опытов: забег бесконечного режима тестового аккаунта `<guest>` перезаписан; восстановить из `backups/20261212-014835-phase0-start` при закрытых играх.

## Действия человека (задача 4)

## Шлюз (задача 5)

## Точки случайности (задача 6) — подробности в `random-points.md`

## Подмена стакана богини (задача 7)

## DGRNet: сборка (задача 8)

## DGRNet: лобби и P2P (задача 9)
