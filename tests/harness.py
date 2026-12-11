"""Test harness: talks to the running game copies through the DGRBridge mod."""
import json
import pathlib
import sys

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


def bench() -> tuple[Game, Game]:
    """(host, guest) as configured in tests/bench.json."""
    cfg = json.loads((ROOT / 'tests' / 'bench.json').read_text(encoding='utf-8'))
    return Game(cfg['host']), Game(cfg['guest'])
