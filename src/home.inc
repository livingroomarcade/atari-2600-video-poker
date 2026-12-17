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

;@HOMETABLES@
HomeEnd
