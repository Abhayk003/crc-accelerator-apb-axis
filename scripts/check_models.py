#!/usr/bin/env python3
"""
check_models.py - cross-checks for the CRC accelerator models.

1. Golden C reference (tb/uvm/dpi/crc_ref.c, loaded via ctypes) against
   Python zlib / binascii and published CRC catalogue check values.
2. A bit-exact Python mirror of the RTL datapath (MSB-aligned register,
   byte-masked parallel beats, checksum parity tracking, APB word packing,
   DATA_W = 8/32/64) against the C reference on random configurations.

Usage:  python3 scripts/check_models.py      (needs gcc)
"""
import binascii, ctypes, os, random, subprocess, sys, tempfile, zlib

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
SRC = os.path.join(ROOT, "tb", "uvm", "dpi", "crc_ref.c")

def load_ref():
    so = os.path.join(tempfile.mkdtemp(), "crc_ref.so")
    subprocess.check_call(["gcc", "-O2", "-shared", "-fPIC", "-Wall", "-Wextra", "-o", so, SRC])
    lib = ctypes.CDLL(so)
    lib.crc_ref_init.argtypes = [ctypes.c_uint] * 8
    lib.crc_ref_update.argtypes = [ctypes.c_ubyte]
    lib.crc_ref_final.restype = ctypes.c_uint
    return lib

LIB = load_ref()

def ref(data, algo=0, preset=0, wenc=2, poly=0, init=0, refin=0, refout=0, xorout=0):
    LIB.crc_ref_init(algo, preset, wenc, poly, init, refin, refout, xorout)
    for b in data:
        LIB.crc_ref_update(b)
    return LIB.crc_ref_final()

# ---------------------------------------------------------------- RTL mirror
PRESETS = {1: (0, 0x07, 0x00, 0, 0, 0x00), 2: (1, 0x1021, 0xFFFF, 0, 0, 0),
           3: (1, 0x8005, 0xFFFF, 1, 1, 0),
           4: (2, 0x04C11DB7, 0xFFFFFFFF, 1, 1, 0xFFFFFFFF),
           5: (2, 0x1EDC6F41, 0xFFFFFFFF, 1, 1, 0xFFFFFFFF)}
M32 = 0xFFFFFFFF

def refl(v, n): return int(format(v, "0%db" % n)[::-1], 2)
def mask_w(v, w): return v & {0: 0xFF, 1: 0xFFFF}.get(w, M32)
def align_msb(v, w): return {0: (v & 0xFF) << 24, 1: (v & 0xFFFF) << 16}.get(w, v & M32)

def crc_byte_step(c, d, poly_a, refin):
    if refin: d = refl(d, 8)
    for i in range(7, -1, -1):
        fb = ((c >> 31) ^ (d >> i)) & 1
        c = (c << 1) & M32
        if fb: c ^= poly_a
    return c

def crc_finalize(c, w, refout, xorout):
    if refout: r = refl(c, 32)
    else: r = {0: c >> 24, 1: c >> 16}.get(w, c)
    return r ^ mask_w(xorout, w)

class RtlModel:
    """Mirror of crc_engine + csum_unit + input_mux packing."""
    def __init__(self, data_w, algo, preset, w, poly, init, refin, refout, xorout):
        if preset in PRESETS: w, poly, init, refin, refout, xorout = PRESETS[preset]
        self.nb, self.algo = data_w // 8, algo
        self.w, self.refin, self.refout, self.xorout = w, refin, refout, xorout
        self.poly_a = align_msb(poly, w)
        self.crc = align_msb(init, w)
        self.acc, self.odd = 0, 0
        self.bytes, self.beats = 0, 0
    def beat(self, data_bytes):           # data_bytes = valid bytes (keep contiguous)
        assert 1 <= len(data_bytes) <= self.nb
        for b in data_bytes:
            self.crc = crc_byte_step(self.crc, b, self.poly_a, self.refin)
        s = self.acc
        for b in data_bytes:
            s += (b << 8) if not self.odd else b
            self.odd ^= 1
        s = (s & 0xFFFF) + (s >> 16); s = (s & 0xFFFF) + (s >> 16)   # two folds, as in csum_unit
        self.acc = s & 0xFFFF
        self.bytes += len(data_bytes); self.beats += 1
    def result(self):
        if self.algo: return (~self.acc) & 0xFFFF
        return crc_finalize(self.crc, self.w, self.refout, self.xorout)

def stream_beats(data, nb):
    return [data[i:i + nb] for i in range(0, len(data), nb)]

def apb_beats(data, nb):
    """APB DATA_IN words (4 bytes, last may be short) -> engine beats."""
    beats = []
    for i in range(0, len(data), 4):
        word = data[i:i + 4]
        if nb == 1: beats += [[b] for b in word]
        else: beats.append(word)
    return beats

def main():
    fails = 0
    def chk(name, got, exp):
        nonlocal fails
        ok = got == exp
        fails += not ok
        print("  %-48s got 0x%08X exp 0x%08X  %s" % (name, got, exp, "ok" if ok else "FAIL"))

    msg = b"123456789"
    print("[1] C reference vs catalogue check values / zlib")
    chk("CRC-8/SMBUS   (preset 1)", ref(msg, preset=1), 0xF4)
    chk("CRC-16/CCITT-FALSE (preset 2)", ref(msg, preset=2), 0x29B1)
    chk("CRC-16/MODBUS (preset 3)", ref(msg, preset=3), 0x4B37)
    chk("CRC-32        (preset 4)", ref(msg, preset=4), 0xCBF43926)
    chk("CRC-32C       (preset 5)", ref(msg, preset=5), 0xE3069283)
    chk("CRC-16/XMODEM (custom)", ref(msg, wenc=1, poly=0x1021), 0x31C3)
    chk("CRC-8/MAXIM-DOW (custom)", ref(msg, wenc=0, poly=0x31, refin=1, refout=1), 0xA1)
    chk("CRC-32/BZIP2 (custom, no reflect)", ref(msg, wenc=2, poly=0x04C11DB7, init=M32, xorout=M32), 0xFC891918)
    chk("RFC1071 example checksum", ref(bytes([0, 1, 0xF2, 3, 0xF4, 0xF5, 0xF6, 0xF7]), algo=1), 0x220D)
    rnd = random.Random(1)
    for n in (1, 2, 3, 7, 64, 1500, 4096):
        d = bytes(rnd.getrandbits(8) for _ in range(n))
        chk("CRC-32 vs zlib, %d bytes" % n, ref(d, preset=4), zlib.crc32(d) & M32)
        chk("XMODEM vs binascii.crc_hqx, %d bytes" % n, ref(d, wenc=1, poly=0x1021), binascii.crc_hqx(d, 0))

    print("[2] RTL-mirror model vs C reference (random configs, all widths, both modes)")
    cases = 0
    for data_w in (8, 32, 64):
        for trial in range(1500):
            algo = 1 if rnd.random() < 0.2 else 0
            preset = rnd.choice([0, 0, 0, 1, 2, 3, 4, 5])
            w = rnd.choice([0, 1, 2, 3]); poly = rnd.getrandbits(32) | 1
            init, xo = rnd.getrandbits(32), rnd.getrandbits(32)
            ri, ro = rnd.getrandbits(1), rnd.getrandbits(1)
            n = rnd.choice([1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17, rnd.randint(1, 300)])
            d = bytes(rnd.getrandbits(8) for _ in range(n))
            exp = ref(d, algo, preset, w, poly, init, ri, ro, xo)
            for mode, beats in (("axis", stream_beats(d, data_w // 8)), ("apb", apb_beats(d, data_w // 8))):
                m = RtlModel(data_w, algo, preset, w, poly, init, ri, ro, xo)
                for bt in beats: m.beat(list(bt))
                got = m.result(); cases += 1
                if got != exp or m.bytes != n:
                    fails += 1
                    print("  FAIL dw=%d mode=%s algo=%d preset=%d w=%d n=%d got=%08X exp=%08X"
                          % (data_w, mode, algo, preset, w, n, got, exp))
    print("  %d packet comparisons done" % cases)

    print("[3] Ideal cycles per packet (stream: ceil(N/NB) beats + 1 FINAL)")
    for data_w in (8, 32, 64):
        nb = data_w // 8
        print("  DATA_W=%-2d " % data_w + "  ".join("%dB:%d" % (n, -(-n // nb) + 1) for n in (64, 512, 1500)))

    print("\nRESULT: %s (%d failures)" % ("PASS" if fails == 0 else "FAIL", fails))
    return 1 if fails else 0

if __name__ == "__main__":
    sys.exit(main())
