import time
import unittest

from tests import harness

BARTENDER_STATE = ('/Game/Bacchus/Gameplay/MainGame/State/GA_MainGameState_SelectGlassBartender.'
                   'GA_MainGameState_SelectGlassBartender_C')
# the goddess's video: the media player of the bartender's handlers that is playing now, or nil
PLAYING_MOVIE = ('(function() local p FindFirstOf("BCS_Drinker_Bartender").MediaPlayerHandlers:ForEach('
                 'function(_, e) local h = e:get() if h:IsValid() and h.Player:IsValid() and h.Player:IsPlaying() '
                 'then p = h.Player end end) return p end)()')
STATICS = 'StaticFindObject("/Script/Engine.Default__GameplayStatics")'
WORLD_TIME = f'{STATICS}:GetTimeSeconds(FindFirstOf("PlayerController"))'


class GateTest(harness.BoutTestCase):
    """Holding the guest's match at a sync point until the host's data arrives (spike 1)."""

    def setUp(self):
        super().setUp()
        harness.load(self.guest, 'gate')
        # a failed test must not leave the copy held
        self.addCleanup(self.guest.lua, 'Gate.Release("t")')

    def test_hold_freezes_state_machine(self):
        g = self.guest
        # the first turn's tutorial still talks while glasses are selectable; GlassPickable waits for it
        self.assertTrue(harness.drive_until(g, 'Actions.GlassPickable()', 120))
        # hold the moment the goddess's turn starts, before her AI can pick; disarmed even if the test fails, or
        # the next test's goddess turn would be held for a minute
        self.addCleanup(g.lua, 'T_GATE_ARM = false')
        g.lua(f'if not T_GATE_NOTIFY then T_GATE_NOTIFY = true NotifyOnNewObject("{BARTENDER_STATE}", '
              'function() if T_GATE_ARM then T_GATE_ARM = false Gate.Hold("t", 60000) end end) end '
              'T_GATE_ARM = true')
        self.assertEqual(g.value('Actions.SelectGlass(1)'), 'true')
        harness.wait_for(g, 'Gate.IsHeld()', 'true', 30)
        harness.wait_for(g, 'Actions.State()', 'SelectGlassBartender', 5)
        time.sleep(5)
        self.assertEqual(g.value('Actions.State()'), 'SelectGlassBartender')
        g.lua('Gate.Release("t")')
        self.assertEqual(g.value('Gate.IsHeld()'), 'false')
        harness.wait_for(g, 'Actions.State() ~= "SelectGlassBartender"', 'true', 5)

    def test_hold_times_out(self):
        g = self.guest
        g.lua('Gate.Hold("t", 2000)')
        self.assertEqual(g.value('Gate.IsHeld()'), 'true')
        time.sleep(3)
        self.assertEqual(g.value('Gate.IsHeld()'), 'false')
        self.assertGreater(self.world_seconds_in(1.0), 0.5, 'the world stands still after the timeout')

    def test_hold_survives_the_game_unpausing(self):
        g = self.guest
        g.lua('Gate.Hold("t", 60000)')
        # what the game's own pause menu does when it closes
        g.lua(f'{STATICS}:SetGamePaused(FindFirstOf("PlayerController"), false)')
        time.sleep(0.5)
        self.assertLess(self.world_seconds_in(1.0), 0.1, 'the world runs while held')

    def test_media_resumes_after_release(self):
        g = self.guest
        # her standby video plays from the start of the bout; while held it is paused, so remember the player
        harness.wait_for(g, f'{PLAYING_MOVIE} ~= nil', 'true', 30)
        g.lua(f'T_MOVIE = {PLAYING_MOVIE}')
        ticks = 'T_MOVIE:GetTime().Ticks'  # 100 ns
        g.lua('Gate.Hold("t", 60000)')
        time.sleep(0.5)
        held = int(g.value(ticks))
        time.sleep(2)
        self.assertEqual(int(g.value(ticks)), held, 'the goddess video plays on while held')
        g.lua('Gate.Release("t")')
        time.sleep(1)
        # a looping video may wrap around, so "runs" means "changed", not "grew"
        self.assertNotEqual(int(g.value(ticks)), held, 'the goddess video stays frozen after release')

    def world_seconds_in(self, seconds: float) -> float:
        before = float(self.guest.value(WORLD_TIME))
        time.sleep(seconds)
        return float(self.guest.value(WORLD_TIME)) - before



class GateLoopTest(unittest.TestCase):
    """The hold loop ends with the last hold. This UE4SS keeps a LoopInGameThreadWithDelay loop running whatever its
    callback returns, so a loop that only returns true would pile up one more per hold (final review)."""

    def test_no_loop_runs_after_release(self):
        _, g = harness.bench()
        harness.load(g, 'gate')
        self.addCleanup(g.lua, 'Gate.Release("t")')
        for _ in range(3):
            g.lua('Gate.Hold("t", 60000)')
            time.sleep(0.3)
            g.lua('Gate.Release("t")')
        time.sleep(0.5)
        ticks = int(g.value('Gate.Ticks()'))
        time.sleep(1)
        self.assertEqual(int(g.value('Gate.Ticks()')), ticks, 'a hold loop still runs with nothing held')


if __name__ == '__main__':
    unittest.main()
