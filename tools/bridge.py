"""Send a Lua snippet to the running game via the DGRBridge mod and print the result.

Usage: python tools/bridge.py "out(1+1)"      or      python tools/bridge.py -f snippet.lua
"""
import os, sys, time, uuid

BRIDGE = os.path.join(os.path.dirname(os.path.abspath(__file__)), '..', 'bridge')
IN_PATH = os.path.join(BRIDGE, 'in.lua')
OUT_PATH = os.path.join(BRIDGE, 'out.txt')


def send(code, timeout=15.0):
    os.makedirs(BRIDGE, exist_ok=True)
    rid = uuid.uuid4().hex[:8]
    tmp = IN_PATH + '.tmp'
    with open(tmp, 'w', encoding='utf-8') as f:
        f.write(f'--#{rid}\n{code}\n')
    os.replace(tmp, IN_PATH)
    marker = f'--done #{rid}--'
    deadline = time.time() + timeout
    while time.time() < deadline:
        try:
            with open(OUT_PATH, encoding='utf-8', errors='replace') as f:
                text = f.read()
            if marker in text:
                return text.replace(marker, '').rstrip()
        except FileNotFoundError:
            pass
        time.sleep(0.1)
    return f'TIMEOUT: no answer for #{rid} (is the game running with DGRBridge?)'


if __name__ == '__main__':
    sys.stdout.reconfigure(encoding='utf-8', errors='replace')
    if len(sys.argv) >= 3 and sys.argv[1] == '-f':
        code = open(sys.argv[2], encoding='utf-8').read()
    else:
        code = ' '.join(sys.argv[1:])
    print(send(code))
