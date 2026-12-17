# Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
#
# sched_down.py: writes the face-down kernels, one for each pattern of face-down cards (0-31).
#
# Pattern n: card k (1-5) is face down if bit (5-k) of n is set.
# The card backs are drawn with the playfield: the background (COLUBK) is the white card body where a
# card is and the table elsewhere, and an asymmetric playfield in the stripe colour draws pattern A
# (the odd PF pixels of each card) on two lines and pattern B (the even ones) on the next two.
# The band is 68 lines: a loop of 4 lines (A, A, B, B), 17 times. For each line, a depth-first search
# finds an instruction sequence that writes all six playfield registers in their windows (each half
# of the screen written before the beam reaches it) and switches COLUBK in the gaps between cards
# (covered by the missiles, so any cycle in the gap will do).
#
# make_schedule.py runs this for patterns 0-31 and writes the result to schedule.json.

CARDS = {k: range(1 + 8 * (k - 1), 7 + 8 * (k - 1)) for k in range(1, 6)}

def pf_regs(pixels):
    def half(off):
        return [sum(1 << (4 + p) for p in range(4) if p + off in pixels),
                sum(1 << (7 - p) for p in range(8) if p + 4 + off in pixels),
                sum(1 << p for p in range(8) if p + 12 + off in pixels)]
    return half(0) + half(20)

def patterns(n):
    shown = [k for k in range(1, 6) if n >> (5 - k) & 1]
    A, B = set(), set()
    for k in shown:
        px = list(CARDS[k]); A.update(px[0::2]); B.update(px[1::2])
    return pf_regs(A), pf_regs(B), shown

def e_le(x): return (x + 65) // 3
def e_ge(x): return -(-(x + 65) // 3)

# playfield write windows (end cycle), each half written before the beam reaches it
PFWIN = {'L0': (0, 21), 'L1': (0, 27), 'L2': (0, 37),
         'R0': (27, 48), 'R1': (38, 53), 'R2': (49, 64)}
REG = {'L0': 'PF0', 'L1': 'PF1', 'L2': 'PF2', 'R0': 'PF0', 'R1': 'PF1', 'R2': 'PF2'}
ORDER = ['L0', 'L1', 'L2', 'R0', 'R1', 'R2']

def events(n, phase, forcestart=False):
    shown = [k for k in range(1, 6) if n >> (5 - k) & 1]
    bk = {k: 'CARD' if k in shown else 'BG' for k in range(1, 6)}
    ev = []
    for i, h in enumerate(ORDER):
        ev.append(dict(tgt=REG[h], val=('z', 'p%s%d' % (phase, i)), lo=PFWIN[h][0], hi=PFWIN[h][1], order=i))
    if bk[1] != bk[5] or forcestart:
        ev.append(dict(tgt='COLUBK', val=(('c', 'BG') if bk[1] == 'BG' else ('c', 'CARD')), lo=0, hi=e_le(4), order=None))
    for g in range(1, 5):
        if bk[g] != bk[g + 1]:
            ev.append(dict(tgt='COLUBK', val=(('c', 'BG') if bk[g + 1] == 'BG' else ('c', 'CARD')),
                           lo=e_ge(28 + 32 * (g - 1)), hi=e_le(36 + 32 * (g - 1)), order=None))
    return ev

LOADLEN = {'z': 3, 'c': 2}

_cache = {}  # bg version
def schedule(ev, tmax, t0=0):
    key0 = (tuple(sorted((e['tgt'], e['val'], e['lo'], e['hi'], e['order'] if e['order'] is not None else -1) for e in ev)), tmax, t0)
    if key0 in _cache:
        return _cache[key0]
    r = _schedule(ev, tmax, t0)
    _cache[key0] = r
    return r

def _schedule(ev, tmax, t0):
    """Find a line (from cycle 0) doing every store in its window, finishing by tmax."""
    ev = sorted(ev, key=lambda e: (e['hi'], e['lo']))
    N = len(ev)
    seen = set()
    res = [None]
    # the two writes to the same PF register must keep left before right
    def rec(t, regs, done, out, nl, cap):
        if nl > cap: return False
        key = (t, regs, done, nl)
        if key in seen: return False
        seen.add(key)
        for i in range(N):
            if not done >> i & 1 and ev[i]['hi'] < t + 2: return False
        if done == (1 << N) - 1:
            if t <= tmax:
                res[0] = out; return True
            return False
        for i in range(N):
            if done >> i & 1: continue
            e = ev[i]
            # right-half write of a register only after its left-half write
            if e['order'] is not None and e['order'] >= 3:
                li = [j for j in range(N) if ev[j]['order'] == e['order'] - 3][0]
                if not done >> li & 1: continue
            for ri, rn in enumerate('axy'):
                if regs[ri] == e['val']:
                    s = max(t, e['lo'] - 2); w = s - t
                    if w == 1: s += 1; w = 2
                    if s + 2 > e['hi']: continue
                    o = list(out)
                    if w: o.append((t, 'SLEEP %d' % w, w))
                    o.append((s, 'st%s %s' % (rn, e['tgt']), 3))
                    if rec(s + 3, regs, done | 1 << i, o, nl, cap): return True
        need = []
        for i in range(N):
            if not done >> i & 1 and ev[i]['val'] not in regs and ev[i]['val'] not in need:
                need.append(ev[i]['val'])
        for v in need:
            for ri, rn in enumerate('axy'):
                r = list(regs); r[ri] = v; r = tuple(r)
                txt = ('ld%s %s' % (rn, v[1])) if v[0] == 'z' else ('ld%s #%s' % (rn, v[1]))
                if rec(t + LOADLEN[v[0]], r, done, out + [(t, txt, LOADLEN[v[0]])], nl + 1, cap): return True
        return False
    for cap in range(0, 16):
        seen.clear()
        if rec(t0, (None, None, None), 0, [], 0, cap):
            return res[0]
    return None

def build(n):
    l1 = schedule(events(n, 'A', True), 73, 7)    # after DEC cnt [0-4], BEQ [5-6]; then STA WSYNC.
    # Line 1 always sets card 1's background: the line before the band ends black.
    l2 = schedule(events(n, 'A'), 73)       # then STA WSYNC
    l3 = schedule(events(n, 'B'), 73)       # then STA WSYNC
    l4 = schedule(events(n, 'B'), 70)       # then JMP to the loop's STA WSYNC
    pa, pb, shown = patterns(n)
    return dict(n=n, L1=l1, L2=l2, L3=l3, L4=l4, pa=pa, pb=pb, shown=shown)

if __name__ == '__main__':
    bad = []
    for n in range(32):
        r = build(n)
        ok = all(r[k] for k in ('L1', 'L2', 'L3', 'L4'))
        print('%02d %s %s' % (n, format(n, '05b'), 'OK' if ok else 'FAIL'))
        if not ok: bad.append(n)
    print('failed:', bad)
