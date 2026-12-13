import unittest

from tests import harness
from tests.harness import bridge  # noqa: F401
import saves

# Ending that unlocks endless mode (UBCS_MainGameRuleDataAsset::ChallengeUnlockEndingID).
UNLOCK_ENDING = 10


class SaveBlockTest(unittest.TestCase):
    """Runs in the Sandboxie copy. Test 1 proves blocking before test 2 touches save data in memory."""

    @classmethod
    def setUpClass(cls):
        _, cls.guest = harness.bench()
        harness.load(cls.guest, 'challenge')

    def to_title(self):
        g = self.guest
        if g.value('Challenge.AtTitle()') != 'true':
            self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)

    def start_blocked_run(self):
        g = self.guest
        self.to_title()
        g.lua('DGRNet.BlockSaves(true)')
        self.assertEqual(g.value('Challenge.StartNew()'), 'true')
        harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)

    def test_1_blocked_challenge_start_leaves_saves_untouched(self):
        g = self.guest
        before = saves.snapshot()
        redirected_before = int(g.value('DGRNet.RedirectedFiles()'))
        try:
            self.start_blocked_run()
            self.to_title()
        finally:
            g.lua('DGRNet.BlockSaves(false)')
        saves.assert_saves_unchanged(before)
        # StartChallengeFromTitle writes ChallengeData.sav natively; the write must have gone to the shadow folder
        self.assertGreater(int(g.value('DGRNet.RedirectedFiles()')), redirected_before)
        shadow = g.value('DGRNet.ShadowDir()')
        exists = f'(function() local f = io.open([[{shadow}challengedata.sav]], "rb"); if f then f:close() end; return f ~= nil end)()'
        self.assertEqual(g.value(exists), 'true')

    def test_2_challenge_starts_when_locked(self):
        g = self.guest
        before = saves.snapshot()
        self.to_title()
        g.lua('DGRNet.BlockSaves(true)')
        endings = 'FindFirstOf("BCS_PlayerProgressSubsystem").NormalSaveData.AchievedEndingIDs'
        relock = f'local a = {endings}; for i = 1, #a do if a[i] == {UNLOCK_ENDING} then a[i] = -1 end end'
        unlock = f'local a = {endings}; for i = 1, #a do if a[i] == -1 then a[i] = {UNLOCK_ENDING} end end'
        try:
            g.lua(relock)
            self.assertEqual(g.value('FindFirstOf("BCS_PlayerProgressSubsystem"):IsChallengeUnlocked()'), 'false')
            self.assertEqual(g.value('Challenge.StartNew()'), 'true')
            harness.wait_for(g, 'Challenge.InMode()', 'true', 30)
            harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)
            self.to_title()
        finally:
            g.lua(unlock)
            g.lua('DGRNet.BlockSaves(false)')
        self.assertEqual(g.value('FindFirstOf("BCS_PlayerProgressSubsystem"):IsChallengeUnlocked()'), 'true')
        saves.assert_saves_unchanged(before)


if __name__ == '__main__':
    unittest.main()
