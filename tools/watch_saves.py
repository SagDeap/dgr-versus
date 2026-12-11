"""Print every change in both save folders (every 200 ms) for a given number of seconds.

Usage: python tools/watch_saves.py <seconds>
"""
import datetime
import sys
import time

import saves


def main() -> None:
    sys.stdout.reconfigure(encoding='utf-8', errors='replace', line_buffering=True)
    seconds = float(sys.argv[1]) if len(sys.argv) > 1 else 60
    last = saves.snapshot()
    print(f'{datetime.datetime.now():%H:%M:%S.%f} watching {len(last)} files for {seconds:.0f} s')
    deadline = time.time() + seconds
    while time.time() < deadline:
        time.sleep(0.2)
        now = saves.snapshot()
        for key in sorted(now.keys() | last.keys()):
            if now.get(key) != last.get(key):
                what = 'new' if key not in last else 'removed' if key not in now else 'changed'
                print(f'{datetime.datetime.now():%H:%M:%S.%f} {what:8s} {key}')
        last = now
    print(f'{datetime.datetime.now():%H:%M:%S.%f} done')


if __name__ == '__main__':
    main()
