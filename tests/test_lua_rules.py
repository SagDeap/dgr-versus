import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[1]
FORBIDDEN = re.compile(r'\b(LoopAsync|ExecuteAsync|ExecuteWithDelay|RegisterKeyBindAsync)\s*\(')
COMMENT = re.compile(r'^\s*--')


class LuaRulesTest(unittest.TestCase):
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
