import re
import unittest

from tests import harness
from tests.harness import bridge


class BenchTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.host, cls.guest = harness.bench()

    def test_both_instances_alive(self):
        self.assertLessEqual({self.host.persona, self.guest.persona}, set(bridge.instances()))

    def test_each_instance_reports_own_persona(self):
        expr = 'FindFirstOf("PlayerState"):GetPlayerName():ToString()'
        self.assertEqual(self.host.value(expr), self.host.persona)
        self.assertEqual(self.guest.value(expr), self.guest.persona)

    def test_globals_are_isolated(self):
        self.host.lua('DGR_T = "h"')
        self.guest.lua('DGR_T = "g"')
        self.assertEqual(self.host.value('DGR_T'), 'h')
        self.assertEqual(self.guest.value('DGR_T'), 'g')

    def test_lua_errors_raise(self):
        with self.assertRaisesRegex(RuntimeError, 'RUNTIME ERROR'):
            self.host.lua('error("boom")')
        with self.assertRaisesRegex(RuntimeError, 'COMPILE ERROR'):
            self.host.lua('this is not lua')

    def test_instance_dir_is_ascii(self):
        spaced = self.host.value('DGR_InstanceDir("Сере на")')
        underscored = self.host.value('DGR_InstanceDir("Сере_на")')
        self.assertRegex(spaced, r'^[A-Za-z0-9_-]+-[0-9a-f]{8}$')
        self.assertNotEqual(spaced, underscored)


if __name__ == '__main__':
    unittest.main()
