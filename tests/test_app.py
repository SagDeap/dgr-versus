import unittest

from tests import harness
from tests.harness import saves
from tests.test_match import MODULES

# main.lua's 100 ms loop as the tests run it in each copy; an error stops it and is kept in APP_ERROR (by
# CancelDelayedAction: this UE4SS keeps a loop running whatever its callback returns)
APP_LOOP = '''APP_LOOP_ON, APP_ERROR = true, nil
if not APP_LOOP_RUNNING then
    APP_LOOP_RUNNING = true
    APP_LOOP_HANDLE = LoopInGameThreadWithDelay(100, function()
        if not APP_LOOP_ON then APP_LOOP_RUNNING = false CancelDelayedAction(APP_LOOP_HANDLE) return end
        local ok, err = pcall(App.Tick)
        if not ok then
            APP_ERROR, APP_LOOP_ON, APP_LOOP_RUNNING = tostring(err), false, false
            CancelDelayedAction(APP_LOOP_HANDLE)
            return
        end
        return false
    end)
end'''


def load_app(test, game) -> None:
    for m in MODULES + ('overlay', 'shield', 'app'):
        harness.load(game, m)
    test.addCleanup(game.lua, 'APP_LOOP_ON = false Match.End() Overlay.Hide() Shield.Down()')


class AppTest(unittest.TestCase):
    """The keys and texts two players use to meet and play (F7 host, F8 + code join, F9, J/K/L)."""

    def setUp(self):
        self.before = saves.snapshot()
        self.host, self.guest = harness.bench()
        for g in (self.host, self.guest):
            load_app(self, g)
            if g.value('Challenge.AtTitle()') != 'true':
                g.lua('Challenge.ToTitle()')
        for g in (self.host, self.guest):
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
            g.lua(APP_LOOP)

    def meet_by_keys(self):
        """F7 on the host; F8 and the code's digits on the guest (no Enter: the game's menu takes it); both reach a
        bout."""
        self.assertEqual(self.host.value('App.Text()'), 'DGR Versus 0.0.1: F7 host a match, F8 join by code')
        self.host.lua('App.OnHostKey()')
        code = self.host.value('App.Status().code')
        self.assertRegex(code, r'^[1-9][0-9]{3}$')
        self.assertEqual(self.host.value('App.Text()'), f'Code: {code} - waiting for the goddess player (F9 cancel)')
        self.guest.lua('App.OnJoinKey()')
        self.guest.lua(f'App.OnDigit({code[0]}) App.OnDigit({code[1]})')
        self.assertEqual(self.guest.value('App.Text()'),
                         f'Join: type the code {code[:2]}__ (F9 cancel)')
        self.guest.lua(f'App.OnDigit({code[2]}) App.OnDigit({code[3]})')
        # the fourth digit starts the join
        self.assertEqual(self.guest.value('App.Status().screen'), 'joining')
        for g in (self.host, self.guest):
            harness.wait_for(g, 'APP_ERROR == nil and Match.Status().phase', 'bout', 90)

    def test_keys_host_and_join_reach_a_bout(self):
        self.meet_by_keys()
        self.assertTrue(self.guest.value('App.Text()').startswith('You are the goddess - bout 1'),
                        self.guest.value('App.Text()'))
        self.assertTrue(self.host.value('App.Text()').startswith('You are the human - bout 1'),
                        self.host.value('App.Text()'))
        # clicks on the goddess's copy reach nothing while the match runs
        self.assertEqual(self.guest.value('Shield.IsUp()'), 'true')
        self.assertEqual(self.host.value('Shield.IsUp()'), 'false')
        # F9 stops the match in both copies; F9 again puts it away
        self.host.lua('App.OnCancelKey()')
        for g in (self.host, self.guest):
            harness.wait_for(g, 'Match.Status().phase', 'stopped', 15)
            self.assertTrue(g.value('App.Text()').startswith('Match stopped: the human player left.'))
            self.assertEqual(g.value('Shield.IsUp()'), 'false', g.persona)
            g.lua('App.OnCancelKey()')
            self.assertEqual(g.value('Link.State()'), 'idle')
        saves.assert_saves_unchanged(self.before)

    def test_key_presses_wait_for_the_game_thread(self):
        # key callbacks run off the game thread, so a press only queues its handler; App.Tick runs it
        self.assertEqual(self.guest.value('(function() KEY_RAN = false App.Key(function() KEY_RAN = true end) '
                                          'return KEY_RAN end)()'), 'false')
        harness.wait_for(self.guest, 'KEY_RAN', 'true', 5)

    def test_glass_key_outside_her_turn_is_ignored(self):
        self.meet_by_keys()
        # the host's human does nothing yet, so her turn cannot have come
        self.assertEqual(self.guest.value('App.OnGlassKey(2)'), 'false')
        self.assertNotEqual(self.guest.value('Goddess.LastResult()'), 'queued')
        saves.assert_saves_unchanged(self.before)


class AppOutsideTitleTest(harness.BoutTestCase):
    """F7 / F8 in a running bout do nothing but say so."""

    def test_keys_outside_title_are_ignored(self):
        g = self.guest
        load_app(self, g)
        g.lua('App.OnHostKey()')
        self.assertEqual(g.value('Link.State()'), 'idle')
        self.assertEqual(g.value('App.Text()'), 'F7 / F8 work only from the title screen')
        g.lua('App.OnJoinKey()')
        self.assertEqual(g.value('App.Status().screen'), 'idle')


if __name__ == '__main__':
    unittest.main()
