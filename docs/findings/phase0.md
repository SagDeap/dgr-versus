# Фаза 0 — находки

План: `docs/superpowers/plans/2026-12-12-dgr-versus-phase0.md` · Спека: `docs/specs/2026-12-12-dgr-versus-design.md`

## Стенд (задачи 1–2)

- Обычная копия — профиль Steam `<host>`; копия в Sandboxie Plus (`DefaultBox`) — профиль `<guest>`. Мост адресует их по имени профиля (`bridge\<имя>-<fnv1a>.in.lua/.out.txt/.alive.json`).
- Песочнице открыт прямой доступ к папке проекта (`OpenFilePath`) — без прав администратора, через `SbieIni append` + `Start.exe /reload`; действует после перезапуска копии.
- Sandboxie переименовывает классы окон своих программ: `Sandbox:DefaultBox:UnrealWindow`.
- Сохранения: `AppData\LocalLow\AllianceArts\PUKEY_GODDESS_SHOT_TRICK\` (`GameData.sav` — кампания, `ChallengeData.sav` — бесконечный режим, `SystemData.sav`, `steam_autocloud.vdf`); у копии из песочницы — под `C:\Sandbox\<user>\DefaultBox\user\current\...`. У `<host>` бесконечного режима нет, у `<guest>` есть.
- Первая резервная копия обоих аккаунтов: `backups/20261212-014835-phase0-start` (вне git).

## Сохранения и бесконечный режим (задача 3)

## Действия человека (задача 4)

## Шлюз (задача 5)

## Точки случайности (задача 6) — подробности в `random-points.md`

## Подмена стакана богини (задача 7)

## DGRNet: сборка (задача 8)

## DGRNet: лобби и P2P (задача 9)
