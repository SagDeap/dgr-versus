import unittest

from tests import harness
from tests.harness import saves


class OverlayTest(unittest.TestCase):
    """Text on screen for the players (0.0.1 UI)."""

    def setUp(self):
        _, self.g = harness.bench()
        harness.load(self.g, 'overlay')
        self.addCleanup(self.g.lua, 'Overlay.Hide()')

    def test_show_puts_text_on_screen(self):
        self.assertEqual(self.g.value('Overlay.Show("DGR Versus: test 1")'), 'true')
        self.assertEqual(self.g.value('Overlay.Text()'), 'DGR Versus: test 1')
        self.g.lua('Overlay.Hide()')
        self.assertEqual(self.g.value('Overlay.Text()'), 'nil')

    def test_text_survives_a_level_change(self):
        g = self.g
        before = saves.snapshot()
        harness.load(g, 'challenge')
        if g.value('Challenge.AtTitle()') != 'true':
            self.assertEqual(g.value('Challenge.ToTitle()'), 'true')
            harness.wait_for(g, 'Challenge.AtTitle()', 'true', 90)
        self.assertEqual(g.value('Overlay.Show("across levels")'), 'true')
        g.lua('DGRNet.BlockSaves(true)')
        self.assertEqual(g.value('Challenge.StartNew()'), 'true')
        harness.wait_for(g, 'Challenge.InMainGame()', 'true', 90)
        g.lua('Overlay.Tick()')
        self.assertEqual(g.value('Overlay.Text()'), 'across levels')
        saves.assert_saves_unchanged(before)


if __name__ == '__main__':
    unittest.main()
