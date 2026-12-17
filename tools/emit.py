# Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
#
# emit.py: builds the eight 4K bank sources (banks/bank0.asm .. bank7.asm) and assembles the ROM.
#
#   python3 tools/emit.py
#
# It needs dasm. Set DASM to the dasm program (default: dasm, on the PATH) and DASM_INC to the folder
# holding vcs.h and macro.h (dasm's machines/atari2600 folder).
#
# What it does:
#   - turns schedule.json (the kernels written by sched_up.py and sched_down.py) into assembly:
#     U01-U30 face up, U31 (src/normal.inc) and D00-D31 face down, 63 kernels in all;
#   - builds the text tables: playfield letters for the words and hand names, the digit tables,
#     the glyph tables from glyphs.py, the focus line under the cards;
#   - fills in src/frame.inc for each bank: the common code, the bank's kernel table and its part
#     (home.inc in bank 0, top7.inc in bank 7, and the kernels);
#   - packs the kernels into the banks, largest first, assembles all eight and joins them into
#     VideoPoker.bin. Listings and symbol files go to build/.
import json, os, subprocess, sys
ROOT = os.path.normpath(os.path.join(os.path.dirname(os.path.abspath(__file__)), '..'))
SRC = os.path.join(ROOT, 'src')
BANKS = os.path.join(ROOT, 'banks')
BUILD = os.path.join(ROOT, 'build')
sys.path.insert(0, os.path.join(ROOT, 'tools'))
import glyphs
_sch = json.load(open(os.path.join(ROOT, 'schedule.json')))
U = {int(n): r for n, r in _sch['up'].items()}
D = {int(n): r for n, r in _sch['down'].items()}

def ilen(txt):
    """Bytes of one scheduled instruction (to estimate a kernel's size)."""
    op = txt.split()[0]
    if op == 'SLEEP':
        n = int(txt.split()[1]); return (2 + (n - 3) // 2) if n % 2 else n // 2
    if op in ('pla', 'txs', 'tsx', 'nop'): return 1
    if op == 'jmp': return 3
    return 2

def fmt(seq):
    """Scheduled instructions (start cycle, text, cycles) as assembly lines with their cycle ranges."""
    return ['        %-24s; %d  [%d-%d]' % (t, l, s, s + l - 1) for s, t, l in seq]

def tab_up(sprites):
    """A face-up kernel's table entry: P0 x, NUSIZ0, P1 x, NUSIZ1, and a single-card sprite's card."""
    sp = sprites + [dict(x=12, nus=0, fixedcol=None)] * (2 - len(sprites))
    return [sp[0]['x'], sp[0]['nus'], sp[1]['x'], sp[1]['nus'],
            sp[0]['fixedcol'] - 1 if sp[0]['fixedcol'] else 0,
            sp[1]['fixedcol'] - 1 if sp[1]['fixedcol'] else 0]

KERNELS = {}                            # kernel id: 1-31 face up (the pattern), 32-63 face down (32 + pattern)
for n in range(1, 31):
    r = U[n]; k = 'U%02d' % n
    code = ['; ---- face-up kernel %s: pattern %s (1 = a face-up card), stride %d ----' % (k, format(n, '05b'), r['stride']),
            '%s:' % k, '        ; line A'] + fmt(r['A']) + ['        ; line B'] + fmt(r['B'])
    code = [l.replace('LOOP', k) for l in code]
    code.append('        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2')
    KERNELS[n] = dict(label=k, code=code, size=sum(ilen(t) for s, t, l in r['A'] + r['B']) + 3,
                      tab=tab_up(r['sprites']), stride=r['stride'])
KERNELS[31] = dict(label='U31', code=['        ALIGN 256'] + open(os.path.join(SRC, 'normal.inc')).read().replace('K31', 'U31').splitlines(),
                   size=256, tab=[12, 6, 108, 2, 0, 0], stride=5)
for n in range(32):
    r = D[n]; k = 'D%02d' % n
    code = ['%s_exit  jmp PostBandB' % k, '%s:' % k, '%s_loop  sta WSYNC' % k,
            '        dec cnt                 ; 5  [0-4]',
            '        beq %s_exit             ; 2  [5-6]' % k]
    code += ['        ; line 1 (pattern A)'] + fmt(r['L1'])
    code += ['        sta WSYNC', '        ; line 2 (pattern A)'] + fmt(r['L2'])
    code += ['        sta WSYNC', '        ; line 3 (pattern B)'] + fmt(r['L3'])
    code += ['        sta WSYNC', '        ; line 4 (pattern B)'] + fmt(r['L4'])
    code += ['        jmp %s_loop' % k]
    code = ['; ---- face-down kernel %s: pattern %s (1 = a card back), 4 lines per pass ----' % (k, format(n, '05b'))] + code
    size = 3 + 3 + 2 + 2 + 3 * 3 + 3 + sum(ilen(t) for s, t, l in r['L1'] + r['L2'] + r['L3'] + r['L4'])
    KERNELS[32 + n] = dict(label=k, code=code, size=size, tab=[12, '$36', 108, '$32', 0, 0])

MARKER = '$00,$1C,$12,$12,$12,$1C,$00,$3C,$20,$20,$20,$20,$00,$30,$48,$48,$48,$30,$00,$90,$90,$F0,$90,$90'

def b(name, vals):
    return '%-8s .byte %s' % (name, ','.join(str(v) for v in vals))

def common_tables():
    """The HOLD marker (23 rows, read bottom up), in every bank."""
    return ['        IF (* & $FF) > $E8', '        ALIGN 256', '        ENDIF',
            'Marker .byte %s' % MARKER, 'CommonEnd']

def home_tables(bankof, idxof):
    """Bank 0's tables: the stream's layout per pattern, the card-back patterns, the glyphs, the kernel
    directory (KBANKT, KIDXT: each kernel's bank and index), the focus line, the words and the payouts."""
    out = []
    send = []; send2 = []; stride = []
    for n in range(32):
        k = KERNELS[n]['stride'] if n else 1
        send.append('stream-1+%d' % (7 * k)); send2.append('stream-1+%d' % (14 * k)); stride.append(k)
    out += [b('SEND', send), b('SEND2', send2), b('STRIDE', stride)]
    for i in range(6):
        out.append(b('TPA%d' % i, ['$%02X' % D[n]['pa'][i] for n in range(32)]))
    for i in range(6):
        out.append(b('TPB%d' % i, ['$%02X' % D[n]['pb'][i] for n in range(32)]))
    out.append(b('LEFT', [0] + [1 << (m.bit_length() - 1) for m in range(1, 32)]))
    out.append(glyphs.table('RANKG', glyphs.RORDER, glyphs.RANKS))
    out.append(glyphs.table('SUITG', glyphs.SORDER, glyphs.SUITS))
    out += [b('SEVENK', [0, 7, 14, 21, 28, 35]), b('PBIT', [16, 8, 4, 2, 1])]
    out.append(b('KBANKT', [bankof.get(i, 0) for i in range(64)]))
    out.append(b('KIDXT', [idxof.get(i, 0) for i in range(64)]))
    out.append(b('MUL5', [5 * i for i in range(17)]))
    out.append(b('ROW8', [0, 0, 1, 1, 2, 3, 3, 4]))       # not used; kept so the ROM stays identical
    out += focus_tables() + word_tables()
    # the payout table per point bet, BCD, by result: no win, jacks or better 1, two pair 2,
    # three of a kind 3, straight 4, flush 6, full house 9, four of a kind 25, straight flush 50,
    # royal flush 250
    out.append(b('PAYL', ['$00', '$01', '$02', '$03', '$04', '$06', '$09', '$25', '$50', '$50']))
    out.append(b('PAYH', ['$00'] * 9 + ['$02']))
    return out

def pf_regs(pixels):
    """Asymmetric playfield bytes (L0, L1, L2, R0, R1, R2) for a set of PF pixels 0-39."""
    r = [0] * 6
    for p in pixels:
        half, q = divmod(p, 20)
        if q < 4: reg, bit = 0, 4 + q
        elif q < 12: reg, bit = 1, 7 - (q - 4)
        else: reg, bit = 2, q - 12
        r[3 * half + reg] |= 1 << bit
    return r

def focus_tables():
    rows = [[0] * 6]                        # focus 0: BET
    for k in range(5):                      # cards 1-5: PF pixels 1-6 + 8k
        rows.append(pf_regs(range(1 + 8 * k, 7 + 8 * k)))
    rows.append([0] * 6)                    # 6: DRAW, the arrow, NEW GAME or N (no focus line: the word turns yellow)
    rows.append([0] * 6)                    # 7: the $, STATS or Y (likewise)
    names = ['FL0', 'FL1', 'FL2', 'FR0', 'FR1', 'FR2']
    return [b(names[i], ['$%02X' % r[i] for r in rows]) for i in range(6)]

LETTERS = {'D': ['110', '101', '101', '101', '110'], 'R': ['110', '101', '110', '101', '101'],
           'A': ['010', '101', '111', '101', '101'], 'W': ['10001', '10001', '10101', '10101', '01010'],
           'P': ['110', '101', '110', '100', '100'], 'L': ['100', '100', '100', '100', '111'],
           'Y': ['101', '101', '010', '010', '010'], 'O': ['010', '101', '101', '101', '010'],
           'N': ['1001', '1101', '1011', '1001', '1001'], ' ': ['000'] * 5,
           'I': ['111', '010', '010', '010', '111'], 'T': ['111', '010', '010', '010', '010'],
           'J': ['001', '001', '001', '101', '010'], 'S': ['011', '100', '010', '001', '110'],
           'Q': ['010', '101', '101', '110', '011'], 'K': ['1001', '1010', '1100', '1010', '1001'],
           '3': ['110', '001', '010', '001', '110'], '4': ['101', '101', '111', '001', '001'],
           'F': ['111', '100', '110', '100', '100'], 'G': ['011', '100', '101', '101', '011'],
           'H': ['101', '101', '111', '101', '101'], 'U': ['101', '101', '101', '101', '111'],
           "'": ['010', '010', '000', '000', '000'],
           'M': ['10001', '11011', '10101', '10001', '10001'], 'V': ['101', '101', '101', '101', '010'],
           '>': ['000100', '000010', '111111', '000010', '000100'], 'E': ['111', '100', '110', '100', '111'],
           '<': ['001000', '010000', '111111', '010000', '001000'], 'B': ['110', '101', '110', '101', '110'],
           '-': ['000', '000', '111', '000', '000']}
def word_pixels(word, r, start=None):
    """The PF pixels of row r of a word; letters keep their own widths, one pixel apart, centered."""
    width = sum(len(LETTERS[c][0]) + 1 for c in word) - 1
    if start is None: start = max(4, (40 - width) // 2)
    px = []; x = start
    for ch in word:
        for c, bit in enumerate(LETTERS[ch][r]):
            if bit == '1': px.append(x + c)
        x += len(LETTERS[ch][0]) + 1
    assert x - 1 <= 40, word
    return px
NAMEWORDS = ['', "TWO J'S", "TWO Q'S", "TWO K'S", "TWO A'S", 'TWO PAIR', '3 OF', 'A KIND',
             'STRAIGHT', 'FLUSH', 'FULL', 'HOUSE', '4 OF', 'ROYAL', 'GAME', 'OVER', 'STATS',
             'BEST HAND', 'BEST WIN', '-']
CENTER0 = ('BEST HAND', 'BEST WIN')                  # centered on the whole screen, the left PF0 too
_N = [('', ''), ('', "TWO J'S"), ('', "TWO Q'S"), ('', "TWO K'S"), ('', "TWO A'S"), ('', 'TWO PAIR'),
      ('3 OF', 'A KIND'), ('', 'STRAIGHT'), ('', 'FLUSH'), ('FULL', 'HOUSE'), ('4 OF', 'A KIND'),
      ('STRAIGHT', 'FLUSH'), ('ROYAL', 'FLUSH')]           # by nameid; a losing hand (0): no name
NAMES = [(NAMEWORDS.index(t), NAMEWORDS.index(u)) for t, u in _N]
def name_tables():
    cols = [[], [], [], [], [], []]
    for word in NAMEWORDS:
        width = sum(len(LETTERS[c][0]) + 1 for c in word) - 1
        start = (40 - width) // 2 if word in CENTER0 else None
        for r in range(5):
            regs = pf_regs(word_pixels(word, r, start))
            assert regs[0] == 0 or word in CENTER0, word
            for n, reg in enumerate(regs): cols[n].append('$%02X' % reg)
    out = []
    for n, nm in enumerate(['NL0', 'NL1', 'NL2', 'NR0', 'NR1', 'NR2']):    # no table crosses a page
        out.append(b(nm, cols[n]))
    out += [b('NTOP', [5 * t for t, _ in NAMES]), b('NBOT', [5 * u for _, u in NAMES]),
            b('ROW10', [0, 0, 1, 1, 2, 2, 3, 3, 4, 4])]
    out.append(b('MUL5B', [5 * i for i in range(17)]))
    for w, sy in (('GAME', 'W_GAME'), ('OVER', 'W_OVER'), ('STATS', 'W_STATS'), ('BEST HAND', 'W_BHAND'),
                  ('BEST WIN', 'W_BWIN'), ('-', 'W_DASH')):
        out.append('%s = %d' % (sy, 5 * NAMEWORDS.index(w)))
    out.append('W_NEWGAME = 20')
    out.append('W_BACK = 30')
    out.append('W_YN = 40')
    out.append(b('K0T', [0, 1, 1, 2, 2, 3]))      # by leading zeros: the first of six slots
    out.append(b('BETPF1', ['$CE', '$A8', '$CC', '$A8', '$CE']))
    out.append(b('BETPF2', ['$07', '$02', '$02', '$02', '$02']))
    for r in range(5):
        regs = pf_regs(word_pixels('PAY', r, start=4))
        out.append('PAYPF1_%d = $%02X' % (r, regs[1]))
        out.append('PAYPF2_%d = $%02X' % (r, regs[2]))
    fl = [l for l in open(os.path.join(SRC, 'fonts.inc')).read().splitlines() if not l.startswith(';')]
    import re as _re
    hi = [int(x.strip().strip('$'), 16) for x in _re.search(r'FONTHI\s+\.byte (.*)', fl[0]).group(1).split(',')]
    p0d, p2d = [], []
    for v in hi:                            # a digit's columns a b c (FONTHI bits 7 6 5)
        cols = [(v >> 7) & 1, (v >> 6) & 1, (v >> 5) & 1]
        p0d.append(sum(c << (4 + i) for i, c in enumerate(cols)))   # the right PF0: x 80-91
        p2d.append(sum(c << i for i, c in enumerate(cols)))         # the right PF2: x 128-139
    tabs = {}; equ = []
    for line in out:
        m = _re.match(r'(\w+)\s+\.byte (.*)', line)
        if m: tabs[m.group(1)] = (line, len(m.group(2).split(',')))
        else: equ.append(line)
    def g(names):                           # no table crosses a page (the kernels' cycle counts assume it)
        r = []
        for nm in names:
            line, n = tabs.pop(nm)
            r += ['        IF (* & $FF) > %d' % (256 - n), '        ALIGN 256', '        ENDIF', line]
        return r
    first = g(['NL1', 'NL2', 'ROW10', 'MUL5B', 'NTOP', 'NBOT', 'NR0', 'NR1', 'K0T', 'BETPF1', 'BETPF2'])
    last = g(['NR2', 'NL0'])
    assert not tabs, tabs
    return (equ + first + ['        ALIGN 256'] + fl[:3] + ['        ALIGN 256'] + fl[3:] +
            [b('P0D', ['$%02X' % v for v in p0d]), b('P2D', ['$%02X' % v for v in p2d])] + last +
            ['        IF * > $FFF4', '        ERR', '        ENDIF'])

WORDS = [('DRAW', [0, 0, 1, 1, 2, 2, 3, 3, 4, 4]),    # each word's 10 lines: its glyph row on each line (offset 0)
         ('', [None] * 10),                                # none (offset 10); after a hand ShowRow draws the $ and the arrow
         ('NEW GAME', [0, 0, 1, 1, 2, 2, 3, 3, 4, 4]),       # game over (offset 20)
         ('<', [0, 0, 1, 1, 2, 2, 3, 3, 4, 4]),              # the stats screen: back (offset 30)
         ('YN', None)]                                     # cash out?: Y under card 2, N under card 4 (offset 40)
def word_tables():
    """Words for WordRow: 10 lines each, as the left PF0, PF1, PF2 and the right PF0, PF1, PF2."""
    cols = [[], [], [], [], [], []]
    DOLLAR = ['00100', '01111', '10100', '01110', '00101', '11110', '00100']
    DMAP = [0, 1, 2, 2, 3, 3, 4, 4, 5, 6]                  # the $'s 7 rows on 10 lines: the middle rows doubled
    AMAP = [0, 0, 1, 1, 2, 2, 3, 3, 4, 4]                  # the arrow's 5 rows, 2 lines each
    for word, lines in WORDS:
        if word == 'YN':                                # Y at PF pixels 10-12 (card 2: 9-14), N at 26-29 (card 4: 25-30)
            for r in [0, 0, 1, 1, 2, 2, 3, 3, 4, 4]:    # 10 lines: 2 per row
                px = ([10 + c for c, bit in enumerate(LETTERS['Y'][r]) if bit == '1'] +
                                           [26 + c for c, bit in enumerate(LETTERS['N'][r]) if bit == '1'])
                for n, reg in enumerate(pf_regs(px)): cols[n].append('$%02X' % reg)
            continue
        if word:
            width = sum(len(LETTERS[c][0]) + 1 for c in word) - 1
            start = (40 - width) // 2                   # centered on the whole screen (the left PF0 too)
        for r in lines:
            regs = pf_regs(word_pixels(word, r, start)) if (word and r is not None) else [0] * 6
            for n, reg in enumerate(regs): cols[n].append('$%02X' % reg)
    out = [b(nm, cols[n]) for n, nm in enumerate(['WL0', 'WL1', 'WL2', 'WR0', 'WR1', 'WR2'])]
    # after a hand (ShowRow): the arrow at PF pixels 17-22 (under card 3, its width), the $ at 33-37 (under card 5)
    s2, s0, s2r = [], [], []
    for L in range(10):
        pa = pf_regs([17 + c for c, bit in enumerate(LETTERS['>'][AMAP[L]]) if bit == '1'])
        pd = pf_regs([33 + c for c, bit in enumerate(DOLLAR[DMAP[L]]) if bit == '1'])
        assert pa[0] == pa[1] == pa[4] == pa[5] == 0 and pd[:5] == [0] * 5
        s2.append('$%02X' % pa[2]); s0.append('$%02X' % pa[3]); s2r.append('$%02X' % pd[5])
    return out + [b('SH2', s2), b('SH0', s0), b('SH2R', s2r)]

NK = 12                                 # kernels per bank (the kernel table's size)
def ktab(ids):
    rows = [[] for _ in range(8)]
    for i in ids:
        k = KERNELS[i]; t = k['tab']
        rows[0].append('<' + k['label']); rows[1].append('>' + k['label'])
        for j in range(6): rows[2 + j].append(t[j])
    out = []
    for nm, r in zip(['KLO', 'KHI', 'KP0X', 'KNUS0', 'KP1X', 'KNUS1', 'KFX0', 'KFX1'], rows):
        out.append(b(nm, r + [0] * (NK - len(r))))
    return out

def kernel_part(ids, org):
    out = ['        ORG $%04X' % org] if org else []
    for i in ids:
        k = KERNELS[i]
        if k['label'] != 'U31':
            out += ['        IF (* & $FF) + %d > $100' % k['size'], '        ALIGN 256', '        ENDIF']
        code = k['code']
        if k['label'].startswith('D'):
            code = [l.replace('#CARD', '#BACK') for l in code]
        out += code
    out += ['        IF * > $FFF4', '        ERR', '        ENDIF']
    return out

DASM = os.environ.get('DASM', 'dasm')
DASM_INC = os.environ.get('DASM_INC')
if not DASM_INC or not os.path.exists(os.path.join(DASM_INC, 'vcs.h')):
    sys.exit('Set DASM_INC to the folder holding vcs.h and macro.h (dasm\'s machines/atari2600).')
os.makedirs(BANKS, exist_ok=True)
os.makedirs(BUILD, exist_ok=True)
def assemble(bk, src=None):
    name = 'bank%d' % bk if src is None else 'tmp'
    if src is not None: open(os.path.join(BUILD, 'tmp.asm'), 'w').write(src)
    asm = os.path.join(BUILD if src is not None else BANKS, name + '.asm')
    r = subprocess.run([DASM, asm, '-I' + DASM_INC, '-f3', '-o' + os.path.join(BUILD, name + '.bin'),
                        '-l' + os.path.join(BUILD, name + '.lst'), '-s' + os.path.join(BUILD, name + '.sym')],
                       capture_output=True, text=True)
    return r.returncode == 0, r.stdout + r.stderr
def sym(name, fname='bank0'):
    for l in open(os.path.join(BUILD, '%s.sym' % fname)):
        p = l.split()
        if p and p[0] == name: return int(p[1], 16)

def source(bk, ktab_addr, home, ids, bankof, idxof, korg):
    src = open(os.path.join(SRC, 'frame.inc')).read()
    src = src.replace('@BANK@', str(bk)).replace('@NK@', str(NK)).replace('@HOME@', '$%04X' % home).replace('@KTAB@', '$%04X' % ktab_addr)
    src = src.replace(';@COMMONTABLES@', '\n'.join(common_tables()))
    src = src.replace(';@KTABLES@', '\n'.join(ktab(ids)))
    part = []
    if bk == 0:
        part.append(open(os.path.join(SRC, 'home.inc')).read().replace(';@HOMETABLES@', '\n'.join(home_tables(bankof, idxof))))
        part += kernel_part(ids, None)
    else:
        part += kernel_part(ids, korg)
    if bk == 7:
        part.append(open(os.path.join(SRC, 'top7.inc')).read().replace(';@TOP7TABLES@', '\n'.join(name_tables())))
    return src.replace(';@BANKPART@', '\n'.join(part))

# pass 1: assemble bank 0 twice, with the range checks off, to measure the common code (so KTAB can
# follow it) and the home code (so bank 0's kernels can follow it)
s = source(0, 0xF380, 0xF3E0, [], {}, {}, None)
for chk in ('        IF * > KTAB\n        ERR\n        ENDIF', '        IF * > $FFF4\n        ERR\n        ENDIF'):
    s = s.replace(chk, '')
ok, log = assemble(0, s)
if not ok: print(log[-1500:]); sys.exit(1)
common_end = sym('CommonEnd', 'tmp')
KT = common_end
HOMEORG = KT + 8 * NK
s = source(0, KT, HOMEORG, [], {}, {}, None).replace('        IF * > $FFF4\n        ERR\n        ENDIF', '')
ok, log = assemble(0, s)
if not ok: print(log[-1500:]); sys.exit(1)
home_end = sym('HomeEnd', 'tmp')
print('common code ends $%04X; KTAB $%04X; home $%04X-$%04X' % (common_end, KT, HOMEORG, home_end))

# pack the kernels, largest first, into the first bank with room (a kernel never crosses a page,
# so its branches and table reads keep their cycle counts; bank 7's kernels must end before top7.inc)
def place(addr, size, label):
    if label == 'U31' or (addr & 0xFF) + size > 0x100:
        addr = (addr + 255) & ~255
    return addr + size
cur = {0: home_end}; cur.update({bk: HOMEORG for bk in range(1, 8)})
banks = {bk: [] for bk in range(8)}
for i in sorted(KERNELS, key=lambda i: -KERNELS[i]['size']):
    for bk in range(8):
        if len(banks[bk]) >= NK: continue
        end = place(cur[bk], KERNELS[i]['size'] + 8, KERNELS[i]['label'])
        if end <= (0xF400 if bk == 7 else 0xFFF4):
            banks[bk].append(i); cur[bk] = end; break
    else:
        print('does not fit:', KERNELS[i]['label']); sys.exit(1)
bankof = {}; idxof = {}
for bk in range(8):
    for j, i in enumerate(banks[bk]): bankof[i] = bk; idxof[i] = j
for bk in range(8):
    open(os.path.join(BANKS, 'bank%d.asm' % bk), 'w').write(source(bk, KT, HOMEORG, banks[bk], bankof, idxof, HOMEORG))
    ok, log = assemble(bk)
    if not ok: print('bank', bk, log[-1500:]); sys.exit(1)
print('free bytes per bank (estimate):', [0xFFF4 - cur[bk] for bk in range(8)])
data = [open(os.path.join(BUILD, 'bank%d.bin' % bk), 'rb').read() for bk in range(8)]
print('common code identical:', all(d[:KT - 0xF000] == data[0][:KT - 0xF000] for d in data))
open(os.path.join(ROOT, 'VideoPoker.bin'), 'wb').write(b''.join(data))
print('wrote VideoPoker.bin')
