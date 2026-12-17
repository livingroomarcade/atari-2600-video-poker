; =====================================================================================================
; Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
; See README.md for an overview of the game, the screen and the build.
;
; frame.inc: the frame and the code shared by all eight banks.
;
; tools/emit.py builds each bank's source from this file. The text between $F000 and KTAB (variables,
; the frame's top-level flow, the HOLD markers, the card band around the kernels, PosObject) is
; identical in every bank, so the program can switch banks in the middle of the frame and keep running
; at the same address. KTAB holds each bank's own kernel table, and @BANKPART@ is filled in with the
; bank's kernels (and, in bank 0 and bank 7, the code from home.inc and top7.inc).
;
; The ROM is 32K with F4 bank switching: reading $FFF4+n selects bank n.
;   bank 0      the game (overscan), dealing, evaluation, the glyph stream, the bottom of the screen
;   bank 7      the text above the cards (VBLANK and lines 1-70) and the stats screen
;   banks 0-7   the 63 card kernels, packed by size (each bank has room for up to 12)
;
; Screen line numbers in the comments are visible lines, 1-192. Every frame is 262 lines:
; 3 VSYNC, 37 VBLANK, 192 visible, 30 overscan.
; Bank 1.
; =====================================================================================================

        processor 6502
        include "vcs.h"
        include "macro.h"

; ---- colours (NTSC) ----
BLACK   = $00
RED     = $42
YELLOW  = $1E           ; the focus
CARD    = $0E           ; white card bodies
STRIPE  = $74           ; card backs: blue-violet stripes on the white card body
BG      = $B6           ; a green table
BACK    = CARD          ; the face-down kernels' card body
WHITE   = $0E           ; text
STEP    = 12            ; frames between cards while dealing or drawing
PAUSE   = 60            ; frames face down before the cards turn face up (and before the draw)
NK      = 12          ; kernels per bank
KTAB    = $F355

; ---- RAM ($80-$FB; the stack uses $FC-$FF) ----
        SEG.U vars
        ORG $80
c1      ds 1            ; each card's glyph colour (RED or BLACK), cards 1-5
c2      ds 1
c3      ds 1
c4      ds 1
c5      ds 1
hand0   ds 1            ; the cards in places 1-5: suit in bits 4-5 (hearts, diamonds,
hand1   ds 1            ; clubs, spades), rank in bits 0-3 (0-12 = 2 to ace); $FF = none
hand2   ds 1
hand3   ds 1
hand4   ds 1
mask1   ds 1            ; HOLD over card k: $FF, else 0
mask2   ds 1
mask3   ds 1
mask4   ds 1
mask5   ds 1
pf1     = mask1         ; face-up band: each place's body colour (CARD or BG),
pf2     = mask2         ; set on line 96, after the HOLD markers are drawn
pf3     = mask3
pf4     = mask4
pf5     = mask5
rowstart  ds 1          ; the glyph kernels: the stack pointer at the start of the glyph row
streamend ds 1          ; the stack pointer at the end of the pass being drawn
streamend2 ds 1         ; the end of the second pass (suits)
savedS  ds 1            ; the real stack pointer while the kernels use it for the stream
kptr    ds 2            ; this frame's kernel address (JMP (kptr))
tmp     ds 1            ; scratch
frame   ds 1            ; frame counter
rnd     ds 1            ; random number generator, low byte (16-bit Galois LFSR)
rndh    ds 1            ; random number generator, high byte
upm     ds 1            ; face-up cards (card 1 = bit 4 .. card 5 = bit 0)
dnm     ds 1            ; face-down cards (the same bits)
holdm   ds 1            ; held cards (the same bits)
stimer  ds 1            ; frames left in a deal or draw step; the stick's repeat timer otherwise
kbank   ds 1            ; this frame's kernel: bank and index in the bank's table
kidx    ds 1
ftype   ds 1            ; 0 = face-up frame, 1 = face-down frame
pflags  ds 1            ; bits 0-2: the stick's last direction (0 none, 1 right, 2 left, 3 down, 4 up);
                        ; bit 7: the fire button's last state (1 = up)
phase   ds 1            ; 0 bet, 1 dealing, 2 hold, 3 drawing, 4 the hand scored, 5 game over,
                        ; 6 the stats screen, 7 cash out? (Y/N)
focus   ds 1            ; 0 BET, 1-5 the cards, 6 DRAW / the arrow / NEW GAME / N,
                        ; 7 the $ / STATS / Y
bet     ds 1            ; 1-5
points  ds 3            ; BCD, high byte first
result  ds 1            ; the last hand: 0 no win .. 9 royal flush; $FF = none shown
sbuilt  ds 1            ; the face-up pattern the stream holds (bit 6: suits still to build; $80 = none)
offP0   ds 1            ; the six digit slots of the points (or the biggest win), as font offsets;
offP1   ds 1            ; also reused as scratch (see Evaluate, PayPrep and Names)
offP2   ds 1
offP3   ds 1
offP4   ds 1
offP5   ds 1
offB    ds 1            ; the bet digit's font offset; later in the frame, the word under the cards
payL    ds 1            ; the last hand's payout, BCD (low byte)
payH    ds 1            ; and high byte
nameid  ds 1            ; the hand's name: 0 none (a losing hand), 1-4 TWO J'S..TWO A'S, 5 TWO PAIR .. 12 ROYAL FLUSH
best    ds 1            ; stats: the best hand's nameid this game (0 = none paid)
bwinH   ds 1            ; stats: the biggest single payout this game, BCD, high byte
bwinL   ds 1            ;        and low byte
stream  ds 70           ; face-up frames: the glyph stream, 7 rank rows then 7 suit rows, up to 5 bytes each
pA0     = stream        ; face-down frames: stripe patterns A and B (the stream isn't needed)
pA1     = stream+1
pA2     = stream+2
pA3     = stream+3
pA4     = stream+4
pA5     = stream+5
pB0     = stream+6
pB1     = stream+7
pB2     = stream+8
pB3     = stream+9
pB4     = stream+10
pB5     = stream+11
cnt     = stream+12     ; face-down band: the loop count
SCRATCH = stream+64     ; overscan only: the hand before the draw
HOME    = $F3B5        ; bank 0: home.inc's jump table
TOPORG  = $F400         ; bank 7: top7.inc's jump table
        IF stream+70 > $FC     ; the stack uses $FC-$FF at most (measured)
        ERR
        ENDIF

; ---- a card-body line (face-up frames): clears the glyphs, body colour per place ----
; The card bodies are a reflected playfield; COLUPF is rewritten between the cards so each place is
; white (CARD) or the table colour (BG). The x values are where each store takes effect.
        MAC BODY
        lda #0                  ; 2  [0-1]
        sta GRP0                ; 3  [2-4]
        sta GRP1                ; 3  [5-7]
        lda pf1                 ; 3  [8-10]
        sta COLUPF              ; 3  [11-13]
        ldx pf2                 ; 3  [14-16]
        SLEEP 13                ; 13 [17-29]
        BODYEND
        ENDM
        MAC BODYEND
        stx COLUPF              ; 3  [30-32]  x=31
        lda pf3                 ; 3  [33-35]
        SLEEP 5                 ; 5  [36-40]
        sta COLUPF              ; 3  [41-43]  x=64
        ldx pf4                 ; 3  [44-46]
        SLEEP 5                 ; 5  [47-51]
        stx COLUPF              ; 3  [52-54]  x=97
        lda pf5                 ; 3  [55-57]
        SLEEP 4                 ; 4  [58-61]
        sta COLUPF              ; 3  [62-64]  x=127
        ENDM

        SEG code
        ORG $F000

        SUBROUTINE
Reset:
        CLEAN_START
        lda #$A7
        sta rnd                 ; the generator's seed; from here it steps every frame
        lda #$82
        sta VBLANK              ; blank (bit 1; bit 7 grounds the paddle inputs, which the game doesn't use)
        lda #35
        sta TIM64T
        lda $FFF4               ; bank 0
        jmp HOME+21             ; a new game, then the overscan

; ---- VSYNC and VBLANK: position the sprites for this frame's kernel, then bank 7 draws the top ----
        SUBROUTINE
MainLoop:                       ; from bank 0's overscan
        VERTICAL_SYNC
        lda #43
        sta TIM64T              ; 37 lines of VBLANK
        lda ftype
        bne .nosuit
        bit sbuilt
        bvc .nosuit
        jsr HOME+9              ; face-up frame, new stream: the suit rows (bank 0)
.nosuit
        ldx kbank
        lda $FFF4,x             ; select the kernel's bank; the next instruction comes from it
        ldx kidx                ; the kernel's sprite set-up, from this bank's kernel table
        lda KNUS0,x
        sta NUSIZ0
        lda KNUS1,x
        sta NUSIZ1
        lda KLO,x
        sta kptr
        lda KHI,x
        sta kptr+1
        lda KP0X,x
        ldx #0
        jsr PosObject
        ldx kidx
        lda KP1X,x
        ldx #1
        jsr PosObject
.vm     ldx #2
        lda #29                 ; M0 at 28 (the face-down kernels' gap covers)
        jsr PosObject
        ldx #3
        lda #125                ; M1 at 124
        jsr PosObject
        sta WSYNC
        sta HMOVE
        lda $FFFB               ; bank 7
        jmp TOPORG              ; bank 7: the end of VBLANK and lines 1-70

HoldLine:                       ; line 71, from bank 7's top of the screen (after a hand, bank 7 draws to 94)
        ldx kbank
        lda $FFF4,x             ; the kernel's bank again
        lda #YELLOW
        sta COLUP0
        sta COLUP1
        ldy #23
        jmp HoldTop             ; its first STA WSYNC ends line 71; HOLD on lines 72-94

NameExit:                       ; line 94, from bank 7's hand name: back to the kernel's bank
        ldx kbank
        lda $FFF4,x
        sta WSYNC               ; ends line 94
        jmp AfterHold

AfterHold:                      ; line 95, from cycle 3
        lda #0
        sta GRP0
        sta GRP1
        lda ftype
        beq .up
        jmp DownSetup
.up     lda #BG
        sta COLUPF              ; the card bodies set below stay hidden until line 99
        ldx kidx
        ldy KFX0,x
        lda c1,y
        sta COLUP0              ; the colour of a one-card group's card
        ldy KFX1,x
        lda c1,y
        sta COLUP1
        lda #1
        sta CTRLPF              ; reflected playfield: PF pixels 1-6, 9-14, 17-22, 25-30, 33-38, the 5 cards
        lda #$E0
        sta PF0
        lda #$E7
        sta PF1
        sta PF2
        sta WSYNC               ; 95
        lda upm                 ; line 96: the places' body colours, card 5 first
        lsr
        ldx #BG
        bcc .p5
        ldx #CARD
.p5     stx pf5
        lsr
        ldx #BG
        bcc .p4
        ldx #CARD
.p4     stx pf4
        lsr
        ldx #BG
        bcc .p3
        ldx #CARD
.p3     stx pf3
        lsr
        ldx #BG
        bcc .p2
        ldx #CARD
.p2     stx pf2
        lsr
        ldx #BG
        bcc .p1
        ldx #CARD
.p1     stx pf1
        sta WSYNC               ; 96
        sta WSYNC               ; 97
        tsx                     ; line 98: stack streaming starts. Save the real stack pointer and
        stx savedS              ; point S just below the stream: each PLA in the kernel pre-increments
        ldx #stream-1           ; S and reads the next glyph byte (4 cycles, no index register)
        txs
        stx rowstart
        ldy #15
        jmp Band

        SUBROUTINE
DownSetup:                      ; line 95, face-down frame
        lda #0
        sta CTRLPF              ; asymmetric playfield
        sta PF0
        sta PF1
        sta PF2
        lda #STRIPE
        sta COLUPF
        lda #BG
        sta COLUP0              ; missiles in the table colour: 8 pixels wide (KNUS0/1), they cover the
        sta COLUP1              ; gaps between the cards, so the background changes can land anywhere there
        sta WSYNC               ; 95
        sta WSYNC               ; 96
        sta WSYNC               ; 97
        lda #2                  ; line 98
        sta ENAM0
        sta ENAM1               ; M1 one line early for the left-margin wrap
        lda #18
        sta cnt                 ; 17 passes of 4 lines: lines 99-166
        jmp (kptr)              ; the kernel's first STA WSYNC ends line 98

        SUBROUTINE
PostBandB:                      ; line 167, from cycle 11 (face-down frame; also the stats screen)
        lda #BG
        sta COLUBK              ; [13-15]: before the beam reaches card 1
        lda #0
        sta PF0
        sta PF1
        sta PF2
        sta ENAM0
        sta ENAM1
        lda $FFF4               ; bank 0
        jmp HOME+27             ; the bottom of the screen
PostBand:                       ; line 167, from cycle 3 (face-up frame)
        lda #0
        sta PF0
        sta PF1
        sta PF2
        sta GRP0
        sta GRP1
        ldx savedS              ; the real stack pointer back
        txs
        lda $FFF4               ; bank 0
        jmp HOME+27             ; the bottom of the screen

        SUBROUTINE
PosObject:                      ; A = x, X = object (0 P0, 1 P1, 2 M0, 3 M1); two lines; HMOVE afterwards
        sec
        sta WSYNC
.div    sbc #15
        bcs .div
        eor #7
        asl
        asl
        asl
        asl
        sta.w HMP0,x
        sta RESP0,x
        sta WSYNC
        rts

; ---- HOLD marker kernel: lines 72-94. Both players are positioned over the cards for this frame's
; kernel, so the marker byte is stored to both, timed to land on each card in turn ----
        IF (* & $FF) + 80 > $100
        ALIGN 256
        ENDIF
        SUBROUTINE
HoldTop:
        sta WSYNC
        ldx Marker,y            ; 4  [0-3]
        txa                     ; 2  [4-5]
        and mask1               ; 3  [6-8]
        sta GRP0                ; 3  [9-11]   card 1 (x 12)
        sta GRP1                ; 3  [12-14]
        SLEEP 8                 ; 8  [15-22]
        txa                     ; 2  [23-24]
        and mask2               ; 3  [25-27]
        sta GRP0                ; 3  [28-30]  card 2 (x 44): lands at 25
        sta GRP1                ; 3  [31-33]  lands at 34
        txa                     ; 2  [34-35]
        and mask3               ; 3  [36-38]
        sta GRP0                ; 3  [39-41]  card 3 (x 76): lands at 58
        sta GRP1                ; 3  [42-44]  lands at 67
        txa                     ; 2  [45-46]
        and mask4               ; 3  [47-49]
        sta GRP0                ; 3  [50-52]  card 4 (x 108): lands at 91
        sta GRP1                ; 3  [53-55]  lands at 100
        txa                     ; 2  [56-57]
        and mask5               ; 3  [58-60]
        sta GRP0                ; 3  [61-63]  card 5 (x 140): lands at 124
        sta GRP1                ; 3  [64-66]  lands at 133
        dey                     ; 2  [67-68]
        bne HoldTop             ; 3  [69-71]
        sta WSYNC               ; ends line 94
        jmp AfterHold

; ---- face-up band: lines 99-166 ----
; 15 lines of card bodies, the ranks (lines 115-128: 7 glyph rows, each on 2 lines), 6 lines of body,
; the suits (lines 137-150), then 16 lines of body. This frame's kernel draws the glyphs; it is
; entered with JMP (kptr) and returns to ExitLine after each pass.
        IF (* & $FF) + 170 > $100
        ALIGN 256
        ENDIF
        SUBROUTINE
Band:
.m1     sta WSYNC
        BODY                    ; lines 99-113
        dey
        bne .m1
        sta WSYNC               ; ends line 113
        BODY                    ; line 114
        SLEEP 6                 ; 6  [65-70]
        jmp (kptr)              ; 5  [71-75]: the kernel starts at cycle 0 of line 115
        IF (* & $FF) + 150 > $100
        ALIGN 256
        ENDIF
ExitLine:                       ; line 129 (ranks done) or 151 (suits done), from cycle 2
        lda #0                  ; 2  [2-3]
        sta GRP0                ; 3  [4-6]
        sta GRP1                ; 3  [7-9]
        lda pf1                 ; 3  [10-12]
        sta COLUPF              ; 3  [13-15]
        ldx pf2                 ; 3  [16-18]
        lda streamend           ; 3  [19-21]
        cmp streamend2          ; 3  [22-24]
        beq .second             ; 2  [25-26]  (3 if taken)
        SLEEP 3                 ; 3  [27-29]
        stx COLUPF              ; 3  [30-32]
        lda pf3                 ; 3  [33-35]
        SLEEP 5                 ; 5  [36-40]
        sta COLUPF              ; 3  [41-43]
        ldx pf4                 ; 3  [44-46]
        SLEEP 5                 ; 5  [47-51]
        stx COLUPF              ; 3  [52-54]
        lda pf5                 ; 3  [55-57]
        SLEEP 4                 ; 4  [58-61]
        sta COLUPF              ; 3  [62-64]
        lda streamend2          ; 3  [65-67]  the suits next
        sta streamend           ; 3  [68-70]
        ldy #6                  ; 2  [71-72]
.m2     sta WSYNC               ; [73-75] ends line 129
        BODY                    ; lines 130-135
        dey
        bne .m2
        sta WSYNC               ; ends line 135
        BODY                    ; line 136
        SLEEP 6                 ; 6  [65-70]
        jmp (kptr)              ; 5  [71-75]: the suits start at cycle 0 of line 137
.second SLEEP 2                 ; 2  [28-29]
        stx COLUPF              ; 3  [30-32]
        lda pf3                 ; 3  [33-35]
        SLEEP 5                 ; 5  [36-40]
        sta COLUPF              ; 3  [41-43]
        ldx pf4                 ; 3  [44-46]
        SLEEP 5                 ; 5  [47-51]
        stx COLUPF              ; 3  [52-54]
        lda pf5                 ; 3  [55-57]
        SLEEP 4                 ; 4  [58-61]
        sta COLUPF              ; 3  [62-64]
        ldy #15                 ; 2  [65-66]
        jmp .m3                 ; 3  [67-69]
.m3     sta WSYNC               ; [70-72] ends line 151
        BODY                    ; lines 152-166
        dey
        bne .m3
        sta WSYNC               ; ends line 166
        jmp PostBand

        IF (* & $FF) > $E8
        ALIGN 256
        ENDIF
Marker .byte $00,$1C,$12,$12,$12,$1C,$00,$3C,$20,$20,$20,$20,$00,$30,$48,$48,$48,$30,$00,$90,$90,$F0,$90,$90
CommonEnd

        IF * > KTAB
        ERR
        ENDIF
        ORG KTAB
; ---- this bank's kernel table, by index: address, P0 and P1 x and NUSIZ, and for a sprite that
; draws a single card, which card's colour it takes (KFX0/KFX1: 0-4 = c1-c5) ----
KLO      .byte <U31,<D10,<D21,<D02,<D05,<D06,<D09,<D13,<D14,<D17,<D18,<D22
KHI      .byte >U31,>D10,>D21,>D02,>D05,>D06,>D09,>D13,>D14,>D17,>D18,>D22
KP0X     .byte 12,12,12,12,12,12,12,12,12,12,12,12
KNUS0    .byte 6,$36,$36,$36,$36,$36,$36,$36,$36,$36,$36,$36
KP1X     .byte 108,108,108,108,108,108,108,108,108,108,108,108
KNUS1    .byte 2,$32,$32,$32,$32,$32,$32,$32,$32,$32,$32,$32
KFX0     .byte 0,0,0,0,0,0,0,0,0,0,0,0
KFX1     .byte 0,0,0,0,0,0,0,0,0,0,0,0

        ORG $F3B5
        ALIGN 256
; =====================================================================================================
; Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
;
; normal.inc: the glyph kernel for pattern 31, all five cards face up, written by hand. (The other 30
; face-up kernels are written by tools/sched_up.py.) emit.py renames U31 to U31.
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
U31:                            ; line A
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
        bne U31                 ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 188 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D10: pattern 01010 (1 = a card back), 4 lines per pass ----
D10_exit  jmp PostBandB
D10:
D10_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D10_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BG                 ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BACK               ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        ldy pA4                 ; 3  [47-49]
        sty PF1                 ; 3  [50-52]
        stx COLUBK              ; 3  [53-55]
        ldx pA5                 ; 3  [56-58]
        stx PF2                 ; 3  [59-61]
        sta COLUBK              ; 3  [62-64]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pA1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BACK               ; 2  [12-13]
        ldx pA2                 ; 3  [14-16]
        SLEEP 12                ; 12  [17-28]
        sta COLUBK              ; 3  [29-31]
        stx PF2                 ; 3  [32-34]
        ldx #BG                 ; 2  [35-36]
        ldy pA3                 ; 3  [37-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pA4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BACK               ; 2  [12-13]
        ldx pB2                 ; 3  [14-16]
        SLEEP 12                ; 12  [17-28]
        sta COLUBK              ; 3  [29-31]
        stx PF2                 ; 3  [32-34]
        ldx #BG                 ; 2  [35-36]
        ldy pB3                 ; 3  [37-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pB4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BACK               ; 2  [12-13]
        ldx pB2                 ; 3  [14-16]
        SLEEP 12                ; 12  [17-28]
        sta COLUBK              ; 3  [29-31]
        stx PF2                 ; 3  [32-34]
        ldx #BG                 ; 2  [35-36]
        ldy pB3                 ; 3  [37-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pB4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        jmp D10_loop
        IF (* & $FF) + 188 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D21: pattern 10101 (1 = a card back), 4 lines per pass ----
D21_exit  jmp PostBandB
D21:
D21_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D21_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BACK               ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BG                 ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        ldy pA4                 ; 3  [47-49]
        sty PF1                 ; 3  [50-52]
        stx COLUBK              ; 3  [53-55]
        ldx pA5                 ; 3  [56-58]
        stx PF2                 ; 3  [59-61]
        sta COLUBK              ; 3  [62-64]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pA1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BG                 ; 2  [12-13]
        ldx pA2                 ; 3  [14-16]
        SLEEP 12                ; 12  [17-28]
        sta COLUBK              ; 3  [29-31]
        stx PF2                 ; 3  [32-34]
        ldx #BACK               ; 2  [35-36]
        ldy pA3                 ; 3  [37-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pA4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BG                 ; 2  [12-13]
        ldx pB2                 ; 3  [14-16]
        SLEEP 12                ; 12  [17-28]
        sta COLUBK              ; 3  [29-31]
        stx PF2                 ; 3  [32-34]
        ldx #BACK               ; 2  [35-36]
        ldy pB3                 ; 3  [37-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pB4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BG                 ; 2  [12-13]
        ldx pB2                 ; 3  [14-16]
        SLEEP 12                ; 12  [17-28]
        sta COLUBK              ; 3  [29-31]
        stx PF2                 ; 3  [32-34]
        ldx #BACK               ; 2  [35-36]
        ldy pB3                 ; 3  [37-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pB4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        jmp D21_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D02: pattern 00010 (1 = a card back), 4 lines per pass ----
D02_exit  jmp PostBandB
D02:
D02_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D02_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BG                 ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx pA2                 ; 3  [24-26]
        stx PF2                 ; 3  [27-29]
        ldx pA3                 ; 3  [30-32]
        stx PF0                 ; 3  [33-35]
        ldx pA4                 ; 3  [36-38]
        stx PF1                 ; 3  [39-41]
        ldx #BACK               ; 2  [42-43]
        SLEEP 7                 ; 7  [44-50]
        stx COLUBK              ; 3  [51-53]
        ldx pA5                 ; 3  [54-56]
        stx PF2                 ; 3  [57-59]
        SLEEP 2                 ; 2  [60-61]
        sta COLUBK              ; 3  [62-64]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pA1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda pA2                 ; 3  [12-14]
        sta PF2                 ; 3  [15-17]
        lda pA3                 ; 3  [18-20]
        SLEEP 4                 ; 4  [21-24]
        sta PF0                 ; 3  [25-27]
        lda pA4                 ; 3  [28-30]
        SLEEP 5                 ; 5  [31-35]
        sta PF1                 ; 3  [36-38]
        lda #BACK               ; 2  [39-40]
        SLEEP 10                ; 10  [41-50]
        sta COLUBK              ; 3  [51-53]
        lda pA5                 ; 3  [54-56]
        sta PF2                 ; 3  [57-59]
        lda #BG                 ; 2  [60-61]
        sta COLUBK              ; 3  [62-64]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda pB2                 ; 3  [12-14]
        sta PF2                 ; 3  [15-17]
        lda pB3                 ; 3  [18-20]
        SLEEP 4                 ; 4  [21-24]
        sta PF0                 ; 3  [25-27]
        lda pB4                 ; 3  [28-30]
        SLEEP 5                 ; 5  [31-35]
        sta PF1                 ; 3  [36-38]
        lda #BACK               ; 2  [39-40]
        SLEEP 10                ; 10  [41-50]
        sta COLUBK              ; 3  [51-53]
        lda pB5                 ; 3  [54-56]
        sta PF2                 ; 3  [57-59]
        lda #BG                 ; 2  [60-61]
        sta COLUBK              ; 3  [62-64]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda pB2                 ; 3  [12-14]
        sta PF2                 ; 3  [15-17]
        lda pB3                 ; 3  [18-20]
        SLEEP 4                 ; 4  [21-24]
        sta PF0                 ; 3  [25-27]
        lda pB4                 ; 3  [28-30]
        SLEEP 5                 ; 5  [31-35]
        sta PF1                 ; 3  [36-38]
        lda #BACK               ; 2  [39-40]
        SLEEP 10                ; 10  [41-50]
        sta COLUBK              ; 3  [51-53]
        lda pB5                 ; 3  [54-56]
        sta PF2                 ; 3  [57-59]
        lda #BG                 ; 2  [60-61]
        sta COLUBK              ; 3  [62-64]
        jmp D02_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D05: pattern 00101 (1 = a card back), 4 lines per pass ----
D05_exit  jmp PostBandB
D05:
D05_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D05_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BG                 ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx pA2                 ; 3  [24-26]
        stx PF2                 ; 3  [27-29]
        ldx #BACK               ; 2  [30-31]
        ldy pA3                 ; 3  [32-34]
        SLEEP 5                 ; 5  [35-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pA4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pA1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx pA2                 ; 3  [17-19]
        stx PF2                 ; 3  [20-22]
        ldx #BACK               ; 2  [23-24]
        ldy pA3                 ; 3  [25-27]
        SLEEP 12                ; 12  [28-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pA4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx pB2                 ; 3  [17-19]
        stx PF2                 ; 3  [20-22]
        ldx #BACK               ; 2  [23-24]
        ldy pB3                 ; 3  [25-27]
        SLEEP 12                ; 12  [28-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pB4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx pB2                 ; 3  [17-19]
        stx PF2                 ; 3  [20-22]
        ldx #BACK               ; 2  [23-24]
        ldy pB3                 ; 3  [25-27]
        SLEEP 12                ; 12  [28-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldy pB4                 ; 3  [46-48]
        sty PF1                 ; 3  [49-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        jmp D05_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D06: pattern 00110 (1 = a card back), 4 lines per pass ----
D06_exit  jmp PostBandB
D06:
D06_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D06_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BG                 ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx pA2                 ; 3  [24-26]
        stx PF2                 ; 3  [27-29]
        ldx #BACK               ; 2  [30-31]
        ldy pA3                 ; 3  [32-34]
        SLEEP 5                 ; 5  [35-39]
        stx COLUBK              ; 3  [40-42]
        sty PF0                 ; 3  [43-45]
        ldx pA4                 ; 3  [46-48]
        stx PF1                 ; 3  [49-51]
        ldx pA5                 ; 3  [52-54]
        stx PF2                 ; 3  [55-57]
        SLEEP 3                 ; 3  [58-60]
        sta COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pA1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda pA2                 ; 3  [12-14]
        sta PF2                 ; 3  [15-17]
        lda #BACK               ; 2  [18-19]
        ldx pA3                 ; 3  [20-22]
        SLEEP 17                ; 17  [23-39]
        sta COLUBK              ; 3  [40-42]
        stx PF0                 ; 3  [43-45]
        lda pA4                 ; 3  [46-48]
        sta PF1                 ; 3  [49-51]
        lda pA5                 ; 3  [52-54]
        sta PF2                 ; 3  [55-57]
        lda #BG                 ; 2  [58-59]
        SLEEP 2                 ; 2  [60-61]
        sta COLUBK              ; 3  [62-64]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda pB2                 ; 3  [12-14]
        sta PF2                 ; 3  [15-17]
        lda #BACK               ; 2  [18-19]
        ldx pB3                 ; 3  [20-22]
        SLEEP 17                ; 17  [23-39]
        sta COLUBK              ; 3  [40-42]
        stx PF0                 ; 3  [43-45]
        lda pB4                 ; 3  [46-48]
        sta PF1                 ; 3  [49-51]
        lda pB5                 ; 3  [52-54]
        sta PF2                 ; 3  [55-57]
        lda #BG                 ; 2  [58-59]
        SLEEP 2                 ; 2  [60-61]
        sta COLUBK              ; 3  [62-64]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda pB2                 ; 3  [12-14]
        sta PF2                 ; 3  [15-17]
        lda #BACK               ; 2  [18-19]
        ldx pB3                 ; 3  [20-22]
        SLEEP 17                ; 17  [23-39]
        sta COLUBK              ; 3  [40-42]
        stx PF0                 ; 3  [43-45]
        lda pB4                 ; 3  [46-48]
        sta PF1                 ; 3  [49-51]
        lda pB5                 ; 3  [52-54]
        sta PF2                 ; 3  [55-57]
        lda #BG                 ; 2  [58-59]
        SLEEP 2                 ; 2  [60-61]
        sta COLUBK              ; 3  [62-64]
        jmp D06_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D09: pattern 01001 (1 = a card back), 4 lines per pass ----
D09_exit  jmp PostBandB
D09:
D09_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D09_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BG                 ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BACK               ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pA4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pA5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pA1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BACK               ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pA4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pA5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BACK               ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pB4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pB5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BACK               ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pB4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pB5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        jmp D09_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D13: pattern 01101 (1 = a card back), 4 lines per pass ----
D13_exit  jmp PostBandB
D13:
D13_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D13_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BG                 ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BACK               ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pA4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pA1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BACK               ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pA4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BACK               ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pB4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BG                 ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BACK               ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pB4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        jmp D13_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D14: pattern 01110 (1 = a card back), 4 lines per pass ----
D14_exit  jmp PostBandB
D14:
D14_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D14_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BG                 ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BACK               ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldx pA2                 ; 3  [32-34]
        stx PF2                 ; 3  [35-37]
        ldx pA3                 ; 3  [38-40]
        stx PF0                 ; 3  [41-43]
        ldx pA4                 ; 3  [44-46]
        stx PF1                 ; 3  [47-49]
        ldx pA5                 ; 3  [50-52]
        stx PF2                 ; 3  [53-55]
        SLEEP 5                 ; 5  [56-60]
        sta COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pA1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BACK               ; 2  [12-13]
        SLEEP 15                ; 15  [14-28]
        sta COLUBK              ; 3  [29-31]
        lda pA2                 ; 3  [32-34]
        sta PF2                 ; 3  [35-37]
        lda pA3                 ; 3  [38-40]
        sta PF0                 ; 3  [41-43]
        lda pA4                 ; 3  [44-46]
        sta PF1                 ; 3  [47-49]
        lda pA5                 ; 3  [50-52]
        sta PF2                 ; 3  [53-55]
        lda #BG                 ; 2  [56-57]
        SLEEP 3                 ; 3  [58-60]
        sta COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BACK               ; 2  [12-13]
        SLEEP 15                ; 15  [14-28]
        sta COLUBK              ; 3  [29-31]
        lda pB2                 ; 3  [32-34]
        sta PF2                 ; 3  [35-37]
        lda pB3                 ; 3  [38-40]
        sta PF0                 ; 3  [41-43]
        lda pB4                 ; 3  [44-46]
        sta PF1                 ; 3  [47-49]
        lda pB5                 ; 3  [50-52]
        sta PF2                 ; 3  [53-55]
        lda #BG                 ; 2  [56-57]
        SLEEP 3                 ; 3  [58-60]
        sta COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BACK               ; 2  [12-13]
        SLEEP 15                ; 15  [14-28]
        sta COLUBK              ; 3  [29-31]
        lda pB2                 ; 3  [32-34]
        sta PF2                 ; 3  [35-37]
        lda pB3                 ; 3  [38-40]
        sta PF0                 ; 3  [41-43]
        lda pB4                 ; 3  [44-46]
        sta PF1                 ; 3  [47-49]
        lda pB5                 ; 3  [50-52]
        sta PF2                 ; 3  [53-55]
        lda #BG                 ; 2  [56-57]
        SLEEP 3                 ; 3  [58-60]
        sta COLUBK              ; 3  [61-63]
        jmp D14_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D17: pattern 10001 (1 = a card back), 4 lines per pass ----
D17_exit  jmp PostBandB
D17:
D17_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D17_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BACK               ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BG                 ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldx pA2                 ; 3  [32-34]
        stx PF2                 ; 3  [35-37]
        ldx pA3                 ; 3  [38-40]
        stx PF0                 ; 3  [41-43]
        ldx pA4                 ; 3  [44-46]
        stx PF1                 ; 3  [47-49]
        ldx pA5                 ; 3  [50-52]
        stx PF2                 ; 3  [53-55]
        SLEEP 5                 ; 5  [56-60]
        sta COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pA1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BG                 ; 2  [12-13]
        SLEEP 15                ; 15  [14-28]
        sta COLUBK              ; 3  [29-31]
        lda pA2                 ; 3  [32-34]
        sta PF2                 ; 3  [35-37]
        lda pA3                 ; 3  [38-40]
        sta PF0                 ; 3  [41-43]
        lda pA4                 ; 3  [44-46]
        sta PF1                 ; 3  [47-49]
        lda pA5                 ; 3  [50-52]
        sta PF2                 ; 3  [53-55]
        lda #BACK               ; 2  [56-57]
        SLEEP 3                 ; 3  [58-60]
        sta COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BG                 ; 2  [12-13]
        SLEEP 15                ; 15  [14-28]
        sta COLUBK              ; 3  [29-31]
        lda pB2                 ; 3  [32-34]
        sta PF2                 ; 3  [35-37]
        lda pB3                 ; 3  [38-40]
        sta PF0                 ; 3  [41-43]
        lda pB4                 ; 3  [44-46]
        sta PF1                 ; 3  [47-49]
        lda pB5                 ; 3  [50-52]
        sta PF2                 ; 3  [53-55]
        lda #BACK               ; 2  [56-57]
        SLEEP 3                 ; 3  [58-60]
        sta COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda pB1                 ; 3  [6-8]
        sta PF1                 ; 3  [9-11]
        lda #BG                 ; 2  [12-13]
        SLEEP 15                ; 15  [14-28]
        sta COLUBK              ; 3  [29-31]
        lda pB2                 ; 3  [32-34]
        sta PF2                 ; 3  [35-37]
        lda pB3                 ; 3  [38-40]
        sta PF0                 ; 3  [41-43]
        lda pB4                 ; 3  [44-46]
        sta PF1                 ; 3  [47-49]
        lda pB5                 ; 3  [50-52]
        sta PF2                 ; 3  [53-55]
        lda #BACK               ; 2  [56-57]
        SLEEP 3                 ; 3  [58-60]
        sta COLUBK              ; 3  [61-63]
        jmp D17_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D18: pattern 10010 (1 = a card back), 4 lines per pass ----
D18_exit  jmp PostBandB
D18:
D18_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D18_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BACK               ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BG                 ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pA4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BACK               ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pA1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BG                 ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pA4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pA5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BACK               ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BG                 ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pB4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BACK               ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BG                 ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sty PF0                 ; 3  [41-43]
        ldy pB4                 ; 3  [44-46]
        sty PF1                 ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUBK              ; 3  [52-54]
        lda pB5                 ; 3  [55-57]
        sta PF2                 ; 3  [58-60]
        stx COLUBK              ; 3  [61-63]
        jmp D18_loop
        IF (* & $FF) + 187 > $100
        ALIGN 256
        ENDIF
; ---- face-down kernel D22: pattern 10110 (1 = a card back), 4 lines per pass ----
D22_exit  jmp PostBandB
D22:
D22_loop  sta WSYNC
        dec cnt                 ; 5  [0-4]
        beq D22_exit             ; 2  [5-6]
        ; line 1 (pattern A)
        lda pA0                 ; 3  [7-9]
        sta PF0                 ; 3  [10-12]
        lda #BACK               ; 2  [13-14]
        sta COLUBK              ; 3  [15-17]
        ldx pA1                 ; 3  [18-20]
        stx PF1                 ; 3  [21-23]
        ldx #BG                 ; 2  [24-25]
        SLEEP 3                 ; 3  [26-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pA4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pA5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 2 (pattern A)
        lda pA0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BACK               ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pA1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BG                 ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pA2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pA3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pA4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pA5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 3 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BACK               ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BG                 ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pB4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pB5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        sta WSYNC
        ; line 4 (pattern B)
        lda pB0                 ; 3  [0-2]
        sta PF0                 ; 3  [3-5]
        lda #BACK               ; 2  [6-7]
        sta COLUBK              ; 3  [8-10]
        ldx pB1                 ; 3  [11-13]
        stx PF1                 ; 3  [14-16]
        ldx #BG                 ; 2  [17-18]
        SLEEP 10                ; 10  [19-28]
        stx COLUBK              ; 3  [29-31]
        ldy pB2                 ; 3  [32-34]
        sty PF2                 ; 3  [35-37]
        ldy pB3                 ; 3  [38-40]
        sta COLUBK              ; 3  [41-43]
        sty PF0                 ; 3  [44-46]
        lda pB4                 ; 3  [47-49]
        sta PF1                 ; 3  [50-52]
        lda pB5                 ; 3  [53-55]
        sta PF2                 ; 3  [56-58]
        SLEEP 2                 ; 2  [59-60]
        stx COLUBK              ; 3  [61-63]
        jmp D22_loop
        IF * > $FFF4
        ERR
        ENDIF

        ORG $FFFC
        .word Reset
        .word Reset
