"""Minimal x64 minidump triage: exception, faulting module/offset, thread name, heuristic stack scan.

Usage: python tools/minidump_triage.py <file.dmp> [stack_words]
"""
import struct, sys

path = sys.argv[1]
SCAN_WORDS = int(sys.argv[2]) if len(sys.argv) > 2 else 4096
data = open(path, 'rb').read()

sig, ver, nstreams, dir_rva = struct.unpack_from('<4sIII', data, 0)
assert sig == b'MDMP', 'not a minidump'
streams = {}
for i in range(nstreams):
    stype, size, rva = struct.unpack_from('<III', data, dir_rva + i * 12)
    streams[stype] = (size, rva)


def mdstring(rva):
    n, = struct.unpack_from('<I', data, rva)
    return data[rva + 4: rva + 4 + n].decode('utf-16-le')


modules = []
size, rva = streams[4]
n, = struct.unpack_from('<I', data, rva)
for i in range(n):
    off = rva + 4 + i * 108
    base, msize, _, _, name_rva = struct.unpack_from('<QIIII', data, off)
    modules.append((base, base + msize, mdstring(name_rva).split('\\')[-1]))


def where(addr):
    for lo, hi, name in modules:
        if lo <= addr < hi:
            return f'{name}+0x{addr - lo:x}'
    return None


thread_names = {}
if 24 in streams:
    size, rva = streams[24]
    n, = struct.unpack_from('<I', data, rva)
    for i in range(n):
        tid, name_rva = struct.unpack_from('<IQ', data, rva + 4 + i * 12)
        thread_names[tid] = mdstring(name_rva)

threads = {}
size, rva = streams[3]
n, = struct.unpack_from('<I', data, rva)
for i in range(n):
    off = rva + 4 + i * 48
    tid, _, _, _, teb, stk_start, stk_size, stk_rva, ctx_size, ctx_rva = struct.unpack_from('<IIIIQQIIII', data, off)
    threads[tid] = dict(stack_start=stk_start, stack_size=stk_size, stack_rva=stk_rva, ctx_rva=ctx_rva)

size, rva = streams[6]
tid, = struct.unpack_from('<I', data, rva)
code, flags, _, addr, nparams = struct.unpack_from('<IIQQI', data, rva + 8)
params = struct.unpack_from('<15Q', data, rva + 8 + 32)[:nparams]
ctx_size, ctx_rva = struct.unpack_from('<II', data, rva + 8 + 152)
rsp, = struct.unpack_from('<Q', data, ctx_rva + 0x98)
rip, = struct.unpack_from('<Q', data, ctx_rva + 0xF8)

print(f'exception code : 0x{code:08X}  params: {[hex(p) for p in params]}')
print(f'fault address  : 0x{addr:x}  -> {where(addr)}')
print(f'faulting thread: {tid} "{thread_names.get(tid, "?")}"')
print(f'rip {where(rip)}  rsp 0x{rsp:x}')

t = threads[tid]
start = max(rsp, t['stack_start'])
first = t['stack_rva'] + (start - t['stack_start'])
end = t['stack_rva'] + t['stack_size']
print('stack scan (return-address candidates, innermost first):')
shown = 0
last = None
for off in range(first, min(end, first + SCAN_WORDS * 8), 8):
    v, = struct.unpack_from('<Q', data, off)
    w = where(v)
    if w and w != last and not w.startswith(('ntdll', 'KERNEL', 'kernel', 'ucrtbase')) or (w and 'UE4SS' in w):
        print('   ', w)
        last = w
        shown += 1
        if shown >= 60:
            break

print('\nmodules of interest:')
for lo, hi, name in modules:
    if any(k in name for k in ('UE4SS', 'PUKEY', 'dwmapi', 'lua')):
        print(f'   {name:50s} 0x{lo:x}-0x{hi:x}')
print('\nthreads named:', len(thread_names))
for t_id, nm in list(thread_names.items())[:6]:
    print('   ', t_id, nm)
