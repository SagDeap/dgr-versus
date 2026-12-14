"""Snapshot, back up and restore the save files of both game copies.

The game keeps saves in AppData\\LocalLow\\AllianceArts\\PUKEY_GODDESS_SHOT_TRICK (Steam Auto-Cloud
syncs that folder, so a broken save reaches the cloud). The Sandboxie copy sees its own version
of that folder under the sandbox's user\\current tree.

Usage:
    python tools/saves.py snapshot
    python tools/saves.py backup <label>
    python tools/saves.py restore <backup dir>     (only with every game copy closed)
"""
import datetime
import hashlib
import os
import pathlib
import shutil
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parents[1]
_REL = pathlib.Path('AppData/LocalLow/AllianceArts/PUKEY_GODDESS_SHOT_TRICK')
SAVE_DIRS: dict[str, pathlib.Path] = {
    'host': pathlib.Path.home() / _REL,
    # Sandboxie Plus keeps a box's files in C:\Sandbox\<Windows user>\<box> by default
    'sandbox': pathlib.Path('C:/Sandbox') / os.environ.get('USERNAME', '') / 'DefaultBox/user/current' / _REL,
}
GAME_PROCESS = 'PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe'


def snapshot() -> dict[str, str]:
    """'<host|sandbox>/<file>' -> sha256 of every file in both save folders."""
    snap = {}
    for side, folder in SAVE_DIRS.items():
        if folder.is_dir():
            for f in sorted(folder.iterdir()):
                if f.is_file():
                    snap[f'{side}/{f.name}'] = hashlib.sha256(f.read_bytes()).hexdigest()
    return snap


def backup(label: str) -> pathlib.Path:
    stamp = datetime.datetime.now().strftime('%Y%m%d-%H%M%S')
    target = ROOT / 'backups' / f'{stamp}-{label}'
    for side, folder in SAVE_DIRS.items():
        if folder.is_dir():
            (target / side).mkdir(parents=True)
            for f in folder.iterdir():
                if f.is_file():
                    shutil.copy2(f, target / side / f.name)
    return target


def _game_running() -> bool:
    # CSV, because the table format truncates image names to 25 characters.
    out = subprocess.run(['tasklist', '/FI', f'IMAGENAME eq {GAME_PROCESS}', '/FO', 'CSV', '/NH'],
                         capture_output=True, text=True).stdout
    return GAME_PROCESS.lower() in out.lower()


def restore(backup_dir: pathlib.Path) -> None:
    if _game_running():
        raise RuntimeError('close every game copy before restoring saves (the game would overwrite them)')
    for side, folder in SAVE_DIRS.items():
        source = backup_dir / side
        if source.is_dir():
            folder.mkdir(parents=True, exist_ok=True)
            for f in source.iterdir():
                shutil.copy2(f, folder / f.name)


def assert_saves_unchanged(before: dict[str, str]) -> None:
    after = snapshot()
    changed = sorted(k for k in before.keys() & after.keys() if before[k] != after[k])
    added = sorted(after.keys() - before.keys())
    removed = sorted(before.keys() - after.keys())
    if changed or added or removed:
        raise AssertionError(f'save files touched: changed={changed} added={added} removed={removed}')


def main() -> None:
    if len(sys.argv) < 2 or sys.argv[1] not in ('snapshot', 'backup', 'restore'):
        sys.exit(__doc__)
    cmd = sys.argv[1]
    if cmd == 'snapshot':
        for key, digest in snapshot().items():
            print(f'{digest[:16]}  {key}')
    elif cmd == 'backup':
        print(backup(sys.argv[2] if len(sys.argv) > 2 else 'manual'))
    else:
        restore(pathlib.Path(sys.argv[2]))
        print('restored')


if __name__ == '__main__':
    main()
