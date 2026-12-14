import time
import unittest

from tests import harness
from tests.harness import saves

# dependencies first: a module loaded later must find these very instances
MODULES = ('proto', 'link', 'challenge', 'actions', 'gate', 'force', 'goddess', 'snapshot', 'record', 'replay',
           'match')

# The app's 100 ms loop as the tests run it in each copy: Match.Tick, the host's human (Actions.AutoStep every
# 0.5 s while a bout runs, unless HUMAN is false) and the goddess (the first free of glasses 3, 2, 1 on her turn,
# unless GODDESS is false). An error stops the loop and is kept in LOOP_ERROR. This UE4SS keeps a loop running
# whatever its callback returns, so the loop ends by CancelDelayedAction.
LOOP = '''
LOOP_ON, HUMAN, GODDESS, LOOP_ERROR = true, true, true, nil
if not LOOP_RUNNING then
    LOOP_RUNNING = true
    local n = 0
    LOOP_HANDLE = LoopInGameThreadWithDelay(100, function()
        if not LOOP_ON then LOOP_RUNNING = false CancelDelayedAction(LOOP_HANDLE) return end
        local ok, err = pcall(function()
            Match.Tick()
            local s = Match.Status()
            n = n + 1
            if s.role == "host" and s.phase == "bout" and HUMAN and n % 5 == 0 then Actions.AutoStep() end
            if s.role == "guest" and s.phase == "her_turn" and GODDESS then
                for _, slot in ipairs({ 3, 2, 1 }) do if Match.PickGlass(slot) then break end end
            end
        end)
        if not ok then
            LOOP_ERROR, LOOP_ON, LOOP_RUNNING = tostring(err), false, false
            CancelDelayedAction(LOOP_HANDLE)
        end
    end)
end'''

# reason last: it may hold "|"
STATUS = ('local s = Match.Status() out(table.concat({ s.role, s.phase, s.bout, s.lives.human, s.lives.goddess, '
          'tostring(s.result), tostring(s.seconds), tostring(s.reason) }, "|"))')
HISTORY = 'out(table.concat(Match.LastHistory(), string.char(10)))'


def status(game) -> dict:
    role, phase, bout, human, goddess, result, seconds, reason = game.lua(STATUS).split('|', 7)
    return {'role': role, 'phase': phase, 'bout': int(bout), 'lives': {'human': int(human), 'goddess': int(goddess)},
            'result': None if result == 'nil' else result, 'seconds': None if seconds == 'nil' else int(seconds),
            'reason': None if reason == 'nil' else reason}


def lost(s: dict) -> int:
    return 6 - s['lives']['human'] - s['lives']['goddess']


class MatchTest(unittest.TestCase):
    """A PvP match over the Steam link: the host's human plays, the guest's goddess picks, both copies mirror."""

    def setUp(self):
        self.before = saves.snapshot()
        self.host, self.guest = harness.bench()
        for g in (self.host, self.guest):
            for m in MODULES:
                harness.load(g, m)
            self.addCleanup(g.lua, 'LOOP_ON = false Match.End()')
        code = self.host.value('Link.Host()')
        self.guest.lua(f'Link.Join("{code}")')
        harness.tick_until([self.host, self.guest], 'Link.Tick()', 'Link.State() == "ready"', 30)

    def begin(self):
        for g, role in ((self.host, 'host'), (self.guest, 'guest')):
            g.lua(f'Match.Begin("{role}")')
            g.lua(LOOP)

    def wait_until(self, what: str, check, timeout: float) -> tuple[dict, dict]:
        """Poll both copies' Match.Status() until check(host, guest) holds."""
        deadline = time.time() + timeout
        while True:
            for g in (self.host, self.guest):
                error = g.value('LOOP_ERROR')
                if error != 'nil':
                    self.fail(f'{g.persona}: the match loop failed: {error}')
            h, g = status(self.host), status(self.guest)
            if check(h, g):
                return h, g
            if time.time() > deadline:
                self.fail(f'{what}: not within {timeout:.0f} s (host {h}, guest {g})')
            time.sleep(1)

    def test_bout_mirrors_and_counts_a_life(self):
        self.begin()
        h, g = self.wait_until('the first bout ends in both copies',
                               lambda h, g: (h['bout'] >= 2 or h['phase'] == 'over') and lost(g) >= 1, 900)
        self.assertEqual(g['lives'], h['lives'])
        self.assertGreaterEqual(lost(h), 1)
        self.maxDiff = None
        self.assertEqual(self.guest.lua(HISTORY, timeout=30).splitlines(),
                         self.host.lua(HISTORY, timeout=30).splitlines())
        saves.assert_saves_unchanged(self.before)

    def test_match_ends_after_three_lives(self):
        self.begin()
        h, g = self.wait_until('the match ends in both copies',
                               lambda h, g: h['phase'] == 'over' and g['phase'] == 'over', 2400)
        self.assertIsNotNone(h['result'])
        self.assertEqual(g['result'], h['result'])
        self.assertEqual(g['lives'], h['lives'])
        for game in (self.host, self.guest):
            harness.wait_for(game, 'Challenge.AtTitle()', 'true', 60)
        saves.assert_saves_unchanged(self.before)

    def test_her_timeout_picks_for_her(self):
        self.begin()
        self.guest.lua('GODDESS = false Match.HER_TIMEOUT_S = 5')
        self.wait_until("the goddess's first turn", lambda h, g: g['phase'] == 'her_turn', 300)
        h, g = self.wait_until('her turn ends without her', lambda h, g: g['phase'] != 'her_turn', 10)
        self.assertNotEqual(g['phase'], 'stopped', g['reason'])
        # the host's copy got the glass picked for her and goes on too
        harness.wait_for(self.host, 'Actions.State() ~= "SelectGlassBartender"', 'true', 20)
        self.assertNotEqual(status(self.host)['phase'], 'stopped')
        saves.assert_saves_unchanged(self.before)

    def test_late_pick_steers_both_copies(self):
        # a person takes seconds to decide; her glass must still be the one both copies give her
        self.begin()
        self.guest.lua('GODDESS = false')
        self.wait_until("the goddess's first turn", lambda h, g: g['phase'] == 'her_turn', 300)
        time.sleep(8)
        self.assertEqual(self.guest.value('Match.PickGlass(3) or Match.PickGlass(2)'), 'true')
        for g in (self.host, self.guest):
            harness.wait_for(g, 'Goddess.LastResult() ~= "queued"', 'true', 30)
            self.assertEqual(g.value('Goddess.LastResult()'), 'steered', g.persona)
        saves.assert_saves_unchanged(self.before)

    def test_turn_check_is_the_board_she_picks_from(self):
        # the game swaps the drinks between the glasses a moment after the player's pick opens
        self.begin()
        self.guest.lua('GODDESS = false')
        self.wait_until("the goddess's first turn", lambda h, g: g['phase'] == 'her_turn', 300)
        for game in (self.host, self.guest):
            turn = game.value('Match.Turns()[FindFirstOf("BCS_MainGameSubsystem").CurrentTurn + 1]').split(' | ')
            self.assertEqual(len(turn), 3, f'{game.persona}: deck | board | alcohol: {turn}')
            self.assertEqual(turn[1], game.value('table.concat(Force.Capture().board, " ")'), game.persona)
        saves.assert_saves_unchanged(self.before)

    def test_stalled_replay_stops_the_match(self):
        self.begin()
        self.wait_until('the bout runs', lambda h, g: h['phase'] == 'bout' and g['phase'] == 'bout', 180)
        # an action the guest's game can never do, as when the runs have parted
        self.guest.lua('Match.STALL_S = 5 Replay.Push("trick 424242")')
        h, g = self.wait_until('both copies stop',
                               lambda h, g: h['phase'] == 'stopped' and g['phase'] == 'stopped', 60)
        self.assertEqual(g['reason'], "desync: this copy could not repeat the human's trick 424242")
        self.assertEqual(h['reason'], g['reason'])
        saves.assert_saves_unchanged(self.before)

    def test_desync_stops_both(self):
        # the guest's run parts from the host's right after it takes the host's start
        self.guest.lua('local apply = Snapshot.Apply '
                       'Snapshot.Apply = function(s) local ok, key = apply(s) '
                       'Force.SetDrinkOptions("10,20,30,40,50") return ok, key end')
        self.addCleanup(self.guest.lua, 'package.loaded["versus.snapshot"] = nil')
        self.begin()
        h, g = self.wait_until('both copies stop', lambda h, g: h['phase'] == 'stopped' and g['phase'] == 'stopped',
                               240)
        for s in (h, g):
            self.assertTrue(s['reason'].startswith('desync turn 1'), s['reason'])
        saves.assert_saves_unchanged(self.before)

    def test_lost_peer_stops_the_match(self):
        self.begin()
        self.wait_until('the bout runs', lambda h, g: h['phase'] == 'bout' and g['phase'] == 'bout', 180)
        self.guest.lua('LOOP_ON = false Link.Leave()')
        h, _ = self.wait_until('the host stops', lambda h, g: h['phase'] == 'stopped', 15)
        self.assertEqual(h['reason'], 'connection lost')
        saves.assert_saves_unchanged(self.before)

    def test_local_click_on_goddess_copy_stops(self):
        self.begin()
        self.host.lua('HUMAN = false')
        self.wait_until('the bout runs', lambda h, g: h['phase'] == 'bout' and g['phase'] == 'bout', 180)
        # the host's human reaches the first glass pick and waits there
        self.assertTrue(harness.drive_until(self.host, 'Actions.GlassPickable()', 240))
        harness.wait_for(self.guest, 'Replay.Pending() == 0 and Actions.GlassPickable()', 'true', 120)
        # what a click on the right glass does in the goddess's copy
        self.guest.lua('local m = FindFirstOf("BCS_MainGameSubsystem") '
                       'm.GlassPlacementHandler:GetGlassRight():Select(m.Player)')
        _, g = self.wait_until('the guest stops', lambda h, g: g['phase'] == 'stopped', 10)
        self.assertEqual(g['reason'], "local input on the goddess's copy")
        saves.assert_saves_unchanged(self.before)


if __name__ == '__main__':
    unittest.main()
