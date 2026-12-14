import json
import os
import subprocess
import unittest

from tests import harness


def tracked_texts() -> dict[str, str]:
    """Every tracked file that reads as UTF-8 text, by its repo path."""
    paths = subprocess.run(['git', 'ls-files', '-z'], cwd=harness.ROOT, capture_output=True, check=True,
                           text=True).stdout.split('\0')
    texts = {}
    for p in filter(None, paths):
        try:
            texts[p] = (harness.ROOT / p).read_text(encoding='utf-8')
        except (UnicodeDecodeError, FileNotFoundError):
            pass
    return texts


class RepoTest(unittest.TestCase):
    """The repository is public: nothing that names this machine's user or the bench's Steam accounts (no game
    needed)."""

    def test_tracked_files_name_no_local_user_or_bench_account(self):
        names = {os.environ.get('USERNAME', '')}
        bench = harness.ROOT / 'tests' / 'bench.json'
        if bench.exists():
            cfg = json.loads(bench.read_text(encoding='utf-8'))
            names |= {cfg['host'], cfg['guest']}
        names = {n.lower() for n in names if len(n) >= 3}
        found = sorted(f'{path}: {name}' for path, text in tracked_texts().items() for name in names
                       if name in text.lower())
        self.assertEqual(found, [])

    def test_bench_config_is_local(self):
        tracked = tracked_texts()
        self.assertNotIn('tests/bench.json', set(tracked))
        self.assertEqual(set(json.loads(tracked['tests/bench.example.json'])), {'host', 'guest'})


if __name__ == '__main__':
    unittest.main()
