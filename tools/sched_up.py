# Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
#
# sched_up.py: writes the face-up glyph kernels, one for each pattern of face-up cards.
#
# Pattern n: card k (1-5) is face up if bit (5-k) of n is set, so n reads left to right
# (31 = all five, drawn by the hand-written kernel in src/normal.inc).
#
# Each kernel draws one glyph row on two 76-cycle lines (A and B), as in normal.inc. For a pattern,
# the face-up cards are split into at most two groups whose spacing matches a NUSIZ copy pattern,
# one group per sprite. Every store (a glyph byte or a colour into GRPn/COLUPn, a playfield colour
# where a place changes between card and table) has a window of cycles in which it takes effect at
# the right pixels. A depth-first search then finds an instruction sequence that does every store in
# its window, using PLA for the glyph bytes (stack streaming) and loading as little as possible.
# Line A ends by resetting the stack pointer to the row's start; line B saves it and loops.
#
# make_schedule.py runs this for patterns 0-30 and writes the result to schedule.json.
import sys

XG = {k: 12 + 32 * (k - 1) for k in range(1, 6)}          # glyph x of card k (cards are 32 pixels apart)
# A store's effect on the screen: a store ending at cycle e changes pixels from x = 3e - 65 on.
def e_le(x):  # latest end cycle whose store takes effect at or before pixel x
    return (x + 65) // 3
def e_ge(x):  # earliest end cycle whose store takes effect at or after pixel x
    return -(-(x + 65) // 3)

# NUSIZ for a group of cards, by their positions relative to the first (copies 32 or 64 pixels apart)
NUS = {(0,): 0, (0, 1): 2, (0, 2): 4, (0, 1, 2): 6}

def groups_for(shown):
    """Partition shown cards into at most 2 sprite groups, each a valid copy pattern."""
    shown = sorted(shown)
    if not shown:
        return []
    def valid(g):
        a = g[0]
        return tuple(c - a for c in g) in NUS
    best = None
    n = len(shown)
    for mask in range(1 << n):                     # every split into two groups, interleaved too
        g1 = [shown[i] for i in range(n) if mask >> i & 1]
        g2 = [shown[i] for i in range(n) if not mask >> i & 1]
        gs = [g for g in (g1, g2) if g]
        if all(valid(g) for g in gs):
            # copies must not land on any other card: a group's copies are exactly its cards
            cand = sorted(gs, key=lambda g: g[0])
            if best is None or len(cand) < len(best):
                best = cand
    return best

def events_for(n, groups):
    shown = {k for k in range(1, 6) if n >> (5 - k) & 1}
    pf = {k: ('CARD' if k in shown else 'BG') for k in range(1, 6)}
    ev = []
    # playfield colour: start of line and each gap where the status changes
    if pf[1] != pf[5]:
        ev.append(dict(tgt='COLUPF', val=(('c', 'BG') if pf[1] == 'BG' else ('c', 'CARD')), lo=0, hi=e_le(4)))
    for g in range(1, 5):
        if pf[g] != pf[g + 1]:
            ev.append(dict(tgt='COLUPF', val=(('c', 'BG') if pf[g + 1] == 'BG' else ('c', 'CARD')),
                           lo=e_ge(28 + 32 * (g - 1)), hi=e_le(36 + 32 * (g - 1))))
    sprites = []
    for si, g in enumerate(groups):
        p = 'P%d' % si
        multi = len(g) > 1
        for i, c in enumerate(g):
            lo = 0 if i == 0 else e_ge(XG[g[i - 1]] + 8)
            hi = e_le(XG[c])
            ev.append(dict(tgt='GRP%d' % si, val=('b', c), lo=lo, hi=hi))
            if multi:
                ev.append(dict(tgt='COLUP%d' % si, val=('z', c), lo=lo, hi=hi))
        sprites.append(dict(x=XG[g[0]], nus=NUS[tuple(c - g[0] for c in g)],
                            fixedcol=None if multi else g[0], cards=g))
    return ev, sprites, pf

LOADLEN = {'b': 4, 'z': 3, 'c': 2}     # cycles: PLA (a glyph byte), LDx zp (a card colour), LDx # (a constant)

def schedule(ev, nbmp, lineB, maxloads=99):
    """DFS for one exact 76-cycle line. Returns list of (start, text, len)."""
    ev = sorted(ev, key=lambda e: (e['hi'], e['lo']))
    N = len(ev)
    sys.setrecursionlimit(10000)
    seen = set()
    best = [None]

    def ok_wait(w):
        return w == 0 or w >= 2

    def rec(t, regs, nb, done, tail, out, nl=0):
        # tail: lineA: 0 nothing. lineB: 0 none,1 tsx,2 stx,3 cpx
        if nl > maxloads:
            return False
        key = (t, regs, nb, done, tail, nl)
        if key in seen:
            return False
        seen.add(key)
        if t > 76:
            return False
        for i in range(N):
            if not done >> i & 1 and ev[i]['hi'] < t + 2:
                return False
        alldone = done == (1 << N) - 1
        if alldone and nb == nbmp:
            if not lineB:
                rem = 76 - t - 5
                if rem >= 0 and ok_wait(rem):
                    o = out + [(t, 'ldx rowstart', 3), (t + 3, 'txs', 2)]
                    if rem:
                        o.append((t + 5, 'SLEEP %d' % rem, rem))
                    best[0] = o
                    return True
            else:
                if tail == 3:
                    rem = 76 - t - 3
                    if rem >= 0 and ok_wait(rem):
                        o = list(out)
                        if rem:
                            o.append((t, 'SLEEP %d' % rem, rem))
                        o.append((73, 'bne LOOP', 3))
                        best[0] = o
                        return True
        # line B tail actions
        if lineB and nb == nbmp:
            if tail == 0 and regs[1] != 'S':
                r = (regs[0], 'S', regs[2])
                if rec(t + 2, r, nb, done, 1, out + [(t, 'tsx', 2)], nl):
                    return True
            if tail == 1:
                if rec(t + 3, regs, nb, done, 2, out + [(t, 'stx rowstart', 3)], nl):
                    return True
            if tail == 2 and alldone:
                if rec(t + 3, regs, nb, done, 3, out + [(t, 'cpx streamend', 3)], nl):
                    return True
        # stores
        for i in range(N):
            if done >> i & 1:
                continue
            e = ev[i]
            for ri, rn in enumerate('axy'):
                if regs[ri] == e['val']:
                    s = max(t, e['lo'] - 2)
                    w = s - t
                    if w == 1:
                        s += 1; w = 2
                    if s + 2 > e['hi']:
                        continue
                    o = list(out)
                    if w:
                        o.append((t, 'SLEEP %d' % w, w))
                    o.append((s, 'st%s %s' % (rn, e['tgt']), 3))
                    if rec(s + 3, regs, nb, done | 1 << i, tail, o, nl):
                        return True
        if tail == 3:
            return False   # no loads after CPX: they would change the flags
        # loads: values still needed and not in a register
        need = []
        for i in range(N):
            if not done >> i & 1 and ev[i]['val'] not in regs:
                if ev[i]['val'] not in need:
                    need.append(ev[i]['val'])
        for v in need:
            kind = v[0]
            if kind == 'b':
                if v != ('b', NEXTB[nb]) if nb < nbmp else True:
                    continue
                r = (v, regs[1], regs[2])
                if rec(t + 4, r, nb + 1, done, tail, out + [(t, 'pla', 4)], nl):
                    return True
                continue
            for ri, rn in enumerate('axy'):
                if lineB and tail in (1, 2) and rn == 'x':
                    continue
                if regs[ri] == 'S':
                    continue
                r = list(regs); r[ri] = v; r = tuple(r)
                txt = ('ld%s %s' % (rn, v[1] if isinstance(v[1], str) else 'c%d' % v[1])) if kind == 'z' else ('ld%s #%s' % (rn, v[1]))
                if rec(t + LOADLEN[kind], r, nb, done, tail, out + [(t, txt, LOADLEN[kind])], nl + 1):
                    return True
        # a PLA whose value is needed later but no event currently pending is impossible here
        # dummy PLA for a pattern with no stores of bitmaps (nbmp counts dummies)
        if nb < nbmp and NEXTB[nb] == 'dummy':
            if rec(t + 4, ('dummy', regs[1], regs[2]), nb + 1, done, tail, out + [(t, 'pla', 4)], nl):
                return True
        return False

    ok = rec(0, (None, None, None), 0, 0, 0, [])
    return best[0] if ok else None

NEXTB = []

def build(n):
    global NEXTB
    shown = [k for k in range(1, 6) if n >> (5 - k) & 1]
    groups = groups_for(shown)
    ev, sprites, pf = events_for(n, groups)
    bmps = [e['val'][1] for e in sorted(ev, key=lambda e: e['val'][1] if e['val'][0] == 'b' else 99) if e['val'][0] == 'b']
    NEXTB = sorted(bmps) if bmps else ['dummy']
    nbmp = len(NEXTB)
    def best(lineB):
        for cap in range(0, 12):
            r = schedule(ev, nbmp, lineB, cap)
            if r:
                return r
        return None
    a = best(False)
    b = best(True)
    return dict(n=n, shown=shown, groups=groups, sprites=sprites, pf=pf, ev=ev,
                stride=nbmp, A=a, B=b)

if __name__ == '__main__':
    bad = []
    for n in range(32):
        if n == 31:
            print(31, 'normal kernel'); continue
        r = build(n)
        st = 'OK' if r['A'] and r['B'] else 'FAIL'
        print('%02d %s groups=%s events=%d stride=%d %s' % (n, format(n, '05b'), r['groups'], len(r['ev']), r['stride'], st))
        if st == 'FAIL':
            bad.append(n)
    print('failed:', bad)
