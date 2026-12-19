#!/usr/bin/env python3
"""
cycle_model.py - cycle-accurate Python translation of the RTL (register by
register) driven the same way as tb_crc_directed.sv. Used to validate the
control logic (FSM, APB wait states, holding register, FIFO, counters, error
responses) without an HDL simulator. Results are checked against the C model.

Usage: python3 scripts/cycle_model.py
"""
import random, sys
sys.path.insert(0, __import__("os").path.dirname(__file__))
from check_models import ref, crc_byte_step, crc_finalize, align_msb, PRESETS

A = dict(CTRL=0x00, CFG=0x04, POLY=0x08, INIT=0x0C, XOROUT=0x10, PKT_LEN=0x14, DATA_IN=0x18,
         CRC_RESULT=0x1C, STATUS=0x20, CYCLE_COUNT=0x24, BYTE_COUNT=0x28, IP_INFO=0x2C)
IDLE, LOAD, RUN, FINAL = range(4)
M32 = 0xFFFFFFFF

class Dut:
    def __init__(s, dw, fd):
        s.dw, s.nb, s.fd = dw, dw // 8, fd
        s.r = dict(enable=0, src_sel=0, irq_en=0, start=0, srst=0, algo=0, crc_w=0, refin=0, refout=0,
                   preset=0, poly=0x04C11DB7, init=M32, xorout=M32, pkt_len=0, done=0, err=0,
                   wptr=0, rptr=0, rem=0, hv=0, hw=0, hnb=0, hlast=0, hidx=0,
                   st=IDLE, counting=0, cyc=0, bytes=0, crc=0, acc=0, odd=0, result=0)
        s.mem = [None] * fd

    def cfg_eff(s):
        r = s.r
        if r['preset'] in PRESETS:
            w, poly, init, ri, ro, xo = PRESETS[r['preset']]
            return w, poly, init, ri, ro, xo
        return r['crc_w'], r['poly'], r['init'], r['refin'], r['refout'], r['xorout']

    def step(s, i):
        """i: input dict. Returns outputs of this cycle, then clocks the registers."""
        r, nb = s.r, s.nb
        n = dict(r)
        AWM = (1 << (s.fd.bit_length())) - 1          # AW+1 bit pointer mask
        count = (r['wptr'] - r['rptr']) & AWM
        empty, full = r['wptr'] == r['rptr'], count == s.fd
        busy = r['st'] != IDLE or r['start']
        eng_ready = r['st'] == RUN
        # input_mux (APB side)
        nb_new = 4 if r['rem'] >= 4 else r['rem']
        data_ok = r['rem'] != 0
        if s.dw == 8:
            finishing = r['hidx'] == r['hnb'] - 1
            a_data, a_keep, a_last = [(r['hw'] >> (8 * r['hidx'])) & 0xFF], 1, r['hlast'] and finishing
        else:
            finishing = True
            a_data = [(r['hw'] >> (8 * b)) & 0xFF for b in range(4)] + [0] * (nb - 4)
            a_keep, a_last = (1 << r['hnb']) - 1 if r['hnb'] else 0, r['hlast']
        a_accept = (not r['src_sel']) and r['hv'] and eng_ready
        hold_free = (not r['hv']) or (a_accept and finishing)
        # apb_regs
        access = i['psel'] and i['penable']
        pa = i['paddr']
        addr_ok = (pa & 3) == 0 and pa <= 0x2C
        is_data = pa == A['DATA_IN']
        is_cfg = pa in (A['CFG'], A['POLY'], A['INIT'], A['XOROUT'], A['PKT_LEN'])
        pready = not (access and i['pwrite'] and addr_ok and is_data and data_ok and not hold_free)
        err = (not addr_ok) or (i['pwrite'] and is_cfg and busy) or (i['pwrite'] and is_data and not data_ok)
        pslverr = access and pready and err
        wr_ok = access and pready and i['pwrite'] and not err
        dat_wr = wr_ok and is_data
        prd = {A['CTRL']: (r['irq_en'] << 4) | (r['src_sel'] << 3) | r['enable'],
               A['CFG']: (r['preset'] << 5) | (r['refout'] << 4) | (r['refin'] << 3) | (r['crc_w'] << 1) | r['algo'],
               A['POLY']: r['poly'], A['INIT']: r['init'], A['XOROUT']: r['xorout'], A['PKT_LEN']: r['pkt_len'],
               A['DATA_IN']: 0, A['CRC_RESULT']: r['result'],
               A['STATUS']: (r['err'] << 4) | (full << 3) | (empty << 2) | (r['done'] << 1) | int(bool(busy)),
               A['CYCLE_COUNT']: r['cyc'], A['BYTE_COUNT']: r['bytes'],
               A['IP_INFO']: (s.fd << 16) | (s.dw << 8) | 1}.get(pa, 0)
        # axis_rx
        tready = r['enable'] and r['src_sel'] and not r['srst'] and not full
        fifo_wr = i['tvalid'] and tready
        # beat mux
        if r['src_sel']:
            bv = not empty
            if bv: b_bytes, b_keep, b_last = s.mem[r['rptr'] & (s.fd - 1)]
            else: b_bytes, b_keep, b_last = [0] * nb, 0, 0
        else:
            bv, b_bytes, b_keep, b_last = r['hv'], a_data, a_keep, a_last
        fifo_rd = r['src_sel'] and (not empty) and eng_ready
        # fsm
        st = r['st']
        beat_en = st == RUN and bv
        nxt = st
        if st == IDLE and r['start']: nxt = LOAD
        elif st == LOAD: nxt = FINAL if (not r['src_sel'] and r['pkt_len'] == 0) else RUN
        elif st == RUN and bv and b_last: nxt = FINAL
        elif st == FINAL: nxt = IDLE
        done_set = st == FINAL
        out = dict(prdata=prd, pready=pready, pslverr=pslverr, tready=tready,
                   irq=r['irq_en'] and r['done'])

        # ---------------- clock edge ----------------
        srst = r['srst']
        # regs
        n['start'] = n['srst'] = 0
        d = i['pwdata']
        if wr_ok:
            if pa == A['CTRL']:
                n['enable'], n['irq_en'] = d & 1, (d >> 4) & 1
                if not busy: n['src_sel'] = (d >> 3) & 1
                if (d >> 2) & 1: n['srst'] = 1
                elif (d >> 1) & 1 and d & 1 and not busy: n['start'] = 1
            elif pa == A['CFG']:
                n['algo'], n['crc_w'], n['refin'], n['refout'], n['preset'] = d & 1, (d >> 1) & 3, (d >> 3) & 1, (d >> 4) & 1, (d >> 5) & 15
            elif pa == A['POLY']: n['poly'] = d
            elif pa == A['INIT']: n['init'] = d
            elif pa == A['XOROUT']: n['xorout'] = d
            elif pa == A['PKT_LEN']: n['pkt_len'] = d
        if done_set: n['done'] = 1
        elif r['srst'] or r['start']: n['done'] = 0
        elif wr_ok and pa == A['STATUS'] and (d >> 1) & 1: n['done'] = 0
        if pslverr: n['err'] = 1
        elif r['srst']: n['err'] = 0
        elif wr_ok and pa == A['STATUS'] and (d >> 4) & 1: n['err'] = 0
        # fifo
        do_wr, do_rd = fifo_wr and not full, fifo_rd and not empty
        if srst: n['wptr'] = n['rptr'] = 0
        else:
            if do_wr:
                s.mem[r['wptr'] & (s.fd - 1)] = ([(i['tdata'] >> (8 * b)) & 0xFF for b in range(nb)], i['tkeep'], i['tlast'])
                n['wptr'] = (r['wptr'] + 1) & AWM
            if do_rd: n['rptr'] = (r['rptr'] + 1) & AWM
        # mux
        if srst:
            n.update(rem=0, hv=0, hnb=0, hlast=0, hidx=0)
        else:
            if r['start'] and not r['src_sel']: n['rem'] = r['pkt_len']
            if dat_wr:
                n.update(hv=1, hw=d, hnb=nb_new, hlast=int(r['rem'] <= 4), hidx=0, rem=(r['rem'] - nb_new) & M32)
            elif a_accept:
                if finishing: n['hv'] = 0
                else: n['hidx'] = r['hidx'] + 1
        # fsm + counters
        if srst: n.update(st=IDLE, counting=0, cyc=0, bytes=0)
        else:
            n['st'] = nxt
            if st == LOAD: n.update(counting=0, cyc=0, bytes=0)
            elif st == RUN:
                if r['counting'] or beat_en: n['cyc'] = r['cyc'] + 1
                if beat_en: n['counting'] = 1; n['bytes'] = r['bytes'] + bin(b_keep).count("1")
            elif st == FINAL:
                if r['counting']: n['cyc'] = r['cyc'] + 1
                n['counting'] = 0
        # engine
        w, poly, init, ri, ro, xo = s.cfg_eff()
        if srst: n.update(crc=0, acc=0, odd=0, result=0)
        else:
            if st == LOAD: n.update(crc=align_msb(init, w), acc=0, odd=0)
            elif beat_en:
                c, acc, odd = r['crc'], r['acc'], r['odd']
                for b in range(nb):
                    if (b_keep >> b) & 1:
                        c = crc_byte_step(c, b_bytes[b], align_msb(poly, w), ri)
                        acc += (b_bytes[b] << 8) if not odd else b_bytes[b]; odd ^= 1
                acc = (acc & 0xFFFF) + (acc >> 16); acc = (acc & 0xFFFF) + (acc >> 16)
                n.update(crc=c, acc=acc & 0xFFFF, odd=odd)
            if st == FINAL:
                n['result'] = ((~r['acc']) & 0xFFFF) if r['algo'] else crc_finalize(r['crc'], w, ro, xo)
        s.r = n
        return out

# ------------------------------------------------------------------ testbench
class Sim:
    def __init__(s, dw, fd):
        s.dut = Dut(dw, fd); s.nb = dw // 8; s.cycle = 0
        s.sig = dict(psel=0, penable=0, pwrite=0, paddr=0, pwdata=0, tvalid=0, tdata=0, tkeep=0, tlast=0)
        s.out = {}
        s.errors = 0
    def run(s, *procs):
        procs = [p for p in procs]
        res = [None] * len(procs)
        alive = [True] * len(procs)
        for k, p in enumerate(procs):       # start processes at the edge
            try: next(p)
            except StopIteration as e: res[k] = e.value; alive[k] = False
        while any(alive):
            s.out = s.dut.step(s.sig); s.cycle += 1
            if s.cycle > 3_000_000: raise RuntimeError("timeout")
            for k, p in enumerate(procs):
                if alive[k]:
                    try: next(p)
                    except StopIteration as e: res[k] = e.value; alive[k] = False
        return res
    # APB ------------------------------------------------------------
    def apb(s, write, a, d=0):
        s.sig.update(psel=1, penable=0, pwrite=write, paddr=a, pwdata=d); yield
        s.sig.update(penable=1); yield
        while not s.out['pready']: yield
        r = (s.out['prdata'], s.out['pslverr'])
        s.sig.update(psel=0, penable=0, pwrite=0)
        return r
    def wr(s, a, d, expect_err=False):
        _, e = yield from s.apb(1, a, d)
        if bool(e) != expect_err: s.fail("PSLVERR mismatch on write 0x%02X (got %d)" % (a, e))
    def rd(s, a):
        v, e = yield from s.apb(0, a)
        if e: s.fail("PSLVERR on read 0x%02X" % a)
        return v
    def fail(s, msg):
        s.errors += 1; print("   FAIL:", msg)
    # AXIS -----------------------------------------------------------
    def axis(s, data, idle=0, rnd=None):
        idx = 0
        while idx < len(data):
            if idle and rnd.randrange(100) < idle:
                s.sig['tvalid'] = 0; yield; continue
            n = min(s.nb, len(data) - idx)
            s.sig.update(tvalid=1, tdata=int.from_bytes(bytes(data[idx:idx + n]), "little"),
                         tkeep=(1 << n) - 1, tlast=int(idx + n == len(data)))
            yield
            while not s.out['tready']: yield
            idx += n
        s.sig.update(tvalid=0, tlast=0)
    def wait_done(s):
        while not s.out.get('irq'): yield
    def results(s):
        crc = yield from s.rd(A['CRC_RESULT']); nbytes = yield from s.rd(A['BYTE_COUNT'])
        cyc = yield from s.rd(A['CYCLE_COUNT']); yield from s.wr(A['STATUS'], 2)
        return crc, nbytes, cyc
    def run_apb(s, data):
        yield from s.wr(A['PKT_LEN'], len(data)); yield from s.wr(A['CTRL'], 0x13)
        for i in range(0, len(data), 4):
            yield from s.wr(A['DATA_IN'], int.from_bytes(bytes(data[i:i + 4]), "little"))
        yield from s.wait_done()
        return (yield from s.results())
    def cfg(s, algo=0, w=0, ri=0, ro=0, preset=0, poly=0, init=0, xo=0):
        yield from s.wr(A['POLY'], poly); yield from s.wr(A['INIT'], init); yield from s.wr(A['XOROUT'], xo)
        yield from s.wr(A['CFG'], (preset << 5) | (ro << 4) | (ri << 3) | (w << 1) | algo)
        s.c = (algo, preset, w, poly, init, ri, ro, xo)

def axis_packet(sim, data, idle, rnd):
    """APB side + stream side as two concurrent processes (like fork/join)."""
    def apb_side():
        yield from sim.wr(A['CTRL'], 0x1B)
        yield from sim.wait_done()
        return (yield from sim.results())
    def stream_side():
        yield; yield                       # data may arrive before or after START: both legal
        yield from sim.axis(data, idle, rnd)
    r = sim.run(apb_side(), stream_side())
    return r[0]

def run_suite(dw, fd=8, seed=1):
    rnd = random.Random(seed)
    sim = Sim(dw, fd)
    nb = dw // 8
    checks = [0]
    def chk(tag, got, exp):
        checks[0] += 1
        if got != exp: sim.fail("%s got 0x%X exp 0x%X" % (tag, got, exp))
    def go(gen): return sim.run(gen)[0]
    def setcfg(**k): go(sim.cfg(**k))
    def expected(data): return ref(data, sim.c[0], sim.c[1], sim.c[2], sim.c[3], sim.c[4], sim.c[5], sim.c[6], sim.c[7])

    # reset values
    for name, exp in (("STATUS", 0x4), ("POLY", 0x04C11DB7), ("IP_INFO", (fd << 16) | (dw << 8) | 1)):
        chk("reset " + name, go(sim.rd(A[name])), exp)
    msg = list(b"123456789")
    for p, cv in ((1, 0xF4), (2, 0x29B1), (3, 0x4B37), (4, 0xCBF43926), (5, 0xE3069283)):
        setcfg(preset=p)
        crc, nbytes, _ = go(sim.run_apb(msg)); chk("APB preset %d" % p, crc, cv); chk("APB bytes", nbytes, 9)
        crc, nbytes, _ = axis_packet(sim, msg, 0, rnd); chk("AXIS preset %d" % p, crc, cv); chk("AXIS bytes", nbytes, 9)
    setcfg(algo=1)
    crc, _, _ = go(sim.run_apb([0, 1, 0xF2, 3, 0xF4, 0xF5, 0xF6, 0xF7])); chk("csum RFC1071 APB", crc, 0x220D)
    # random packets, every tail, both modes
    for k in range(150):
        setcfg(algo=int(rnd.random() < .2), w=rnd.randrange(4), ri=rnd.randrange(2), ro=rnd.randrange(2),
               preset=rnd.choice([0, 0, 1, 2, 3, 4, 5]), poly=rnd.getrandbits(32) | 1,
               init=rnd.getrandbits(32), xo=rnd.getrandbits(32))
        n = rnd.choice([1, 2, 3, 4, 5, 7, 8, 9, 16, 17, rnd.randint(1, 400)])
        d = [rnd.getrandbits(8) for _ in range(n)]
        crc, nbytes, _ = go(sim.run_apb(d)); chk("APB rnd n=%d" % n, crc, expected(d)); chk("APB bytes", nbytes, n)
        crc, nbytes, _ = axis_packet(sim, d, rnd.choice([0, 0, 20, 50]), rnd)
        chk("AXIS rnd n=%d" % n, crc, expected(d)); chk("AXIS bytes", nbytes, n)
    # PKT_LEN = 0 in APB mode
    setcfg(preset=4)
    def zero_len():
        yield from sim.wr(A['PKT_LEN'], 0); yield from sim.wr(A['CTRL'], 0x13)
        yield from sim.wait_done(); return (yield from sim.results())
    crc, nbytes, _ = go(zero_len()); chk("PKT_LEN=0", crc, ref([], 0, 4)); chk("PKT_LEN=0 bytes", nbytes, 0)
    # backpressure: FIFO fills before START
    d = [rnd.getrandbits(8) for _ in range(1500)]
    def bp_apb():
        yield from sim.wr(A['CTRL'], 0x19)
        for _ in range(60): yield
        st = yield from sim.rd(A['STATUS']); chk("FIFO_FULL before START", (st >> 3) & 1, 1)
        yield from sim.wr(A['CTRL'], 0x1B); yield from sim.wait_done()
        return (yield from sim.results())
    r = sim.run(bp_apb(), sim.axis(d))[0]; chk("backpressure CRC", r[0], expected(d))
    # back-to-back stream packets
    pk = [[rnd.getrandbits(8) for _ in range(rnd.randint(1, 120))] for _ in range(10)]
    def b2b_stream():
        for p in pk: yield from sim.axis(p)
    def b2b_apb():
        got = []
        for _ in pk:
            yield from sim.wr(A['CTRL'], 0x1B); yield from sim.wait_done()
            got.append((yield from sim.results()))
        return got
    go(sim.wr(A['CTRL'], 0x19))
    got = sim.run(b2b_apb(), b2b_stream())[0]
    for p, g in zip(pk, got): chk("b2b CRC", g[0], expected(p)); chk("b2b bytes", g[1], len(p))
    # error responses
    def errs():
        yield from sim.wr(0x30, 0, expect_err=True)
        yield from sim.wr(A['DATA_IN'], 1, expect_err=True)
        st = yield from sim.rd(A['STATUS']); chk("ERR set", (st >> 4) & 1, 1)
        yield from sim.wr(A['STATUS'], 0x10)
        st = yield from sim.rd(A['STATUS']); chk("ERR cleared", (st >> 4) & 1, 0)
        d = [rnd.getrandbits(8) for _ in range(64)]
        yield from sim.wr(A['PKT_LEN'], 64); yield from sim.wr(A['CTRL'], 0x13)
        for i in range(0, 64, 4):
            yield from sim.wr(A['DATA_IN'], int.from_bytes(bytes(d[i:i + 4]), "little"))
            if i == 8:
                yield from sim.wr(A['CFG'], 0, expect_err=True)
                yield from sim.wr(A['POLY'], 0, expect_err=True)
                yield from sim.wr(A['CTRL'], 0x19)
                c = yield from sim.rd(A['CTRL']); chk("SRC_SEL locked", (c >> 3) & 1, 0)
        yield from sim.wait_done()
        crc, _, _ = yield from sim.results(); chk("CRC after rejected writes", crc, expected(d))
        yield from sim.wr(A['DATA_IN'], 0, expect_err=True)
        yield from sim.wr(A['STATUS'], 0x10)
    go(errs())
    # soft reset
    def srst():
        yield from sim.wr(A['PKT_LEN'], 64); yield from sim.wr(A['CTRL'], 0x13)
        for _ in range(3): yield from sim.wr(A['DATA_IN'], 0x12345678)
        yield from sim.wr(A['CTRL'], 0x14)
        st = yield from sim.rd(A['STATUS']); chk("idle after soft reset", st & 1, 0)
    go(srst())
    d = [rnd.getrandbits(8) for _ in range(100)]
    crc, _, _ = go(sim.run_apb(d)); chk("APB after soft reset", crc, expected(d))
    go(sim.wr(A['CTRL'], 0x19)); go(sim.axis([1] * ((fd * nb) // 2)))
    st = go(sim.rd(A['STATUS'])); chk("FIFO has data", (st >> 2) & 1, 0)
    go(sim.wr(A['CTRL'], 0x1D))
    st = go(sim.rd(A['STATUS'])); chk("FIFO flushed", (st >> 2) & 1, 1)
    d = [rnd.getrandbits(8) for _ in range(77)]
    crc, _, _ = axis_packet(sim, d, 0, rnd); chk("AXIS after flush", crc, expected(d))
    # performance (start stream right after START, like the SV testbench)
    perf = {}
    for n in (64, 512, 1500):
        d = [rnd.getrandbits(8) for _ in range(n)]
        perf[("APB", n)] = go(sim.run_apb(d))[2]
        def ap():
            yield from sim.wr(A['CTRL'], 0x1B); yield from sim.wait_done(); return (yield from sim.results())
        perf[("AXIS", n)] = sim.run(ap(), sim.axis(d))[0][2]
    return sim.errors, checks[0], perf

if __name__ == "__main__":
    total = 0
    for dw in (8, 32, 64):
        e, c, perf = run_suite(dw)
        total += e
        print("DATA_W=%-2d  checks=%-5d errors=%d   cycles: %s" % (dw, c, e,
              "  ".join("%s/%dB=%d" % (m, n, v) for (m, n), v in perf.items())))
    print("RESULT:", "PASS" if total == 0 else "FAIL")
    sys.exit(1 if total else 0)
