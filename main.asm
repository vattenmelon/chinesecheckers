;----------------------------------------------------------------------
; CHINESE CHECKERS  --  Commodore 64
; (c) 2026 VATTENMELON
;
; 2-6 players, hotseat. Full rules: step to an adjacent hole or make
; chains of jumps over single pieces. Illegal moves are refused with
; a beep. First player to fill the opposite corner wins.
;
; Controls: W/A/S/D or cursor keys = move cursor
;           SPACE                  = select piece / make move
;           Q                      = cancel selection
;
; Assemble with: acme main.asm   (ACME 0.97+)
;----------------------------------------------------------------------

!to "chinesecheckers.prg", cbm
!cpu 6510

;--- hardware / kernal ---------------------------------------------------
SCREEN   = $0400
COLRAM   = $D800
GETIN    = $FFE4
JIFFY    = $00A2            ; kernal jiffy clock (low byte)

;--- characters (custom charset; 0-63 copied from rom for text) ----------
CH_BALL0 = 64               ; peg glyph, x phase 0 (see CHARSETINIT)
CH_RING0 = 85               ; ring glyph, x phase 0
CH_SPC   = $20
BIGCHAR  = 106              ; 2x2 title font: 8 letters x 4 chars (106-137)
CH_SOLID = 138              ; title board: 5 wood shades, sunlit to deep
                            ; shade (138-142); each drilled hole char sits
                            ; 5 above its wood (143-147)
CH_TBALL = 148              ; title board marbles: on brown wood, orange
CH_TBALLO= 149              ; marble ($d023 body), on the sunlit tip (+2),
                            ; on the shaded tip (+3)
CH_EDGE  = 152              ; title board: 12 hexagon bevel chars (152-163)

;--- colors --------------------------------------------------------------
COL_HOLE  = $0B             ; dark grey empty hole
COL_WOOD  = $09             ; brown: the wooden board on the title screen
COL_REACH = $01             ; white = legal destination
COL_TEXT  = $01
COL_TITLE = $07
COL_HELP  = $0F
COL_BAD   = $0A
COL_TDIM  = $06             ; prompt blink, dim phase (title runs multicolor:
                            ; color ram 8-15 flips a cell to chunky pixels,
                            ; so title text must stick to colors 0-7)

;--- screen layout -------------------------------------------------------
; the board sits on a 7px-horizontal / 12px-vertical lattice so the star
; comes out equilateral (14x12px triangles): hole (r,c) is drawn at pixel
; (BOARDX + 7*c, 12*r).  it spans the full 25 rows, so all text lives in
; the corners around the star.
CHSET     = $3800           ; custom charset (vic bank 0)
BOARDX    = 72              ; pixel x of board col 0 (centers 175px star)
STATUSROW = 0               ; "player n" - top right, next to the title
MSGROW    = 21              ; message zone: MSGW cols at bottom left
WINROW    = 22
MSGW      = 16
DEMOSECS  = 10              ; idle seconds on the title before the demo
DEMOTURNS = 200             ; the attract game gives up after this many

;--- zero page -----------------------------------------------------------
PTR   = $FB                 ; board/reach cell pointer
PTR2  = $FD                 ; screen pointer
STRP  = $22                 ; string pointer

;--- big arrays (beyond program image, cleared at runtime) ---------------
; board is 22 rows x 32 cols, padded with $FF on all sides.
; logical hole (r,c), r=0..16, c=0..24 lives at BOARD + (r+2)*32 + (c+4)
; cell values: $FF=off board, $00=empty, $01-$06=player piece
BOARD = $4000               ; 704 bytes (+slop)
REACH = $42C0               ; 704 bytes (+slop), parallel to BOARD
QR    = $4600               ; BFS queue rows
QC    = $4680               ; BFS queue cols
HOMES = $4700               ; 704 bytes, parallel to BOARD: 0=nobody's
                            ; start corner, 1-6=that player starts here
                            ; (empty start holes draw rings in the
                            ; owner's color).  BOARD+$700, page-aligned,
                            ; so GETHOME is GETCELL plus a high-byte add

;==========================================================================
; macros
;==========================================================================
!macro PUTS .str, .row, .col {
        lda #<.str
        sta STRP
        lda #>.str
        sta STRP+1
        lda #.row
        sta TMPROW
        lda #.col
        sta TMPCOL
        jsr PUTS
}

!macro MSG .str, .col, .color {
        lda #<.str
        sta STRP
        lda #>.str
        sta STRP+1
        lda #.col
        sta TMPCOL
        lda #.color
        jsr MSGSHOW
}

;--------------------------------------------------------------------------
; BASIC stub: 10 SYS 2064
;--------------------------------------------------------------------------
* = $0801
!byte $0B,$08,$0A,$00,$9E
!text "2064"
!byte $00,$00,$00

* = $0810

;==========================================================================
; MAIN - title / menu
;==========================================================================
!zone main
MAIN:
        ldx #$FF
        txs
!ifdef TESTJOY {
        lda #$FF
        sta $02             ; fake joystick port idles released
}
        jsr SIDINIT
        jsr CHARSETINIT
        jsr BIGFONTINIT
        lda #$1E            ; screen at $0400, charset at $3800
        sta $D018
        lda #$01
        sta HINTFLAG        ; move hints start enabled
        lda #$80
        sta $0291           ; lock shift+c= (stay in uppercase/gfx)
        lda #$00
        sta $D020
        sta $D021
        jsr CLS
        jsr TITLESCREEN
MENU:   jsr CLS
        lda $D016           ; the title runs multicolor - back to hires
        and #$EF
        sta $D016

        +PUTS STR_TITLE, 3, 12
        lda #3
        sta TMPROW
        lda #COL_TITLE
        jsr COLROW
        +PUTS STR_CRED,  5, 10
        lda #5
        sta TMPROW
        lda #COL_HELP
        jsr COLROW
        +PUTS STR_ASK,   9,  8
        +PUTS STR_HLP1, 15,  8
        +PUTS STR_HLP2, 16,  8
        +PUTS STR_HLP3, 17,  8
        +PUTS STR_GOAL, 20,  5
        lda #20
        sta TMPROW
        lda #COL_TITLE
        jsr COLROW
        +PUTS STR_MF1,  22,  4
        lda #22
        sta TMPROW
        lda #COL_HELP
        jsr COLROW

.menuk: jsr GETIN
        cmp #'2'
        bcc .menuk
        cmp #'7'
        bcs .menuk
        sec
        sbc #'0'
        sta NPLAYERS
        jsr BLIPSEL

        ; second question: how many seats are warm? the rest of the
        ; field is played by the machine (the demo brain, DEMOAI)
        +PUTS STR_ASK3, 11, 8
        ldx #11             ; poke the top choice into the prompt
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        ldy #8+20           ; "(1-x)" - the x
        lda NPLAYERS
        clc
        adc #$30            ; screen code digit
        sta (PTR2),y
.humk:  jsr GETIN
        beq .humk
        sec
        sbc #'0'
        beq .humk           ; zero humans is the demo's job
        cmp NPLAYERS
        beq +
        bcs .humk
+       sta NHUMANS
        jsr BLIPSEL

        ; third question: a per-move shot clock (default off)
        +PUTS STR_ASK2, 13, 2
.timk:  jsr GETIN
        beq .timk
        ldx #0              ; off: '0', space or return
        cmp #'0'
        beq .tgot
        cmp #' '
        beq .tgot
        cmp #$0D
        beq .tgot
        ldx #10
        cmp #'1'
        beq .tgot
        ldx #30
        cmp #'3'
        beq .tgot
        ldx #60
        cmp #'6'
        bne .timk
.tgot:  stx TIMERSEC
        jsr BLIPSEL

        lda JIFFY           ; seed the machine's coin flips (never zero)
        bne +
        lda #$A5
+       sta RNDS
        jsr INITGAME
        jsr CHROME
        lda #0
        sta CURPLAYER
        jmp TURNSTART

;==========================================================================
; TITLESCREEN - the attract screen shown before the menu
;
; big "CHINESE CHECKERS" logo in the 2x2 custom font (colors cycle
; through the six peg colors), the star board fully populated in all
; six colors as the centerpiece, credits, and a blinking key prompt.
; any key or fire drops through to the menu; DEMOSECS seconds with no
; takers and the game wanders off to play itself (DEMO).
;==========================================================================
!zone titlescreen
TITLESCREEN:
        lda $D016           ; the title goes multicolor for the board photo:
        ora #$10            ; bits 01 = brown wood, 10 = orange (warm light),
        sta $D016           ; 11 = color ram (marbles / the wood's grain)
        lda #COL_WOOD
        sta $D022
        lda #$08            ; orange: hole rims, marble glints, lit grain
        sta $D023
        lda #<BT_LINE1
        sta STRP
        lda #>BT_LINE1
        sta STRP+1
        lda #0
        sta TMPROW
        lda #13
        sta TMPCOL
        jsr PUTBIG
        lda #<BT_LINE2
        sta STRP
        lda #>BT_LINE2
        sta STRP+1
        lda #3
        sta TMPROW
        lda #12
        sta TMPCOL
        jsr PUTBIG
        lda #0
        sta CYCPH
        jsr TITLECOLOR
        +PUTS STR_CRED,  6,  0
        +PUTS STR_TCODE, 6, 26
        lda #6
        sta TMPROW
        lda #COL_TEXT       ; COL_HELP is >= 8: multicolor mush on the title
        jsr COLROW
        jsr TITLESTAR
        +PUTS STR_PRESS, 24, 10
        lda #$FF            ; force both tickers to paint at once
        sta TLASTJ
        lda #$01
        sta TBPH
        jsr MUSTART
        lda #DEMOSECS       ; wind up the attract-mode timer
        sta DSECS
        lda JIFFY
        sta DJLAST
.wait:  jsr TCYCTICK
        jsr TBLINK
        jsr MUSTICK
        jsr GETIN
        bne .done
        jsr JOYRAW
        tax
        and #$10
        bne .rel            ; fire - on to the menu
        txa
        bne .stir           ; a wiggle on the stick rearms the timer
        lda JIFFY           ; idle - count seconds toward the demo
        sec
        sbc DJLAST
        cmp #60
        bcc .wait
        lda DJLAST
        clc
        adc #60
        sta DJLAST
        dec DSECS
        bne .wait
        jsr MUSTOP          ; nobody home - the game sells itself
        jmp DEMO
.stir:  lda #DEMOSECS
        sta DSECS
        lda JIFFY
        sta DJLAST
        jmp .wait
.rel:   jsr JOYRAW          ; let go of fire before the menu
        and #$10
        bne .rel
.done:  jmp MUSTOP

;==========================================================================
; PUTBIG - print STRP at TMPROW/TMPCOL in the 2x2 title font
; each letter is 4 chars: top pair at TMPROW, bottom pair one row down.
; unknown codes (spaces) just advance. leaves TMPCOL past the string.
;==========================================================================
!zone putbig
PUTBIG:
        ldy #0
.ch:    lda (STRP),y
        bne +
        rts
+       sty T3
        ldx #7
.find:  cmp BIGSRC,x
        beq .got
        dex
        bpl .find
        bmi .adv
.got:   txa
        asl
        asl
        clc
        adc #BIGCHAR
        sta DCODE
        ldx TMPROW
        lda SCRLO,x
        clc
        adc TMPCOL
        sta PTR2
        lda SCRHI,x
        adc #0
        sta PTR2+1
        ldx DCODE
        txa
        ldy #0
        sta (PTR2),y
        inx
        txa
        iny
        sta (PTR2),y
        inx
        txa
        ldy #40
        sta (PTR2),y
        inx
        txa
        iny
        sta (PTR2),y
.adv:   inc TMPCOL
        inc TMPCOL
        ldy T3
        iny
        bne .ch

;==========================================================================
; TITLECOLOR - paint the logo letters, cycling the six peg colors
; starting from CYCPH (per-letter color ram, both title lines)
;==========================================================================
!zone titlecolor
TITLECOLOR:
        lda CYCPH
        sta CIDX
        lda #0
        sta TMPROW
        lda #13
        sta TMPCOL
        lda #7
        sta CNT
        jsr .line
        lda #3
        sta TMPROW
        lda #12
        sta TMPCOL
        lda #8
        sta CNT
.line:  ldx TMPROW
        lda SCRLO,x
        clc
        adc TMPCOL
        sta PTR2
        lda SCRHI,x
        adc #$D4            ; straight into color ram
        sta PTR2+1
        ldy #0
.lt:    ldx CIDX
        lda TPCOLS,x        ; hires-safe cycle: orange would go multicolor
        sta COLV
        inx
        cpx #6
        bcc +
        ldx #0
+       stx CIDX
        lda COLV
        sta (PTR2),y        ; top pair
        iny
        sta (PTR2),y
        tya
        clc
        adc #39
        tay
        lda COLV
        sta (PTR2),y        ; bottom pair
        iny
        sta (PTR2),y
        tya
        sec
        sbc #40             ; back up to the next letter
        tay
        iny
        dec CNT
        bne .lt
        rts

; TCYCTICK: advance the logo rainbow every 8 jiffies
!zone tcyctick
TCYCTICK:
        lda JIFFY
        lsr
        lsr
        lsr
        cmp TLASTJ
        bne +
        rts
+       sta TLASTJ
        ldx CYCPH
        inx
        cpx #6
        bcc +
        ldx #0
+       stx CYCPH
        jmp TITLECOLOR

; TBLINK: blink the key prompt white/grey with the jiffy clock
!zone tblink
TBLINK:
        lda JIFFY
        and #$20
        cmp TBPH
        bne +
        rts
+       sta TBPH
        ldx #COL_TEXT
        cmp #0
        bne +
        ldx #COL_TDIM
+       lda #24
        sta TMPROW
        lda #10
        sta TMPCOL
        lda #19
        sta CNT2
        txa
        jmp SPANCOL

;==========================================================================
; TITLESTAR - the board as pin-up, done up like a photograph: a wooden
; hexagon in multicolor chars (corners bevelled with the CH_EDGE trios so
; the slopes read as clean diagonals) whose vertices meet the six star
; tips.  the wood is a brown/color-ram checker; WBANDC runs the second
; color yellow -> red -> black down the rows, so light falls from above.
; every hole is a dark circle drilled into the wood with an orange glint
; on its far rim, and the corner triangles hold round marbles - body in
; the player color (color ram), warm highlight, contact shadow.  orange
; has no color-ram slot below 8, so its marble is a second char that
; takes its body from $d023 and a white glint from color ram instead.
; hole (r,c) lands at screen (7+r, 7+c) - rows 7-23; wood cols 6-33.
;==========================================================================
!zone titlestar
TITLESTAR:
        lda #0              ; --- the wooden hexagon first ---
        sta TMPR
.hrow:  lda TMPR
        clc
        adc #7
        tax
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        ldx TMPR
        lda HEXW,x          ; solid span of this row
        sta CNT
        ldy HEXL,x
.hcol:  ldx TMPR
        lda ROWWCH,x        ; light grain up top, dense weave in the shade
        jsr THSET
        iny
        dec CNT
        bne .hcol
        lda TMPR            ; sloped rows get bevel trios both sides
        cmp #4
        bcc .topb
        cmp #13
        bcs .botb
        bcc .hnx            ; middle rows: sides are plumb, no bevel
.topb:  lda #CH_EDGE
        bne +
.botb:  lda #CH_EDGE+6
+       sta T3              ; base of the 6-char bevel set
        lda #0
        sta T1
        ldx TMPR            ; left trio sits 3 cells before the span
        lda HEXL,x
        sec
        sbc #3
        tay
.ec:    lda T1
        clc
        adc T3
        jsr THSET
        iny
        inc T1
        lda T1
        cmp #3
        bne +
        ldx TMPR            ; hop across to the right trio
        lda HEXL,x
        clc
        adc HEXW,x
        tay
+       lda T1
        cmp #6
        bcc .ec
.hnx:   inc TMPR
        lda TMPR
        cmp #17
        bcs +
        jmp .hrow
        ; --- drill the holes ---
+       lda #0
        sta TMPR
.row:   ldx TMPR
        lda ROWSTART,x
        sta TMPC
        lda ROWLEN,x
        sta CNT
.col:   ldx TMPR
        lda ROWWCH,x        ; the hole char sits 5 above its wood char,
        clc                 ; so the shading runs right past the holes
        adc #5
        sta CHARV
        lda #$08            ; color ram 8+ = multicolor (no 11 pixels here)
        sta COLV
        jsr TPLOT
        inc TMPC
        inc TMPC
        dec CNT
        bne .col
        inc TMPR
        lda TMPR
        cmp #17
        bcc .row
        ; drop ten marbles into every corner
        lda #0
        sta PLIDX
        sta CIDX
.cn:    ldx PLIDX
        lda PCOLORS,x
        cmp #$08            ; orange: body from $d023, white glint ($09)
        bne .pcol
        lda #CH_TBALLO
        sta CHARV
        lda #$09
        bne .cset
.pcol:  ora #$08            ; bit 3 flips the cell multicolor
        pha
        lda BCHTAB,x        ; x is still the corner: the top and bottom
        sta CHARV           ; tips get marbles matching their lighting
        pla
.cset:  sta COLV
        lda #10
        sta CNT2
.pg:    ldx CIDX
        lda CORNERS,x
        sta TMPR
        lda CORNERS+1,x
        sta TMPC
        jsr TPLOT
        inc CIDX
        inc CIDX
        dec CNT2
        bne .pg
        inc PLIDX
        lda PLIDX
        cmp #6
        bcc .cn
        rts

; TPLOT: put char CHARV color COLV at title-star cell TMPR/TMPC
!zone tplot
TPLOT:
        lda TMPR
        clc
        adc #7
        tax
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        lda TMPC
        clc
        adc #7
        tay
        lda CHARV
        sta (PTR2),y
        lda PTR2+1
        clc
        adc #$D4
        sta PTR2+1
        lda COLV
        sta (PTR2),y
        rts

; THSET: put char A at column Y of the row under PTR2.  wood cells have
; no color-ram pixels; 8 just flips the cell multicolor.
!zone thset
THSET:  sta (PTR2),y
        lda PTR2+1
        pha
        clc
        adc #$D4            ; color ram shadows the screen
        sta PTR2+1
        lda #$08
        sta (PTR2),y
        pla
        sta PTR2+1
        rts

;==========================================================================
; TURNSTART - set up the current player's turn
;==========================================================================
!zone turnstart
TURNSTART:
        lda CURPLAYER
        clc
        adc #1
        sta PVAL
        lda #0
        sta SELFLAG
        lda TIMERSEC        ; wind up the shot clock
        sta TCOUNT
        lda JIFFY
        sta TJLAST
        jsr CLRREACH
        jsr STATUS
        lda CURPLAYER       ; seats past the humans belong to the machine
        cmp NHUMANS
        bcc +
        jmp AITURN
+       +MSG STR_SELECT, 0, COL_TEXT
        jsr FINDCURSOR
        jsr DRAWBOARD
        lda #$10
        sta BLINKPH
        jsr CURSORDRAW
        ; fall through

;==========================================================================
; KEYLOOP - main input loop
;==========================================================================
!zone keyloop
KEYLOOP:
        jsr BLINKTICK
        jsr TIMERTICK
        bcc +
        jmp TIMEUP
+       jsr GETIN
        bne .key
        jmp JOYPOLL
.key:   ; normalize lowercase petscii -> uppercase
        cmp #$61
        bcc +
        cmp #$7B
        bcs +
        and #$DF
+       cmp #$C1
        bcc +
        cmp #$DB
        bcs +
        and #$7F
+       ldx #11
.find:  cmp KEYTAB,x
        beq .go
        dex
        bpl .find
        jmp KEYLOOP
.go:    lda KEYHI,x
        pha
        lda KEYLO,x
        pha
        rts                 ; dispatch

KEYTAB: !byte $57,$91,$53,$11,$41,$9D,$44,$1D,$20,$51,$85,$86
;             W   up  S   dn  A   lt  D   rt  spc Q   F1  F3
KEYLO:  !byte <(DOUP-1),<(DOUP-1),<(DODOWN-1),<(DODOWN-1)
        !byte <(DOLEFT-1),<(DOLEFT-1),<(DORIGHT-1),<(DORIGHT-1)
        !byte <(ACTION-1),<(CANCEL-1),<(HELPSCREEN-1),<(TOGGLEHINT-1)
KEYHI:  !byte >(DOUP-1),>(DOUP-1),>(DODOWN-1),>(DODOWN-1)
        !byte >(DOLEFT-1),>(DOLEFT-1),>(DORIGHT-1),>(DORIGHT-1)
        !byte >(ACTION-1),>(CANCEL-1),>(HELPSCREEN-1),>(TOGGLEHINT-1)

;==========================================================================
; joystick - both control ports
;==========================================================================
; JOYRAW: A = active-high joystick bits (1=up 2=down 4=left 8=right 16=fire)
; ports 1 and 2 are merged: lines are active low, so ANDing the two CIA
; ports means a press on either stick pulls the bit down. releasing every
; column select first (with irqs masked) keeps the kernal keyboard scan
; from bleeding into either port - port 1 shares the matrix rows, so this
; matters twice as much there.
!zone joyraw
JOYRAW:
!ifdef TESTJOY {
        lda $02             ; test shim: fake (merged) port in zero page
} else {
        sei                 ; keep the kernal key scan off the ports
        lda #$FF
        sta $DC00           ; release all column selects
        lda $DC00           ; port 2
        and $DC01           ; port 1 (active low - AND merges the sticks)
        cli
}
        and #$1F
        eor #$1F
        rts

; JOYPOLL: called from KEYLOOP when no key is pending.
; fire is edge triggered; directions fire at once, then auto-repeat
; (12 jiffies before the first repeat, 4 between later ones).
!zone joypoll
JOYPOLL:
        jsr JOYRAW
        sta JCUR
        bne .active
        sta JOYPREV         ; released - rearm edges
        jmp KEYLOOP
.active:
        lda JOYPREV
        eor #$FF
        and JCUR
        sta JNEW            ; newly pressed bits
        lda JCUR
        sta JOYPREV
        lda JNEW
        and #$10
        beq .dirs
        jmp ACTION          ; fire = select / move
.dirs:  lda JNEW
        and #$0F
        bne .fresh
        ; direction held - is a repeat due?
        lda JCUR
        and #$0F
        bne +
        jmp KEYLOOP         ; only fire held
+       lda JIFFY
        sec
        sbc JTIME
        cmp JDLY
        bcs +
        jmp KEYLOOP
+       lda #4
        sta JDLY
        lda JCUR
        jmp .disp
.fresh: lda #12
        sta JDLY
        lda JNEW
.disp:  and #$0F
        sta JBITS
        lda JIFFY
        sta JTIME
        lda JBITS
        lsr                 ; up?
        bcc +
        jmp JOYUP
+       lsr                 ; down?
        bcc +
        jmp JOYDOWN
+       lsr                 ; left?
        bcc +
        jmp DOLEFT
+       lsr                 ; right?
        bcc +
        jmp DORIGHT
+       jmp KEYLOOP

; JOYUP/JOYDOWN: honour the horizontal component of a diagonal push
; (up-left goes to (r-1,c-1) when it exists), else nearest hole scan
!zone joyup
JOYUP:
        lda CURSR
        bne +
        jmp KEYLOOP
+       sec
        sbc #1
        sta TMPR
        lda JBITS
        and #$04            ; pushed up-left?
        beq .tryright
        lda CURSC
        sec
        sbc #1
        bcc .scan
        sta TMPC
        jsr GETCELL
        cmp #$FF
        beq .scan
        jmp MOVETO
.tryright:
        lda JBITS
        and #$08            ; pushed up-right?
        beq .scan
        lda CURSC
        clc
        adc #1
        cmp #25
        bcs .scan
        sta TMPC
        jsr GETCELL
        cmp #$FF
        beq .scan
        jmp MOVETO
.scan:  jsr VSCAN
        bcc +
        jmp KEYLOOP
+       jmp MOVETO

!zone joydown
JOYDOWN:
        lda CURSR
        cmp #16
        bne +
        jmp KEYLOOP
+       clc
        adc #1
        sta TMPR
        lda JBITS
        and #$04            ; pushed down-left?
        beq .tryright
        lda CURSC
        sec
        sbc #1
        bcc .scan
        sta TMPC
        jsr GETCELL
        cmp #$FF
        beq .scan
        jmp MOVETO
.tryright:
        lda JBITS
        and #$08            ; pushed down-right?
        beq .scan
        lda CURSC
        clc
        adc #1
        cmp #25
        bcs .scan
        sta TMPC
        jsr GETCELL
        cmp #$FF
        beq .scan
        jmp MOVETO
.scan:  jsr VSCAN
        bcc +
        jmp KEYLOOP
+       jmp MOVETO

;==========================================================================
; cursor movement
;==========================================================================
!zone cursmove
DOLEFT:
        lda CURSC
        sec
        sbc #2
        bcc .fail
        sta TMPC
        lda CURSR
        sta TMPR
        jsr GETCELL
        cmp #$FF
        beq .fail
        jmp MOVETO
.fail:  jmp KEYLOOP

!zone cursmove2
DORIGHT:
        lda CURSC
        clc
        adc #2
        cmp #25
        bcs .fail
        sta TMPC
        lda CURSR
        sta TMPR
        jsr GETCELL
        cmp #$FF
        beq .fail
        jmp MOVETO
.fail:  jmp KEYLOOP

!zone cursmove3
DOUP:
        lda CURSR
        beq .fail
        sec
        sbc #1
        sta TMPR
        jsr VSCAN
        bcs .fail
        jmp MOVETO
.fail:  jmp KEYLOOP

!zone cursmove4
DODOWN:
        lda CURSR
        cmp #16
        beq .fail
        clc
        adc #1
        sta TMPR
        jsr VSCAN
        bcs .fail
        jmp MOVETO
.fail:  jmp KEYLOOP

; VSCAN: TMPR = target row. find nearest hole to CURSC.
; out: carry clear + TMPC set on success, carry set on failure
!zone vscan
VSCAN:
        lda #1
        sta DELTA
.scan:  lda CURSC
        sec
        sbc DELTA
        bcc .noleft
        sta TMPC
        jsr GETCELL
        cmp #$FF
        bne .hit
.noleft:
        lda CURSC
        clc
        adc DELTA
        cmp #25
        bcs .noright
        sta TMPC
        jsr GETCELL
        cmp #$FF
        bne .hit
.noright:
        inc DELTA
        inc DELTA
        lda DELTA
        cmp #27
        bcc .scan
        sec
        rts
.hit:   clc
        rts

; MOVETO: TMPR/TMPC = new cursor cell (validated)
!zone moveto
MOVETO:
        lda TMPR
        pha
        lda TMPC
        pha
        lda CURSR
        sta TMPR
        lda CURSC
        sta TMPC
        jsr DRAWCELL        ; restore old cell
        pla
        sta CURSC
        sta TMPC
        pla
        sta CURSR
        sta TMPR
        lda #$10
        sta BLINKPH
        jsr CURSORDRAW
        jmp KEYLOOP

;==========================================================================
; ACTION - space pressed
;==========================================================================
!zone action
ACTION:
        lda SELFLAG
        bne .havesel
        ; --- selecting a piece ---
        lda CURSR
        sta TMPR
        lda CURSC
        sta TMPC
        jsr GETCELL
        cmp PVAL
        beq +
        jmp .illegal        ; empty / enemy piece -> beep
+       lda CURSR
        sta SELR
        lda CURSC
        sta SELC
        lda #1
        sta SELFLAG
        jsr COMPREACH
        jsr DRAWBOARD
        lda #$10
        sta BLINKPH
        jsr CURSORDRAW
        +MSG STR_DEST, 0, COL_TEXT
        jsr BLIPSEL
        jmp KEYLOOP

.havesel:
        ; space on the selected piece = deselect
        lda CURSR
        cmp SELR
        bne +
        lda CURSC
        cmp SELC
        bne +
        jmp CANCEL
+       ; --- attempting a move ---
        lda CURSR
        sta TMPR
        lda CURSC
        sta TMPC
        jsr GETREACH
        cmp #1
        bne .illegal
        jsr DOMOVE
        lda #0
        sta SELFLAG
        jsr CLRREACH
        jsr DRAWBOARD
        jsr BLIPMOVE
        jsr CHECKWIN
        bcs .winner
        ldx CURPLAYER
        inx
        cpx NPLAYERS
        bcc +
        ldx #0
+       stx CURPLAYER
        jmp TURNSTART

.illegal:
        +MSG STR_ILLEGAL, 0, COL_BAD
        jsr BEEPBAD
        jmp KEYLOOP

.winner:
        jmp WINNER

;==========================================================================
; TOGGLEHINT - f3: show/hide the white legal-move markers
; (display only - moves are validated against REACH either way)
;==========================================================================
!zone togglehint
TOGGLEHINT:
        lda HINTFLAG
        eor #$01
        sta HINTFLAG
        jsr DRAWBOARD
        lda #$10
        sta BLINKPH
        jsr CURSORDRAW
        lda HINTFLAG
        beq .off
        +MSG STR_HINTON, 0, COL_TEXT
        jmp .blip
.off:   +MSG STR_HINTOFF, 0, COL_TEXT
.blip:  jsr BLIPSEL
        jmp KEYLOOP

;==========================================================================
; CANCEL - deselect current piece
;==========================================================================
!zone cancel
CANCEL:
        lda SELFLAG
        bne +
        jmp KEYLOOP
+       lda #0
        sta SELFLAG
        jsr CLRREACH
        jsr DRAWBOARD
        lda #$10
        sta BLINKPH
        jsr CURSORDRAW
        +MSG STR_SELECT, 0, COL_TEXT
        jmp KEYLOOP

;==========================================================================
; AITURN - a computer player takes its turn
;
; entered from TURNSTART for every seat past NHUMANS. the demo's brain
; (DEMOAI) picks the move and it plays out staged like a human turn:
; the piece lights up with its reach rings (HINTFLAG permitting), a
; beat, then it lands. unlike the demo, nothing here watches the door -
; the humans are staying - so the waits are plain WAITFRs, and any keys
; mashed meanwhile are dropped so they can't leak into the next turn.
; the shot clock never ticks for the machine (it thinks in frames).
;==========================================================================
!zone aiturn
AITURN:
        +MSG STR_THINK, 0, COL_TEXT
        jsr DRAWBOARD
        jsr DEMOAI
        bcc .pass           ; boxed in - pass the turn
        lda BSR             ; act one: pick the piece up
        sta SELR
        lda BSC
        sta SELC
        lda #1
        sta SELFLAG
        jsr COMPREACH
        jsr DRAWBOARD
        jsr BLIPSEL
        lda #30
        jsr WAITFR
        lda BDR             ; act two: put it down
        sta CURSR
        lda BDC
        sta CURSC
        jsr DOMOVE
        lda #0
        sta SELFLAG
        jsr CLRREACH
        jsr DRAWBOARD
        jsr BLIPMOVE
        jsr CHECKWIN
        bcs .win
        lda #15
        jsr WAITFR
.pass:  lda #0
        sta $C6             ; drop keys typed at the machine
        ldx CURPLAYER
        inx
        cpx NPLAYERS
        bcc +
        ldx #0
+       stx CURPLAYER
        jmp TURNSTART
.win:   jmp WINNER

;==========================================================================
; WINNER - celebrate, wait for space, back to menu
;==========================================================================
!zone winner
WINNER:
        +MSG STR_WIN, 0, COL_TITLE
        ; poke the winner's number into the message
        ldx #MSGROW
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        ldy #7
        lda CURPLAYER
        clc
        adc #$31            ; screen code '1'
        sta (PTR2),y
        +PUTS STR_WIN2, WINROW, 0
        lda #WINROW
        sta TMPROW
        lda #0
        sta TMPCOL
        lda #MSGW
        sta CNT2
        lda #COL_TITLE
        jsr SPANCOL
        jsr JINGLE
.rel:   jsr JOYRAW          ; wait for fire released first
        and #$10
        bne .rel
.wait:  jsr GETIN
        cmp #' '
        beq .done
        jsr JOYRAW
        and #$10
        beq .wait
.done:  jmp MAIN

;==========================================================================
; DEMO - attract mode: the machine deals itself a game and plays it
;
; entered from the title screen after DEMOSECS idle seconds. a player
; count is drawn from DEMONP, then each turn DEMOAI picks a move: the
; piece lights up with its reach rings, a beat, and the move lands.
; any key or joystick input bails straight to the menu (MENU); a win,
; or DEMOTURNS turns without one, goes back to the title.
;==========================================================================
!zone demo
DEMO:
        ldx #$FF            ; we jumped out of TITLESCREEN - tidy up
        txs
        lda $D016           ; the title runs multicolor - back to hires
        and #$EF
        sta $D016
        lda JIFFY           ; seed the noise maker (never zero)
        bne +
        lda #$A5
+       sta RNDS
        jsr RND
        and #3
        tax
        lda DEMONP,x
        sta NPLAYERS
        lda #1
        sta HINTFLAG        ; the rings are the whole show
        lda #0
        sta TIMERSEC        ; no shot clock in the demo
        jsr INITGAME
        jsr CHROME
        +MSG STR_DEMO, 0, COL_TITLE
        +PUTS STR_DEMO2, WINROW, 0
        lda #WINROW
        sta TMPROW
        lda #0
        sta TMPCOL
        lda #MSGW
        sta CNT2
        lda #COL_HELP
        jsr SPANCOL
        lda #0
        sta CURPLAYER
        lda #DEMOTURNS
        sta DTURNS
.turn:  lda CURPLAYER
        clc
        adc #1
        sta PVAL
        lda #0
        sta SELFLAG
        jsr CLRREACH
        jsr STATUS
        jsr DRAWBOARD
        jsr DEMOAI
        bcc .pass           ; boxed in - pass the turn
        lda BSR             ; act one: pick the piece up
        sta SELR
        lda BSC
        sta SELC
        lda #1
        sta SELFLAG
        jsr COMPREACH
        jsr DRAWBOARD
        jsr BLIPSEL
        lda #30
        jsr DEMOWAIT
        bcs .exit
        lda BDR             ; act two: put it down
        sta CURSR
        lda BDC
        sta CURSC
        jsr DOMOVE
        lda #0
        sta SELFLAG
        jsr CLRREACH
        jsr DRAWBOARD
        jsr BLIPMOVE
        jsr CHECKWIN
        bcs .win
        lda #15
        jsr DEMOWAIT
        bcs .exit
.pass:  ldx CURPLAYER
        inx
        cpx NPLAYERS
        bcc +
        ldx #0
+       stx CURPLAYER
        dec DTURNS
        bne .turn
        jmp MAIN            ; nobody won - back to the title
.win:   +MSG STR_WIN, 0, COL_TITLE
        ldx #MSGROW         ; poke the winner's number into the message
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        ldy #7
        lda CURPLAYER
        clc
        adc #$31            ; screen code '1'
        sta (PTR2),y
        jsr JINGLE
        lda #180
        jsr DEMOWAIT
        bcs .exit
        jmp MAIN
.exit:  jmp MENU            ; somebody's here - straight to the menu

; DEMOWAIT - wait A frames, watching the door. carry set = somebody
; touched a key or the stick (joystick waits for release so the menu
; doesn't catch a phantom fire).
!zone demowait
DEMOWAIT:
        sta T3
.fr:    lda JIFFY
.sync:  cmp JIFFY
        beq .sync
        jsr GETIN
        bne .hit
        jsr JOYRAW
        bne .joy
        dec T3
        bne .fr
        clc
        rts
.joy:   jsr JOYRAW
        bne .joy
.hit:   sec
        rts

;==========================================================================
; DEMOAI - the demo's whole brain: pure greed
;
; for every one of our pieces, flood its legal moves (COMPREACH) and
; score each landing hole by the ground it gains on the target corner
; tip (DIST, +100 so it stays unsigned). best gain wins; dead heats
; flip a coin so no two demos play alike. carry set with the move in
; BSR/BSC -> BDR/BDC, carry clear if the player can't move at all.
;==========================================================================
!zone demoai
DEMOAI:
        jsr FINDDEEP        ; today's goal: the deepest hole still open
        lda #0
        sta BSCORE          ; 0 = nothing found (real scores are 44+)
        sta AR
.arow:  ldx AR
        lda ROWSTART,x
        sta AC
        lda ROWLEN,x
        sta ACNT
.acol:  lda AR
        sta TMPR
        lda AC
        sta TMPC
        jsr GETCELL
        cmp PVAL
        beq +
        jmp .anext
+       jsr DIST
        sta SDIST           ; the ground we hold standing still
        bne +
        jmp .anext          ; 0 = parked deep in the corner: never
+       lda AR              ; disturb a peg that is already home
        sta SELR
        lda AC
        sta SELC
        jsr COMPREACH
        lda #0
        sta XR
.xrow:  ldx XR
        lda ROWSTART,x
        sta XC
        lda ROWLEN,x
        sta XCNT
.xcol:  lda XR
        sta TMPR
        lda XC
        sta TMPC
        jsr GETREACH
        cmp #1
        bne .xnext
        jsr DIST            ; score = 100 + here - there
        sta T1
        lda #100
        clc
        adc SDIST
        sec
        sbc T1
        sta ASCORE
        cmp BSCORE
        bcc .xnext          ; worse - never mind
        bne .take           ; strictly better - grab it
        jsr RND             ; dead heat - flip a coin
        lsr
        bcc .xnext
.take:  lda ASCORE
        sta BSCORE
        lda AR
        sta BSR
        lda AC
        sta BSC
        lda XR
        sta BDR
        lda XC
        sta BDC
.xnext: inc XC
        inc XC
        dec XCNT
        bne .xcol
        inc XR
        lda XR
        cmp #17
        bcc .xrow
.anext: inc AC
        inc AC
        dec ACNT
        beq +
        jmp .acol
+       inc AR
        lda AR
        cmp #17
        bcs +
        jmp .arow
+       lda BSCORE
        beq .none
        sec
        rts
.none:  clc
        rts

; DIST - how far TMPR/TMPC sits from where the current player still has
; work to do. while the target corner has an open hole, the goal is the
; DEEPEST one (FINDDEEP; nearest the tip) rather than the tip itself:
; a bare pull toward the tip was a genuine endgame trap - on the side
; corners, cells on the tip row OUTSIDE the corner measure nearer the
; tip than the corner's own pocket cells, so the last peg would orbit
; the tip row forever instead of walking round into the one free hole.
; a peg already parked in the corner as deep as the goal hole scores 0
; (= home, DEMOAI never disturbs it). no open hole at all (the corner
; still full of enemy pegs early on) falls back to the plain tip pull.
!zone dist
DIST:
        lda GOALF
        bne +
        jmp TIPDIST         ; no hole to aim at yet - pull to the tip
+       jsr INCORNER
        bcc .roam
        jsr TIPDIST         ; parked in the corner - deep enough?
        cmp GOALD
        beq .hold           ; as deep as the goal: sideways swaps only
        bcc .hold           ; deeper: this peg is done
.roam:  lda TMPR            ; 2*|dr| + |dc| to the goal hole
        sec
        sbc GOALR
        bcs +
        eor #$FF
        adc #1              ; carry is clear here, so this is -A
+       asl
        sta T2
        lda TMPC
        sec
        sbc GOALC
        bcs +
        eor #$FF
        adc #1
+       clc
        adc T2
        rts
.hold:  lda #0
        rts

; TIPDIST - 2*|dr| + |dc| from TMPR/TMPC to the target corner's tip.
; rows weigh double so the pull is toward the far point of the corner,
; which packs the triangle from the back.
!zone tipdist
TIPDIST:
        ldx CURPLAYER
        ldy TARGETC,x
        lda TMPR
        sec
        sbc TIPR,y
        bcs +
        eor #$FF
        adc #1              ; carry is clear here, so this is -A
+       asl
        sta T2
        lda TMPC
        sec
        sbc TIPC,y
        bcs +
        eor #$FF
        adc #1
+       clc
        adc T2
        rts

; FINDDEEP - scan the current player's target corner for open holes and
; remember the deepest (lowest TIPDIST) in GOALR/GOALC/GOALD with GOALF=1.
; GOALF=0 means no hole is open. run once per DEMOAI turn - the board
; holds still while the moves are being weighed.
!zone finddeep
FINDDEEP:
        lda #0
        sta GOALF
        lda #$FF
        sta GOALD
        jsr CORNBASE
        lda #10
        sta CNT2
.lp:    lda CORNERS,x
        sta TMPR
        lda CORNERS+1,x
        sta TMPC
        stx T1
        jsr GETCELL
        bne .next           ; a peg (ours or theirs) - no hole here
        jsr TIPDIST
        cmp GOALD
        bcs .next           ; no deeper than the best so far
        sta GOALD
        lda TMPR
        sta GOALR
        lda TMPC
        sta GOALC
        lda #1
        sta GOALF
.next:  ldx T1
        inx
        inx
        dec CNT2
        bne .lp
        rts

; INCORNER - carry set if TMPR/TMPC is a cell of the target corner
!zone incorner
INCORNER:
        jsr CORNBASE
        lda #10
        sta CNT2
.lp:    lda CORNERS,x
        cmp TMPR
        bne .next
        lda CORNERS+1,x
        cmp TMPC
        beq .yes
.next:  inx
        inx
        dec CNT2
        bne .lp
        clc
        rts
.yes:   sec
        rts

; CORNBASE - X = the current player's target corner * 20 (CORNERS index)
!zone cornbase
CORNBASE:
        ldx CURPLAYER
        lda TARGETC,x
        asl
        asl
        sta T1
        asl
        asl
        clc
        adc T1
        tax
        rts

; RND - 8-bit lfsr, taps $1D. cheap and cheerful.
!zone rnd
RND:    lda RNDS
        asl
        bcc +
        eor #$1D
+       sta RNDS
        rts

;==========================================================================
; CHROME - clear screen and draw the static game screen furniture
;==========================================================================
!zone chrome
CHROME:
        jsr CLS
        +PUTS STR_TITLE, 0, 0
        lda #0
        sta TMPROW
        sta TMPCOL
        lda #16
        sta CNT2
        lda #COL_TITLE
        jsr SPANCOL
        +PUTS STR_F1A, 22, 29
        +PUTS STR_F3A, 23, 29
        +PUTS STR_QA,  24, 29
        lda #29
        sta TMPCOL
        lda #10
        sta CNT2
        lda #22
        sta TMPROW
.chelp: lda #COL_HELP
        jsr SPANCOL
        inc TMPROW
        lda TMPROW
        cmp #25
        bcc .chelp
        rts

;==========================================================================
; REDRAWGAME - rebuild the whole game screen from game state
; (used when returning from the rules screen; keeps any live selection)
;==========================================================================
!zone redrawgame
REDRAWGAME:
        lda JIFFY           ; the pause doesn't count against the clock
        sta TJLAST
        jsr CHROME
        jsr STATUS
        jsr DRAWBOARD
        lda SELFLAG
        beq .nosel
        +MSG STR_DEST, 0, COL_TEXT
        jmp .cur
.nosel: +MSG STR_SELECT, 0, COL_TEXT
.cur:   lda #$10
        sta BLINKPH
        jmp CURSORDRAW

;==========================================================================
; HELPSCREEN - F1: pause the game and show the rules
;==========================================================================
!zone helpscreen
HELPSCREEN:
        jsr CLS
        ldx #0
.lp:    lda RULETAB,x       ; row ($FF = end of table)
        cmp #$FF
        beq .paint
        sta TMPROW
        lda RULETAB+1,x
        sta TMPCOL
        lda RULETAB+2,x
        sta STRP
        lda RULETAB+3,x
        sta STRP+1
        stx T1
        jsr PUTS
        ldx T1
        inx
        inx
        inx
        inx
        bne .lp
.paint: lda #1
        sta TMPROW
        lda #COL_TITLE
        jsr COLROW
        lda #23
        sta TMPROW
        lda #COL_TITLE
        jsr COLROW
.key:   jsr GETIN           ; game is paused here
        bne .rel
        jsr JOYRAW
        and #$10
        beq .key
.rel:   jsr JOYRAW          ; let go of fire before resuming
        and #$10
        bne .rel
        jsr REDRAWGAME
        jmp KEYLOOP

; rules screen layout: row, col, string pointer
RULETAB:
!byte  1,  8, <STR_R01, >STR_R01
!byte  3,  2, <STR_R02, >STR_R02
!byte  5,  1, <STR_R03, >STR_R03
!byte  6,  1, <STR_R04, >STR_R04
!byte  8,  1, <STR_R05, >STR_R05
!byte 10,  2, <STR_R06, >STR_R06
!byte 12,  2, <STR_R07, >STR_R07
!byte 13,  4, <STR_R08, >STR_R08
!byte 14,  4, <STR_R09, >STR_R09
!byte 15,  4, <STR_R10, >STR_R10
!byte 17,  1, <STR_R11, >STR_R11
!byte 18,  1, <STR_R12, >STR_R12
!byte 20,  1, <STR_R13, >STR_R13
!byte 21,  1, <STR_R15, >STR_R15
!byte 23,  8, <STR_R14, >STR_R14
!byte $FF

;==========================================================================
; board access
;==========================================================================
; GETCELL: in TMPR,TMPC (logical, may be off-board) -> A=cell, PTR+Y set
!zone getcell
GETCELL:
        ldx TMPR
        inx
        inx
        lda BROWLO,x
        sta PTR
        lda BROWHI,x
        sta PTR+1
        lda TMPC
        clc
        adc #4
        tay
        lda (PTR),y
        rts

; GETHOME: same but for the start-corner owner array (HOMES is a page
; multiple above BOARD, so the row tables serve with a high-byte bump)
!zone gethome
GETHOME:
        ldx TMPR
        inx
        inx
        lda BROWLO,x
        sta PTR
        lda BROWHI,x
        clc
        adc #>(HOMES-BOARD)
        sta PTR+1
        lda TMPC
        clc
        adc #4
        tay
        lda (PTR),y
        rts

; GETREACH: same but for the reach array
!zone getreach
GETREACH:
        ldx TMPR
        inx
        inx
        lda RROWLO,x
        sta PTR
        lda RROWHI,x
        sta PTR+1
        lda TMPC
        clc
        adc #4
        tay
        lda (PTR),y
        rts

; CLRREACH: wipe the reach array
!zone clrreach
CLRREACH:
        lda #0
        tax
.l:     sta REACH,x
        sta REACH+256,x
        sta REACH+512,x
        inx
        bne .l
        rts

;==========================================================================
; COMPREACH - compute all legal destinations for piece at SELR/SELC
; reach[] = 1 for legal destination, $80 = source (visited, not legal)
; A move is one step to an adjacent empty hole OR a chain of jumps.
; The source hole is vacated during the search (correct hop physics).
;==========================================================================
!zone compreach
COMPREACH:
        jsr CLRREACH
        ; lift the piece off the board
        lda SELR
        sta TMPR
        lda SELC
        sta TMPC
        jsr GETCELL
        lda #0
        sta (PTR),y
        ; mark source as visited
        jsr GETREACH
        lda #$80
        sta (PTR),y
        ; seed BFS queue
        lda #0
        sta QHEAD
        lda SELR
        sta QR
        lda SELC
        sta QC
        lda #1
        sta QTAIL
.bfs:   lda QHEAD
        cmp QTAIL
        beq .steps
        tax
        lda QR,x
        sta CR
        lda QC,x
        sta CC
        inc QHEAD
        ldx #0
.dirs:  stx DIRI
        ; mid cell = cur + dir
        lda CR
        clc
        adc DIRR,x
        sta TMPR
        lda CC
        clc
        adc DIRC,x
        sta TMPC
        jsr GETCELL
        beq .next           ; empty - nothing to jump over
        cmp #$FF
        beq .next           ; off board
        ; land cell = mid + dir
        ldx DIRI
        lda TMPR
        clc
        adc DIRR,x
        sta TMPR
        lda TMPC
        clc
        adc DIRC,x
        sta TMPC
        jsr GETCELL
        bne .next           ; must be an empty hole
        jsr GETREACH
        bne .next           ; already visited
        lda #1
        sta (PTR),y
        ldx QTAIL
        lda TMPR
        sta QR,x
        lda TMPC
        sta QC,x
        inc QTAIL
.next:  ldx DIRI
        inx
        cpx #6
        bcc .dirs
        jmp .bfs
.steps: ; single-step moves to adjacent empty holes
        ldx #0
.sd:    stx DIRI
        lda SELR
        clc
        adc DIRR,x
        sta TMPR
        lda SELC
        clc
        adc DIRC,x
        sta TMPC
        jsr GETCELL
        bne .sn
        jsr GETREACH
        lda #1
        sta (PTR),y
.sn:    ldx DIRI
        inx
        cpx #6
        bcc .sd
        ; put the piece back
        lda SELR
        sta TMPR
        lda SELC
        sta TMPC
        jsr GETCELL
        lda PVAL
        sta (PTR),y
        rts

DIRR:   !byte $00,$00,$FF,$FF,$01,$01
DIRC:   !byte $FE,$02,$FF,$01,$FF,$01

;==========================================================================
; DOMOVE - move piece from SELR/SELC to CURSR/CURSC
;==========================================================================
!zone domove
DOMOVE:
        lda SELR
        sta TMPR
        lda SELC
        sta TMPC
        jsr GETCELL
        lda #0
        sta (PTR),y
        lda CURSR
        sta TMPR
        lda CURSC
        sta TMPC
        jsr GETCELL
        lda PVAL
        sta (PTR),y
        rts

;==========================================================================
; CHECKWIN - carry set if current player fills their target corner
;==========================================================================
!zone checkwin
CHECKWIN:
        ldx CURPLAYER
        lda TARGETC,x
        asl
        asl
        sta T1              ; *4
        asl
        asl                 ; *16
        clc
        adc T1
        tax                 ; corner * 20
        lda #10
        sta CNT2
.lp:    lda CORNERS,x
        sta TMPR
        lda CORNERS+1,x
        sta TMPC
        stx T1
        jsr GETCELL
        cmp PVAL
        bne .no
        ldx T1
        inx
        inx
        dec CNT2
        bne .lp
        sec
        rts
.no:    clc
        rts

;==========================================================================
; INITGAME - build the board and place the pieces
;==========================================================================
!zone initgame
INITGAME:
        ; fill board (and a bit beyond) with $FF
        lda #$FF
        ldx #0
.f1:    sta BOARD,x
        sta BOARD+256,x
        sta BOARD+448,x
        inx
        bne .f1
        lda #0              ; nobody owns any corner yet
.f2:    sta HOMES,x
        sta HOMES+256,x
        sta HOMES+448,x
        inx
        bne .f2
        jsr CLRREACH
        ; punch out the star of holes
        lda #0
        sta TMPR
.row:   ldx TMPR
        lda ROWSTART,x
        sta TMPC
        lda ROWLEN,x
        sta CNT
.col:   jsr GETCELL
        lda #0
        sta (PTR),y
        inc TMPC
        inc TMPC
        dec CNT
        bne .col
        inc TMPR
        lda TMPR
        cmp #17
        bcc .row
        ; assign corners and place pieces
        lda NPLAYERS
        sec
        sbc #2
        asl                 ; *2
        sta T1
        asl                 ; *4
        clc
        adc T1              ; *6
        sta ASNBASE
        lda #0
        sta PLIDX
.pl:    lda ASNBASE
        clc
        adc PLIDX
        tax
        lda ASSIGN,x        ; home corner
        ldx PLIDX
        sta HOMEC,x
        clc
        adc #3
        cmp #6
        bcc +
        sbc #6
+       sta TARGETC,x
        lda HOMEC,x
        asl
        asl
        sta T1
        asl
        asl
        clc
        adc T1              ; corner*20
        sta CIDX
        lda #10
        sta CNT2
.pp:    ldx CIDX
        lda CORNERS,x
        sta TMPR
        lda CORNERS+1,x
        sta TMPC
        jsr GETCELL
        lda PLIDX
        clc
        adc #1
        sta (PTR),y
        jsr GETHOME         ; claim the hole as this player's start
        lda PLIDX
        clc
        adc #1
        sta (PTR),y
        inc CIDX
        inc CIDX
        dec CNT2
        bne .pp
        inc PLIDX
        lda PLIDX
        cmp NPLAYERS
        bcc .pl
        rts

;==========================================================================
; FINDCURSOR - park the cursor on the current player's first piece
;==========================================================================
!zone findcursor
FINDCURSOR:
        lda #0
        sta TMPR
.row:   ldx TMPR
        lda ROWSTART,x
        sta TMPC
        lda ROWLEN,x
        sta CNT
.col:   jsr GETCELL
        cmp PVAL
        beq .found
        inc TMPC
        inc TMPC
        dec CNT
        bne .col
        inc TMPR
        lda TMPR
        cmp #17
        bcc .row
        lda #8
        sta CURSR
        lda #12
        sta CURSC
        rts
.found: lda TMPR
        sta CURSR
        lda TMPC
        sta CURSC
        rts

;==========================================================================
; drawing
;==========================================================================
; DRAWCELL: draw hole TMPR/TMPC. leaves PTR2=screen row base, Y=screen col
; DRAWCELL: draw hole TMPR/TMPC.  holes sit on a 7x12 pixel lattice, so a
; glyph can straddle up to 2x2 chars; the codes come from the pre-shifted
; variants built by CHARSETINIT, keyed on x phase (BXPH).  CHARV holds the
; glyph set offset (0=ball, 21=ring, +$80 reverse).  leaves DROW/DCOL/
; DNR/DNC behind for CURSORDRAW.
!zone drawcell
DRAWCELL:
        jsr GETCELL
        cmp #0
        bne .piece
        ; empty hole - legal destination?
        jsr GETREACH
        cmp #1
        bne .plain
        lda HINTFLAG        ; hints may be toggled off with f3
        bne .rdest
.plain: jsr GETHOME         ; a start hole rings in its owner's color
        beq .grey
        tax
        lda PCOLORS-1,x
        bne .ring           ; always: no peg color is 0
.grey:  lda #COL_HOLE
.ring:  sta COLV
        lda #21
        sta CHARV
        jmp .plot
.rdest: lda #COL_REACH
        sta COLV
        lda #21
        sta CHARV
        jmp .plot
.piece: tax
        lda PCOLORS-1,x
        sta COLV
        lda #0
        sta CHARV
.plot:  ; reverse the selected piece
        lda SELFLAG
        beq .nosel
        lda TMPR
        cmp SELR
        bne .nosel
        lda TMPC
        cmp SELC
        bne .nosel
        lda CHARV
        ora #$80
        sta CHARV
.nosel: ldx TMPC
        lda BXCOL,x
        sta DCOL
        ldy BXPH,x
        ldx TMPR
        lda BYROW,x
        sta DROW
        lda VNCOL,y
        sta DNC
        lda VNROW,y
        sta DNR
        lda VBASE,y
        clc
        adc CHARV
        sta DCODE
        lda #0
        sta DI
.rlp:   lda DROW
        clc
        adc DI
        tax
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        ldy DCOL
        lda #0
        sta DJ
.clp:   lda DCODE
        sta (PTR2),y
        lda PTR2+1
        pha
        clc
        adc #$D4            ; screen -> color ram
        sta PTR2+1
        lda COLV
        sta (PTR2),y
        pla
        sta PTR2+1
        inc DCODE
        iny
        inc DJ
        lda DJ
        cmp DNC
        bcc .clp
        inc DI
        lda DI
        cmp DNR
        bcc .rlp
        rts

; DRAWBOARD: redraw every hole
!zone drawboard
DRAWBOARD:
        lda #0
        sta TMPR
.row:   ldx TMPR
        lda ROWSTART,x
        sta TMPC
        lda ROWLEN,x
        sta CNT
.col:   jsr DRAWCELL
        inc TMPC
        inc TMPC
        dec CNT
        bne .col
        inc TMPR
        lda TMPR
        cmp #17
        bcc .row
        rts

; CURSORDRAW: draw the cursor cell, reversed when blink phase is on
; (flips every char of the glyph, using DRAWCELL's DROW/DCOL/DNR/DNC)
!zone cursordraw
CURSORDRAW:
        lda CURSR
        sta TMPR
        lda CURSC
        sta TMPC
        jsr DRAWCELL
        lda BLINKPH
        bne +
        rts
+       lda #0
        sta DI
.rlp:   lda DROW
        clc
        adc DI
        tax
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        ldy DCOL
        lda #0
        sta DJ
.clp:   lda (PTR2),y
        eor #$80
        sta (PTR2),y
        iny
        inc DJ
        lda DJ
        cmp DNC
        bcc .clp
        inc DI
        lda DI
        cmp DNR
        bcc .rlp
        rts

; BLINKTICK: flip the cursor with the jiffy clock
!zone blinktick
BLINKTICK:
        lda JIFFY
        and #$10
        cmp BLINKPH
        beq +
        sta BLINKPH
        jsr CURSORDRAW
+       rts

;==========================================================================
; move timer - optional per-move shot clock (TIMERSEC=0/10/30/60)
;==========================================================================
; TIMERTICK: called from KEYLOOP. carry set = time is up.
; counts whole seconds off the jiffy clock; adding 60 to the latch
; instead of resyncing keeps it drift free however late we poll.
!zone timertick
TIMERTICK:
        lda TIMERSEC
        bne +
        clc                 ; timer off
        rts
+       lda JIFFY
        sec
        sbc TJLAST
        cmp #60
        bcc .idle           ; a second hasn't passed yet
        lda TJLAST
        clc
        adc #60
        sta TJLAST
        dec TCOUNT
        bne .draw
        sec                 ; zero - turn is forfeit
        rts
.draw:  jsr TIMERDRAW
        lda TCOUNT
        cmp #4
        bcs .idle
        jsr BLIPPANIC       ; last three seconds tick audibly
.idle:  clc
        rts

; TIMERDRAW: seconds left, two digits after the status ball.
; white normally, red for the last five seconds.
!zone timerdraw
TIMERDRAW:
        lda TIMERSEC
        bne +
        rts
+       ldx #STATUSROW
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        lda TCOUNT
        ldx #0
.tens:  cmp #10
        bcc +
        sbc #10
        inx
        bne .tens
+       pha
        txa
        ora #$30            ; screen code digits
        ldy #35
        sta (PTR2),y
        pla
        ora #$30
        iny
        sta (PTR2),y
        lda PTR2+1
        clc
        adc #$D4            ; screen -> color ram
        sta PTR2+1
        ldx #COL_TEXT
        lda TCOUNT
        cmp #6
        bcs +
        ldx #COL_BAD
+       txa
        ldy #35
        sta (PTR2),y
        iny
        sta (PTR2),y
        rts

; TIMEUP: the clock ran out - drop any selection, growl, next player
!zone timeup
TIMEUP:
        lda #0
        sta SELFLAG
        jsr CLRREACH
        +MSG STR_TIMEUP, 0, COL_BAD
        jsr BEEPBAD
        lda #45
        jsr WAITFR
        ldx CURPLAYER
        inx
        cpx NPLAYERS
        bcc +
        ldx #0
+       stx CURPLAYER
        jmp TURNSTART

;==========================================================================
; STATUS - "PLAYER n" plus a ball in the player's color
;==========================================================================
!zone status
STATUS:
        +PUTS STR_PLAYER, STATUSROW, 24
        ldx #STATUSROW
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        sta PTR2+1
        ldy #31
        lda CURPLAYER
        clc
        adc #$31            ; screen code '1'
        sta (PTR2),y
        ldy #33
        lda #CH_BALL0
        sta (PTR2),y
        lda PTR2+1
        clc
        adc #$D4
        sta PTR2+1
        ldx CURPLAYER
        lda PCOLORS,x
        sta (PTR2),y
        ldy #31
        lda #COL_TEXT
        sta (PTR2),y
        jmp TIMERDRAW

;==========================================================================
; text helpers
;==========================================================================
; PUTS: print 0-terminated screen-code string STRP at TMPROW/TMPCOL
!zone puts
PUTS:
        ldx TMPROW
        lda SCRLO,x
        clc
        adc TMPCOL
        sta PTR2
        lda SCRHI,x
        adc #0
        sta PTR2+1
        ldy #0
.l:     lda (STRP),y
        beq .d
        sta (PTR2),y
        iny
        bne .l
.d:     rts

; SPANCLR: blank CNT2 cells at TMPROW/TMPCOL
; (the board shares rows with the text zones, so never blank a whole row)
!zone spanclr
SPANCLR:
        ldx TMPROW
        lda SCRLO,x
        clc
        adc TMPCOL
        sta PTR2
        lda SCRHI,x
        adc #0
        sta PTR2+1
        lda #CH_SPC
        ldy CNT2
        dey
.l:     sta (PTR2),y
        dey
        bpl .l
        rts

; SPANCOL: set color ram of CNT2 cells at TMPROW/TMPCOL to A
!zone spancol
SPANCOL:
        pha
        ldx TMPROW
        lda SCRLO,x
        clc
        adc TMPCOL
        sta PTR2
        lda SCRHI,x
        adc #$D4
        sta PTR2+1
        pla
        ldy CNT2
        dey
.l:     sta (PTR2),y
        dey
        bpl .l
        rts

; COLROW: set color ram of row TMPROW to A
!zone colrow
COLROW:
        pha
        ldx TMPROW
        lda SCRLO,x
        sta PTR2
        lda SCRHI,x
        clc
        adc #$D4
        sta PTR2+1
        pla
        ldy #39
.l:     sta (PTR2),y
        dey
        bpl .l
        rts

; MSGSHOW: message line. A=color, STRP=string (bottom-left zone, MSGW wide)
!zone msgshow
MSGSHOW:
        pha
        lda #MSGROW
        sta TMPROW
        lda #0
        sta TMPCOL
        lda #MSGW
        sta CNT2
        jsr SPANCLR
        pla
        jsr SPANCOL
        jmp PUTS

; CLS: clear screen, color ram to white
!zone cls
CLS:
        ldx #0
.l:     lda #CH_SPC
        sta SCREEN,x
        sta SCREEN+256,x
        sta SCREEN+512,x
        sta SCREEN+768,x
        lda #COL_TEXT
        sta COLRAM,x
        sta COLRAM+256,x
        sta COLRAM+512,x
        sta COLRAM+768,x
        inx
        bne .l
        rts

;==========================================================================
; sound
;==========================================================================
!zone sound
SIDINIT:
        ldx #$18
        lda #0
.l:     sta $D400,x
        dex
        bpl .l
        lda #$00
        sta $D402           ; pulse width lo
        lda #$08
        sta $D403           ; pulse width hi
        lda #$0F
        sta $D418           ; volume
        rts

; DOBEEP: A = freq hi, X = waveform, Y = frames
DOBEEP:
        sta $D401
        lda #0
        sta $D400
        lda #$09            ; attack 0, decay 9
        sta $D405
        lda #$00            ; sustain 0, release 0
        sta $D406
        txa
        ora #$01
        sta $D404           ; gate on
        tya
        jsr WAITFR
        txa
        sta $D404           ; gate off
        rts

BEEPBAD:
        lda #$08
        ldx #$20            ; sawtooth growl
        ldy #12
        jmp DOBEEP

BLIPMOVE:
        lda #$40
        ldx #$40            ; pulse
        ldy #3
        jmp DOBEEP

BLIPSEL:
        lda #$28
        ldx #$40
        ldy #2
        jmp DOBEEP

; BLIPPANIC: shot clock tick, pitch rises as TCOUNT (3..1) falls
BLIPPANIC:
        ldx TCOUNT
        lda PANICF-1,x
        ldx #$40            ; pulse
        ldy #3
        jmp DOBEEP

PANICF: !byte $64,$54,$46   ; TCOUNT 1,2,3

JINGLE:
        ldx #0
.jl:    stx JIX
        lda JNOTES,x
        ldx #$40
        ldy #8
        jsr DOBEEP
        lda #2
        jsr WAITFR
        ldx JIX
        inx
        cpx #4
        bcc .jl
        rts

JNOTES: !byte $21,$2A,$32,$43   ; c e g c

;==========================================================================
; title music - "mo li hua" (jasmine flower), trad. chinese folk song
;
; a two-voice player ticked once per jiffy from the title wait loop.
; voice 1 carries the tune on triangle (a passable dizi flute), voice 2
; plucks an open ostinato on a fast-decay pulse (guzheng, if you
; squint).  tracks are (note,dur) pairs, dur in jiffies, $FF a rest,
; $FE the loop marker.  every phrase totals 224 jiffies and the bass
; loop is exactly 224, so the two tracks never drift apart.  the whole
; thing is c pentatonic, so any overlap is consonant by construction.
;==========================================================================
!zone titlemusic
MUSTART:
        lda #0
        sta MPOS
        sta BPOS
        lda #1              ; both counters expire on the first tick
        sta MDUR
        sta BDUR
        lda JIFFY
        sta MLASTJ
        lda #$28            ; melody: attack 2, decay 8
        sta $D405
        lda #$A6            ; sustain 10, release 6 - breathy
        sta $D406
        lda #$09            ; bass: instant attack, decay 9
        sta $D40C
        lda #$00            ; no sustain - a pluck
        sta $D40D
        sta $D409
        lda #$04            ; bass pulse width 25%
        sta $D40A
        rts

MUSTOP:
        lda #$10            ; drop both gates on the way out
        sta $D404
        lda #$40
        sta $D40B
        rts

MUSTICK:
        lda JIFFY
        cmp MLASTJ
        bne +
        rts
+       sta MLASTJ

        ; voice 1 - the tune
        dec MDUR
        beq .mnext
        lda MDUR
        cmp #3              ; lift the gate early: separates repeats
        bne .bass
        lda #$10
        sta $D404
        bne .bass           ; always
.mnext: ldx MPOS
        lda MELODY,x
        cmp #$FE
        bne +
        ldx #0              ; loop marker - da capo
        lda MELODY
+       cmp #$FF
        beq .mrest
        tay
        lda NOTEL,y
        sta $D400
        lda NOTEH,y
        sta $D401
        lda #$11            ; retrigger triangle
        sta $D404
        bne .mdur           ; always
.mrest: lda #$10
        sta $D404
.mdur:  lda MELODY+1,x
        sta MDUR
        inx
        inx
        stx MPOS

        ; voice 2 - the pluck
.bass:  dec BDUR
        beq .bnext
        rts
.bnext: ldx BPOS
        lda BASSTRK,x
        cmp #$FE
        bne +
        ldx #0
        lda BASSTRK
+       tay                 ; no rests down here
        lda NOTEL,y
        sta $D407
        lda NOTEH,y
        sta $D408
        lda #$40            ; retrigger the pluck
        sta $D40B
        lda #$41
        sta $D40B
        lda BASSTRK+1,x
        sta BDUR
        inx
        inx
        stx BPOS
        rts

; the pentatonic pitch table (pal clock)
NG2 = 0
NA2 = 1
NC3 = 2
NG3 = 3
NA3 = 4
NC4 = 5
ND4 = 6
NE4 = 7
NG4 = 8
NA4 = 9
NC5 = 10
REST = $FF

NOTEL:  !byte $85,$51,$B3,$0A,$A2,$67,$89,$ED,$13,$45,$CE
NOTEH:  !byte $06,$07,$08,$0D,$0E,$11,$13,$15,$1A,$1D,$22

MELODY:
        ; hao yi duo mei li de mo li hua  (x2)
        !byte NE4,14, NE4,14, NG4,28
        !byte NA4,14, NC5,14, NC5,14, NA4,14
        !byte NG4,14, NG4,14, NA4,14, NG4,14
        !byte NE4,42, REST,14
        !byte NE4,14, NE4,14, NG4,28
        !byte NA4,14, NC5,14, NC5,14, NA4,14
        !byte NG4,14, NG4,14, NA4,14, NG4,14
        !byte NE4,42, REST,14
        ; man yuan hua cao xiang ye xiang bu guo ta
        !byte NG4,28, NG4,14, NG4,14, NE4,28, NG4,28
        !byte NA4,14, NA4,14, NG4,56, REST,28
        !byte NE4,28, ND4,14, NE4,14, NG4,28, NE4,14, ND4,14
        !byte NC4,28, ND4,28, NC4,42, REST,14
        ; the low closing line
        !byte NG3,28, NA3,28, NC4,28, ND4,14, NE4,14
        !byte ND4,28, NC4,70, REST,14
        !byte $FE

BASSTRK:
        !byte NC3,56, NG2,56, NA2,56, NG2,56
        !byte $FE

; WAITFR: wait A frames (jiffy clock)
!zone waitfr
WAITFR:
        sta T3
.w:     lda JIFFY
.s:     cmp JIFFY
        beq .s
        dec T3
        bne .w
        rts

;==========================================================================
; CHARSETINIT - build the custom charset at CHSET
;
; chars 0-63 come straight from rom so text keeps working.  the peg and
; hole are 7x7 pixel glyphs on a 7px/12px lattice, so every hole needs a
; copy of its glyph pre-shifted to its x phase (0-7); odd phases also sit
; 4px down and spill into a second char row.  that makes 21 chars per
; glyph set, laid out row-major per variant: ball at 64, ring at 85, and
; reverse-video sets at 192/213 so the usual ora #$80 keeps working.
; the reverse glyphs are the originals eor'd with a solid 7x7 square, so
; a reversed hole is an inverted square whatever its phase.
;==========================================================================
!zone charsetinit
CHARSETINIT:
        sei
        lda $01
        pha
        lda #$33            ; char rom in at $d000
        sta $01
        ldx #0
.cp:    lda $D000,x         ; text chars 0-63 -> ram
        sta CHSET,x
        lda $D100,x
        sta CHSET+$100,x
        inx
        bne .cp
        pla
        sta $01
        cli
        lda #0
        tax
.cl:    sta CHSET+$200,x    ; blank chars 64-255
        sta CHSET+$300,x
        sta CHSET+$400,x
        sta CHSET+$500,x
        sta CHSET+$600,x
        sta CHSET+$700,x
        inx
        bne .cl
        lda #0
        sta GG
.glyph: lda GG              ; STRP -> 7-byte source glyph
        asl
        asl
        asl
        sec
        sbc GG              ; *7
        clc
        adc #<GLYPHS
        sta STRP
        lda #>GLYPHS
        adc #0
        sta STRP+1
        lda #0
        sta VV
.var:   ldx VV              ; PTR -> char data of this variant
        lda VBASE,x
        ldy GG
        clc
        adc GBOFF,y
        sta T1
        lda #0              ; PTR = CHSET + code*8
        asl T1
        rol
        asl T1
        rol
        asl T1
        rol
        clc
        adc #>CHSET
        sta PTR+1
        lda T1
        sta PTR
        lda #0
        sta KK
.row:   ldy KK
        lda (STRP),y
        sta HIB
        lda #0
        sta LOB
        ldx VV              ; shift right by the x phase
        beq .sh0
.sh:    lsr HIB
        ror LOB
        dex
        bne .sh
.sh0:   lda VV              ; pixel row = y phase + k (4px down when odd)
        and #1
        beq +
        lda #4
+       clc
        adc KK
        tax
        and #7
        sta T1              ; row within the char
        txa
        and #8              ; rows 8-10 land in the second char row,
        beq +
        ldx VV              ; which is VNCOL chars further on
        lda VNCOL,x
        asl
        asl
        asl
+       clc
        adc T1
        tay
        lda HIB
        sta (PTR),y
        ldx VV
        lda VNCOL,x
        cmp #2
        bne .one
        tya                 ; spill into the char to the right
        clc
        adc #8
        tay
        lda LOB
        sta (PTR),y
.one:   inc KK
        lda KK
        cmp #7
        bcc .row
        inc VV
        lda VV
        cmp #8
        bcs +
        jmp .var
+       inc GG
        lda GG
        cmp #4
        bcs +
        jmp .glyph
+       ldx #0              ; 26 title-board chars = 208 bytes (TITLEG) -
.tg:    lda TITLEG,x        ; too many for a bpl countdown, so count up
        sta CHSET+CH_SOLID*8,x
        inx
        cpx #208
        bne .tg
        rts

;==========================================================================
; BIGFONTINIT - build the 2x2 title font at chars BIGCHAR..BIGCHAR+31
;
; the eight letters of "CHINESE CHECKERS" are hand-drawn 7x7 glyphs
; (BIGGLY); each pixel is doubled both ways via DBLTAB, giving a 14x14
; letter in a 2x2 char block: top-left, top-right, bottom-left,
; bottom-right at BIGCHAR + letter*4.  runs after CHARSETINIT (which
; blanks chars 64-255); the block sits in the gap between the normal
; glyph variants (64-105) and the reverse ones (192-233).
;==========================================================================
!zone bigfontinit
BIGFONTINIT:
        lda #<(CHSET + BIGCHAR*8)
        sta PTR
        lda #>(CHSET + BIGCHAR*8)
        sta PTR+1
        lda #0
        sta GG
.glyph: lda GG              ; STRP -> 8-byte source glyph
        asl
        asl
        asl
        clc
        adc #<BIGGLY
        sta STRP
        lda #>BIGGLY
        adc #0
        sta STRP+1
        lda #0
        sta KK
.row:   ldy KK
        lda (STRP),y
        pha
        lsr
        lsr
        lsr
        lsr
        tax
        lda DBLTAB,x
        sta HIB             ; left half, pixels doubled
        pla
        and #$0F
        tax
        lda DBLTAB,x
        sta LOB             ; right half
        lda KK              ; source row k -> char rows 2k, 2k+1
        and #3
        asl
        sta T1
        lda KK
        and #4
        asl
        asl                 ; rows 4-6 land in the bottom char pair
        clc
        adc T1
        tay
        lda HIB
        sta (PTR),y
        iny
        sta (PTR),y
        tya
        clc
        adc #7              ; right-hand char is 8 bytes on
        tay
        lda LOB
        sta (PTR),y
        iny
        sta (PTR),y
        inc KK
        lda KK
        cmp #8
        bcc .row
        lda PTR             ; next letter: 4 chars = 32 bytes on
        clc
        adc #32
        sta PTR
        bcc +
        inc PTR+1
+       inc GG
        lda GG
        cmp #8
        bcc .glyph
        rts

;==========================================================================
; data
;==========================================================================
!zone data

; board geometry: holes per row and first column of each row
ROWLEN:   !byte 1,2,3,4,13,12,11,10,9,10,11,12,13,4,3,2,1
ROWSTART: !byte 12,11,10,9,0,1,2,3,4,3,2,1,0,9,10,11,12

; title hexagon: screen col / width of the solid wood span per board row.
; sloped rows (0-3, 13-16) also get 3 bevel chars just outside each end,
; so the diagonal edges run at the star's own 3-cells-per-row pitch.
HEXL:     !byte 18,15,12,9,6,6,6,6,6,6,6,6,6,9,12,15,18
HEXW:     !byte 3,9,15,21,27,27,27,27,27,27,27,27,27,21,15,9,3

; player colors: red yellow green cyan purple orange
PCOLORS:  !byte $02,$07,$05,$03,$04,$08

; the logo's color cycle: the peg colors, except orange - the title runs
; multicolor and color ram 8-15 would turn a text cell to mush, so the
; sixth slot goes blue
TPCOLS:   !byte $02,$07,$05,$03,$04,$06

; corner -> player assignment per player count (rows: 2,3,4,5,6 players)
ASSIGN:   !byte 0,3,0,0,0,0
          !byte 0,2,4,0,0,0
          !byte 0,1,3,4,0,0
          !byte 0,1,2,3,4,0
          !byte 0,1,2,3,4,5

; the six corner triangles, 10 (row,col) pairs each
; 0=top, 1=upper right, 2=lower right, 3=bottom, 4=lower left, 5=upper left
CORNERS:
; corner 0 - top
!byte  0,12, 1,11, 1,13, 2,10, 2,12, 2,14, 3, 9, 3,11, 3,13, 3,15
; corner 1 - upper right
!byte  4,18, 4,20, 4,22, 4,24, 5,19, 5,21, 5,23, 6,20, 6,22, 7,21
; corner 2 - lower right
!byte 12,18,12,20,12,22,12,24,11,19,11,21,11,23,10,20,10,22, 9,21
; corner 3 - bottom
!byte 16,12,15,11,15,13,14,10,14,12,14,14,13, 9,13,11,13,13,13,15
; corner 4 - lower left
!byte 12, 0,12, 2,12, 4,12, 6,11, 1,11, 3,11, 5,10, 2,10, 4, 9, 3
; corner 5 - upper left
!byte  4, 0, 4, 2, 4, 4, 4, 6, 5, 1, 5, 3, 5, 5, 6, 2, 6, 4, 7, 3

; attract mode: player counts worth watching, and each corner's tip
; (the far point of the triangle) for the greedy distance score
DEMONP: !byte 2,3,4,6
TIPR:   !byte  0, 4,12,16,12, 4
TIPC:   !byte 12,24,24,12, 0, 0

; row base pointers for the padded board / reach arrays (22 rows)
BROWLO: !for i, 0, 21 { !byte <(BOARD + i*32) }
BROWHI: !for i, 0, 21 { !byte >(BOARD + i*32) }
RROWLO: !for i, 0, 21 { !byte <(REACH + i*32) }
RROWHI: !for i, 0, 21 { !byte >(REACH + i*32) }

; screen row addresses
SCRLO:  !for i, 0, 24 { !byte <(SCREEN + i*40) }
SCRHI:  !for i, 0, 24 { !byte >(SCREEN + i*40) }

; custom charset source glyphs (7px wide, bits 7-1) - see CHARSETINIT
GLYPHS:
BALLG:  !byte $38,$7C,$FE,$FE,$FE,$7C,$38   ; peg
RINGG:  !byte $38,$44,$82,$82,$82,$44,$38   ; empty hole
RBALLG: !byte $C6,$82,$00,$00,$00,$82,$C6   ; peg  eor solid square
RRINGG: !byte $C6,$BA,$7C,$7C,$7C,$BA,$C6   ; hole eor solid square
GBOFF:  !byte 0,21,128,149                  ; char offset of each glyph set

; glyph variant layout, indexed by x phase
VBASE:  !byte 64,65,67,69,73,75,79,81       ; first char code
VNCOL:  !byte 1,1,2,2,2,2,2,2               ; chars wide
VNROW:  !byte 1,2,1,2,1,2,1,2               ; chars tall

; title font: the letters of "chinese checkers", 7x7 bold, bit 0 unused
BIGSRC: !byte 3,8,9,14,5,19,11,18           ; screen codes c h i n e s k r
BIGGLY: !byte $7C,$FE,$C0,$C0,$C0,$FE,$7C,$00   ; c
        !byte $C6,$C6,$C6,$FE,$FE,$C6,$C6,$00   ; h
        !byte $FE,$FE,$38,$38,$38,$FE,$FE,$00   ; i
        !byte $C6,$E6,$F6,$DE,$CE,$C6,$C6,$00   ; n
        !byte $FE,$FE,$C0,$F8,$C0,$FE,$FE,$00   ; e
        !byte $7E,$C0,$C0,$7C,$06,$06,$FC,$00   ; s
        !byte $C6,$CC,$D8,$F0,$D8,$CC,$C6,$00   ; k
        !byte $FC,$C6,$C6,$FC,$D8,$CC,$C6,$00   ; r

; nibble -> byte pixel doubler (%1010 -> %11001100)
DBLTAB: !for i, 0, 15 { !byte (i&8)*24 + (i&4)*12 + (i&2)*6 + (i&1)*3 }

; title board chars 138-163, all multicolor (bit pairs: 00 background,
; 01 brown wood, 10 orange, 11 color ram).  five wood shades run the
; board top-lit like a photograph - solid orange sun up top, blending
; through brown (with sparse orange grain flecks) down into near-black
; shade; orange -> brown -> black is a luminance ramp, so the checker
; blends read smooth.  a drilled hole is punched into each shade (dark
; pit, orange glint on the far rim).  then the marbles - round, a warm
; highlight, a contact shadow - and the hexagon bevels: top-left trio,
; top-right trio (lit fill), bottom-left trio, bottom-right trio (shade
; fill), each left-to-right, diagonals dropping 3px per scanline.
TITLEG: !byte $AA,$AA,$AA,$AA,$AA,$AA,$AA,$AA   ; wood: sunlit top (orange)
        !byte $99,$66,$99,$66,$99,$66,$99,$66   ; wood: orange/brown blend
        !byte $55,$55,$55,$55,$55,$55,$55,$55   ; wood: satin brown
        !byte $44,$11,$44,$11,$44,$11,$44,$11   ; wood: brown/black blend
        !byte $40,$01,$04,$10,$40,$01,$04,$10   ; wood: deep shade
        !byte $AA,$AA,$82,$82,$82,$AA,$AA,$AA   ; holes in the above
        !byte $99,$66,$81,$42,$81,$6A,$99,$66
        !byte $55,$55,$41,$41,$41,$69,$55,$55
        !byte $44,$11,$40,$01,$40,$29,$44,$11
        !byte $40,$01,$00,$00,$40,$29,$04,$10
        !byte $7D,$EF,$EF,$FF,$FF,$FF,$7D,$41   ; marble: body=color ram
        !byte $69,$BA,$BA,$AA,$AA,$AA,$69,$41   ; orange marble, white glint
        !byte $BD,$EF,$EF,$FF,$FF,$FF,$BD,$42   ; marble on the sunlit tip
        !byte $7C,$EF,$EF,$FF,$FF,$FF,$7C,$01   ; marble on the shaded tip
        !byte $00,$00,$00,$00,$00,$00,$02,$2A   ; top-left bevel (lit)
        !byte $00,$00,$00,$02,$0A,$AA,$AA,$AA
        !byte $00,$0A,$2A,$AA,$AA,$AA,$AA,$AA
        !byte $00,$A0,$A8,$AA,$AA,$AA,$AA,$AA   ; top-right bevel
        !byte $00,$00,$00,$80,$A0,$AA,$AA,$AA
        !byte $00,$00,$00,$00,$00,$00,$80,$A8
        !byte $44,$11,$00,$00,$00,$00,$00,$00   ; bottom-left bevel (shade)
        !byte $44,$11,$44,$11,$04,$01,$00,$00
        !byte $44,$11,$44,$11,$44,$11,$04,$01
        !byte $44,$11,$44,$11,$44,$11,$44,$10   ; bottom-right bevel
        !byte $44,$11,$44,$11,$40,$00,$00,$00
        !byte $44,$10,$40,$00,$00,$00,$00,$00

; which wood shade each star row wears: sunlit at the top, shade only
; brushing the bottom edge, dither blends between
ROWWCH: !byte CH_SOLID,CH_SOLID
        !byte CH_SOLID+1,CH_SOLID+1,CH_SOLID+1
        !byte CH_SOLID+2,CH_SOLID+2,CH_SOLID+2,CH_SOLID+2
        !byte CH_SOLID+2,CH_SOLID+2,CH_SOLID+2,CH_SOLID+2
        !byte CH_SOLID+3,CH_SOLID+3,CH_SOLID+3
        !byte CH_SOLID+4

; marble char per corner: the top tip (0) sits in the sun, the bottom
; tip (3) in the shade, the rest on plain brown
BCHTAB: !byte CH_TBALL+2,CH_TBALL,CH_TBALL
        !byte CH_TBALL+3,CH_TBALL,CH_TBALL

; hole (r,c) -> screen char col / x phase / char row
BXCOL:  !for i, 0, 24 { !byte (BOARDX + 7*i) >> 3 }
BXPH:   !for i, 0, 24 { !byte (BOARDX + 7*i) & 7 }
BYROW:  !for i, 0, 16 { !byte (12*i) >> 3 }

; strings (screen codes)
STR_TITLE:  !scr "chinese checkers",0
STR_CRED:   !scr "(c) 2026 vattenmelon",0
STR_ASK:    !scr "how many players? (2-6)",0
STR_ASK3:   !scr "how many humans? (1- )",0
STR_ASK2:   !scr "move timer? 0=off 1=10s 3=30s 6=60s",0
STR_THINK:  !scr "computer thinks",0
STR_TIMEUP: !scr "time up!",0
STR_HLP1:   !scr "stick/wasd : move cursor",0
STR_HLP2:   !scr "fire/space : select + move",0
STR_HLP3:   !scr "q          : cancel pick",0
STR_GOAL:   !scr "first to fill the far corner wins",0
STR_PLAYER: !scr "player",0
STR_SELECT: !scr "select a piece",0
STR_DEST:   !scr "move where?",0
STR_ILLEGAL:!scr "illegal move!",0
STR_WIN:    !scr "player   wins!",0
STR_WIN2:   !scr "space=new game",0
STR_F1A:    !scr "f1: rules",0
STR_F3A:    !scr "f3: hints",0
STR_QA:     !scr "q : cancel",0
STR_MF1:    !scr "in game: f1 rules, f3 move hints",0
STR_HINTON: !scr "move hints: on",0
STR_HINTOFF:!scr "move hints: off",0

; title screen
BT_LINE1:   !scr "chinese",0
BT_LINE2:   !scr "checkers",0
STR_TCODE:  !scr "code by claude",0
STR_PRESS:  !scr "press space or fire",0

; attract mode
STR_DEMO:   !scr "** demo mode **",0
STR_DEMO2:  !scr "any key to play",0

; rules screen text
STR_R01:    !scr "chinese checkers : rules",0
STR_R02:    !scr "each player has 10 pegs in a corner.",0
STR_R03:    !scr "goal: move all ten pegs into the",0
STR_R04:    !scr "opposite corner. first to fill it wins.",0
STR_R05:    !scr "on your turn move one peg, either:",0
STR_R06:    !scr "- one step to an adjacent empty hole",0
STR_R07:    !scr "- or a chain of jumps: each jump",0
STR_R08:    !scr "crosses one adjacent peg (any color)",0
STR_R09:    !scr "into the empty hole just beyond,",0
STR_R10:    !scr "and may keep jumping",0
STR_R11:    !scr "steps and jumps cannot be mixed,",0
STR_R12:    !scr "and nothing is ever captured.",0
STR_R13:    !scr "white rings show your legal moves.",0
STR_R14:    !scr "press any key to return",0
STR_R15:    !scr "f3 toggles these hints on and off.",0

;==========================================================================
; variables
;==========================================================================
NPLAYERS:  !byte 0
NHUMANS:   !byte 0          ; players 0..NHUMANS-1 hold sticks; the
                            ; rest are the machine's (AITURN/DEMOAI)
CURPLAYER: !byte 0
PVAL:      !byte 0          ; current player's board value (1-6)
CURSR:     !byte 0
CURSC:     !byte 0
SELR:      !byte 0
SELC:      !byte 0
SELFLAG:   !byte 0
BLINKPH:   !byte 0
TMPR:      !byte 0
TMPC:      !byte 0
TMPROW:    !byte 0
TMPCOL:    !byte 0
CNT:       !byte 0
CNT2:      !byte 0
CR:        !byte 0
CC:        !byte 0
DIRI:      !byte 0
QHEAD:     !byte 0
QTAIL:     !byte 0
T1:        !byte 0
T3:        !byte 0
PLIDX:     !byte 0
ASNBASE:   !byte 0
CIDX:      !byte 0
CHARV:     !byte 0
COLV:      !byte 0
DROW:      !byte 0          ; DRAWCELL: top char row of the glyph
DCOL:      !byte 0          ; DRAWCELL: left char col
DNR:       !byte 0          ; DRAWCELL: chars tall
DNC:       !byte 0          ; DRAWCELL: chars wide
DCODE:     !byte 0
DI:        !byte 0
DJ:        !byte 0
GG:        !byte 0          ; CHARSETINIT loop counters / shift regs
VV:        !byte 0
KK:        !byte 0
HIB:       !byte 0
LOB:       !byte 0
JIX:       !byte 0
DELTA:     !byte 0
JCUR:      !byte 0
JNEW:      !byte 0
JOYPREV:   !byte 0
JBITS:     !byte 0
JDLY:      !byte 0
JTIME:     !byte 0
CYCPH:     !byte 0          ; title logo color cycle phase
TLASTJ:    !byte 0          ; title rainbow tick latch
TBPH:      !byte 0          ; title prompt blink phase
MLASTJ:    !byte 0          ; title music jiffy latch
MPOS:      !byte 0          ; melody track position
MDUR:      !byte 0          ; melody jiffies left on this note
BPOS:      !byte 0          ; bass track position
BDUR:      !byte 0          ; bass jiffies left on this note
HINTFLAG:  !byte 1
TIMERSEC:  !byte 0          ; seconds per move, 0 = no timer
TCOUNT:    !byte 0          ; seconds left this turn
TJLAST:    !byte 0          ; jiffy latch for the 1s tick
DSECS:     !byte 0          ; title: idle seconds left before the demo
DJLAST:    !byte 0          ; title: jiffy latch for that countdown
DTURNS:    !byte 0          ; demo: turns left before giving up
RNDS:      !byte 0          ; lfsr state
BSCORE:    !byte 0          ; demo brain: best score so far / its move
BSR:       !byte 0
BSC:       !byte 0
BDR:       !byte 0
BDC:       !byte 0
ASCORE:    !byte 0          ; score of the move being weighed
SDIST:     !byte 0          ; distance of the piece standing still
GOALF:     !byte 0          ; FINDDEEP: 1 = a goal hole exists
GOALR:     !byte 0          ; FINDDEEP: the deepest open hole
GOALC:     !byte 0
GOALD:     !byte 0          ; its TIPDIST (the freeze threshold)
AR:        !byte 0          ; piece scan cursor
AC:        !byte 0
ACNT:      !byte 0
XR:        !byte 0          ; destination scan cursor
XC:        !byte 0
XCNT:      !byte 0
T2:        !byte 0
HOMEC:     !byte 0,0,0,0,0,0
TARGETC:   !byte 0,0,0,0,0,0
