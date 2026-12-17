; =====================================================================================================
; Video Poker for the Atari 2600, by Living Room Arcade. Dedicated to the public domain (CC0 1.0).
;
; fonts.inc: the digits 0-9 for the points and the payout, 3 pixels wide and 5 rows high, 5 bytes
; per digit (entries 10-15 are A-F, not used; entry 16, at offset 80, is blank). FONTHI has each
; digit in bits 7-5, FONTLO in bits 3-1, for the two digits that share a PF1 byte. emit.py places these tables in bank 7 and derives P0D and P2D from FONTHI.
; P2HI and P2LO are not used; they are kept so the ROM stays identical to the released version.
; =====================================================================================================
FONTHI  .byte $E0,$A0,$A0,$A0,$E0,$40,$C0,$40,$40,$E0,$E0,$20,$E0,$80,$E0,$E0,$20,$E0,$20,$E0,$A0,$A0,$E0,$20,$20,$E0,$80,$E0,$20,$E0,$E0,$80,$E0,$A0,$E0,$E0,$20,$20,$20,$20,$E0,$A0,$E0,$A0,$E0,$E0,$A0,$E0,$20,$E0,$E0,$A0,$E0,$A0,$A0,$C0,$A0,$C0,$A0,$C0,$E0,$80,$80,$80,$E0,$C0,$A0,$A0,$A0,$C0,$E0,$80,$E0,$80,$E0,$E0,$80,$E0,$80,$80,0,0,0,0,0
FONTLO  .byte $0E,$0A,$0A,$0A,$0E,$04,$0C,$04,$04,$0E,$0E,$02,$0E,$08,$0E,$0E,$02,$0E,$02,$0E,$0A,$0A,$0E,$02,$02,$0E,$08,$0E,$02,$0E,$0E,$08,$0E,$0A,$0E,$0E,$02,$02,$02,$02,$0E,$0A,$0E,$0A,$0E,$0E,$0A,$0E,$02,$0E,$0E,$0A,$0E,$0A,$0A,$0C,$0A,$0C,$0A,$0C,$0E,$08,$08,$08,$0E,$0C,$0A,$0A,$0A,$0C,$0E,$08,$0E,$08,$0E,$0E,$08,$0E,$08,$08,0,0,0,0,0
P2HI    .byte $0E,$0A,$0A,$0A,$0E,$04,$06,$04,$04,$0E,$0E,$08,$0E,$02,$0E,$0E,$08,$0E,$08,$0E,$0A,$0A,$0E,$08,$08,$0E,$02,$0E,$08,$0E,$0E,$02,$0E,$0A,$0E,$0E,$08,$08,$08,$08,$0E,$0A,$0E,$0A,$0E,$0E,$0A,$0E,$08,$0E,$0E,$0A,$0E,$0A,$0A,$06,$0A,$06,$0A,$06,$0E,$02,$02,$02,$0E,$06,$0A,$0A,$0A,$06,$0E,$02,$0E,$02,$0E,$0E,$02,$0E,$02,$02,0,0,0,0,0
P2LO    .byte $E0,$A0,$A0,$A0,$E0,$40,$60,$40,$40,$E0,$E0,$80,$E0,$20,$E0,$E0,$80,$E0,$80,$E0,$A0,$A0,$E0,$80,$80,$E0,$20,$E0,$80,$E0,$E0,$20,$E0,$A0,$E0,$E0,$80,$80,$80,$80,$E0,$A0,$E0,$A0,$E0,$E0,$A0,$E0,$80,$E0,$E0,$A0,$E0,$A0,$A0,$60,$A0,$60,$A0,$60,$E0,$20,$20,$20,$E0,$60,$A0,$A0,$A0,$60,$E0,$20,$E0,$20,$E0,$E0,$20,$E0,$20,$20,0,0,0,0,0
