; =====================================================================================================
; Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
;
; normal.inc: the glyph kernel for pattern 31, all five cards face up, written by hand. (The other 30
; face-up kernels are written by tools/sched_up.py.) emit.py renames K31 to U31.
;
; Two lines draw one glyph row; 7 rows of ranks, then (after ExitLine) 7 rows of suits.
; P0 sits over card 1 with three copies 32 pixels apart (NUSIZ0 = 6): cards 1, 2 and 3.
; P1 sits over card 4 with two copies 32 pixels apart (NUSIZ1 = 2): cards 4 and 5.
; Between copies, the kernel rewrites GRP0/COLUP0 (and GRP1/COLUP1 before card 5), so each card gets
; its own glyph and colour. The stores must land in the 24-pixel gaps between copies; cards 1 to 2 and
; 2 to 3 leave only about 10 cycles between the stores, so every cycle of both lines is used.
;
; Stack streaming: the stack pointer points into the glyph stream (built by RankHalf and SuitHalf in
; home.inc), so PLA fetches the next glyph byte in 4 cycles with no index register, leaving X and Y
; for the colours. Line A pulls the row's five bytes, then resets S to the row's start (rowstart);
; line B pulls the same five bytes again, saves S as the next row's start and loops until S reaches
; streamend. The cycle ranges [a-b] in the comments are checked: each line is exactly 76 cycles.
; =====================================================================================================
K31:                            ; line A
        ldy c1                  ; 3  [0-2]
        sty COLUP0              ; 3  [3-5]
        pla                     ; 4  [6-9]
        sta GRP0                ; 3  [10-12]
        ldy c4                  ; 3  [13-15]
        sty COLUP1              ; 3  [16-18]
        pla                     ; 4  [19-22]
        ldx c2                  ; 3  [23-25]
        ldy c3                  ; 3  [26-28]
        sta GRP0                ; 3  [29-31]
        stx COLUP0              ; 3  [32-34]
        pla                     ; 4  [35-38]
        sta GRP0                ; 3  [39-41]
        sty COLUP0              ; 3  [42-44]
        pla                     ; 4  [45-48]
        sta GRP1                ; 3  [49-51]
        pla                     ; 4  [52-55]
        ldy c5                  ; 3  [56-58]
        nop                     ; 2  [59-60]
        sta GRP1                ; 3  [61-63]
        sty COLUP1              ; 3  [64-66]
        ldx rowstart            ; 3  [67-69]
        txs                     ; 2  [70-71]
        nop                     ; 2  [72-73]
        nop                     ; 2  [74-75]
                                ; line B
        ldy c1                  ; 3  [0-2]
        sty COLUP0              ; 3  [3-5]
        pla                     ; 4  [6-9]
        sta GRP0                ; 3  [10-12]
        ldy c4                  ; 3  [13-15]
        sty COLUP1              ; 3  [16-18]
        pla                     ; 4  [19-22]
        ldx c2                  ; 3  [23-25]
        ldy c3                  ; 3  [26-28]
        sta GRP0                ; 3  [29-31]
        stx COLUP0              ; 3  [32-34]
        pla                     ; 4  [35-38]
        sta GRP0                ; 3  [39-41]
        sty COLUP0              ; 3  [42-44]
        pla                     ; 4  [45-48]
        sta GRP1                ; 3  [49-51]
        pla                     ; 4  [52-55]
        ldy c5                  ; 3  [56-58]
        tsx                     ; 2  [59-60]
        sta GRP1                ; 3  [61-63]
        sty COLUP1              ; 3  [64-66]
        stx rowstart            ; 3  [67-69]
        cpx streamend           ; 3  [70-72]
        bne K31                 ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
