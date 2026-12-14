import unittest

from tests import harness
import saves


class ChallengeTest(unittest.TestCase):
    """Runs in the Sandboxie copy (test account)."""

    @classmethod
    def setUpClass(cls):
        _, cls.guest = harness.bench()
        harness.load(cls.guest, 'challenge')

    def to_title(self):
        g = self.guest
        if g.value('Challenge.AtTitle()') != 'true':
            self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)

    def test_start_refuses_while_saves_are_allowed(self):
        # starting an endless run writes saves natively, so it only runs behind DGRNet.BlockSaves
        g = self.guest
        self.to_title()
        g.lua('DGRNet.BlockSaves(false)')
        with self.assertRaisesRegex(RuntimeError, 'block saves'):
            g.value('Challenge.StartNew()')
        self.assertEqual(g.value('Challenge.AtTitle()'), 'true')

    def test_start_refuses_without_a_working_save_guard(self):
        # BlockSaves only sets a flag; if DGRNet could not install its save guard, starting a run would let the game
        # write the host's progress over this account's saves (final review)
        g = self.guest
        self.to_title()
        g.lua('DGRNet.BlockSaves(true) DGR_GUARD_READY = DGRNet.SaveGuardReady '
              'DGRNet.SaveGuardReady = function() return false end')
        self.addCleanup(self.to_title)
        self.addCleanup(g.lua, 'DGRNet.SaveGuardReady = DGR_GUARD_READY DGRNet.BlockSaves(false)')
        self.assertEqual(g.value('Challenge.StartNew()'), 'false')
        self.assertEqual(g.value('Challenge.AtTitle()'), 'true')

    def test_round_trip_title_challenge_title(self):
        g = self.guest
        before = saves.snapshot()
        self.to_title()
        g.lua('DGRNet.BlockSaves(true)')
        try:
            self.assertEqual(g.value('Challenge.StartNew()'), 'true')
            harness.wait_for(g, 'Challenge.InMode()', 'true', 30)
            harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)

            self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
            self.assertEqual(g.value('Challenge.InMainGame()'), 'false')
        finally:
            g.lua('DGRNet.BlockSaves(false)')
        saves.assert_saves_unchanged(before)


if __name__ == '__main__':
    unittest.main()
