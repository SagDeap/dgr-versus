import json
import pathlib
import tempfile
import threading
import time
import unittest

from tests.harness import bridge


class BridgeDiscoveryTest(unittest.TestCase):
    """Finding a copy by its alive file; no game needed."""

    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.dir = pathlib.Path(tmp.name)
        old, bridge.BRIDGE = bridge.BRIDGE, self.dir
        self.addCleanup(setattr, bridge, 'BRIDGE', old)

    def test_find_waits_out_a_half_written_alive_file(self):
        # DGRBridge rewrites its alive file every 2 s (truncate, then write): a read in between finds it empty
        alive = self.dir / 'x-0000.alive.json'
        alive.write_text('', encoding='utf-8')

        def finish():
            alive.write_text(json.dumps({'persona': 'x', 'dir': 'x-0000', 't': int(time.time())}), encoding='utf-8')
        timer = threading.Timer(0.5, finish)
        timer.start()
        self.addCleanup(timer.join)
        self.addCleanup(timer.cancel)
        self.assertEqual(bridge.find('x', wait_s=3), self.dir / 'x-0000')

    def test_find_gives_up_on_a_copy_that_is_not_running(self):
        started = time.time()
        self.assertIsNone(bridge.find('nobody', wait_s=0.5))
        self.assertLess(time.time() - started, 2)


if __name__ == '__main__':
    unittest.main()
