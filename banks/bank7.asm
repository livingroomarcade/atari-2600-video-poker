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
; Bank 7.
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
KLO      .byte 0,0,0,0,0,0,0,0,0,0,0,0
KHI      .byte 0,0,0,0,0,0,0,0,0,0,0,0
KP0X     .byte 0,0,0,0,0,0,0,0,0,0,0,0
KNUS0    .byte 0,0,0,0,0,0,0,0,0,0,0,0
KP1X     .byte 0,0,0,0,0,0,0,0,0,0,0,0
KNUS1    .byte 0,0,0,0,0,0,0,0,0,0,0,0
KFX0     .byte 0,0,0,0,0,0,0,0,0,0,0,0
KFX1     .byte 0,0,0,0,0,0,0,0,0,0,0,0

        ORG $F3B5
        IF * > $FFF4
        ERR
        ENDIF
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

W_GAME = 70
W_OVER = 75
W_STATS = 80
W_BHAND = 85
W_BWIN = 90
W_DASH = 95
W_NEWGAME = 20
W_BACK = 30
W_YN = 40
PAYPF1_0 = $C4
PAYPF2_0 = $05
PAYPF1_1 = $AA
PAYPF2_1 = $05
PAYPF1_2 = $CE
PAYPF2_2 = $02
PAYPF1_3 = $8A
PAYPF2_3 = $02
PAYPF1_4 = $8A
PAYPF2_4 = $02
        IF (* & $FF) > 156
        ALIGN 256
        ENDIF
NL1      .byte $00,$00,$00,$00,$00,$74,$24,$25,$25,$22,$74,$24,$25,$25,$22,$74,$24,$25,$25,$22,$74,$24,$25,$25,$22,$E8,$48,$4A,$4A,$45,$00,$00,$00,$00,$00,$08,$14,$1C,$14,$14,$6E,$84,$44,$24,$C4,$03,$02,$03,$02,$02,$00,$00,$00,$00,$00,$02,$02,$03,$02,$02,$00,$00,$00,$00,$00,$03,$02,$03,$02,$02,$00,$01,$01,$01,$00,$00,$00,$00,$00,$00,$01,$02,$01,$00,$03,$39,$A2,$31,$A0,$3B,$9C,$51,$98,$50,$9D,$00,$00,$00,$00,$00
        IF (* & $FF) > 156
        ALIGN 256
        ENDIF
NL2      .byte $00,$00,$00,$00,$00,$12,$2A,$2A,$2A,$11,$12,$2A,$2A,$2A,$11,$12,$2A,$2A,$2A,$11,$12,$2A,$2A,$2A,$11,$09,$15,$15,$15,$08,$03,$04,$02,$04,$03,$48,$28,$18,$28,$48,$23,$55,$73,$55,$55,$45,$44,$44,$44,$DC,$57,$51,$53,$51,$71,$49,$55,$55,$55,$C9,$05,$05,$07,$04,$04,$48,$55,$94,$95,$89,$93,$A8,$BA,$AA,$AB,$52,$55,$55,$55,$22,$9D,$48,$C8,$49,$48,$1D,$08,$08,$09,$08,$3B,$10,$11,$12,$11,$00,$00,$C0,$00,$00
        IF (* & $FF) > 246
        ALIGN 256
        ENDIF
ROW10    .byte 0,0,1,1,2,2,3,3,4,4
        IF (* & $FF) > 239
        ALIGN 256
        ENDIF
MUL5B    .byte 0,5,10,15,20,25,30,35,40,45,50,55,60,65,70,75,80
        IF (* & $FF) > 243
        ALIGN 256
        ENDIF
NTOP     .byte 0,0,0,0,0,0,30,0,0,50,60,40,65
        IF (* & $FF) > 243
        ALIGN 256
        ENDIF
NBOT     .byte 0,5,10,15,20,25,35,40,45,55,35,45,45
        IF (* & $FF) > 156
        ALIGN 256
        ENDIF
NR0      .byte $00,$00,$00,$00,$00,$00,$00,$00,$80,$00,$00,$80,$80,$80,$00,$80,$80,$80,$80,$80,$00,$80,$80,$80,$80,$C0,$40,$C0,$40,$40,$20,$50,$50,$50,$20,$70,$20,$20,$20,$70,$70,$20,$20,$20,$70,$90,$50,$90,$10,$D0,$10,$10,$10,$10,$70,$90,$50,$90,$10,$D0,$20,$50,$50,$50,$20,$90,$50,$C0,$40,$40,$80,$D0,$A0,$80,$80,$70,$10,$30,$10,$70,$C0,$90,$90,$90,$90,$40,$40,$C0,$40,$40,$80,$80,$80,$80,$00,$00,$00,$10,$00,$00
        IF (* & $FF) > 156
        ALIGN 256
        ENDIF
NR1      .byte $00,$00,$00,$00,$00,$48,$49,$40,$40,$81,$88,$49,$40,$80,$C1,$24,$44,$80,$40,$20,$88,$49,$C0,$40,$41,$13,$A9,$39,$29,$2B,$E0,$80,$C0,$80,$80,$96,$D5,$B5,$95,$96,$6A,$8A,$AE,$AA,$6A,$A8,$28,$38,$A8,$28,$80,$80,$80,$80,$E0,$B8,$20,$30,$A0,$38,$E0,$80,$C0,$80,$80,$20,$A0,$A0,$A0,$B8,$70,$40,$60,$40,$70,$C0,$A0,$C0,$A0,$A0,$98,$20,$10,$08,$30,$92,$AB,$BA,$AA,$AA,$17,$12,$52,$52,$A7,$00,$00,$00,$00,$00
        IF (* & $FF) > 250
        ALIGN 256
        ENDIF
K0T      .byte 0,1,1,2,2,3
        IF (* & $FF) > 251
        ALIGN 256
        ENDIF
BETPF1   .byte $CE,$A8,$CC,$A8,$CE
        IF (* & $FF) > 251
        ALIGN 256
        ENDIF
BETPF2   .byte $07,$02,$02,$02,$02
        ALIGN 256
FONTHI  .byte $E0,$A0,$A0,$A0,$E0,$40,$C0,$40,$40,$E0,$E0,$20,$E0,$80,$E0,$E0,$20,$E0,$20,$E0,$A0,$A0,$E0,$20,$20,$E0,$80,$E0,$20,$E0,$E0,$80,$E0,$A0,$E0,$E0,$20,$20,$20,$20,$E0,$A0,$E0,$A0,$E0,$E0,$A0,$E0,$20,$E0,$E0,$A0,$E0,$A0,$A0,$C0,$A0,$C0,$A0,$C0,$E0,$80,$80,$80,$E0,$C0,$A0,$A0,$A0,$C0,$E0,$80,$E0,$80,$E0,$E0,$80,$E0,$80,$80,0,0,0,0,0
FONTLO  .byte $0E,$0A,$0A,$0A,$0E,$04,$0C,$04,$04,$0E,$0E,$02,$0E,$08,$0E,$0E,$02,$0E,$02,$0E,$0A,$0A,$0E,$02,$02,$0E,$08,$0E,$02,$0E,$0E,$08,$0E,$0A,$0E,$0E,$02,$02,$02,$02,$0E,$0A,$0E,$0A,$0E,$0E,$0A,$0E,$02,$0E,$0E,$0A,$0E,$0A,$0A,$0C,$0A,$0C,$0A,$0C,$0E,$08,$08,$08,$0E,$0C,$0A,$0A,$0A,$0C,$0E,$08,$0E,$08,$0E,$0E,$08,$0E,$08,$08,0,0,0,0,0
P2HI    .byte $0E,$0A,$0A,$0A,$0E,$04,$06,$04,$04,$0E,$0E,$08,$0E,$02,$0E,$0E,$08,$0E,$08,$0E,$0A,$0A,$0E,$08,$08,$0E,$02,$0E,$08,$0E,$0E,$02,$0E,$0A,$0E,$0E,$08,$08,$08,$08,$0E,$0A,$0E,$0A,$0E,$0E,$0A,$0E,$08,$0E,$0E,$0A,$0E,$0A,$0A,$06,$0A,$06,$0A,$06,$0E,$02,$02,$02,$0E,$06,$0A,$0A,$0A,$06,$0E,$02,$0E,$02,$0E,$0E,$02,$0E,$02,$02,0,0,0,0,0
        ALIGN 256
P2LO    .byte $E0,$A0,$A0,$A0,$E0,$40,$60,$40,$40,$E0,$E0,$80,$E0,$20,$E0,$E0,$80,$E0,$80,$E0,$A0,$A0,$E0,$80,$80,$E0,$20,$E0,$80,$E0,$E0,$20,$E0,$A0,$E0,$E0,$80,$80,$80,$80,$E0,$A0,$E0,$A0,$E0,$E0,$A0,$E0,$80,$E0,$E0,$A0,$E0,$A0,$A0,$60,$A0,$60,$A0,$60,$E0,$20,$20,$20,$E0,$60,$A0,$A0,$A0,$60,$E0,$20,$E0,$20,$E0,$E0,$20,$E0,$20,$20,0,0,0,0,0
P0D      .byte $70,$50,$50,$50,$70,$20,$30,$20,$20,$70,$70,$40,$70,$10,$70,$70,$40,$70,$40,$70,$50,$50,$70,$40,$40,$70,$10,$70,$40,$70,$70,$10,$70,$50,$70,$70,$40,$40,$40,$40,$70,$50,$70,$50,$70,$70,$50,$70,$40,$70,$70,$50,$70,$50,$50,$30,$50,$30,$50,$30,$70,$10,$10,$10,$70,$30,$50,$50,$50,$30,$70,$10,$70,$10,$70,$70,$10,$70,$10,$10,$00,$00,$00,$00,$00
P2D      .byte $07,$05,$05,$05,$07,$02,$03,$02,$02,$07,$07,$04,$07,$01,$07,$07,$04,$07,$04,$07,$05,$05,$07,$04,$04,$07,$01,$07,$04,$07,$07,$01,$07,$05,$07,$07,$04,$04,$04,$04,$07,$05,$07,$05,$07,$07,$05,$07,$04,$07,$07,$05,$07,$05,$05,$03,$05,$03,$05,$03,$07,$01,$01,$01,$07,$03,$05,$05,$05,$03,$07,$01,$07,$01,$07,$07,$01,$07,$01,$01,$00,$00,$00,$00,$00
        IF (* & $FF) > 156
        ALIGN 256
        ENDIF
NR2      .byte $00,$00,$00,$00,$00,$03,$00,$01,$02,$01,$03,$00,$01,$02,$01,$06,$01,$02,$04,$03,$03,$00,$01,$02,$01,$0D,$14,$0C,$14,$15,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$07,$02,$02,$02,$02,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$1A,$2A,$2B,$2A,$1A,$12,$16,$1A,$12,$12,$00,$00,$00,$00,$00
        IF (* & $FF) > 156
        ALIGN 256
        ENDIF
NL0      .byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$C0,$40,$C0,$40,$C0,$80,$80,$80,$80,$80,$00,$00,$00,$00,$00
        IF * > $FFF4
        ERR
        ENDIF


        ORG $FFFC
        .word Reset
        .word Reset
