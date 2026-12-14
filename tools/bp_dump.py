"""Reads a Blueprint function's bytecode out of a running game copy and prints it as text.

    python tools/bp_dump.py <persona> <function path> [<function path> ...]
    e.g. python tools/bp_dump.py <persona> /Game/Bacchus/Gameplay/Character/Fam/Ability/GA_Fam_SelectGlass.GA_Fam_SelectGlass_C:Select

The bytes come from DGRNet.ScriptHex (no pointer is followed in the game); references inside them (functions,
properties, objects) are raw pointers in memory, named by DGRNet.NameAt, which checks each address before reading
it. The walk follows UE4SS's KismetDebuggerMod for this engine (pointers 8 bytes, names 12 bytes, skips 4 bytes);
an opcode it does not know stops the function with "?DESYNC" instead of printing garbage.
"""
import struct
import sys

sys.path.insert(0, str(__import__('pathlib').Path(__file__).resolve().parent.parent))
from tests import harness  # noqa: E402

TOKENS = {
    0x00: 'LocalVariable', 0x01: 'InstanceVariable', 0x02: 'DefaultVariable', 0x04: 'Return', 0x06: 'Jump',
    0x07: 'JumpIfNot', 0x09: 'Assert', 0x0B: 'Nothing', 0x0C: 'NothingInt32', 0x0F: 'Let', 0x11: 'BitFieldConst',
    0x12: 'ClassContext', 0x13: 'MetaCast', 0x14: 'LetBool', 0x15: 'EndParmValue', 0x16: 'EndFunctionParms',
    0x17: 'Self', 0x18: 'Skip', 0x19: 'Context', 0x1A: 'Context_FailSilent', 0x1B: 'VirtualFunction',
    0x1C: 'FinalFunction', 0x1D: 'IntConst', 0x1E: 'FloatConst', 0x1F: 'StringConst', 0x20: 'ObjectConst',
    0x21: 'NameConst', 0x22: 'RotationConst', 0x23: 'VectorConst', 0x24: 'ByteConst', 0x25: 'IntZero',
    0x26: 'IntOne', 0x27: 'True', 0x28: 'False', 0x29: 'TextConst', 0x2A: 'NoObject', 0x2B: 'TransformConst',
    0x2C: 'IntConstByte', 0x2D: 'NoInterface', 0x2E: 'DynamicCast', 0x2F: 'StructConst', 0x30: 'EndStructConst',
    0x31: 'SetArray', 0x32: 'EndArray', 0x33: 'PropertyConst', 0x34: 'UnicodeStringConst', 0x35: 'Int64Const',
    0x36: 'UInt64Const', 0x37: 'DoubleConst', 0x38: 'Cast', 0x39: 'SetSet', 0x3A: 'EndSet', 0x3B: 'SetMap',
    0x3C: 'EndMap', 0x3D: 'SetConst', 0x3E: 'EndSetConst', 0x3F: 'MapConst', 0x40: 'EndMapConst',
    0x41: 'Vector3fConst', 0x42: 'StructMemberContext', 0x43: 'LetMulticastDelegate', 0x44: 'LetDelegate',
    0x45: 'LocalVirtualFunction', 0x46: 'LocalFinalFunction', 0x48: 'LocalOutVariable', 0x4A: 'DeprecatedOp4A',
    0x4B: 'InstanceDelegate', 0x4C: 'PushExecutionFlow', 0x4D: 'PopExecutionFlow', 0x4E: 'ComputedJump',
    0x4F: 'PopExecutionFlowIfNot', 0x50: 'Breakpoint', 0x51: 'InterfaceContext', 0x52: 'ObjToInterfaceCast',
    0x53: 'EndOfScript', 0x54: 'CrossInterfaceCast', 0x55: 'InterfaceToObjCast', 0x5A: 'WireTracepoint',
    0x5B: 'SkipOffsetConst', 0x5C: 'AddMulticastDelegate', 0x5D: 'ClearMulticastDelegate', 0x5E: 'Tracepoint',
    0x5F: 'LetObj', 0x60: 'LetWeakObjPtr', 0x61: 'BindDelegate', 0x62: 'RemoveMulticastDelegate',
    0x63: 'CallMulticastDelegate', 0x64: 'LetValueOnPersistentFrame', 0x65: 'ArrayConst', 0x66: 'EndArrayConst',
    0x67: 'SoftObjectConst', 0x68: 'CallMath', 0x69: 'SwitchValue', 0x6A: 'InstrumentationEvent',
    0x6B: 'ArrayGetByRef', 0x6C: 'ClassSparseDataVariable', 0x6D: 'FieldPathConst', 0x70: 'AutoRtfmTransact',
    0x71: 'AutoRtfmStopTransact', 0x72: 'AutoRtfmAbortIfNot',
}
T = {v: k for k, v in TOKENS.items()}
NO_OPERANDS = {'Nothing', 'EndOfScript', 'EndFunctionParms', 'EndStructConst', 'EndArray', 'EndArrayConst', 'EndSet',
               'EndMap', 'EndSetConst', 'EndMapConst', 'IntZero', 'IntOne', 'True', 'False', 'NoObject',
               'NoInterface', 'Self', 'EndParmValue', 'PopExecutionFlow', 'DeprecatedOp4A', 'WireTracepoint',
               'Tracepoint', 'Breakpoint'}


class Desync(Exception):
    pass


class Walker:
    def __init__(self, data: bytes):
        self.b, self.i, self.ptrs, self.names = data, 0, [], []

    def u(self, fmt):
        v = struct.unpack_from('<' + fmt, self.b, self.i)[0]
        self.i += struct.calcsize(fmt)
        return v

    def ptr(self):
        p = self.u('Q')
        self.ptrs.append(p)
        return f'@{p:x}' if p else 'null'

    def name(self):
        # FScriptName: ComparisonIndex, DisplayIndex, Number
        idx, _, num = self.u('I'), self.u('I'), self.u('I')
        self.names.append(idx)
        return f'%name{idx}%' + (f'_{num - 1}' if num else '')

    def list(self, end):
        out = []
        while True:
            tok, text = self.expr()
            if tok == end:
                return '(' + ', '.join(out) + ')'
            out.append(text)

    def expr(self):
        at = self.i
        op = self.u('B')
        n = TOKENS.get(op)
        if n is None or n == 'InstrumentationEvent':
            raise Desync(f'?DESYNC opcode 0x{op:02X} at {at}')
        e = self.expr
        if n in NO_OPERANDS:
            return n, {'IntZero': '0', 'IntOne': '1', 'True': 'true', 'False': 'false', 'NoObject': 'None',
                       'Self': 'self'}.get(n, n)
        if n == 'Cast':
            k = self.u('B'); return n, f'Cast<{k}>({e()[1]})'
        if n in ('ObjToInterfaceCast', 'CrossInterfaceCast', 'InterfaceToObjCast', 'MetaCast', 'DynamicCast'):
            c = self.ptr(); return n, f'{n}<{c}>({e()[1]})'
        if n == 'Let':
            p = self.ptr(); a = e()[1]; return n, f'{a} = {e()[1]}  [{p}]'
        if n in ('LetObj', 'LetWeakObjPtr', 'LetBool', 'LetDelegate', 'LetMulticastDelegate'):
            a = e()[1]; return n, f'{a} = {e()[1]}'
        if n == 'LetValueOnPersistentFrame':
            p = self.ptr(); return n, f'persistent {p} = {e()[1]}'
        if n == 'StructMemberContext':
            p = self.ptr(); return n, f'{e()[1]}.{p}'
        if n in ('Jump', 'PushExecutionFlow'):
            return n, f'{n} {self.u("I")}'
        if n == 'NothingInt32':
            return n, f'Nothing32 {self.u("i")}'
        if n == 'ComputedJump':
            return n, f'ComputedJump {e()[1]}'
        if n in ('LocalVariable', 'InstanceVariable', 'DefaultVariable', 'LocalOutVariable',
                 'ClassSparseDataVariable', 'PropertyConst'):
            pre = {'LocalVariable': 'local ', 'InstanceVariable': 'self.', 'DefaultVariable': 'default.',
                   'LocalOutVariable': 'out ', 'ClassSparseDataVariable': 'sparse.', 'PropertyConst': 'prop '}[n]
            return n, pre + self.ptr()
        if n == 'InterfaceContext':
            return n, f'iface({e()[1]})'
        if n == 'Return':
            return n, f'Return {e()[1]}'
        if n in ('CallMath', 'LocalFinalFunction', 'FinalFunction'):
            f = self.ptr(); return n, f'{f}{self.list("EndFunctionParms")}'
        if n in ('LocalVirtualFunction', 'VirtualFunction'):
            nm = self.name(); return n, f'virtual {nm}{self.list("EndFunctionParms")}'
        if n == 'CallMulticastDelegate':
            f = self.ptr(); return n, f'broadcast {f}{self.list("EndFunctionParms")}'
        if n == 'BitFieldConst':
            p = self.ptr(); return n, f'bit {p}={self.u("B")}'
        if n in ('ClassContext', 'Context', 'Context_FailSilent'):
            obj = e()[1]; skip = self.u('I'); self.ptr(); return n, f'{obj} -> {e()[1]}'
        if n in ('AddMulticastDelegate', 'RemoveMulticastDelegate'):
            a = e()[1]; return n, f'{n} {a}, {e()[1]}'
        if n == 'ClearMulticastDelegate':
            return n, f'{n} {e()[1]}'
        if n == 'IntConst':
            return n, str(self.u('i'))
        if n == 'Int64Const':
            return n, str(self.u('q'))
        if n == 'UInt64Const':
            return n, str(self.u('Q'))
        if n == 'DoubleConst':
            return n, repr(self.u('d'))
        if n == 'FloatConst':
            return n, repr(self.u('f')) + 'f'
        if n == 'SkipOffsetConst':
            return n, f'offset {self.u("I")}'
        if n == 'StringConst':
            s = bytearray()
            while (c := self.u('B')) != 0:
                s.append(c)
            return n, '"' + s.decode('latin-1') + '"'
        if n == 'UnicodeStringConst':
            s = []
            while (c := self.u('H')) != 0:
                s.append(chr(c))
            return n, 'L"' + ''.join(s) + '"'
        if n == 'TextConst':
            k = self.u('B')
            if k == 1:
                parts = [e()[1], e()[1], e()[1]]
            elif k in (2, 3):
                parts = [e()[1]]
            elif k == 4:
                parts = [self.ptr(), e()[1], e()[1]]
            else:
                parts = []
            return n, 'text(' + ', '.join(parts) + ')'
        if n == 'ObjectConst':
            return n, 'obj ' + self.ptr()
        if n in ('SoftObjectConst', 'FieldPathConst'):
            return n, f'{n}({e()[1]})'
        if n == 'NameConst':
            return n, self.name()
        if n in ('RotationConst', 'VectorConst', 'Vector3fConst'):
            # UE5 (large world coordinates) keeps rotators and vectors as doubles in script; Vector3fConst is float.
            # UE4SS's KismetDebuggerMod still reads 12 bytes here, which is why its walk drifts after a vector.
            fmt = '<3f' if n == 'Vector3fConst' else '<3d'
            v = struct.unpack_from(fmt, self.b, self.i); self.i += struct.calcsize(fmt)
            return n, ('rot' if n == 'RotationConst' else 'vec') + str(tuple(round(x, 3) for x in v))
        if n == 'TransformConst':
            self.i += 10 * 8; return n, 'transform'
        if n == 'StructConst':
            s = self.ptr(); self.u('i'); return n, f'struct {s}{self.list("EndStructConst")}'
        if n == 'SetArray':
            a = e()[1]; return n, f'{a} = [{self.list("EndArray")[1:-1]}]'
        if n in ('SetSet', 'SetMap'):
            a = e()[1]; self.u('i'); return n, f'{a} = {self.list("EndSet" if n == "SetSet" else "EndMap")}'
        if n in ('ArrayConst', 'SetConst'):
            p = self.ptr(); self.u('i'); return n, f'{n}<{p}>{self.list("EndArrayConst" if n == "ArrayConst" else "EndSetConst")}'
        if n == 'MapConst':
            k = self.ptr(); v = self.ptr(); self.u('i'); return n, f'map<{k},{v}>{self.list("EndMapConst")}'
        if n in ('ByteConst', 'IntConstByte'):
            return n, f'{self.u("B")}b'
        if n == 'JumpIfNot':
            to = self.u('I'); return n, f'JumpIfNot {to} unless {e()[1]}'
        if n == 'PopExecutionFlowIfNot':
            return n, f'PopFlowIfNot {e()[1]}'
        if n == 'Assert':
            self.u('H'); self.u('B'); return n, f'Assert {e()[1]}'
        if n == 'Skip':
            self.u('I'); return n, f'Skip {e()[1]}'
        if n == 'InstanceDelegate':
            return n, 'delegate ' + self.name()
        if n == 'BindDelegate':
            nm = self.name(); a = e()[1]; return n, f'bind {nm} {a}, {e()[1]}'
        if n == 'SwitchValue':
            cases = self.u('H'); end = self.u('I'); idx = e()[1]; out = []
            for _ in range(cases):
                v = e()[1]; self.u('I'); out.append(f'{v}: {e()[1]}')
            return n, f'switch {idx} {{{"; ".join(out)}; default: {e()[1]}}}'
        if n == 'ArrayGetByRef':
            a = e()[1]; return n, f'{a}[{e()[1]}]'
        if n == 'AutoRtfmTransact':
            self.u('i'); self.u('I'); return n, f'Transact{self.list("AutoRtfmStopTransact")}'
        if n == 'AutoRtfmStopTransact':
            self.u('i'); self.u('B'); return n, n
        if n == 'AutoRtfmAbortIfNot':
            return n, f'AbortIfNot {e()[1]}'
        raise Desync(f'?DESYNC unhandled {n} at {at}')

    def run(self):
        lines = []
        while self.i < len(self.b):
            at = self.i
            try:
                lines.append(f'{at:5} {self.expr()[1]}')
            except (Desync, struct.error) as err:
                lines.append(f'{at:5} {err}')
                break
        return lines


def dump(game, path: str) -> str:
    raw = game.lua(f'out(DGRNet.ScriptHex("{path}"))', timeout=30).strip()
    if raw.startswith('no such'):
        return raw
    w = Walker(bytes.fromhex(raw))
    lines = w.run()
    names = {}
    for p in sorted(set(w.ptrs) - {0}):
        names[p] = game.lua(f'out(DGRNet.NameAt("{p}"))', timeout=30).strip()
    text = '\n'.join(lines)
    for idx in sorted(set(w.names)):
        text = text.replace(f'%name{idx}%', game.lua(f'out(FName({idx}):ToString())', timeout=30).strip())
    for p, nm in names.items():
        short = nm.split(' ', 1)[-1]
        if nm.startswith('object '):
            short = short.split(' ', 1)[-1].rsplit('.', 1)[-1]  # drop the class, keep Outer.Name's last part
        text = text.replace(f'@{p:x}', short if nm != '?' else f'?{p:x}')
    return text


def main():
    game = harness.Game(sys.argv[1])
    for path in sys.argv[2:]:
        print(f'=== {path}')
        print(dump(game, path))


if __name__ == '__main__':
    main()
