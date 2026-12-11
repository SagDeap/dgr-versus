"""Test harness: talks to the running game copies through the DGRBridge mod."""
import json
import pathlib
import sys
import time

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))

import bridge  # noqa: E402


class Game:
    """One running game copy, addressed by its Steam persona name."""

    def __init__(self, persona: str):
        self.persona = persona

    def lua(self, code: str, timeout: float = 15.0) -> str:
        return bridge.send(code, self.persona, timeout)

    def value(self, expr: str) -> str:
        result = self.lua(f'out(tostring({expr}))')
        if 'RUNTIME ERROR' in result or 'COMPILE ERROR' in result:
            raise RuntimeError(f'{self.persona}: {result}')
        return result


MODULES = ROOT / 'mods' / 'DGRVersus' / 'Scripts' / 'versus'


def load(game: Game, name: str) -> None:
    """Load mods/DGRVersus/Scripts/versus/<name>.lua into the copy's bridge state as global <Name>."""
    result = game.lua(f'{name.capitalize()} = dofile([[{MODULES / (name + ".lua")}]])')
    if 'ERROR' in result:
        raise RuntimeError(f'{game.persona}: loading {name}: {result}')


def wait_for(game: Game, expr: str, expected: str, timeout: float) -> None:
    """Poll a Lua expression until it equals expected; AssertionError with the last value on timeout."""
    deadline = time.time() + timeout
    last = None
    while time.time() < deadline:
        last = game.value(expr)
        if last == expected:
            return
        time.sleep(0.5)
    raise AssertionError(f'{game.persona}: {expr} = {last!r}, expected {expected!r} within {timeout:.0f} s')


def bench() -> tuple[Game, Game]:
    """(host, guest) as configured in tests/bench.json."""
    cfg = json.loads((ROOT / 'tests' / 'bench.json').read_text(encoding='utf-8'))
    return Game(cfg['host']), Game(cfg['guest'])
