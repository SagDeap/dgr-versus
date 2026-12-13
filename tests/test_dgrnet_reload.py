import subprocess
import time
import unittest

from tests import harness
import saves

# The guest copy runs in Sandboxie, which renames the classes of sandboxed windows.
GUEST_WINDOW = 'Sandbox:DefaultBox:UnrealWindow'


class DGRNetReloadTest(unittest.TestCase):
    """UE4SS hot reload (Ctrl+R) reinstalls every mod and frees C++ mod DLLs. DGRNet's file detours and its
    AsyncSaveData swap point into DGRNet.dll, and a reload in the middle of a PvP match must not let saves through,
    so the game must keep running and DGRNet keep blocking after it."""

    def test_game_survives_hot_reload(self):
        _, g = harness.bench()
        before = saves.snapshot()
        g.lua('DGRNet.BlockSaves(true)')
        g.lua('DGR_BEFORE_RELOAD = true')
        try:
            subprocess.run(['powershell', '-NoProfile', '-File', str(harness.ROOT / 'tools' / 'game_keys.ps1'),
                            '-WindowClass', GUEST_WINDOW, '-Keys', 'ctrl+R'], check=True, capture_output=True)

            # a reload gives the bridge a fresh Lua state, so the marker is gone once it answers again
            deadline = time.time() + 60
            while value_or_none(g, 'DGR_BEFORE_RELOAD') != 'nil':
                if time.time() > deadline:
                    self.fail(f'{g.persona} did not come back from the hot reload within 60 s (crashed?)')
                time.sleep(1)

            self.assertEqual(g.value('DGRNet.Version()'), '0.1.0')
            self.assertEqual(g.value('DGRNet.SavesBlocked()'), 'true')
            # the AsyncSaveData gate still swallows calls
            swallowed = int(g.value('DGRNet.BlockedSaves()'))
            g.lua('FindFirstOf("BCS_PlayerProgressSubsystem"):AsyncSaveData()')
            self.assertEqual(int(g.value('DGRNet.BlockedSaves()')), swallowed + 1)
            # file calls still go through the detours
            g.lua('DGRNet.ClearFileJournal()')
            g.lua('local f = io.open(DGRNet.SaveDir() .. "gamedata.sav", "rb"); if f then f:close() end')
            self.assertIn('gamedata.sav', g.value('DGRNet.FileJournal()'))
        finally:
            try:
                g.lua('DGRNet.BlockSaves(false)')
            except TimeoutError:
                pass  # the copy is gone; nothing left to unblock
        saves.assert_saves_unchanged(before)


def value_or_none(game, expr):
    try:
        return game.value(expr)
    except TimeoutError:
        return None


if __name__ == '__main__':
    unittest.main()
