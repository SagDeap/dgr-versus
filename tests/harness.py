"""Test harness: talks to the running game copies through the DGRBridge mod."""
import json
import pathlib
import re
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
        """Run a Lua chunk in the copy's bridge state; RuntimeError if it fails to compile or raises."""
        result = bridge.send(code, self.persona, timeout)
        # the bridge reports a failed chunk on a line of its own, after any out() output
        if re.search(r'^(RUNTIME|COMPILE) ERROR: ', result, re.MULTILINE):
            raise RuntimeError(f'{self.persona}: {result}')
        return result

    def value(self, expr: str) -> str:
        return self.lua(f'out(tostring({expr}))')


MODULES = ROOT / 'mods' / 'DGRVersus' / 'Scripts' / 'versus'


def load(game: Game, name: str) -> None:
    """Load mods/DGRVersus/Scripts/versus/<name>.lua into the copy's bridge state as global <Name>."""
    game.lua(f'{name.capitalize()} = dofile([[{MODULES / (name + ".lua")}]])')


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
