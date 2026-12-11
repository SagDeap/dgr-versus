import unittest

from tests import harness


class ChallengeTest(unittest.TestCase):
    """Runs in the Sandboxie copy (test account). Save blocking arrives with DGRNet (task 8)."""

    @classmethod
    def setUpClass(cls):
        _, cls.guest = harness.bench()
        harness.load(cls.guest, 'challenge')

    def test_round_trip_title_challenge_title(self):
        g = self.guest
        if g.value('Challenge.AtTitle()') != 'true':
            self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)

        self.assertEqual(g.value('Challenge.StartNew()'), 'true')
        harness.wait_for(g, 'Challenge.InMode()', 'true', 30)
        harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)

        self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
        harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
        self.assertEqual(g.value('Challenge.InMainGame()'), 'false')


if __name__ == '__main__':
    unittest.main()
