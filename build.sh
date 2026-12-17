#!/bin/sh
# Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
#
# build.sh: assembles the eight bank files in banks/ into VideoPoker.bin with dasm. No Python needed.
#
#   DASM_INC=/path/to/dasm/machines/atari2600 ./build.sh
#
# DASM_INC is the folder holding vcs.h and macro.h. Set DASM too if dasm isn't on your PATH.
# (To regenerate banks/ from src/ and schedule.json, run tools/emit.py instead; it also builds the ROM.)
set -e
cd "$(dirname "$0")"
DASM=${DASM:-dasm}
if [ -z "$DASM_INC" ] || [ ! -f "$DASM_INC/vcs.h" ]; then
    echo "Set DASM_INC to the folder holding vcs.h and macro.h (dasm's machines/atari2600)." >&2
    exit 1
fi
mkdir -p build
for b in 0 1 2 3 4 5 6 7; do
    "$DASM" banks/bank$b.asm -I"$DASM_INC" -f3 -obuild/bank$b.bin -lbuild/bank$b.lst -sbuild/bank$b.sym > build/bank$b.log 2>&1 \
        || { echo "bank $b failed:" >&2; tail -20 build/bank$b.log >&2; exit 1; }
done
cat build/bank0.bin build/bank1.bin build/bank2.bin build/bank3.bin \
    build/bank4.bin build/bank5.bin build/bank6.bin build/bank7.bin > VideoPoker.bin
echo "wrote VideoPoker.bin"
