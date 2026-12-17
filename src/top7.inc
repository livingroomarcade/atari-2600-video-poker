; =====================================================================================================
; Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
;
; top7.inc: bank 7 only. The end of VBLANK and the text above the cards (lines 1-70, and after a
; hand the hand's name to line 94), the game over screen's text, and the whole stats screen.
; All text is playfield: letters 5 rows high, each row on 2 lines, from tables built by emit.py.
; =====================================================================================================
        ORG TOPORG
        jmp Top7                ; +0: the end of VBLANK, then lines 1-70
        jmp Names               ; +3 (unused)

; ---- lines 1-70: the points (9-18), BET (31-40), PAY (51-60) ----
        SUBROUTINE
Top7:                           ; VBLANK, after the suits: lay out the points, then lines 1-70
        lda points              ; the six digits, high first: the points,
        ldx points+1
        ldy points+2
        pha
        lda phase
        cmp #6
        bne .pt
        pla                     ; or, on the stats screen, the biggest win
        lda #0
        ldx bwinH
        ldy bwinL
        pha
.pt     pla
        sta offP0
        stx offP2
        sty offP4
        ldx #4
.sp     lda offP0,x             ; each byte into two digits
        and #$0F
        sta offP1,x
        lda offP0,x
        lsr
        lsr
        lsr
        lsr
        sta offP0,x
        dex
        dex
        bpl .sp
        ldy #0                  ; Y: leading zeros (at most 5)
.lz     lda offP0,y
        bne .lzd
        iny
        cpy #5
        bne .lz
.lzd    ldx K0T,y               ; X: the first slot, so the number is centered
        stx tmp
.cp     lda offP0,y             ; the digits move down into their slots
        sta offP0,x
        inx
        iny
        cpy #6
        bne .cp
        lda #16                 ; the slots after them: blank
.b1     cpx #6
        beq .b2
        sta offP0,x
        inx
        bne .b1
.b2     ldx tmp                 ; the slots before them: blank
.b3     dex
        bmi .cv
        sta offP0,x
        jmp .b3
.cv     ldx #5                  ; font offsets
.c      ldy offP0,x
        lda MUL5B,y
        sta offP0,x
        dex
        bpl .c
        ldx #20                 ; tmp: 0 = a PAY line (after every hand, PAY 0 when it loses), else 20 blank lines
        lda phase
        cmp #4
        beq .t0
        cmp #7                  ; (and while cash out? is asked)
        bne .t
.t0     ldx #0
.t      stx tmp                 ; (nothing else uses tmp before line 40, where it's read)
        ldx #WHITE              ; the bet number: white, or yellow and blinking with the focus
        lda phase
        bne .bc
        lda focus
        bne .bc
        ldx #BG                 ; blink: off
        lda frame
        and #8
        beq .bc
        ldx #YELLOW             ; blink: on
.bc     stx COLUP1              ; the bet number (the points don't use COLUP1)
.vw     bit TIMINT
        bpl .vw
        sta WSYNC               ; ends VBLANK line 37
        lda #0
        sta VBLANK              ; visible line 1
        sta CTRLPF              ; the points: plain playfield, across both halves
        sta PF0
        sta PF1
        sta PF2
        lda #BG
        sta COLUBK
        lda #WHITE
        sta COLUPF
        sta COLUP0
        ldx #7
        jsr Lines7              ; lines 2-8 (8 blank lines at the top, as at the bottom)
        lda phase
        cmp #6
        bne .pts
        jmp StatsTop            ; the stats screen: down to line 166
.pts    jsr PtRow               ; lines 9-18: the points; returns on line 19
        ldx #11
        jsr Lines7              ; lines 20-30
        lda phase
        cmp #5
        bne .nov
        jmp OverTop             ; game over: GAME, OVER and STATS, down to line 94
.nov    lda #2
        sta CTRLPF              ; score mode for BET and PAY: the left half in COLUP0, the right in COLUP1
        jsr BetRow              ; lines 31-40: BET (left half, COLUP0 white) and the bet
        ldx tmp                 ; 3  [61-63]
        bne .np                 ; 2  [64-65]
        jsr PayPrep             ; lines 41-43: the payout's digits
        ldx #7
        jsr Lines7              ; lines 44-50
        lda #WHITE
        sta COLUP1
        jsr PayRow              ; lines 51-60
        jmp Names               ; the hand's name: lines 68-93
.np     jsr Lines7              ; lines 41-60: no PAY line
.end    ldx #10
        jsr Lines7              ; lines 61-70
PH_HOLD7 = 2
        ldy #0                  ; offB: the word under the cards (DRAW in the hold step,
        lda phase               ; the $ and the arrow after a hand, else none)
        cmp #PH_HOLD7
        beq .w
        ldy #10                 ; none (after a hand, ShowRow draws the $ and the arrow)
.w      sty offB
        sta WSYNC               ; ends line 70
        jmp HoldLine

        MAC PTLINE              ; a line of the points: {1} = the font row
        sta WSYNC
        ldx offP0               ; 3  [0-2]
        lda FONTLO+{1},x        ; 4  [3-6]
        sta PF1                 ; 3  [7-9]    slot 0: x 32-43
        ldx offP1               ; 3  [10-12]
        ldy offP2               ; 3  [13-15]
        lda P2D+{1},x           ; 4  [16-19]
        ora P0D+{1},y           ; 4  [20-23]
        sta PF2                 ; 3  [24-26]  slots 1-2: x 48-75
        ldx offP3               ; 3  [27-29]
        lda P0D+{1},x           ; 4  [30-33]
        sta PF0                 ; 3  [34-36]  slot 3: x 80-91 (after the left PF0, before the right)
        ldx offP4               ; 3  [37-39]
        ldy offP5               ; 3  [40-42]
        lda FONTHI+{1},x        ; 4  [43-46]
        ora FONTLO+{1},y        ; 4  [47-50]
        sta PF1                 ; 3  [51-53]  slots 4-5: x 96-123 (after the left PF1, before the right)
        lda #0                  ; 2  [54-55]
        sta PF2                 ; 3  [56-58]  after the left PF2, before the right
        sta PF0                 ; 3  [59-61]  after the right PF0: the next line's left PF0 is empty
        ENDM

        SUBROUTINE
Lines7:                         ; X lines of table
.l      sta WSYNC
        lda #0
        sta PF0
        sta PF1
        sta PF2
        dex
        bne .l
        rts

        SUBROUTINE
BetRow:                         ; 10 lines: BET in the left half, the bet in the right half's PF0
        ldx #0
.l      sta WSYNC
        lda #0                  ; 2  [0-1]
        sta PF0                 ; 3  [2-4]
        ldy ROW10,x             ; 4  [5-8]
        lda BETPF1,y            ; 4  [9-12]
        sta PF1                 ; 3  [13-15]  B and E: x 16-43
        lda BETPF2,y            ; 4  [16-19]
        sta PF2                 ; 3  [20-22]  T: x 48-59
        tya                     ; 2  [23-24]
        clc                     ; 2  [25-26]
        adc offB                ; 3  [27-29]
        tay                     ; 2  [30-31]
        lda P0D,y               ; 4  [32-35]
        sta PF0                 ; 3  [36-38]  the bet: x 80-91 (after the left PF0, before the right)
        lda #0                  ; 2  [39-40]
        sta PF1                 ; 3  [41-43]  after the left PF1, before the right
        inx                     ; 2  [44-45]
        cpx #10                 ; 2  [46-47]
        sta PF2                 ; 3  [48-50]  after the left PF2 (49.0), before the right
        bne .l                  ; 3  [51-53]
        rts                     ; PF0 is cleared by the next band

        SUBROUTINE
PayPrep:                        ; 3 lines: the payout's digits, left-aligned, as font offsets in offP0-3
        sta WSYNC               ; ends line 40
        lda #0                  ; line 41: the four digits
        sta PF0                 ; (BetRow left the bet in PF0)
        lda payH
        lsr
        lsr
        lsr
        lsr
        sta offP0               ; thousands
        lda payH
        and #$0F
        sta offP1               ; hundreds
        lda payL
        lsr
        lsr
        lsr
        lsr
        sta offP2               ; tens
        lda payL
        and #$0F
        sta offP3               ; ones
        sta WSYNC               ; ends line 41
        ldy #0                  ; line 42: the leading zeros (at most 3), then slots 0 and 1
        lda offP0
        bne .z
        iny
        lda offP1
        bne .z
        iny
        lda offP2
        bne .z
        iny
.z      sty tmp
        ldx offP0,y             ; slot 0: the first digit
        lda MUL5B,x
        sta offP0
        iny
        lda #80                 ; blank
        cpy #4
        bcs .s1
        ldx offP0,y
        lda MUL5B,x
.s1     sta offP1
        sta WSYNC               ; ends line 42
        ldy tmp                 ; line 43: slots 2 and 3
        iny
        iny
        lda #80
        cpy #4
        bcs .s2
        ldx offP0,y
        lda MUL5B,x
.s2     sta offP2
        iny
        lda #80
        cpy #4
        bcs .s3
        ldx offP0,y
        lda MUL5B,x
.s3     sta offP3
        rts

        MAC PAYLINE             ; {1} = the font row
        sta WSYNC
        lda #0                  ; 2  [0-1]
        sta PF0                 ; 3  [2-4]
        lda #PAYPF1_{1}         ; 2  [5-6]
        sta PF1                 ; 3  [7-9]    P and A
        lda #PAYPF2_{1}         ; 2  [10-11]
        sta PF2                 ; 3  [12-14]  Y
        ldx offP0               ; 3  [15-17]
        lda P0D+{1},x           ; 4  [18-21]
        ldx offP1               ; 3  [22-24]
        ldy offP2               ; 3  [25-27]
        sta PF0                 ; 3  [28-30]  digit 1: x 80-91
        lda FONTHI+{1},x        ; 4  [31-34]
        ora FONTLO+{1},y        ; 4  [35-38]
        sta PF1                 ; 3  [39-41]  digits 2-3: x 96-123
        ldx offP3               ; 3  [42-44]
        lda P2D+{1},x           ; 4  [45-48]
        sta PF2                 ; 3  [49-51]  digit 4: x 128-139
        ENDM

        SUBROUTINE
PayRow:                         ; 10 lines: PAY and the payout
        PAYLINE 0
        PAYLINE 0
        PAYLINE 1
        PAYLINE 1
        PAYLINE 2
        PAYLINE 2
        PAYLINE 3
        PAYLINE 3
        PAYLINE 4
        PAYLINE 4
        rts

; ---- after a hand: its name above the cards, top line 68-77, bottom line 84-93 ----
        SUBROUTINE
Names:                          ; line 60, after PAY
        ldx #7
        jsr Lines7              ; lines 61-67
        lda #0
        sta CTRLPF              ; plain playfield
        lda #WHITE
        sta COLUPF
        ldx nameid
        lda NTOP,x
        sta tmp                 ; the top line's word
        lda NBOT,x
        sta offP0               ; the bottom line's word (offP0 is free until the overscan)
        jsr NameRow             ; lines 68-77: the top line
        lda offP0               ; 3
        sta tmp                 ; 3
        sta WSYNC               ; ends line 77
        lda #0                  ; line 78: clear the top line's last row
        sta PF0
        sta PF1
        sta PF2
        ldx #5
        jsr Lines7              ; lines 79-83
        jsr NameRow             ; lines 84-93: the line above the cards
        sta WSYNC               ; ends line 93
        lda #0                  ; line 94
        sta PF0
        sta PF1
        sta PF2
        ldy #10                 ; the word under the cards: none (ShowRow draws the $ and the arrow),
        lda phase
        cmp #7
        bne .o
        ldy #W_YN               ; or Y and N (the same colours: offP0 Y, offP1 N)
.o      sty offB
        ldx #WHITE              ; their colours: offP0 the $, offP1 the arrow
        ldy #YELLOW
        lda focus
        cmp #6
        beq .ar
        ldx #YELLOW
        ldy #WHITE
.ar     lda points              ; no $ with 0 points
        ora points+1
        ora points+2
        bne .sc
        ldx #BG
.sc     stx offP0
        sty offP1
        jmp NameExit            ; back to the kernel's bank; AfterHold on line 95

; ---- game over: GAME (31-40), OVER (47-56), STATS (68-77) ----
        SUBROUTINE
OverTop:                        ; line 30
        lda #0
        sta CTRLPF              ; plain playfield
        lda #WHITE
        sta COLUPF
        lda #W_GAME
        sta tmp
        jsr NameRow             ; lines 31-40: GAME
        sta WSYNC               ; ends line 40
        lda #0                  ; line 41
        sta PF0
        sta PF1
        sta PF2
        lda #W_OVER
        sta tmp
        ldx #5
        jsr Lines7              ; lines 42-46
        jsr NameRow             ; lines 47-56: OVER
        sta WSYNC               ; ends line 56
        lda #0                  ; line 57
        sta PF0
        sta PF1
        sta PF2
        ldx #10
        jsr Lines7              ; lines 58-67
        ldx #WHITE              ; STATS: yellow with the focus
        lda focus
        cmp #7
        bne .c
        ldx #YELLOW
.c      lda best
        bne .cs
        ldx #BG                 ; no hand paid: no stats, STATS hidden
.cs     stx COLUPF
        lda #W_STATS
        sta tmp
        jsr NameRow             ; lines 68-77: STATS
        sta WSYNC               ; ends line 77
        lda #0                  ; line 78
        sta PF0
        sta PF1
        sta PF2
        ldx #15
        jsr Lines7              ; lines 79-93
        sta WSYNC               ; ends line 93
        lda #0                  ; line 94
        sta PF0
        sta PF1
        sta PF2
        lda #W_NEWGAME
        sta offB                ; the word under the cards: NEW GAME
        jmp NameExit            ; back to the kernel's bank; AfterHold on line 95

; ---- the stats screen: STATS (21-30), BEST HAND (56-65), the hand (72-81, 88-97),
;      BEST WIN (124-133), the payout (140-149); no cards; the arrow back on 175-184 (bank 0) ----
        SUBROUTINE
StatsTop:                       ; line 8
        lda #W_STATS
        sta tmp
        ldx #12
        jsr Lines7              ; lines 9-20
        jsr NameRow             ; lines 21-30: STATS
        jsr WClear              ; ends line 30; clears line 31
        lda #W_BHAND
        sta tmp
        ldx #24                 ; the stats spread evenly between STATS and the arrow
        jsr Lines7              ; lines 32-55
        jsr NameRow             ; lines 56-65: BEST HAND
        jsr WClear              ; ends line 65; clears line 66
        ldx best                ; the hand's two lines; a one-line name on the first; none: a dash
        lda NTOP,x
        ldy NBOT,x
        cpx #0
        bne .h1
        lda #W_DASH
.h1     cmp #0
        bne .h2
        tya                     ; a one-line name
        ldy #0
.h2     sta tmp
        sty offB                ; the second line (offB is free until the end of the stats screen)
        ldx #5
        jsr Lines7              ; lines 67-71
        jsr NameRow             ; lines 72-81: the hand, first line
        lda offB                ; 3  [67-69]
        sta tmp                 ; 3  [70-72]
        sta WSYNC               ; 3  [73-75]: ends line 81
        jsr Clear               ; line 82
        ldx #5
        jsr Lines7              ; lines 83-87
        jsr NameRow             ; lines 88-97: the second line
        jsr WClear              ; ends line 97; clears line 98
        lda #W_BWIN
        sta tmp
        ldx #25
        jsr Lines7              ; lines 99-123
        jsr NameRow             ; lines 124-133: BEST WIN
        jsr WClear              ; ends line 133; clears line 134
        lda #W_DASH
        sta tmp
        ldx #5
        jsr Lines7              ; lines 135-139
        lda bwinH
        ora bwinL
        bne .num
        jsr NameRow             ; no hand paid, a dash. Not reached in play: STATS only appears after
        jmp .e                  ; a paid hand. (The two lines after this JMP are never executed.)
        jsr WClear
        jmp .e
.num    jsr PtRow               ; lines 140-149: the biggest win, centered like the points; returns on line 150
.e      ldx #16
        jsr Lines7              ; lines 151-166
        lda #W_BACK
        sta offB                ; the word under the cards: the arrow back
        sta WSYNC               ; ends line 166
        jmp PostBandB           ; line 167 (common code): to bank 0's bottom of the screen

PtRow:                          ; 10 lines of six centered digits (offP0-5), then the next line's playfield cleared
        PTLINE 0
        PTLINE 0
        PTLINE 1
        PTLINE 1
        PTLINE 2
        PTLINE 2
        PTLINE 3
        PTLINE 3
        PTLINE 4
        PTLINE 4
WClear: sta WSYNC               ; ends the line (from PtRow: [62-64]; jsr WClear after NameRow: [73-75])
Clear:  lda #0
        sta PF0
        sta PF1
        sta PF2
        rts

        SUBROUTINE
NameRow:                        ; 10 lines: a word (tmp = the word's offset); no table crosses a page
        ldx #0
.l      sta WSYNC
        ldy ROW10,x             ; 4  [0-3]
        tya                     ; 2  [4-5]
        clc                     ; 2  [6-7]
        adc tmp                 ; 3  [8-10]
        tay                     ; 2  [11-12]
        lda NL0,y               ; 4  [13-16]
        sta PF0                 ; 3  [17-19]  before the left PF0 (22.6)
        lda NL1,y               ; 4  [20-23]
        sta PF1                 ; 3  [24-26]  before the left PF1 (cycle 28)
        lda NL2,y               ; 4  [27-30]
        sta PF2                 ; 3  [31-33]  before the left PF2 (38.7)
        lda NR0,y               ; 4  [34-37]
        sta PF0                 ; 3  [38-40]  after the left PF0 (27.6), before the right (49.3)
        lda NR1,y               ; 4  [41-44]
        sta PF1                 ; 3  [45-47]  after the left PF1 (38.3), before the right (54.7)
        lda NR2,y               ; 4  [48-51]
        sta PF2                 ; 3  [52-54]  after the left PF2 (49.0), before the right (65.3)
        inx                     ; 2  [55-56]
        cpx #10                 ; 2  [57-58]
        bne .l                  ; 3  [59-61]
        rts

;@TOP7TABLES@
