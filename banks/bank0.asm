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
; Bank 0.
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
KLO      .byte <U10,0,0,0,0,0,0,0,0,0,0,0
KHI      .byte >U10,0,0,0,0,0,0,0,0,0,0,0
KP0X     .byte 44,0,0,0,0,0,0,0,0,0,0,0
KNUS0    .byte 4,0,0,0,0,0,0,0,0,0,0,0
KP1X     .byte 12,0,0,0,0,0,0,0,0,0,0,0
KNUS1    .byte 0,0,0,0,0,0,0,0,0,0,0,0
KFX0     .byte 0,0,0,0,0,0,0,0,0,0,0,0
KFX1     .byte 0,0,0,0,0,0,0,0,0,0,0,0

; =====================================================================================================
; Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
;
; home.inc: bank 0 only. The game itself (run in the overscan), dealing, evaluating the hand,
; building the glyph stream, and the bottom of the screen (lines 167-192).
; =====================================================================================================
        ORG HOME
        jmp NewGame             ; +0 (unused)
        jmp NewGame             ; +3 (unused)
        jmp RankHalf            ; +6 (unused: RankHalf is called within bank 0)
        jmp SuitHalf            ; +9  from MainLoop, in VBLANK
        jmp Colors              ; +12 (unused)
        jmp Overscan            ; +15 (unused)
        jmp NewGame             ; +18 (unused)
        jmp NewGame             ; +21 from Reset
        jmp NewGame             ; +24 (unused)
        jmp Bottom              ; +27 from PostBand and PostBandB

REPEAT1 = 24            ; frames before a held stick repeats
REPEAT2 = 8             ; frames between repeats
PH_BET  = 0             ; the phases (see phase in frame.inc)
PH_DEAL = 1
PH_HOLD = 2
PH_DRAW = 3
PH_OVER = 5             ; game over: STATS and NEW GAME
PH_SHOW = 4             ; the hand scored: the arrow and the $
PH_STATS = 6            ; the stats screen: the back arrow
PH_CONF = 7             ; cash out? Y (focus 7, under card 2) and N (focus 6, under card 4)
F_BET   = 0
F_DEAL  = 6             ; DRAW, the arrow, NEW GAME or N
F_CASH  = 7             ; the $ after a hand; STATS at game over; Y

        SUBROUTINE
ReadBand:                       ; X lines of table (Y unused)
.l      sta WSYNC
        lda #0
        sta PF0
        sta PF1
        sta PF2
        dex
        bne .l
        rts

; ================= the bottom of the screen: lines 167-192 =================
; The focus line under a card (168-169), then the word row (175-184): DRAW, the arrow and the $,
; NEW GAME, the back arrow, or Y and N. All of it is playfield.
        SUBROUTINE
Bottom:                         ; line 167 in progress
        lda #0
        sta CTRLPF              ; plain playfield
        lda #YELLOW
        sta COLUPF
        ldy #2
.fl     sta WSYNC               ; lines 168-169: the focus line under a card (playfield)
        ldx focus               ; 3  [0-2]
        lda FL0,x               ; 4  [3-6]
        sta PF0                 ; 3  [7-9]
        lda FL1,x               ; 4  [10-13]
        sta PF1                 ; 3  [14-16]
        lda FL2,x               ; 4  [17-20]
        sta PF2                 ; 3  [21-23]
        lda FR0,x               ; 4  [24-27]
        sta PF0                 ; 3  [28-30]  after the left PF0 (cycle 27.6), before the right (49.3)
        lda FR1,x               ; 4  [31-34]
        nop                     ; 2  [35-36]
        nop                     ; 2  [37-38]
        sta PF1                 ; 3  [39-41]  after the left PF1 (38.3), before the right (54.7)
        lda FR2,x               ; 4  [42-45]
        nop                     ; 2  [46-47]
        nop                     ; 2  [48-49]
        sta PF2                 ; 3  [50-52]  after the left PF2 (49.0), before the right (65.3)
        dey                     ; 2  [53-54]
        bne .fl                 ; 3  [55-57]
        ldx #5
        jsr ReadBand            ; lines 170-174
        lda offB                ; the word under the cards, chosen at the top of the screen (bank 7)
        sta tmp
        lda phase
        cmp #PH_SHOW
        bne .one
        jsr ShowRow             ; after a hand: the $ (offP0) and the arrow (offP1), colours set in bank 7: lines 175-184, then 185-192
        jmp .done
.one    cmp #PH_CONF
        bne .one2
        lda #2
        sta CTRLPF              ; score mode: Y (left half) in COLUP0, N (right half) in COLUP1
        lda offP0
        sta COLUP0
        lda offP1
        sta COLUP1
        bne .go                 ; (always: a colour)
.one2   ldx #WHITE
        lda focus
        cmp #F_DEAL
        bne .c
        ldx #YELLOW
.c      stx COLUPF
.go     jsr WordRow             ; lines 175-184, then 185-192
.done
        lda #$02
        sta WSYNC               ; ends line 192
        sta VBLANK              ; blank
        jmp Overscan

        SUBROUTINE
ShowRow:                        ; 10 lines after a hand: the arrow under card 3, the $ under card 5
        lda #0                  ; (the colour changes mid-line, between them)
        sta PF1
        ldx #0
.l      sta WSYNC
        lda #0                  ; 2  [0-1]
        sta PF0                 ; 3  [2-4]
        lda offP1               ; 3  [5-7]
        sta COLUPF              ; 3  [8-10]   the arrow's colour
        lda SH2,x               ; 4  [11-14]
        sta PF2                 ; 3  [15-17]  the arrow: x 68-79
        ldy SH0,x               ; 4  [18-21]
        lda SH2R,x              ; 4  [22-25]
        sty PF0                 ; 3  [26-28]  the arrow: x 80-91 (after the left PF0, before the right)
        ldy offP0               ; 3  [29-31]
        nop                     ; 2  [32-33]
        nop                     ; 2  [34-35]
        nop                     ; 2  [36-37]
        nop                     ; 2  [38-39]
        nop                     ; 2  [40-41]
        nop                     ; 2  [42-43]
        nop                     ; 2  [44-45]
        bit $00                 ; 3  [46-48]
        sta PF2                 ; 3  [49-51]  the $: x 132-151 (after the left PF2, before the right)
        bit $00                 ; 3  [52-54]
        sty COLUPF              ; 3  [55-57]  the $'s colour: after the arrow (x 91, cycle 53), before x 132 (66.7)
        inx                     ; 2  [58-59]
        cpx #10                 ; 2  [60-61]
        bne .l                  ; 3  [62-64]
        ldx #8                  ; the 8 blank lines at the bottom
        jmp ReadBand            ; lines 185-192 (it clears the playfield), then back to Bottom

        SUBROUTINE
WordRow:                        ; 10 lines: a word (tmp = the word's offset)
        ldx #0
.l      sta WSYNC
        txa                     ; 2  [0-1]    the line: each word has 10 lines in the tables
        clc                     ; 2  [2-3]
        adc tmp                 ; 3  [4-6]
        tay                     ; 2  [7-8]
        lda WL0,y               ; 4  [9-12]
        sta PF0                 ; 3  [13-15]  before the left PF0 (22.6)
        lda WL1,y               ; 4  [16-19]
        sta PF1                 ; 3  [20-22]  before the left PF1 (cycle 28)
        lda WL2,y               ; 4  [23-26]
        sta PF2                 ; 3  [27-29]  before the left PF2 (38.7)
        nop                     ; 2  [30-31]
        lda WR0,y               ; 4  [32-35]
        sta PF0                 ; 3  [36-38]  after the left PF0 (27.6), before the right (49.3)
        lda WR1,y               ; 4  [39-42]
        sta PF1                 ; 3  [43-45]  after the left PF1 (38.3), before the right (54.7)
        lda WR2,y               ; 4  [46-49]
        sta PF2                 ; 3  [50-52]  after the left PF2 (49.0), before the right (65.3)
        inx                     ; 2  [53-54]
        cpx #10                 ; 2  [55-56]
        bne .l                  ; 3  [57-59]
        ldx #8                  ; the 8 blank lines at the bottom
        jmp ReadBand            ; lines 185-192 (it clears the playfield), then back to Bottom

        SUBROUTINE
NewGame:
        jsr ResetGame
        lda #0
        sta pflags              ; the button as if pressed: the first press must be a new one
        sta stimer
        jmp OsRel

        SUBROUTINE
ResetGame:                      ; a fresh game: 25 points, a bet of 1, an empty table, the focus on BET
        lda #0
        sta points
        sta points+1
        sta upm
        sta dnm
        sta holdm
        sta phase
        sta best                ; the stats: cleared
        sta bwinH
        sta bwinL
        lda #$25
        sta points+2            ; 25 points
        lda #1
        sta bet
        lda #F_BET
        sta focus               ; a new game: the focus on BET
        lda #$FF
        sta result
        ldx #4
.h      sta hand0,x             ; no cards yet
        dex
        bpl .h
        lda #$80
        sta sbuilt
        rts

; ================= overscan: the joystick, the game and next frame's set-up =================
        SUBROUTINE
Overscan:                       ; overscan line 1
        lda #35
        sta TIM64T              ; 30 lines
        lsr rndh                ; random numbers: 16-bit Galois LFSR, stepped every frame from power-on,
        ror rnd                 ; so each deal depends on the exact frame of the player's presses
        bcc .r
        lda rndh
        eor #$B4
        sta rndh
.r      inc frame
        lda SWCHB
        lsr
        bcs .nrst
        jmp NewGame             ; the RESET switch
.nrst
        ; ---- the stick: a push steps once; held, it repeats ----
        lda SWCHA               ; bit 7 right, 6 left, 5 down, 4 up; 0 = pushed
        ldx #0
        asl
        bcs .nr
        ldx #1                  ; right
.nr     asl
        bcs .nl
        ldx #2                  ; left
.nl     asl
        bcs .nd
        ldx #3                  ; down
.nd     asl
        bcs .nu
        ldx #4                  ; up
.nu     stx tmp                 ; the direction now
        txa
        eor pflags
        and #7
        beq .same               ; as last frame
        lda pflags
        and #$F8
        ora tmp
        sta pflags              ; the new direction
        lda phase
        cmp #PH_HOLD
        beq .push
        cmp #PH_SHOW
        beq .push
        cmp #PH_OVER
        beq .push
        cmp #PH_CONF
        beq .push
        cmp #PH_BET
        bne .button             ; dealing, drawing or the stats screen: no steps
.push   lda #REPEAT1
        sta stimer
        ldx tmp
        bne .step               ; a new push: step at once
        beq .button
.same   lda phase
        cmp #PH_HOLD
        beq .rep
        cmp #PH_SHOW
        beq .rep
        cmp #PH_OVER
        beq .rep
        cmp #PH_CONF
        beq .rep
        cmp #PH_BET
        bne .button
.rep    ldx tmp
        beq .button             ; centered
        dec stimer
        bne .button
        lda #REPEAT2
        sta stimer              ; held: repeats
.step   jsr Step
        ; ---- the fire button ----
.button lda INPT4               ; bit 7: 0 = pressed
        eor #$80
        and pflags              ; down now, and up before: a new press
        sta tmp
        lda pflags
        and #$7F
        sta pflags
        lda INPT4
        and #$80
        ora pflags
        sta pflags              ; the button's state for the next frame
        bit tmp
        bpl .nopress
        jsr Press
.nopress
        ; ---- dealing and drawing: the cards appear one at a time ----
        lda phase
        cmp #PH_DEAL
        beq .seq
        cmp #PH_DRAW
        bne .nseq
.seq    lda stimer
        bmi .nseq               ; an evaluation is waiting for the release
        dec stimer
        bne .nseq
        lda phase
        cmp #PH_DEAL
        bne .drw
        lda dnm                 ; the deal
        cmp #31
        beq .flip
        eor #31                 ; the next card appears face down, left to right
        tax
        lda LEFT,x
        ora dnm
        sta dnm
        ldx #STEP
        cmp #31
        bne .st
        ldx #PAUSE              ; all five down: a pause, then they turn
.st     stx stimer
        jmp .nseq
.flip   lda #0                  ; all five turn face up at once: the hold step, the focus on card 3
        sta dnm
        lda #31
        sta upm
        lda #PH_HOLD
        sta phase
        lda #3
        sta focus
        lda #REPEAT1
        sta stimer              ; the stick's repeat timer
        jmp .nseq
.drw    lda upm                 ; the draw
        cmp #31
        bne .add
        lda #$80                ; the last new card appeared last frame: evaluate
        sta stimer              ; (after the release; stimer bit 7 marks it)
        bne .nseq
.add    eor #31                 ; the next new card appears face up, left to right
        tax
        lda LEFT,x
        ora upm
        sta upm
        ldx #STEP
        cmp #31
        bne .s2
        ldx #1                  ; the hand is complete: evaluate next frame
.s2     stx stimer
.nseq
OsRel
        ; ---- a new card, the evaluation, the numbers ----
        lda phase
        cmp #PH_DEAL
        beq .deal
        cmp #PH_DRAW
        bne OsDisp
        lda stimer
        bpl .deal
        jsr Evaluate            ; the draw is complete
        jmp OsDisp
.deal   lda upm                 ; one new card per frame into the leftmost empty place (the card's value;
        beq .dd                 ; it appears when its upm or dnm bit is set above)
        lda frame               ; with cards face up (the draw), only on odd frames: a holdover from
        lsr                     ; the flicker version, when odd frames were face-down frames
        bcc OsDisp
.dd     ldx #0
.e      lda hand0,x
        cmp #$FF
        beq .new
        inx
        cpx #5
        bne .e
        beq OsDisp
.new    stx savedS
        jsr NewCard
        ldx savedS
        sta hand0,x

        ; ---- the numbers ----
OsDisp                          ; the points are laid out in VBLANK (bank 7)
        ldx bet
        lda MUL5,x
        sta offB                ; the bet digit's font offset

        ; ---- HOLD masks ----
        lda holdm
        ldy #4
.ml     lsr
        ldx #0
        bcc .mz
        dex
.mz     stx mask1,y
        dey
        bpl .ml
OsSame  ; ---- frame type: face up or face down ----
        ; Face-up and face-down cards are never on the table together (the deal shows the cards face
        ; down, then turns all five at once; the draw deals face up), so the frames never alternate
        ; and there is no flicker. The alternating branch below is a holdover and is never taken.
        lda upm
        beq .down
        ldx dnm
        beq .upf
        lda frame
        and #1
        bne .down
.upf    lda #0
        sta ftype
        jmp SetUp
.down   lda #1
        sta ftype
        lda #$80
        sta sbuilt              ; the stripe patterns overwrite the stream
        ldx dnm                 ; stripe patterns A and B for the face-down kernel
        lda TPA0,x
        sta pA0
        lda TPA1,x
        sta pA1
        lda TPA2,x
        sta pA2
        lda TPA3,x
        sta pA3
        lda TPA4,x
        sta pA4
        lda TPA5,x
        sta pA5
        lda TPB0,x
        sta pB0
        lda TPB1,x
        sta pB1
        lda TPB2,x
        sta pB2
        lda TPB3,x
        sta pB3
        lda TPB4,x
        sta pB4
        lda TPB5,x
        sta pB5
        lda dnm
        ora #32                 ; kernel id: 32 + the face-down pattern
        jmp SetKernel
SetUp:                          ; face-up frame: glyph colours and the stream's rank rows
        ldx upm
        lda SEND,x
        sta streamend
        lda SEND2,x
        sta streamend2
        lda STRIDE,x
        sta tmp                 ; stride, kept for VBLANK's suit rows
        lda sbuilt
        and #$BF
        cmp upm
        beq .ready              ; the stream already holds these cards
        jsr Colors              ; glyph colours from the suits
        jsr RankHalf            ; rank rows now; the suit rows in the next VBLANK, to spread the work
        lda upm
        ora #$40
        sta sbuilt              ; the suits in VBLANK
.ready  lda upm                 ; kernel id: the face-up pattern
SetKernel:
        tax
        lda KBANKT,x
        sta kbank
        lda KIDXT,x
        sta kidx
OsWait: bit TIMINT
        bpl OsWait
        jmp MainLoop            ; VERTICAL_SYNC's first WSYNC ends overscan line 30

; ================= a step of the stick =================
        SUBROUTINE
Step:                           ; X = the stick: 1 right, 2 left, 3 down, 4 up
        lda phase
        cmp #PH_HOLD
        beq .hold
        cmp #PH_OVER
        bne .ns
        lda #F_DEAL             ; game over: down goes to NEW GAME, up to STATS
        cpx #3
        beq .sf
        cpx #4
        bne .x0
        lda best                ; no hand paid: no STATS, up does nothing
        beq .x0
        lda #F_CASH
        bne .sf
.ns     cmp #PH_CONF
        bne .nc
        lda #F_DEAL             ; cash out?: right goes to N, left to Y; up and down nothing
        cpx #1
        beq .sf
        cpx #2
        bne .x0
        lda #F_CASH
        bne .sf
.nc     cmp #PH_SHOW
        bne .betstep
        lda #F_CASH             ; after a hand: right goes to the $ (under card 5), left to the arrow
        cpx #1
        bne .nr
        lda points              ; no $ with 0 points
        ora points+1
        ora points+2
        beq .x0
        lda #F_CASH
        bne .sf
.nr
        cpx #2
        bne .x0
        lda #F_DEAL
.sf     sta focus
.x0     rts
.betstep
        cpx #1                  ; the bet step: right and left change the bet; up and down nothing
        beq .more
        cpx #2
        bne .x
        lda bet
        cmp #2
        bcc .x                  ; 1: stop
        dec bet
.x      rts
.more   lda bet
        cmp #5
        bcs .x                  ; 5: stop
        tax
        inx                     ; the new bet
        lda points
        ora points+1
        bne .ok
        cpx points+2
        beq .ok
        bcs .x                  ; above the points: stop
.ok     stx bet
        rts
.hold   lda focus               ; the hold step
        cmp #F_DEAL
        beq .draw
        cpx #3
        beq .down               ; a card: down goes to DRAW
        cpx #1
        bne .left
        cmp #5
        bcs .w1                 ; card 5: wraps to card 1
        inc focus
        rts
.w1     lda #1
        sta focus
        rts
.left   cpx #2
        bne .x                  ; up: nothing
        cmp #2
        bcc .w5                 ; card 1: wraps to card 5
        dec focus
        rts
.w5     lda #5
        sta focus
        rts
.down   lda #F_DEAL
        sta focus
        rts
.draw   cpx #4                  ; DRAW: up goes to card 3
        bne .x
        lda #3
        sta focus
        rts

        SUBROUTINE
PressOver:                      ; a press in the other phases (A = phase)
        cmp #PH_CONF
        beq .cnf
        cmp #PH_OVER
        beq .over
        cmp #PH_STATS
        beq .back
        rts                     ; dealing or drawing: no choices
.cnf    lda focus               ; cash out?
        cmp #F_DEAL
        beq .no
        jmp GameOver            ; Y: game over, the cards stay
GameOver:                       ; the focus on STATS if a hand paid (an accidental press can't erase
        lda #PH_OVER            ; the game), else on NEW GAME
        sta phase
        ldx #F_DEAL
        lda best
        beq .go
        ldx #F_CASH
.go     stx focus
        rts
.no     lda #PH_SHOW            ; N: back to the hand, the focus on the arrow (F_DEAL already)
        sta phase
        rts
.back   lda #PH_OVER            ; the stats screen's arrow: back to game over, the focus on STATS
        sta phase
        lda #F_CASH
        sta focus
        rts
.over   lda focus
        cmp #F_DEAL
        bne .st
        jmp ResetGame           ; NEW GAME
.st     lda #PH_STATS           ; STATS: the stats screen, the focus on its arrow
        sta phase
        lda #F_DEAL
        sta focus
        rts

; ================= a new press of the button =================
        SUBROUTINE
Press:  lda phase
        cmp #PH_BET
        beq .bet
        cmp #PH_HOLD
        beq .hold
        cmp #PH_SHOW
        beq .show
        jmp PressOver           ; game over, the stats screen and cash out? (dealing or drawing: no choices)
.show   lda focus
        cmp #F_DEAL
        bne .conf               ; the $: cash out?
        lda points
        ora points+1
        ora points+2
        bne .playon
.gameover                       ; the arrow with 0 points: game over; the cards stay
        jmp GameOver
.conf   lda #PH_CONF            ; the $: cash out? Y and N, the focus on N
        sta phase
        lda #F_DEAL
        sta focus
        rts
.playon lda #0                  ; the arrow: the old cards go, as at the start of the game
        sta upm
        sta dnm
        lda #$FF
        sta result
        lda #PH_BET
        sta phase
        lda #F_BET
        sta focus               ; the bet, active
        rts
.bet                            ; BET: the press deals
.deal   lda points              ; deal, if the points cover the bet
        ora points+1
        bne .pay
        lda points+2
        cmp bet
        bcs .pay
        rts
.pay    sed
        sec
        lda points+2
        sbc bet                 ; the bet (1-5) is the same in BCD
        sta points+2
        lda points+1
        sbc #0
        sta points+1
        lda points
        sbc #0
        sta points
        cld
        lda #$FF
        sta result
        ldx #4
.cl     sta hand0,x             ; the new hand: dealt one card per frame
        sta SCRATCH,x
        dex
        bpl .cl
        lda #0
        sta holdm
        sta upm
        lda #16
        sta dnm                 ; card 1 face down at once; the others follow one by one
        lda #PH_DEAL
        sta phase
        lda #STEP
        sta stimer
        rts
.hold   lda focus
        cmp #F_DEAL
        beq .draw
        tax                     ; a card: toggle its hold
        lda PBIT-1,x
        eor holdm
        sta holdm
        rts
.draw   lda holdm
        cmp #31
        bne .dr
        lda #PH_DRAW            ; all held: nothing to draw, evaluate after the release
        sta phase
        lda #$80
        sta stimer
        rts
.dr     ldx #4                  ; the hand before the draw: discards can't come back
.sc     lda hand0,x
        sta SCRATCH,x
        lda PBIT,x
        and holdm
        bne .kp
        lda #$FF
        sta hand0,x             ; an unheld place: replaced one card per frame
.kp     dex
        bpl .sc
        lda upm
        and holdm
        sta upm                 ; the unheld cards disappear: empty places
        lda #PH_DRAW
        sta phase
        lda #PAUSE
        sta stimer
        rts

; ================= the hand's result and payout =================
; Rather than test each hand in turn, a few facts are worked out once: the number of equal pairs
; among the five ranks (EQ), the lowest and highest rank, their sum, and whether every suit is the
; same. The payout table is then checked from the rarest hand down.
EQ      = offP0         ; overscan scratch (the numbers are worked out afterwards)
EPR     = offP1         ; the rank of the last equal pair found
EMIN    = offP2
EMAX    = offP3
ESUM    = offB
        SUBROUTINE
Evaluate:
        lda #0                  ; equal pairs among the five ranks: 1 one pair, 2 two pair,
        sta EQ                  ; 3 three of a kind, 4 full house, 6 four of a kind
        sta EMAX
        sta ESUM
        lda #12
        sta EMIN
        ldx #4
.o      lda hand0,x
        and #$0F
        sta tmp
        cmp EMIN
        bcs .mn
        sta EMIN
.mn     cmp EMAX
        bcc .mx
        sta EMAX
.mx     clc
        adc ESUM
        sta ESUM
        txa
        tay
        dey
        bmi .nx
.i      lda hand0,y
        and #$0F
        cmp tmp
        bne .ne
        sta EPR
        inc EQ
.ne     dey
        bpl .i
.nx     dex
        bpl .o
        lda hand0               ; flush: every suit the same (X = 0)
        eor hand1
        sta tmp
        lda hand0
        eor hand2
        ora tmp
        sta tmp
        lda hand0
        eor hand3
        ora tmp
        sta tmp
        lda hand0
        eor hand4
        ora tmp
        and #$30
        tax
        ldy #0                  ; straight (Y = 1): five different ranks spanning 4, or A-2-3-4-5
        lda EQ
        bne .ns
        lda EMAX
        sec
        sbc EMIN
        cmp #4
        beq .st
        cmp #12
        bne .ns
        lda ESUM                ; ace low: the ranks 0, 1, 2, 3 and 12 add up to 18
        cmp #18
        bne .ns
.st     iny
.ns     sty tmp
        cpx #0                  ; the payout table, from the rarest hand down
        bne .nsf
        cpy #0
        beq .nsf
        lda #8                  ; straight flush
        ldy EMIN
        cpy #8                  ; ten to ace: royal flush
        bne .res
        lda #9
        bne .res
.nsf    ldy EQ
        lda #7
        cpy #6
        beq .res                ; four of a kind
        lda #6
        cpy #4
        beq .res                ; full house
        lda #5
        cpx #0
        beq .res                ; flush
        lda #4
        ldx tmp
        bne .res                ; straight
        lda #3
        cpy #3
        beq .res                ; three of a kind
        lda #2
        cpy #2
        beq .res                ; two pair
        lda #0
        cpy #1
        bne .res
        ldx EPR
        cpx #9                  ; a pair of jacks or better
        bcc .res
        lda #1
.res    sta result
        cmp #1                  ; the name: jacks or better by the pair's rank (J 9 .. A 12)
        bne .n1
        lda EPR
        sec
        sbc #8                  ; TWO J'S 1 .. TWO A'S 4
        bne .nm
.n1     cmp #2
        bcc .nm                 ; no win: 0, no name
        adc #2                  ; (carry set) TWO PAIR 5 .. ROYAL FLUSH 12
.nm     sta nameid
        ldx result              ; the payout: the table's amount times the bet
        ldy bet
        lda #0
        sta payL
        sta payH
        sed
.p      clc
        lda payL
        adc PAYL,x
        sta payL
        lda payH
        adc PAYH,x
        sta payH
        dey
        bne .p
        lda nameid              ; the stats: the best hand
        cmp best
        bcc .nb
        sta best
.nb     lda payH                ; and the biggest single payout
        cmp bwinH
        bcc .nw
        bne .w
        lda payL
        cmp bwinL
        bcc .nw
.w      lda payH
        sta bwinH
        lda payL
        sta bwinL
.nw     clc                     ; into the points
        lda points+2
        adc payL
        sta points+2
        lda points+1
        adc payH
        sta points+1
        lda points
        adc #0
        sta points
        cld
        lda points              ; the bet can't exceed the points
        ora points+1
        bne .b
        lda points+2
        beq .b                  ; no points left
        cmp bet
        bcs .b
        sta bet
.b      lda #0
        sta holdm               ; HOLD off
        lda #PH_SHOW
        sta phase
        lda #F_DEAL
        sta focus               ; the arrow: the player takes in the result, then presses
        lda #REPEAT1
        sta stimer              ; the stick's repeat timer
        rts

        SUBROUTINE
Rnd:    lsr rndh                ; 16-bit Galois LFSR; returns the low byte
        ror rnd
        bcc .r
        lda rndh
        eor #$B4
        sta rndh
.r      lda rnd
        rts

        SUBROUTINE
NewCard:                        ; a random card not in the hand or the scratch copy; uses rowstart
.again  jsr Rnd                 ; three steps between tries
        jsr Rnd
        jsr Rnd
        and #$3F                ; suit in bits 4-5, rank in bits 0-3
        sta rowstart
        and #$0F
        cmp #13
        bcs .again              ; ranks 13-15 don't exist
        lda rowstart
        ldx #4
.c      cmp hand0,x
        beq .again
        cmp SCRATCH,x
        beq .again
        dex
        bpl .c
        rts

        SUBROUTINE
Colors:                         ; red for hearts and diamonds, black for clubs and spades
        ldx #4
.c      ldy #RED
        lda hand0,x
        and #$20
        beq .s
        ldy #BLACK
.s      sty c1,x
        dex
        bpl .c
        rts

; ================= the glyph stream =================
; The kernels read the glyphs with PLA, so the stream holds them in exactly the order they are drawn:
; row by row, each row holding one byte per face-up card (the stride: 1-5 bytes).
; Rows 0-6 are the ranks, rows 7-13 the suits.
; Byte (row, card) is at stream + row * stride + the card's column among the face-up cards.
        SUBROUTINE
RankHalf:                       ; stream rows 0-6: each face-up card's rank (tmp = stride)
        lda #0
        sta kptr+1              ; stream column
        sta savedS              ; place
.p      ldx savedS
        lda PBIT,x
        and upm
        beq .n
        lda hand0,x
        and #$0F
        asl
        asl
        asl
        tay                     ; rank x 8
        ldx kptr+1
        lda #7
        sta rowstart
.r      lda RANKG,y
        sta stream,x
        iny
        txa
        clc
        adc tmp
        tax
        dec rowstart
        bne .r
        inc kptr+1
.n      inc savedS
        lda savedS
        cmp #5
        bne .p
        rts

        SUBROUTINE
SuitHalf:                       ; stream rows 7-13: each face-up card's suit (the second pass)
        lda #0
        sta kptr+1              ; stream column
        sta savedS              ; place
.p      ldx savedS
        lda PBIT,x
        and upm
        beq .n
        lda hand0,x
        and #$30
        lsr
        sta kptr                ; suit x 8
        ldy tmp
        lda SEVENK,y
        clc
        adc kptr+1
        tax
        ldy kptr
        lda #7
        sta rowstart
.r      lda SUITG,y
        sta stream,x
        iny
        txa
        clc
        adc tmp
        tax
        dec rowstart
        bne .r
        inc kptr+1
.n      inc savedS
        lda savedS
        cmp #5
        bne .p
        lda sbuilt
        and #$BF
        sta sbuilt              ; the stream is complete
        rts

SEND     .byte stream-1+7,stream-1+7,stream-1+7,stream-1+14,stream-1+7,stream-1+14,stream-1+14,stream-1+21,stream-1+7,stream-1+14,stream-1+14,stream-1+21,stream-1+14,stream-1+21,stream-1+21,stream-1+28,stream-1+7,stream-1+14,stream-1+14,stream-1+21,stream-1+14,stream-1+21,stream-1+21,stream-1+28,stream-1+14,stream-1+21,stream-1+21,stream-1+28,stream-1+21,stream-1+28,stream-1+28,stream-1+35
SEND2    .byte stream-1+14,stream-1+14,stream-1+14,stream-1+28,stream-1+14,stream-1+28,stream-1+28,stream-1+42,stream-1+14,stream-1+28,stream-1+28,stream-1+42,stream-1+28,stream-1+42,stream-1+42,stream-1+56,stream-1+14,stream-1+28,stream-1+28,stream-1+42,stream-1+28,stream-1+42,stream-1+42,stream-1+56,stream-1+28,stream-1+42,stream-1+42,stream-1+56,stream-1+42,stream-1+56,stream-1+56,stream-1+70
STRIDE   .byte 1,1,1,2,1,2,2,3,1,2,2,3,2,3,3,4,1,2,2,3,2,3,3,4,2,3,3,4,3,4,4,5
TPA0     .byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0
TPA1     .byte $00,$00,$00,$00,$00,$00,$00,$00,$05,$05,$05,$05,$05,$05,$05,$05,$40,$40,$40,$40,$40,$40,$40,$40,$45,$45,$45,$45,$45,$45,$45,$45
TPA2     .byte $00,$00,$00,$00,$A0,$A0,$A0,$A0,$02,$02,$02,$02,$A2,$A2,$A2,$A2,$00,$00,$00,$00,$A0,$A0,$A0,$A0,$02,$02,$02,$02,$A2,$A2,$A2,$A2
TPA3     .byte $00,$00,$00,$00,$20,$20,$20,$20,$00,$00,$00,$00,$20,$20,$20,$20,$00,$00,$00,$00,$20,$20,$20,$20,$00,$00,$00,$00,$20,$20,$20,$20
TPA4     .byte $00,$00,$54,$54,$00,$00,$54,$54,$00,$00,$54,$54,$00,$00,$54,$54,$00,$00,$54,$54,$00,$00,$54,$54,$00,$00,$54,$54,$00,$00,$54,$54
TPA5     .byte $00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A,$00,$2A
TPB0     .byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$40,$40,$40,$40,$40,$40,$40,$40,$40,$40,$40,$40,$40,$40,$40,$40
TPB1     .byte $00,$00,$00,$00,$00,$00,$00,$00,$02,$02,$02,$02,$02,$02,$02,$02,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A0,$A2,$A2,$A2,$A2,$A2,$A2,$A2,$A2
TPB2     .byte $00,$00,$00,$00,$40,$40,$40,$40,$05,$05,$05,$05,$45,$45,$45,$45,$00,$00,$00,$00,$40,$40,$40,$40,$05,$05,$05,$05,$45,$45,$45,$45
TPB3     .byte $00,$00,$00,$00,$50,$50,$50,$50,$00,$00,$00,$00,$50,$50,$50,$50,$00,$00,$00,$00,$50,$50,$50,$50,$00,$00,$00,$00,$50,$50,$50,$50
TPB4     .byte $00,$00,$2A,$2A,$00,$00,$2A,$2A,$00,$00,$2A,$2A,$00,$00,$2A,$2A,$00,$00,$2A,$2A,$00,$00,$2A,$2A,$00,$00,$2A,$2A,$00,$00,$2A,$2A
TPB5     .byte $00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54,$00,$54
LEFT     .byte 0,1,2,2,4,4,4,4,8,8,8,8,8,8,8,8,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16,16
RANKG  .byte $3C,$66,$06,$0C,$18,$30,$7E,$00,$7E,$0C,$18,$0C,$06,$66,$3C,$00,$0C,$1C,$3C,$6C,$7E,$0C,$0C,$00,$7E,$60,$7C,$06,$06,$66,$3C,$00,$1C,$30,$60,$7C,$66,$66,$3C,$00,$7E,$06,$0C,$18,$30,$30,$30,$00,$3C,$66,$66,$3C,$66,$66,$3C,$00,$3C,$66,$66,$3E,$06,$0C,$38,$00,$46,$C9,$49,$49,$49,$49,$E6,$00,$1E,$06,$06,$06,$66,$66,$3C,$00,$3C,$66,$66,$66,$6E,$66,$3B,$00,$66,$6C,$78,$70,$78,$6C,$66,$00,$18,$3C,$66,$66,$7E,$66,$66,$00
SUITG  .byte $66,$FF,$FF,$FF,$7E,$3C,$18,$00,$18,$3C,$7E,$FF,$7E,$3C,$18,$00,$3C,$3C,$DB,$FF,$DB,$18,$3C,$00,$18,$3C,$7E,$FF,$FF,$18,$3C,$00
SEVENK   .byte 0,7,14,21,28,35
PBIT     .byte 16,8,4,2,1
KBANKT   .byte 0,5,5,4,5,3,4,4,5,5,0,4,4,4,4,4,6,6,5,5,3,5,3,5,5,5,4,4,4,4,5,1,3,2,1,2,2,1,1,3,3,1,1,2,2,1,1,3,3,1,1,2,2,1,1,3,3,2,2,2,3,2,2,3
KIDXT    .byte 0,10,7,6,11,10,7,8,8,5,0,3,9,4,10,11,0,1,0,9,9,1,11,2,3,6,0,1,5,2,4,0,7,3,3,11,9,4,5,3,1,6,1,5,7,7,8,5,6,9,10,8,6,2,11,2,4,0,1,10,0,2,4,8
MUL5     .byte 0,5,10,15,20,25,30,35,40,45,50,55,60,65,70,75,80
ROW8     .byte 0,0,1,1,2,3,3,4
FL0      .byte $00,$E0,$00,$00,$00,$00,$00,$00
FL1      .byte $00,$E0,$07,$00,$00,$00,$00,$00
FL2      .byte $00,$00,$07,$E0,$00,$00,$00,$00
FR0      .byte $00,$00,$00,$70,$00,$00,$00,$00
FR1      .byte $00,$00,$00,$00,$7E,$00,$00,$00
FR2      .byte $00,$00,$00,$00,$00,$7E,$00,$00
WL0      .byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$40,$40,$C0,$C0,$40,$40,$40,$40,$40,$40,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
WL1      .byte $01,$01,$01,$01,$01,$01,$01,$01,$01,$01,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$5D,$5D,$51,$51,$D9,$D9,$51,$51,$5C,$5C,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$02,$02,$02,$02,$01,$01,$01,$01,$01,$01
WL2      .byte $19,$19,$AA,$AA,$9A,$9A,$AA,$AA,$A9,$A9,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$08,$08,$08,$08,$0A,$0A,$0A,$0A,$05,$05,$80,$80,$40,$40,$E0,$E0,$40,$40,$80,$80,$01,$01,$01,$01,$00,$00,$00,$00,$00,$00
WR0      .byte $90,$90,$A0,$A0,$B0,$B0,$A0,$A0,$20,$20,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$C0,$C0,$20,$20,$A0,$A0,$A0,$A0,$C0,$C0,$00,$00,$00,$00,$70,$70,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
WR1      .byte $10,$10,$10,$10,$50,$50,$50,$50,$A0,$A0,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$24,$24,$56,$56,$75,$75,$54,$54,$54,$54,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$24,$24,$34,$34,$2C,$2C,$24,$24,$24,$24
WR2      .byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$3A,$3A,$0B,$0B,$1A,$1A,$0A,$0A,$3A,$3A,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00,$00
SH2      .byte $00,$00,$00,$00,$E0,$E0,$00,$00,$00,$00
SH0      .byte $10,$10,$20,$20,$70,$70,$20,$20,$10,$10
SH2R     .byte $08,$3C,$0A,$0A,$1C,$1C,$28,$28,$1E,$08
PAYL     .byte $00,$01,$02,$03,$04,$06,$09,$25,$50,$50
PAYH     .byte $00,$00,$00,$00,$00,$00,$00,$00,$00,$02
HomeEnd

        IF (* & $FF) + 93 > $100
        ALIGN 256
        ENDIF
; ---- face-up kernel U10: pattern 01010 (1 = a face-up card), stride 2 ----
U10:
        ; line A
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c2                  ; 3  [9-11]
        SLEEP 17                ; 17  [12-28]
        stx COLUPF              ; 3  [29-31]
        sta COLUP0              ; 3  [32-34]
        ldy #BG                 ; 2  [35-36]
        pla                     ; 4  [37-40]
        sty COLUPF              ; 3  [41-43]
        sta GRP0                ; 3  [44-46]
        lda c4                  ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        stx COLUPF              ; 3  [52-54]
        sta COLUP0              ; 3  [55-57]
        SLEEP 3                 ; 3  [58-60]
        sty COLUPF              ; 3  [61-63]
        ldx rowstart            ; 3  [64-66]
        txs                     ; 2  [67-68]
        SLEEP 7                 ; 7  [69-75]
        ; line B
        ldx #CARD               ; 2  [0-1]
        pla                     ; 4  [2-5]
        sta GRP0                ; 3  [6-8]
        lda c2                  ; 3  [9-11]
        SLEEP 17                ; 17  [12-28]
        stx COLUPF              ; 3  [29-31]
        sta COLUP0              ; 3  [32-34]
        ldy #BG                 ; 2  [35-36]
        pla                     ; 4  [37-40]
        sty COLUPF              ; 3  [41-43]
        sta GRP0                ; 3  [44-46]
        lda c4                  ; 3  [47-49]
        SLEEP 2                 ; 2  [50-51]
        stx COLUPF              ; 3  [52-54]
        sta COLUP0              ; 3  [55-57]
        tsx                     ; 2  [58-59]
        stx rowstart            ; 3  [60-62]
        sty COLUPF              ; 3  [63-65]
        cpx streamend           ; 3  [66-68]
        SLEEP 4                 ; 4  [69-72]
        bne U10                ; 3  [73-75]
        jmp ExitLine            ; from cycle 75: ExitLine starts at cycle 2
        IF * > $FFF4
        ERR
        ENDIF

        ORG $FFFC
        .word Reset
        .word Reset
