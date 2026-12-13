import unittest

from tests import harness


class DGRNetLoadTest(unittest.TestCase):
    """The DGRNet C++ mod is loaded in both game copies and exposes its Lua table."""

    @classmethod
    def setUpClass(cls):
        cls.copies = harness.bench()

    def test_dgrnet_version(self):
        for game in self.copies:
            with self.subTest(copy=game.persona):
                self.assertEqual(game.value('DGRNet.Version()'), '0.1.0')
                self.assertEqual(game.value('DGRNet.UE4SSCommit()'), '69732ea2')


if __name__ == '__main__':
    unittest.main()
