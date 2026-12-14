import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
FORBIDDEN = re.compile(r'\b(LoopAsync|ExecuteAsync|ExecuteWithDelay|RegisterKeyBindAsync)\s*\(')
COMMENT = re.compile(r'^\s*--')


class LuaRulesTest(unittest.TestCase):
    def test_key_binds_only_queue(self):
        """UE4SS runs RegisterKeyBind callbacks on its own event-loop thread, not the game thread: the PvP app's
        keys only queue their handler (App.Key), and App.Tick runs it on the game thread (final review)."""
        main = (ROOT / 'mods' / 'DGRVersus' / 'Scripts' / 'main.lua').read_text(encoding='utf-8')
        binds = [line for line in main.splitlines() if 'RegisterKeyBind(' in line and not COMMENT.match(line)]
        self.assertTrue(binds)
        self.assertEqual([b for b in binds if 'App.Key(' not in b], [])

    def test_no_async_lua_apis(self):
        """Lua off the game thread corrupted a lua_State and crashed the game (2026-12-12)."""
        hits = []
        for path in sorted((ROOT / 'mods').rglob('*.lua')):
            for n, line in enumerate(path.read_text(encoding='utf-8').splitlines(), 1):
                if not COMMENT.match(line) and FORBIDDEN.search(line):
                    hits.append(f'{path.relative_to(ROOT)}:{n}: {line.strip()}')
        self.assertEqual(hits, [], 'background-thread Lua APIs found:\n' + '\n'.join(hits))


if __name__ == '__main__':
    unittest.main()
