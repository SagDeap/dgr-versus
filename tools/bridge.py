"""Send Lua to a running game copy through the DGRBridge mod and print the result.

Each copy is addressed by its Steam profile name (persona); its files live in bridge/ as
<name>.in.lua, <name>.out.txt and <name>.alive.json (refreshed every 2 s while the copy runs).

Usage:
    python tools/bridge.py --list
    python tools/bridge.py --to <persona> "out(1 + 1)"
    python tools/bridge.py --to <persona> -f snippet.lua
"""
import argparse
import json
import os
import pathlib
import sys
import time
import uuid

BRIDGE = pathlib.Path(__file__).resolve().parents[1] / 'bridge'


def instances(max_age_s: float = 10.0) -> dict[str, pathlib.Path]:
    """Running copies: persona -> file prefix (bridge/<name>), from fresh alive files."""
    found = {}
    for alive in BRIDGE.glob('*.alive.json'):
        try:
            data = json.loads(alive.read_text(encoding='utf-8'))
        except (OSError, ValueError):
            continue
        if time.time() - data.get('t', 0) <= max_age_s:
            found[data['persona']] = BRIDGE / data['dir']
    return found


def find(instance: str, wait_s: float = 3.0) -> pathlib.Path | None:
    """File prefix of a running copy, or None. Waits a little: the copy truncates and rewrites its alive file every
    2 s, and a read in between finds it empty."""
    deadline = time.time() + wait_s
    while True:
        base = instances().get(instance)
        if base is not None or time.time() >= deadline:
            return base
        time.sleep(0.1)


def send(code: str, instance: str, timeout: float = 15.0) -> str:
    base = find(instance)
    if base is None:
        raise TimeoutError(f'game copy "{instance}" is not running (no fresh alive file in {BRIDGE})')
    in_path = pathlib.Path(f'{base}.in.lua')
    out_path = pathlib.Path(f'{base}.out.txt')
    rid = uuid.uuid4().hex[:8]
    tmp = pathlib.Path(f'{in_path}.tmp')
    tmp.write_text(f'--#{rid}\n{code}\n', encoding='utf-8')
    deadline = time.time() + 2
    while True:
        try:
            os.replace(tmp, in_path)
            break
        except PermissionError:
            # the game copy has the previous request open right now
            if time.time() > deadline:
                raise
            time.sleep(0.02)
    marker = f'--done #{rid}--'
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            text = out_path.read_text(encoding='utf-8', errors='replace')
            if marker in text:
                return text.replace(marker, '').rstrip()
        except FileNotFoundError:
            pass
        time.sleep(0.1)
    raise TimeoutError(f'game copy "{instance}" did not answer #{rid} within {timeout:.0f} s')


def main() -> None:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--list', action='store_true', help='list running game copies')
    parser.add_argument('--to', metavar='PERSONA', help='Steam profile name of the target copy')
    parser.add_argument('-f', metavar='FILE', help='read Lua from a file')
    parser.add_argument('code', nargs='*', help='Lua code')
    args = parser.parse_args()
    if args.list:
        for persona, base in sorted(instances().items()):
            print(f'{persona}\t{base.name}')
        return
    if not args.to:
        parser.error('--to PERSONA is required (see --list)')
    code = pathlib.Path(args.f).read_text(encoding='utf-8') if args.f else ' '.join(args.code)
    print(send(code, args.to))


if __name__ == '__main__':
    main()
