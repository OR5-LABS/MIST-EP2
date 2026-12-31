// The SIMT instructions of MIST-EP2, for the comparison with Spike: lane 0 is Spike's integer register file.
#pragma once
struct Simt {
  u32 v[8][32]; u32 mask, st[4]; int sp;
  void reset() { memset(this, 0, sizeof *this); }
  static bool legal(u32 i) { u32 f = i >> 25; return (i & 0x707f) == 0x0b && (f < 3 || (f >= 16 && f < 23) || (f >= 32 && f < 35) || (f >= 48 && f < 52)); }
  static const char *name(u32 i) { switch (i >> 25) { case 0: return "VSETMASK"; case 1: return "VBCAST"; case 2: return "VLANEW"; case 16: return "VADD"; case 17: return "VSUB"; case 18: return "VAND"; case 19: return "VOR"; case 20: return "VXOR";
    case 21: return "VSLL"; case 22: return "VMUL"; case 32: return "VREDSUM"; case 33: return "VLANERD"; case 34: return "VSHFLDN"; case 48: return "VLT"; case 49: return "VPUSH"; case 50: return "VELSE"; default: return "VPOP"; } }
  void push(u32 next) { if (sp < 4) st[sp++] = mask; mask = next & 255; }
  // x: the 32 integer registers. Returns true if x[rd] is written, with the value in out
  bool run(u32 i, const u32 *x, u32 &out) {
    u32 f = i >> 25, d = i >> 7 & 31, a = i >> 15 & 31, b = i >> 20 & 31, r[8], w = 0; for (int k = 0; k < 32; k++) v[0][k] = x[k];
    u32 x1 = x[a], x2 = x[b], n = x2 & 7; bool scalar = false;
    if (f == 0) { mask = x1 & 255; return false; }
    if (f == 49) { push(x1); return false; }
    if (f == 50) { if (sp) mask = st[sp - 1] ^ (st[sp - 1] & mask); return false; }
    if (f == 51) { if (sp) mask = st[--sp]; return false; }
    if (f == 48) { u32 t = 0; for (int l = 0; l < 8; l++) if ((mask >> l & 1) && (s32)v[l][a] < (s32)x2) t |= 1u << l; push(t); out = t; scalar = true; }
    else if (f == 32) { out = 0; for (int l = 0; l < 8; l++) if (mask >> l & 1) out += v[l][a]; scalar = true; }
    else if (f == 33) { out = v[n][a]; scalar = true; }
    if (scalar) return d != 0;
    w = f == 2 ? 1u << n : mask;
    for (u32 l = 0; l < 8; l++) { u32 p = v[l][a], q = v[l][b];
      r[l] = f == 1 || f == 2 ? x1 : f == 16 ? p + q : f == 17 ? p - q : f == 18 ? (p & q) : f == 19 ? (p | q) : f == 20 ? (p ^ q) : f == 21 ? p << (q & 31) : f == 22 ? p * q : l + n > 7 ? p : v[l + n][a]; }
    for (int l = 1; l < 8; l++) if (w >> l & 1) v[l][d] = r[l];
    out = r[0]; return (w & 1) && d;
  }
};
static Simt simt;
