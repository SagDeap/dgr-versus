import hashlib
import shutil
import unittest

from tests import harness  # noqa: F401  (puts tools/ on sys.path)
import saves


class SavesTest(unittest.TestCase):
    def test_snapshot_covers_known_files(self):
        snap = saves.snapshot()
        for key in ('host/GameData.sav', 'host/SystemData.sav', 'sandbox/ChallengeData.sav'):
            self.assertIn(key, snap)

    def test_backup_roundtrip(self):
        snap = saves.snapshot()
        folder = saves.backup('t')
        try:
            copied = {
                f'{side.name}/{f.name}': hashlib.sha256(f.read_bytes()).hexdigest()
                for side in folder.iterdir() for f in side.iterdir()
            }
            self.assertEqual(copied, snap)
        finally:
            shutil.rmtree(folder)

    def test_restore_refuses_while_game_running(self):
        with self.assertRaises(RuntimeError):
            saves.restore(saves.ROOT / 'backups' / 'does-not-matter')

    def test_assert_detects_new_file(self):
        before = saves.snapshot()
        probe = saves.SAVE_DIRS['sandbox'] / 'dgr_test_probe.tmp'
        probe.write_bytes(b'probe')
        try:
            with self.assertRaises(AssertionError) as ctx:
                saves.assert_saves_unchanged(before)
            self.assertIn('dgr_test_probe.tmp', str(ctx.exception))
        finally:
            probe.unlink()


if __name__ == '__main__':
    unittest.main()
