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
; Bank 4.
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
KLO      .byte <U26,<U27,<U29,<U11,<U13,<U28,<U03,<U06,<U07,<U12,<U14,<U15
KHI      .byte >U26,>U27,>U29,>U11,>U13,>U28,>U03,>U06,>U07,>U12,>U14,>U15
KP0X     .byte 12,12,12,44,44,12,108,76,76,44,44,44
KNUS0    .byte 0,2,2,0,0,6,2,2,6,2,6,0
KP1X     .byte 44,108,76,108,76,12,12,12,12,12,12,76
KNUS1    .byte 4,2,4,2,4,0,0,0,0,0,0,6
KFX0     .byte 0,0,0,1,1,0,0,0,0,0,0,1
KFX1     .byte 0,0,0,0,0,0,0,0,0,0,0,0

        ORG $F3B5
        IF (* & $FF) + 92 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U26: pattern 11010 (1 = a face-up card), stride 3 ----
U26:
        ; line A
        ldx #CARD               ; 2  [0-1]
        stx COLUPF              ; 3  [2-4]
        pla                     ; 4  [5-8]
        sta GRP0                ; 3  [9-11]
        pla                     ; 4  [12-15]
        sta GRP1                ; 3  [16-18]
        lda c2                  ; 3  [19-21]
        sta COLUP1              ; 3  [22-24]
        ldy #BG                 ; 2  [25-26]
        pla                     ; 4  [27-30]
        SLEEP 9                 ; 9  [31-39]
        sty COLUPF              ; 3  [40-42]
        sta GRP1                ; 3  [43-45]
        lda c4                  ; 3  [46-48]
        SLEEP 2                 ; 2  [49-50]
        stx COLUPF              ; 3  [51-53]
        sta COLUP1              ; 3  [54-56]
        SLEEP 4                 ; 4  [57-60]
        sty COLUPF              ; 3  [61-63]
        ldx rowstart            ; 3  [64-66]
        txs                     ; 2  [67-68]
        SLEEP 7                 ; 7  [69-75]
        ; line B
        ldx #CARD               ; 2  [0-1]
        stx COLUPF              ; 3  [2-4]
        pla                     ; 4  [5-8]
        sta GRP0                ; 3  [9-11]
        pla                     ; 4  [12-15]
        sta GRP1                ; 3  [16-18]
        lda c2                  ; 3  [19-21]
        sta COLUP1              ; 3  [22-24]
        ldy #BG                 ; 2  [25-26]
        pla                     ; 4  [27-30]
        SLEEP 9                 ; 9  [31-39]
        sty COLUPF              ; 3  [40-42]
        sta GRP1                ; 3  [43-45]
        lda c4                  ; 3  [46-48]
        SLEEP 2                 ; 2  [49-50]
        stx COLUPF              ; 3  [51-53]
        sta COLUP1              ; 3  [54-56]
        tsx                     ; 2  [57-58]
        stx rowstart            ; 3  [59-61]
        sty COLUPF              ; 3  [62-64]
        cpx streamend           ; 3  [65-67]
        SLEEP 5                 ; 5  [68-72]
        bne U26                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 92 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U27: pattern 11011 (1 = a face-up card), stride 4 ----
U27:
        ; line A
        pla                     ; 4  [0-3]
        sta GRP0                ; 3  [4-6]
        lda c1                  ; 3  [7-9]
        sta COLUP0              ; 3  [10-12]
        pla                     ; 4  [13-16]
        ldx c2                  ; 3  [17-19]
        SLEEP 7                 ; 7  [20-26]
        sta GRP0                ; 3  [27-29]
        stx COLUP0              ; 3  [30-32]
        lda #BG                 ; 2  [33-34]
        ldx #CARD               ; 2  [35-36]
        ldy c4                  ; 3  [37-39]
        sta COLUPF              ; 3  [40-42]
        sty COLUP1              ; 3  [43-45]
        pla                     ; 4  [46-49]
        sta GRP1                ; 3  [50-52]
        stx COLUPF              ; 3  [53-55]
        pla                     ; 4  [56-59]
        sta GRP1                ; 3  [60-62]
        lda c5                  ; 3  [63-65]
        sta COLUP1              ; 3  [66-68]
        ldx rowstart            ; 3  [69-71]
        txs                     ; 2  [72-73]
        SLEEP 2                 ; 2  [74-75]
        ; line B
        pla                     ; 4  [0-3]
        sta GRP0                ; 3  [4-6]
        lda c1                  ; 3  [7-9]
        sta COLUP0              ; 3  [10-12]
        pla                     ; 4  [13-16]
        ldx c2                  ; 3  [17-19]
        ldy c4                  ; 3  [20-22]
        sty COLUP1              ; 3  [23-25]
        ldy #BG                 ; 2  [26-27]
        sta GRP0                ; 3  [28-30]
        stx COLUP0              ; 3  [31-33]
        ldx #CARD               ; 2  [34-35]
        pla                     ; 4  [36-39]
        sty COLUPF              ; 3  [40-42]
        sta GRP1                ; 3  [43-45]
        pla                     ; 4  [46-49]
        ldy c5                  ; 3  [50-52]
        stx COLUPF              ; 3  [53-55]
        tsx                     ; 2  [56-57]
        stx rowstart            ; 3  [58-60]
        sta GRP1                ; 3  [61-63]
        sty COLUP1              ; 3  [64-66]
        cpx streamend           ; 3  [67-69]
        SLEEP 3                 ; 3  [70-72]
        bne U27                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 92 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U29: pattern 11101 (1 = a face-up card), stride 4 ----
U29:
        ; line A
        pla                     ; 4  [0-3]
        sta GRP0                ; 3  [4-6]
        lda c1                  ; 3  [7-9]
        sta COLUP0              ; 3  [10-12]
        pla                     ; 4  [13-16]
        ldx c2                  ; 3  [17-19]
        SLEEP 7                 ; 7  [20-26]
        sta GRP0                ; 3  [27-29]
        stx COLUP0              ; 3  [30-32]
        pla                     ; 4  [33-36]
        sta GRP1                ; 3  [37-39]
        lda c3                  ; 3  [40-42]
        sta COLUP1              ; 3  [43-45]
        lda #BG                 ; 2  [46-47]
        ldx #CARD               ; 2  [48-49]
        ldy c5                  ; 3  [50-52]
        sta COLUPF              ; 3  [53-55]
        sty COLUP1              ; 3  [56-58]
        pla                     ; 4  [59-62]
        stx COLUPF              ; 3  [63-65]
        sta GRP1                ; 3  [66-68]
        ldx rowstart            ; 3  [69-71]
        txs                     ; 2  [72-73]
        SLEEP 2                 ; 2  [74-75]
        ; line B
        pla                     ; 4  [0-3]
        sta GRP0                ; 3  [4-6]
        lda c1                  ; 3  [7-9]
        sta COLUP0              ; 3  [10-12]
        pla                     ; 4  [13-16]
        ldx c2                  ; 3  [17-19]
        ldy c3                  ; 3  [20-22]
        sty COLUP1              ; 3  [23-25]
        ldy #BG                 ; 2  [26-27]
        sta GRP0                ; 3  [28-30]
        stx COLUP0              ; 3  [31-33]
        pla                     ; 4  [34-37]
        sta GRP1                ; 3  [38-40]
        pla                     ; 4  [41-44]
        tsx                     ; 2  [45-46]
        stx rowstart            ; 3  [47-49]
        sta GRP1                ; 3  [50-52]
        sty COLUPF              ; 3  [53-55]
        lda #CARD               ; 2  [56-57]
        ldy c5                  ; 3  [58-60]
        sta COLUPF              ; 3  [61-63]
        sty COLUP1              ; 3  [64-66]
        cpx streamend           ; 3  [67-69]
        SLEEP 3                 ; 3  [70-72]
        bne U29                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 91 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U11: pattern 01011 (1 = a face-up card), stride 3 ----
U11:
        ; line A
        ldx #BG                 ; 2  [0-1]
        stx COLUPF              ; 3  [2-4]
        ldy #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        SLEEP 18                ; 18  [11-28]
        sty COLUPF              ; 3  [29-31]
        sta GRP0                ; 3  [32-34]
        pla                     ; 4  [35-38]
        SLEEP 2                 ; 2  [39-40]
        stx COLUPF              ; 3  [41-43]
        sta GRP1                ; 3  [44-46]
        lda c4                  ; 3  [47-49]
        sta COLUP1              ; 3  [50-52]
        sty COLUPF              ; 3  [53-55]
        pla                     ; 4  [56-59]
        sta GRP1                ; 3  [60-62]
        lda c5                  ; 3  [63-65]
        sta COLUP1              ; 3  [66-68]
        ldx rowstart            ; 3  [69-71]
        txs                     ; 2  [72-73]
        SLEEP 2                 ; 2  [74-75]
        ; line B
        ldx #BG                 ; 2  [0-1]
        stx COLUPF              ; 3  [2-4]
        ldy #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        pla                     ; 4  [14-17]
        SLEEP 11                ; 11  [18-28]
        sty COLUPF              ; 3  [29-31]
        sta GRP1                ; 3  [32-34]
        SLEEP 5                 ; 5  [35-39]
        stx COLUPF              ; 3  [40-42]
        lda c4                  ; 3  [43-45]
        sta COLUP1              ; 3  [46-48]
        pla                     ; 4  [49-52]
        sty COLUPF              ; 3  [53-55]
        tsx                     ; 2  [56-57]
        ldy c5                  ; 3  [58-60]
        sta GRP1                ; 3  [61-63]
        sty COLUP1              ; 3  [64-66]
        stx rowstart            ; 3  [67-69]
        cpx streamend           ; 3  [70-72]
        bne U11                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 91 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U13: pattern 01101 (1 = a face-up card), stride 3 ----
U13:
        ; line A
        ldx #BG                 ; 2  [0-1]
        stx COLUPF              ; 3  [2-4]
        ldy #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        SLEEP 18                ; 18  [11-28]
        sty COLUPF              ; 3  [29-31]
        sta GRP0                ; 3  [32-34]
        pla                     ; 4  [35-38]
        sta GRP1                ; 3  [39-41]
        lda c3                  ; 3  [42-44]
        sta COLUP1              ; 3  [45-47]
        pla                     ; 4  [48-51]
        stx COLUPF              ; 3  [52-54]
        sta GRP1                ; 3  [55-57]
        lda c5                  ; 3  [58-60]
        sty COLUPF              ; 3  [61-63]
        sta COLUP1              ; 3  [64-66]
        ldx rowstart            ; 3  [67-69]
        txs                     ; 2  [70-71]
        SLEEP 4                 ; 4  [72-75]
        ; line B
        ldx #BG                 ; 2  [0-1]
        stx COLUPF              ; 3  [2-4]
        ldy #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        pla                     ; 4  [14-17]
        SLEEP 11                ; 11  [18-28]
        sty COLUPF              ; 3  [29-31]
        sta GRP1                ; 3  [32-34]
        lda c3                  ; 3  [35-37]
        sta COLUP1              ; 3  [38-40]
        pla                     ; 4  [41-44]
        SLEEP 3                 ; 3  [45-47]
        sta GRP1                ; 3  [48-50]
        stx COLUPF              ; 3  [51-53]
        tsx                     ; 2  [54-55]
        stx rowstart            ; 3  [56-58]
        lda c5                  ; 3  [59-61]
        sty COLUPF              ; 3  [62-64]
        sta COLUP1              ; 3  [65-67]
        cpx streamend           ; 3  [68-70]
        SLEEP 2                 ; 2  [71-72]
        bne U13                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 91 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U28: pattern 11100 (1 = a face-up card), stride 3 ----
U28:
        ; line A
        lda #CARD               ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        pla                     ; 4  [5-8]
        sta GRP0                ; 3  [9-11]
        lda c1                  ; 3  [12-14]
        sta COLUP0              ; 3  [15-17]
        pla                     ; 4  [18-21]
        ldx c2                  ; 3  [22-24]
        SLEEP 2                 ; 2  [25-26]
        sta GRP0                ; 3  [27-29]
        stx COLUP0              ; 3  [30-32]
        pla                     ; 4  [33-36]
        sta GRP0                ; 3  [37-39]
        lda c3                  ; 3  [40-42]
        sta COLUP0              ; 3  [43-45]
        lda #BG                 ; 2  [46-47]
        SLEEP 3                 ; 3  [48-50]
        sta COLUPF              ; 3  [51-53]
        ldx rowstart            ; 3  [54-56]
        txs                     ; 2  [57-58]
        SLEEP 17                ; 17  [59-75]
        ; line B
        lda #CARD               ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        pla                     ; 4  [5-8]
        sta GRP0                ; 3  [9-11]
        lda c1                  ; 3  [12-14]
        sta COLUP0              ; 3  [15-17]
        pla                     ; 4  [18-21]
        ldx c2                  ; 3  [22-24]
        SLEEP 2                 ; 2  [25-26]
        sta GRP0                ; 3  [27-29]
        stx COLUP0              ; 3  [30-32]
        pla                     ; 4  [33-36]
        tsx                     ; 2  [37-38]
        sta GRP0                ; 3  [39-41]
        lda c3                  ; 3  [42-44]
        sta COLUP0              ; 3  [45-47]
        stx rowstart            ; 3  [48-50]
        lda #BG                 ; 2  [51-52]
        sta COLUPF              ; 3  [53-55]
        cpx streamend           ; 3  [56-58]
        SLEEP 14                ; 14  [59-72]
        bne U28                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 90 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U03: pattern 00011 (1 = a face-up card), stride 2 ----
U03:
        ; line A
        lda #BG                 ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        ldx #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        lda c4                  ; 3  [14-16]
        sta COLUP0              ; 3  [17-19]
        SLEEP 31                ; 31  [20-50]
        stx COLUPF              ; 3  [51-53]
        pla                     ; 4  [54-57]
        SLEEP 2                 ; 2  [58-59]
        sta GRP0                ; 3  [60-62]
        lda c5                  ; 3  [63-65]
        sta COLUP0              ; 3  [66-68]
        ldx rowstart            ; 3  [69-71]
        txs                     ; 2  [72-73]
        SLEEP 2                 ; 2  [74-75]
        ; line B
        lda #BG                 ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        ldx #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        lda c4                  ; 3  [14-16]
        sta COLUP0              ; 3  [17-19]
        pla                     ; 4  [20-23]
        SLEEP 27                ; 27  [24-50]
        stx COLUPF              ; 3  [51-53]
        tsx                     ; 2  [54-55]
        stx rowstart            ; 3  [56-58]
        sta GRP0                ; 3  [59-61]
        lda c5                  ; 3  [62-64]
        sta COLUP0              ; 3  [65-67]
        cpx streamend           ; 3  [68-70]
        SLEEP 2                 ; 2  [71-72]
        bne U03                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 90 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U06: pattern 00110 (1 = a face-up card), stride 2 ----
U06:
        ; line A
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c3                  ; 3  [9-11]
        sta COLUP0              ; 3  [12-14]
        SLEEP 25                ; 25  [15-39]
        stx COLUPF              ; 3  [40-42]
        pla                     ; 4  [43-46]
        SLEEP 2                 ; 2  [47-48]
        sta GRP0                ; 3  [49-51]
        lda c4                  ; 3  [52-54]
        sta COLUP0              ; 3  [55-57]
        lda #BG                 ; 2  [58-59]
        SLEEP 2                 ; 2  [60-61]
        sta COLUPF              ; 3  [62-64]
        ldx rowstart            ; 3  [65-67]
        txs                     ; 2  [68-69]
        SLEEP 6                 ; 6  [70-75]
        ; line B
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c3                  ; 3  [9-11]
        sta COLUP0              ; 3  [12-14]
        SLEEP 25                ; 25  [15-39]
        stx COLUPF              ; 3  [40-42]
        pla                     ; 4  [43-46]
        tsx                     ; 2  [47-48]
        sta GRP0                ; 3  [49-51]
        lda c4                  ; 3  [52-54]
        sta COLUP0              ; 3  [55-57]
        stx rowstart            ; 3  [58-60]
        lda #BG                 ; 2  [61-62]
        sta COLUPF              ; 3  [63-65]
        cpx streamend           ; 3  [66-68]
        SLEEP 4                 ; 4  [69-72]
        bne U06                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 90 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U07: pattern 00111 (1 = a face-up card), stride 3 ----
U07:
        ; line A
        lda #BG                 ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        ldx #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        lda c3                  ; 3  [14-16]
        sta COLUP0              ; 3  [17-19]
        SLEEP 20                ; 20  [20-39]
        stx COLUPF              ; 3  [40-42]
        pla                     ; 4  [43-46]
        ldx c4                  ; 3  [47-49]
        sta GRP0                ; 3  [50-52]
        stx COLUP0              ; 3  [53-55]
        pla                     ; 4  [56-59]
        sta GRP0                ; 3  [60-62]
        lda c5                  ; 3  [63-65]
        sta COLUP0              ; 3  [66-68]
        ldx rowstart            ; 3  [69-71]
        txs                     ; 2  [72-73]
        SLEEP 2                 ; 2  [74-75]
        ; line B
        lda #BG                 ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        ldx #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        lda c3                  ; 3  [14-16]
        sta COLUP0              ; 3  [17-19]
        pla                     ; 4  [20-23]
        SLEEP 16                ; 16  [24-39]
        stx COLUPF              ; 3  [40-42]
        ldx c4                  ; 3  [43-45]
        ldy c5                  ; 3  [46-48]
        sta GRP0                ; 3  [49-51]
        stx COLUP0              ; 3  [52-54]
        pla                     ; 4  [55-58]
        tsx                     ; 2  [59-60]
        sta GRP0                ; 3  [61-63]
        sty COLUP0              ; 3  [64-66]
        stx rowstart            ; 3  [67-69]
        cpx streamend           ; 3  [70-72]
        bne U07                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 90 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U12: pattern 01100 (1 = a face-up card), stride 2 ----
U12:
        ; line A
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c2                  ; 3  [9-11]
        SLEEP 17                ; 17  [12-28]
        stx COLUPF              ; 3  [29-31]
        sta COLUP0              ; 3  [32-34]
        pla                     ; 4  [35-38]
        sta GRP0                ; 3  [39-41]
        lda c3                  ; 3  [42-44]
        sta COLUP0              ; 3  [45-47]
        lda #BG                 ; 2  [48-49]
        SLEEP 2                 ; 2  [50-51]
        sta COLUPF              ; 3  [52-54]
        ldx rowstart            ; 3  [55-57]
        txs                     ; 2  [58-59]
        SLEEP 16                ; 16  [60-75]
        ; line B
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c2                  ; 3  [9-11]
        SLEEP 17                ; 17  [12-28]
        stx COLUPF              ; 3  [29-31]
        sta COLUP0              ; 3  [32-34]
        pla                     ; 4  [35-38]
        sta GRP0                ; 3  [39-41]
        lda c3                  ; 3  [42-44]
        sta COLUP0              ; 3  [45-47]
        tsx                     ; 2  [48-49]
        lda #BG                 ; 2  [50-51]
        sta COLUPF              ; 3  [52-54]
        stx rowstart            ; 3  [55-57]
        cpx streamend           ; 3  [58-60]
        SLEEP 12                ; 12  [61-72]
        bne U12                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 90 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U14: pattern 01110 (1 = a face-up card), stride 3 ----
U14:
        ; line A
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c2                  ; 3  [9-11]
        sta COLUP0              ; 3  [12-14]
        SLEEP 14                ; 14  [15-28]
        stx COLUPF              ; 3  [29-31]
        pla                     ; 4  [32-35]
        ldx c3                  ; 3  [36-38]
        sta GRP0                ; 3  [39-41]
        stx COLUP0              ; 3  [42-44]
        pla                     ; 4  [45-48]
        sta GRP0                ; 3  [49-51]
        lda c4                  ; 3  [52-54]
        sta COLUP0              ; 3  [55-57]
        lda #BG                 ; 2  [58-59]
        SLEEP 2                 ; 2  [60-61]
        sta COLUPF              ; 3  [62-64]
        ldx rowstart            ; 3  [65-67]
        txs                     ; 2  [68-69]
        SLEEP 6                 ; 6  [70-75]
        ; line B
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c2                  ; 3  [9-11]
        sta COLUP0              ; 3  [12-14]
        SLEEP 14                ; 14  [15-28]
        stx COLUPF              ; 3  [29-31]
        pla                     ; 4  [32-35]
        ldx c3                  ; 3  [36-38]
        sta GRP0                ; 3  [39-41]
        stx COLUP0              ; 3  [42-44]
        pla                     ; 4  [45-48]
        sta GRP0                ; 3  [49-51]
        lda c4                  ; 3  [52-54]
        sta COLUP0              ; 3  [55-57]
        tsx                     ; 2  [58-59]
        lda #BG                 ; 2  [60-61]
        sta COLUPF              ; 3  [62-64]
        stx rowstart            ; 3  [65-67]
        cpx streamend           ; 3  [68-70]
        SLEEP 2                 ; 2  [71-72]
        bne U14                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF (* & $FF) + 90 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U15: pattern 01111 (1 = a face-up card), stride 4 ----
U15:
        ; line A
        lda #BG                 ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        ldx #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        pla                     ; 4  [14-17]
        SLEEP 11                ; 11  [18-28]
        stx COLUPF              ; 3  [29-31]
        sta GRP1                ; 3  [32-34]
        lda c3                  ; 3  [35-37]
        sta COLUP1              ; 3  [38-40]
        pla                     ; 4  [41-44]
        ldx c4                  ; 3  [45-47]
        sta GRP1                ; 3  [48-50]
        stx COLUP1              ; 3  [51-53]
        pla                     ; 4  [54-57]
        SLEEP 2                 ; 2  [58-59]
        sta GRP1                ; 3  [60-62]
        lda c5                  ; 3  [63-65]
        sta COLUP1              ; 3  [66-68]
        ldx rowstart            ; 3  [69-71]
        txs                     ; 2  [72-73]
        SLEEP 2                 ; 2  [74-75]
        ; line B
        lda #BG                 ; 2  [0-1]
        sta COLUPF              ; 3  [2-4]
        ldx #CARD               ; 2  [5-6]
        pla                     ; 4  [7-10]
        sta GRP0                ; 3  [11-13]
        lda c3                  ; 3  [14-16]
        sta COLUP1              ; 3  [17-19]
        SLEEP 9                 ; 9  [20-28]
        stx COLUPF              ; 3  [29-31]
        pla                     ; 4  [32-35]
        sta GRP1                ; 3  [36-38]
        pla                     ; 4  [39-42]
        ldx c4                  ; 3  [43-45]
        ldy c5                  ; 3  [46-48]
        sta GRP1                ; 3  [49-51]
        stx COLUP1              ; 3  [52-54]
        pla                     ; 4  [55-58]
        tsx                     ; 2  [59-60]
        sta GRP1                ; 3  [61-63]
        sty COLUP1              ; 3  [64-66]
        stx rowstart            ; 3  [67-69]
        cpx streamend           ; 3  [70-72]
        bne U15                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF * > $FFF4
        ERR
        ENDIF

        ORG $FFFC
        .word Reset
        .word Reset
