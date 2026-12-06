// src/speler.asm — invoer, de speler op de rand, snijden en de lont

// ---- invoer: joystick poort 2 ($dc00) + toetsen W A S D, cursortoetsen, SPATIE, P, RUN/STOP ---------
// Matrix (CIA1): kolom kiezen via $dc00 (actief laag), rij lezen op $dc01 (actief laag).
// De C64 heeft twee cursortoetsen; omhoog en links zijn die met SHIFT erbij. Een emulator doet dat
// ook zo met de pijltjestoetsen van de pc (SHIFT + CRSR omlaag = omhoog).
lees_invoer: {
        lda inv
        sta vorig
        lda toets
        sta vorigtoets
        lda #$ff
        sta $dc00
        lda $dc00
        eor #$ff
        and #$1f
        sta inv
        lda #0
        sta toets
        lda #%11111101                     // kolom 1: W (rij 1), A (rij 2), S (rij 5)
        sta $dc00
        lda $dc01
        eor #$ff
        sta tmp
        and #%00000010
        beq geenw
        lda inv
        ora #1
        sta inv
geenw:  lda tmp
        and #%00000100
        beq geena
        lda inv
        ora #4
        sta inv
geena:  lda tmp
        and #%00100000
        beq geens
        lda inv
        ora #2
        sta inv
geens:  lda #%11111011                     // kolom 2: D (rij 2)
        sta $dc00
        lda $dc01
        and #%00000100
        bne geend
        lda inv
        ora #8
        sta inv
geend:  lda #%01111111                     // kolom 7: SPATIE (rij 4), RUN/STOP (rij 7)
        sta $dc00
        lda $dc01
        eor #$ff
        sta tmp
        and #%00010000
        beq geenspatie
        lda inv
        ora #$10
        sta inv
geenspatie:
        lda tmp
        and #%10000000
        beq geenstop
        lda toets
        ora #2
        sta toets
geenstop:
        lda #%11011111                     // kolom 5: P (rij 1)
        sta $dc00
        lda $dc01
        and #%00000010
        bne geenp
        lda toets
        ora #1
        sta toets
geenp:  lda #%11111110                     // kolom 0: CRSR omlaag/omhoog (rij 7), CRSR rechts/links (rij 2)
        sta $dc00
        lda $dc01
        eor #$ff
        and #%10000100
        beq geencrsr
        sta tmp
        ldx #%00001010                     // zonder SHIFT: omlaag (2) en rechts (8)
        lda #%11111101                     // kolom 1: linker SHIFT (rij 7)
        sta $dc00
        lda $dc01
        bpl shift
        lda #%10111111                     // kolom 6: rechter SHIFT (rij 4)
        sta $dc00
        lda $dc01
        and #%00010000
        bne geenshift
shift:  ldx #%00000101                     // met SHIFT: omhoog (1) en links (4)
geenshift:
        stx tmp2
        lda tmp
        bpl geenverticaal
        lda tmp2
        and #%00000011
        ora inv
        sta inv
geenverticaal:
        lda tmp
        and #%00000100
        beq geencrsr
        lda tmp2
        and #%00001100
        ora inv
        sta inv
geencrsr:
        lda #$ff
        sta $dc00
        lda testinv                        // testbesturing van buitenaf (monitor)
        beq echt
        and #$1f
        sta inv
echt:   lda vorig
        eor #$ff
        and inv
        sta druk
        lda vorigtoets
        eor #$ff
        and toets
        sta druktoets
        rts
}

// ---- speler --------------------------------------------------------------------------
speler_init: {
        lda #KW / 2
        sta px
        lda #KH - 1
        sta py
        lda #0
        sta tekent
        sta slen
        sta stiltel
        sta lontaan
        sta dood
        sta richting
        lda #1
        sta sptel
        rts
}

// elke SPELERTEMPO beelden één cel; eerst de richting waarin we al gingen, dan de andere ingedrukte
speler_stap: {
        dec sptel
        beq doe
        rts
doe:    lda #SPELERTEMPO
        sta sptel
        lda inv
        and #$0f
        beq stil
        sta tmp2
        ldx richting
        lda richtbit, x
        and tmp2
        beq anders
        txa
        jsr probeer
        bcs klaar
anders: ldx #1
lus:    stx ri
        lda richtbit, x
        and tmp2
        beq volgende
        cpx richting
        beq volgende
        txa
        jsr probeer
        bcs klaar
volgende:
        ldx ri
        inx
        cpx #5
        bne lus
stil:   lda tekent
        beq klaar
        lda stiltel
        cmp #$ff
        beq klaar
        inc stiltel
klaar:  rts
}

// A = richting 1..4; C = 1 als de speler bewoog
probeer: {
        sta pr
        tax
        lda px
        clc
        adc dxtab, x
        sta nx
        lda py
        clc
        adc dytab, x
        sta ny
        lda nx
        cmp #KW
        bcs buiten
        lda ny
        cmp #KH
        bcc binnen
buiten: clc
        rts
binnen: lda nx
        sta cc
        lda ny
        sta cr
        jsr cel_lees
        sta doelst
        lda tekent
        bne snijdend
        // ---- op de rand
        lda doelst
        cmp #BEZET
        bne naaropen
        jsr is_rand                        // naar een randcel mag altijd
        bne mag
        lda px                             // vast in het licht (na een vulling)? dan overal heen
        sta cc
        lda py
        sta cr
        jsr is_rand
        bne nee
mag:    jsr verplaats
        sec
        rts
naaropen:
        lda inv                            // het donker in alleen met vuur
        and #$10
        beq nee
        lda #1
        sta tekent
        lda px
        sta startx
        lda py
        sta starty
        lda #0
        sta slen
        sta stiltel
        sta lontaan
        jsr spoor_erbij
        jsr verplaats
        sec
        rts
snijdend:
        lda doelst
        beq verleng
        cmp #SPOOR
        beq nee                            // eigen lijn: geen doorgang
        jsr verplaats                      // terug op het licht: sluiten
        lda #0
        sta tekent
        sta lontaan
        sta stiltel
        jsr sluit_spoor
        sec
        rts
verleng:
        lda slen
        cmp #MAXSPOOR
        bcs nee
        jsr spoor_erbij
        jsr verplaats
        lda #0
        sta stiltel
        sta lontaan
        sec
        rts
nee:    clc
        rts
}

verplaats: {
        lda nx
        sta px
        lda ny
        sta py
        lda pr
        sta richting
        rts
}

// (nx, ny) wordt snijlijn
spoor_erbij: {
        lda nx
        sta cc
        lda ny
        sta cr
        lda #SPOOR
        jsr cel_zet
        jsr toon_spoor
        ldx slen
        lda nx
        sta SPOORX, x
        lda ny
        sta SPOORY, x
        inc slen
        lda #SFX_TIK
        jmp sfx
}

// na een leven verliezen: lijn weg, speler terug naar waar hij begon. Ving de jager je op de rand
// (je sneed niet), dan blijf je staan.
wis_spoor: {
        lda tekent
        bne snijdend
        rts
snijdend:
        ldx #0
lus:    cpx slen
        beq klaar
        stx tmp3
        lda SPOORX, x
        sta cc
        lda SPOORY, x
        sta cr
        lda #OPEN
        jsr cel_zet
        jsr toon_leeg
        ldx tmp3
        inx
        jmp lus
klaar:  lda #0
        sta slen
        lda startx
        sta px
        lda starty
        sta py
        rts
}

// ---- lont: sta je stil tijdens het snijden, dan brandt hij vanaf het begin over je lijn -------
lont_stap: {
        lda tekent
        beq uit
        lda stiltel
        cmp #LONTSTART
        bcc uit
        lda lontaan
        bne brandt
        lda #1
        sta lontaan
        lda #0
        sta lontpos
        sta lonttel
brandt: inc lonttel
        lda lonttel
        and #3
        bne klaar
        lda #SFX_LONT
        jsr sfx
        inc lontpos
        lda lontpos
        cmp slen
        bcc klaar
        lda #1
        sta dood
klaar:  rts
uit:    lda #0
        sta lontaan
        rts
}

richtbit: .byte 0, 1, 2, 4, 8
dxtab:    .byte 0, 0, 0, $ff, 1
dytab:    .byte 0, $ff, 1, 0, 0
