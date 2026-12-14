import time
import unittest

from tests import harness
from tests.harness import saves

SKILL = 'StaticFindObject("/Game/Bacchus/Gameplay/MainGame/SkillItem/DA_SkillItemV2_0001.DA_SkillItemV2_0001")'
GIVE_TRICK_1 = f'FindFirstOf("BCS_PlayerProgressSubsystem"):AddCurrentSkillItemAllowOverLimit({SKILL})'
# trick 1 needs the player at 1 alcohol or more
TIPSY = 'FindFirstOf("BCS_MainGameSubsystem").Player.DrinkerStatus:SetCurrentAlcohol(5, false)'
HAND_SHOWN = 'Actions.State() == "SelectTrickCard" and FindFirstOf("WB_MainGame_BeforeStart_V2_C"):IsVisible()'
TAKE = 'out(table.concat(Record.Take(), string.char(10)))'
# The bout's bust state, kept in LAST_BUST when it appears: the guest's Replay clicks dialogue and skip buttons on,
# so its bust screen can be gone before a poll sees it.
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
HAND = 'FindFirstOf("WB_MainGame_BeforeStart_V2_C")'
DISCARDING = f'Actions.State() == "DrawCard" and {HAND}:IsVisible() and {HAND}.bDiscardMode'


def until_true(game, expr: str, timeout: float, what: str) -> None:
    """Call a Lua action until it returns true, clicking dialogue on meanwhile."""
    deadline = time.time() + timeout
    while time.time() < deadline:
        if game.value(expr) == 'true':
            return
        game.lua('Actions.Advance()')
        time.sleep(0.3)
    raise AssertionError(f'{game.persona}: {what}: {expr} never returned true (in {game.value("Actions.State()")})')


def first_turn(test, g) -> None:
    """The player's first turn with every kind of action but rules and discards: reroll, play, trick 1 taken back
    ("Назад"), trick 1 again on glass 2, no more tricks, glass 1."""
    test.assertTrue(harness.drive_until(g, 'Actions.DrinksOffered()', 120))
    test.assertEqual(g.value('Actions.RerollDrinks()'), 'true')
    until_true(g, 'Actions.PlayDrinks()', 20, 'play the new bottles')
    test.assertTrue(harness.drive_until(g, HAND_SHOWN, 60))
    until_true(g, 'Actions.PlayTrick(1)', 20, 'play trick 1')
    until_true(g, 'Actions.CancelTrick()', 20, 'take trick 1 back')
    until_true(g, 'Actions.PlayTrick(1)', 20, 'play trick 1 again')
    until_true(g, 'Actions.SelectGlass(2)', 20, 'give trick 1 its target')
    until_true(g, 'Actions.SkipTrick()', 30, 'no more tricks')
    test.assertTrue(harness.drive_until(g, 'Actions.GlassPickable()', 60))
    test.assertEqual(g.value('Actions.SelectGlass(1)'), 'true')


FIRST_TURN = ['drinks reroll', 'drinks play', 'trick 1', 'cancel', 'trick 1', 'target 2', 'skip', 'glass 1']


class RecordTest(harness.BoutTestCase):
    """What the human does is recorded as action strings (0.0.1: the host sends them to the guest)."""

    def test_record_matches_what_was_done(self):
        g = self.guest
        harness.load(g, 'record')
        g.lua(GIVE_TRICK_1)
        g.lua(TIPSY)
        g.lua('Record.Install()')
        self.addCleanup(g.lua, 'Record.Uninstall()')
        first_turn(self, g)
        self.assertEqual(g.lua(TAKE).splitlines(), FIRST_TURN)

    def test_record_matches_the_discards_done(self):
        g = self.guest
        harness.load(g, 'record')
        # six tricks on top of the hand: the first draw goes over the hand limit (5 on this account)
        for trick in (1, 2, 3, 1, 2, 3):
            g.lua(f'FindFirstOf("BCS_PlayerProgressSubsystem"):AddCurrentSkillItemAllowOverLimit(StaticFindObject('
                  f'"/Game/Bacchus/Gameplay/MainGame/SkillItem/DA_SkillItemV2_{trick:04d}.DA_SkillItemV2_{trick:04d}"))')
        self.assertTrue(harness.drive_until(g, DISCARDING, 240))
        g.lua('Record.Install()')
        self.addCleanup(g.lua, 'Record.Uninstall()')
        required = int(g.value(f'{HAND}.DiscardSelection:GetRequiredCount()'))
        ids = g.lua(f'local ids = {{}} {HAND}.DiscardSelection.AvailableItems:ForEach(function(_, e) '
                    'ids[#ids + 1] = e:get().SkillItemID end) out(table.concat(ids, ","))').split(',')
        # a card marked and unmarked again, then as many as the game wants
        self.assertEqual(g.value(f'Actions.DiscardTrick({ids[0]})'), 'true')
        self.assertEqual(g.value(f'Actions.UndiscardTrick({ids[0]})'), 'true')
        for trick in ids[:required]:
            self.assertEqual(g.value(f'Actions.DiscardTrick({trick})'), 'true')
        until_true(g, 'Actions.ConfirmDiscard()', 20, 'confirm the discards')
        self.assertEqual(g.lua(TAKE).splitlines(),
                         [f'discard {ids[0]}', f'undiscard {ids[0]}'] + [f'discard {t}' for t in ids[:required]] + ['confirm'])


class ReplayTest(unittest.TestCase):
    """The guest's copy repeats the host's recorded actions and ends up where the host is."""

    def setUp(self):
        self.before = saves.snapshot()
        self.host, self.guest = harness.bench()
        for g in (self.host, self.guest):
            for m in ('challenge', 'actions', 'force', 'goddess', 'snapshot', 'record', 'replay'):
                harness.load(g, m)
            if g.value('Challenge.AtTitle()') != 'true':
                g.lua('Challenge.ToTitle()')
        for g in (self.host, self.guest):
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
            g.lua('DGRNet.BlockSaves(true)')
            g.lua('Force.Install(777)')
            g.lua('Goddess.Install()')
            g.lua('Record.Install()')
            self.assertEqual(g.value('Challenge.StartNew()'), 'true')
        for g in (self.host, self.guest):
            harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)
            self.addCleanup(g.lua, 'Force.Uninstall() Goddess.Uninstall() Record.Uninstall() Replay.Clear() DONE = nil')

    def start_from_the_hosts_run(self):
        start = self.host.value('Snapshot.Take()')
        self.assertEqual(self.guest.value(f'Snapshot.Apply([[{start}]])'), 'true')

    def relay(self):
        """Move the host's new actions to the guest's replay queue and let the guest act once; what the guest's game
        did is kept in the guest's global DONE."""
        for action in self.host.lua(TAKE).splitlines():
            self.guest.lua(f'Replay.Push("{action}")')
        self.guest.lua('DONE = DONE or {} for _, a in ipairs(Replay.Tick()) do DONE[#DONE + 1] = a end')

    def assert_nothing_unexpected(self):
        self.assertEqual(self.guest.value('#Replay.Unexpected()'), '0', 'the guest did something the host did not')

    def test_replayed_trick_does_what_the_host_did(self):
        host, guest = self.host, self.guest
        host.lua(GIVE_TRICK_1)
        host.lua(TIPSY)
        self.start_from_the_hosts_run()
        first_turn(self, host)
        deadline = time.time() + 120
        past_her_pick = ('({SelectGlassBartender = true, SelectedGlassBoth = true, Cheer = true, DrawCard = true})'
                         '[Actions.State()] == true')
        while guest.value(f'Replay.Pending() == 0 and {past_her_pick}') != 'true':
            self.assertLess(time.time(), deadline, f'the guest is stuck in {guest.value("Actions.State()")} with '
                                                   f'{guest.value("Replay.Pending()")} actions left')
            self.relay()
            time.sleep(0.3)
        # the guest's game did exactly what the host's did
        self.assertEqual(guest.lua('out(table.concat(DONE, string.char(10)))').splitlines(), FIRST_TURN)
        self.assert_nothing_unexpected()
        saves.assert_saves_unchanged(self.before)

    def test_replayed_bout_matches_the_host(self):
        host, guest = self.host, self.guest
        for g in (host, guest):
            g.lua(BUST_WATCH)
        self.start_from_the_hosts_run()
        # the goddess takes the right glass in both copies (her pick is the guest's decision in PvP)
        queue_her_glass = 'if Actions.State() == "SelectGlassPlayer" then Goddess.QueueGlass(3) end'
        busts = {}
        deadline = time.time() + 1500
        while len(busts) < 2:
            self.assertLess(time.time(), deadline, f'no bust in time (busts so far: {busts})')
            if host.persona not in busts:
                host.lua(f'{queue_her_glass} Actions.AutoStep()')
            self.relay()
            guest.lua(queue_her_glass)
            for g in (host, guest):
                state = g.value('LAST_BUST')
                if state != 'nil' and g.persona not in busts:
                    busts[g.persona] = state
        self.assertEqual(busts[guest.persona], busts[host.persona])
        histories = [g.lua('out(table.concat(Force.History(), string.char(10)))', timeout=30).splitlines()
                     for g in (host, guest)]
        self.maxDiff = None
        self.assertEqual(histories[1], histories[0])
        self.assert_nothing_unexpected()
        saves.assert_saves_unchanged(self.before)


if __name__ == '__main__':
    unittest.main()
