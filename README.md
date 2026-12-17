# Video Poker for the Atari 2600

by Living Room Arcade (100% coded by Claude)

**v0.1.0. Work in progress:** the game is fully playable, but it has no sound.

Five-card draw video poker for the Atari 2600, played with the joystick. It uses the common jacks or better payout table, without the royal flush jackpot. Start with 25 points, bet 1 to 5 points a hand, and see how many points you can cash out with.

The game is a 32K ROM with F4 bank switching. Download it from [Releases](https://github.com/livingroomarcade/atari-2600-video-poker/releases/latest).

## Playing

| Step | Joystick |
|---|---|
| Bet | Left and right set the bet (1–5, never more than your points). Press the button to deal. |
| Hold | Left and right move between the cards. The button holds or releases a card. Down goes to DRAW; press to draw. |
| After the hand | The hand's name and PAY are shown. Press on the arrow to play the next hand, or move right to the $ to cash out. |
| Cash out | Y and N appear under the cards, with N selected. Choose Y to end the game. |
| Game over | Up selects STATS (shown only if a hand paid), down selects NEW GAME. |
| Stats | Your best hand and your biggest single win. Press on the arrow to go back. |

When you run out of points, the arrow ends the game. The RESET switch starts a new game at any time.

| Hand | Pays per point bet |
|---|---|
| Royal flush | 250 |
| Straight flush | 50 |
| Four of a kind | 25 |
| Full house | 9 |
| Flush | 6 |
| Straight | 4 |
| Three of a kind | 3 |
| Two pair | 2 |
| Jacks or better | 1 |

## Files

| Path | What it is |
|---|---|
| `src/` | The hand-written assembly: `frame.inc` (the frame and the code shared by all banks), `home.inc` (bank 0: the game, the glyph stream, the bottom of the screen), `top7.inc` (bank 7: the text above the cards and the stats screen), `normal.inc` (the five-card glyph kernel), `fonts.inc` (the digits). |
| `tools/` | Python 3: `emit.py` (builds the banks and the ROM), `glyphs.py` (the card glyphs), `sched_up.py` and `sched_down.py` (the kernel schedulers), `make_schedule.py` (runs both). |
| `schedule.json` | The kernels the schedulers wrote. |
| `banks/` | The eight generated bank sources, ready for dasm. These are the complete program, kernels included. |
| `build.sh` | Assembles `banks/` with dasm alone. |

## Building

You need [dasm](https://dasm-assembler.github.io/). `DASM_INC` is the folder holding `vcs.h` and `macro.h`, which come with dasm in `machines/atari2600`. Set `DASM` too if `dasm` isn't on your PATH.

With dasm only, from the bank files:

```
DASM_INC=/path/to/dasm/machines/atari2600 ./build.sh
```

Or, without the script, assemble each bank and join them in order:

```
dasm banks/bank0.asm -I/path/to/dasm/machines/atari2600 -f3 -obank0.bin
...  (banks 1 to 7 the same way)
cat bank0.bin bank1.bin bank2.bin bank3.bin bank4.bin bank5.bin bank6.bin bank7.bin > VideoPoker.bin
```

From the sources, with Python 3 (this rewrites `banks/` and builds the ROM):

```
DASM_INC=/path/to/dasm/machines/atari2600 python3 tools/emit.py
```

`python3 tools/make_schedule.py` reruns the kernel schedulers and rewrites `schedule.json`. It takes a few minutes, and you only need it if you change a scheduler.

All three routes produce the same `VideoPoker.bin`, byte for byte.

## How it works

The graphics look simple: five white cards on a green table and some blocky text. Drawing them on the 2600 is the hard part, and most of the code is about timing.

### The screen

Every frame is 262 lines (3 VSYNC, 37 VBLANK, 192 visible, 30 overscan) in every phase of the game, so the picture never rolls. The visible lines:

| Lines | What | Drawn by |
|---|---|---|
| 1–8 | Blank | bank 7 |
| 9–18 | The points, up to 6 digits, centered | bank 7 |
| 31–40 | BET and the bet | bank 7 |
| 51–60 | PAY and the payout (after a hand) | bank 7 |
| 68–77, 84–93 | The hand's name, on one or two lines (after a hand) | bank 7 |
| 72–94 | HOLD over each held card (the hold step) | common code |
| 99–166 | The cards: ranks on lines 115–128, suits on 137–150 | the kernel |
| 168–169 | The focus line under the selected card | bank 0 |
| 175–184 | DRAW, the arrow and $, Y and N, NEW GAME, or the back arrow | bank 0 |
| 185–192 | Blank | bank 0 |

The game over screen puts GAME, OVER and STATS at lines 31–40, 47–56 and 68–77. The stats screen has no cards: STATS (21–30), BEST HAND (56–65), the hand (72–81 and 88–97), BEST WIN (124–133), the payout (140–149) and the back arrow (175–184).

All the text is playfield: letters 5 rows high, each row drawn on 2 lines, built into tables by `emit.py`. Only the card glyphs and the HOLD markers are sprites.

The game logic runs in the overscan (bank 0). VBLANK positions the sprites for this frame's kernel, finishes the glyph stream and lays out the points, then bank 7 draws the top of the screen.

### The banks

The ROM is eight 4K banks. The first part of every bank ($F000 up to its kernel table) is identical, so the program can switch banks mid-frame and carry on at the same address. Bank 0 holds the game and the bottom of the screen; bank 7 holds the top of the screen. The 63 card kernels are packed into all eight banks, largest first, and each frame switches to the bank holding the kernel it needs.

### Five cards from two sprites

The 2600 has two sprites, P0 and P1. A sprite can be repeated up to three times across a line, 16, 32 or 64 pixels apart, but all its copies share one bitmap register (GRPn) and one colour register (COLUPn). The cards are 32 pixels apart, so P0 draws cards 1–3 as three copies, and P1 draws cards 4–5 as two copies.

To give each card its own rank or suit and its own colour, the kernel rewrites GRP0/COLUP0 between P0's copies, and GRP1/COLUP1 before card 5. Each store has to land in the 24-pixel gap between two copies. Between cards 1 and 2, and again between 2 and 3, that leaves about 10 cycles. In the five-card kernel (`src/normal.inc`), every one of the 76 cycles on each line is used.

### Stack streaming

There's no time to compute glyph addresses in the kernel, so the graphics are prepared ahead of time. The overscan (ranks) and the next VBLANK (suits) build a 70-byte "stream" in RAM: 7 rows of rank glyphs, then 7 rows of suit glyphs, one byte per face-up card per row, in exactly the order the kernel draws them (`RankHalf` and `SuitHalf` in `home.inc`).

The kernel then points the 6502's stack pointer at the stream and reads it with PLA ("pull accumulator"), the instruction that normally takes the top byte off the stack. PLA fetches the next byte in 4 cycles and moves on to the following byte by itself. `LDA (pointer),Y` would take 5 cycles and need the Y register. It also leaves X and Y free for the card colours.

Each glyph row is drawn on two lines: line A pulls the row's bytes, then resets the stack pointer to the start of the row, so line B pulls the same bytes again. When the cards are done, the real stack pointer is restored. The game's own stack needs at most 4 bytes, and it fits in the RAM just above the stream.

### 63 kernels

Some screens show only some cards face up: the held cards during the draw, for example. Every pattern of face-up cards needs different stores at different times: other sprite copies, other colour changes where a place is empty table. Each pattern gets its own kernel:

- **U31,** all five cards, is written by hand (`src/normal.inc`).
- **U01–U30,** the other face-up patterns, are written by `tools/sched_up.py`. For each pattern, it splits the face-up cards between the two sprites and lists the window of cycles in which each store takes effect at the right pixels. A depth-first search then finds an instruction sequence that does every store in its window, in exactly 76 cycles per line.
- **D00–D31,** the face-down patterns, are written by `tools/sched_down.py`. The card backs are playfield stripes in two alternating patterns on a white background.

`tools/make_schedule.py` runs both schedulers and saves their output in `schedule.json`. `tools/emit.py` turns it into assembly, with the cycle range of every instruction in the comments.

### No flicker

Face-up and face-down cards are never on the table together. The deal shows the cards face down one at a time, then turns all five face up at once, and the draw deals its new cards face up. So every frame uses a single kernel, and nothing alternates between frames.

### Randomness

The cards come from a 16-bit Galois LFSR. It starts from a fixed seed at power-on and steps once every frame from then on, plus 3 steps for each try at a new card. Each deal therefore depends on the exact frame of every press of the button since the power was turned on.

## License

Video Poker by Living Room Arcade is dedicated to the public domain under [CC0 1.0 Universal](https://creativecommons.org/publicdomain/zero/1.0/). See the LICENSE file. You may copy, change and use it for any purpose, without asking.
