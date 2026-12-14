"""Test harness: talks to the running game copies through the DGRBridge mod."""
import json
import os
import pathlib
import re
import sys
import time
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT / 'tools'))

import bridge  # noqa: E402
import saves  # noqa: E402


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
    """Load mods/DGRVersus/Scripts/versus/<name>.lua into the copy's bridge state as global <Name>, freshly read.
    Through require, as the mod does: a module loaded later that requires this one gets this same instance, so load
    dependencies first."""
    scripts = MODULES.parent
    game.lua(f'if not package.path:find([[{scripts}]], 1, true) then '
             f'package.path = [[{scripts}\\?.lua;]] .. package.path end '
             f'package.loaded["versus.{name}"] = nil '
             f'{name.capitalize()} = require("versus.{name}")')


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
    """(host, guest) as configured in tests/bench.json; DGR_BENCH_SWAP=1 swaps them (the account with less progress
    as host drinks to a bust sooner, so its bouts are shorter)."""
    path = ROOT / 'tests' / 'bench.json'
    if not path.exists():
        raise FileNotFoundError(f'{path} is missing: copy tests/bench.example.json there and put in the Steam profile '
                                'names of the two copies (host: the normal one, guest: the Sandboxie one)')
    cfg = json.loads(path.read_text(encoding='utf-8'))
    host, guest = Game(cfg['host']), Game(cfg['guest'])
    return (guest, host) if os.environ.get('DGR_BENCH_SWAP') == '1' else (host, guest)


BUSTS = {'BustPlayer': 'bust_player', 'BustBartender': 'bust_bartender', 'BustBoth': 'bust_both'}

# The bout's bust state, kept in the copy's LAST_BUST when its object appears: AutoStep and Replay click dialogue
# and skip buttons on, so a bust screen can be gone before a poll of Actions.State() sees it.
BUST_WATCH = '''LAST_BUST = nil
if not BUST_WATCHING then
    BUST_WATCHING = true
    for _, name in ipairs({ "BustPlayer", "BustBartender", "BustBoth" }) do
        NotifyOnNewObject("/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_" .. name
            .. ".GA_MainGameState_" .. name .. "_C", function(o)
            if not o:GetFName():ToString():find("^Default__") then LAST_BUST = name end
        end)
    end
end'''


def tick_until(games: list[Game], tick: str, done: str, timeout: float) -> None:
    """Run the Lua `tick` in every game every 0.2 s until the Lua `done` is true in all of them."""
    deadline = time.time() + timeout
    while True:
        for g in games:
            g.lua(tick)
        last = {g.persona: g.value(done) for g in games}
        if all(v == 'true' for v in last.values()):
            return
        if time.time() > deadline:
            raise AssertionError(f'{done} not true within {timeout:.0f} s: {last}')
        time.sleep(0.2)


def drive_until(game: Game, condition: str, timeout: float) -> bool:
    """Play the bout with Actions.AutoStep until the Lua condition is true, never acting while it is.
    False if the bout ends (a Bust state) or the timeout passes first."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        if game.value(condition) == 'true':
            return True
        if game.value('Actions.State()') in BUSTS:
            return False
        game.lua(f'Actions.AutoStep(function() return {condition} end)')
        time.sleep(0.5)
    return False


def auto_bout(game: Game, max_turns: int, timeout: float = 900, step: str = 'Actions.AutoStep()') -> str:
    """Play a whole bout with the simplest policy (Actions.AutoStep), or with the Lua chunk `step` run each tick.
    Returns 'bust_player' | 'bust_bartender' | 'bust_both', or 'timeout' after max_turns turns or timeout seconds.
    Lives here rather than in Lua: a Lua call cannot wait on the game thread."""
    game.lua(BUST_WATCH)
    turns, last, deadline = 0, None, time.time() + timeout
    while time.time() < deadline:
        game.lua(step)
        bust = game.value('LAST_BUST')
        if bust in BUSTS:
            return BUSTS[bust]
        state = game.value('Actions.State()')
        if state in BUSTS:
            return BUSTS[state]
        if state == 'PlayDrinkToBoard' and last != state:
            turns += 1
            if turns > max_turns:
                return 'timeout'
        last = state
        time.sleep(0.5)
    return 'timeout'


class BoutTestCase(unittest.TestCase):
    """Each test gets a fresh endless-mode run in the guest copy with saves blocked, and the save files of both
    accounts must be unchanged afterwards. Saves stay blocked: the run lives on in memory, and any later save
    would write it, so restart the copy before playing it normally."""

    def setUp(self):
        self.before = saves.snapshot()
        _, self.guest = bench()
        g = self.guest
        load(g, 'challenge')
        load(g, 'actions')
        if g.value('Challenge.AtTitle()') != 'true':
            self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
            wait_for(g, 'Challenge.AtTitle()', 'true', 90)
        g.lua('DGRNet.BlockSaves(true)')
        self.assertEqual(g.value('Challenge.StartNew()'), 'true')
        wait_for(g, 'Challenge.InMainGame()', 'true', 90)

    def tearDown(self):
        saves.assert_saves_unchanged(self.before)
