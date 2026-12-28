#!/usr/bin/env python3
"""simt.py gen <seed> <count> <out.hex> <out.trace>: random SIMT program for MIST-EP2 and the expected register writes.

The model below is written from the description of the instructions, not from the RTL. The program ends with a read of every
register of every lane and a store of 1 to tohost. Trace lines: pc, instruction, register, value, for each instruction that writes x[rd]."""
import random, sys
M = 0xFFFFFFFF
def r_type(f7, rs2, rs1, f3, rd, op): return f7 << 25 | rs2 << 20 | rs1 << 15 | f3 << 12 | rd << 7 | op
OPS = {0x10: lambda a, b: a + b, 0x11: lambda a, b: a - b, 0x12: lambda a, b: a & b, 0x13: lambda a, b: a | b,
       0x14: lambda a, b: a ^ b, 0x15: lambda a, b: a << (b % 32), 0x16: lambda a, b: a * b}
def signed(v): return v - (1 << 32) if v >> 31 else v
class Model:
    def __init__(s): s.reg = [[0] * 32 for _ in range(8)]; s.mask = [False] * 8; s.stack = []; s.pc = 0; s.code = []; s.trace = []
    def put(s, lane, rd, v):
        if lane or rd: s.reg[lane][rd] = v & M
    def emit(s, ins, wrote):
        rd = ins >> 7 & 31; s.code.append(ins)
        if wrote and rd: s.trace.append(f'{s.pc:08x} {ins:08x} {rd:2d} {s.reg[0][rd]:08x}')
        s.pc += 4
    def li(s, rd, v):
        v &= M; lo = (v & 0xFFF) - ((v & 0x800) << 1); hi = (v - lo) & M
        s.put(0, rd, hi); s.emit(hi | rd << 7 | 0x37, True); s.put(0, rd, v); s.emit((lo & 0xFFF) << 20 | rd << 15 | rd << 7 | 0x13, True)
    def simt(s, f7, rd, rs1, rs2):
        a = [l[rs1] for l in s.reg]; b = [l[rs2] for l in s.reg]; x1, x2 = a[0], b[0]; wrote = False; on = list(s.mask); sel = x2 % 8
        bits = lambda v: [bool(v >> i & 1) for i in range(8)]
        def push():
            if len(s.stack) < 4: s.stack.append(list(s.mask))
        if f7 in OPS: new = [OPS[f7](p, q) for p, q in zip(a, b)]
        elif f7 == 1: new = [x1] * 8
        elif f7 == 0x22: new = [a[i + sel] if i + sel < 8 else a[i] for i in range(8)]
        else: new = None
        if new:
            for i in range(8):
                if on[i]: s.put(i, rd, new[i])
            wrote = on[0]
        elif f7 == 0: s.mask = bits(x1)
        elif f7 == 2: s.put(sel, rd, x1); wrote = sel == 0
        elif f7 == 0x20: s.put(0, rd, sum(v for v, e in zip(a, on) if e)); wrote = True
        elif f7 == 0x21: s.put(0, rd, a[sel]); wrote = True
        elif f7 == 0x30:
            push(); s.mask = [e and signed(v) < signed(x2) for e, v in zip(on, a)]; s.put(0, rd, sum(e << i for i, e in enumerate(s.mask))); wrote = True
        elif f7 == 0x31: push(); s.mask = bits(x1)
        elif f7 == 0x32:
            if s.stack: s.mask = [p and not e for p, e in zip(s.stack[-1], on)]
        elif f7 == 0x33:
            if s.stack: s.mask = s.stack.pop()
        s.emit(r_type(f7, rs2, rs1, 0, rd, 0x0B), wrote)
def gen(seed, count):
    g = random.Random(seed); m = Model()
    val = lambda: g.choice([0, 1, M, 1 << 31, (1 << 31) - 1, g.randrange(64), g.getrandbits(8), g.getrandbits(32), g.getrandbits(32), g.getrandbits(32)])
    for r in range(32):                                       # every lane register gets a value
        for lane in range(7, -1, -1): m.li(30, val()); m.li(31, lane); m.simt(2, r, 30, 31)
    m.li(30, 0xFF); m.simt(0, 0, 30, 0); d0 = 30
    for _ in range(count):
        k = g.randrange(20); a, b, d = g.randrange(32), g.randrange(32), g.randrange(32)
        if g.random() < .15 and m.trace: a = d0               # use the register written just before
        if k < 9: m.simt(g.randrange(0x10, 0x17), d, a, b)
        elif k < 11: m.simt(g.choice([0x20, 0x21, 0x22]), d, a, b)
        elif k == 11: m.simt(1, d, a, b)
        elif k == 12: m.simt(2, d, a, b)
        elif k == 13: m.li(d, val())
        elif k == 14: m.li(d, g.choice([0xFF, 0xFE, 1, 0, g.getrandbits(8)])); m.simt(0, b, d, a)
        elif k < 17: m.simt(0x30, d, a, b)
        else: m.simt(g.choice([0x31, 0x32, 0x33, 0x33]), g.randrange(32), a, b)
        d0 = d
    for lane in range(1, 8):
        m.li(30, lane)
        for r in range(32): m.simt(0x21, 31, r, 30)
    m.li(30, 0x20000000); m.li(31, 1); m.emit(31 << 20 | 30 << 15 | 2 << 12 | 0x23, False); m.emit(0x6F, False)
    return m
if __name__ == '__main__':
    m = gen(int(sys.argv[2]), int(sys.argv[3])); assert len(m.code) <= 8192, len(m.code)
    open(sys.argv[4], 'w').write('\n'.join(f'{c:08x}' for c in m.code) + '\n'); open(sys.argv[5], 'w').write('\n'.join(m.trace) + '\n')
