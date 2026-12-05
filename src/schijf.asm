// src/schijf.asm — een levelbeeld van de schijf laden met de KERNAL
//
// Het spel draait zonder KERNAL ($01 = $35) en met een eigen raster-IRQ. Voor het laden gaat de IRQ uit
// (de KERNAL-ROM zou anders zijn eigen vector op $fffe gebruiken) en de KERNAL even aan. BASIC blijft uit,
// dus KUNST op $a000 blijft gewoon RAM. Daarna alles weer zoals het was.
//
// Het beeld blijft aan: het vorige beeld blijft staan en onderin staat "LOADING LEVEL n". Zonder
// IRQ kan er geen splitsing bitmap/tekst zijn (de KERNAL houdt interrupts tijdens elke byte tegen), dus
// het hele scherm is even bitmap en de melding staat als letters in bitmaprij 23 (de tekstregels van de
// HUD gaan zolang opzij). Sprites gaan uit: geen extra DMA tijdens het seriële laden.

.const SETMSG = $ff90
.const SETLFS = $ffba
.const SETNAM = $ffbd
.const LOAD   = $ffd5

// A = level 1..8: bestand "L1".."L8" naar LAADBUF (het adres staat in het bestand). C = 1: mislukt.
laad_schijf: {
        clc
        adc #$30                           // PETSCII '1'..'8'
        sta naam + 1
        sta meldcijfer                     // het cijfer in "LEVEL n"
        jsr muziek_stop
        jsr geluid_init
        sei
        lda #0
        sta $d01a                          // raster-IRQ uit
        sta $d015                          // sprites uit
        lda #$ff
        sta $d019
        lda #$3b                           // het hele scherm multicolor-bitmap: geen splitsing nodig
        sta $d011
        lda #$18
        sta $d016
        lda #D018_BITMAP
        sta $d018
        jsr melding_aan
        lda #$36                           // KERNAL + I/O aan, BASIC uit
        sta $01
        lda #0
        jsr SETMSG                         // geen meldingen op het (oude) tekstscherm
        lda #1
        ldx $ba                            // het apparaat waarvan het spel kwam
        cpx #8
        bcs apparaat
        ldx #8
apparaat:
        ldy #1                             // laden naar het adres in het bestand
        jsr SETLFS
        lda #2
        ldx #<naam
        ldy #>naam
        jsr SETNAM
        lda #0
        jsr LOAD
        lda #0
        rol                                // C -> bit 0
        sta laadfout
        sei
        lda #$35
        sta $01
        jsr melding_uit
        lda #$7f                           // CIA-interrupts weer uit en bevestigen
        sta $dc0d
        lda $dc0d
        lda #0
        sta irqfase
        lda #SPLITRIJ
        sta $d012
        lda #1
        sta $d01a
        lda #$ff
        sta $d019
        cli
        lda laadfout
        lsr                                // bit 0 -> C
        rts
naam:   .byte $4c, $31                     // "L1" in PETSCII
}

// ---- de melding tijdens het laden --------------------------------------------------------------
.const MELDRIJ = 23
.const MELDKOL = [40 - [meldeind - meldtekst - 1]] / 2
.const MELDKLEUR = $77                     // geel op beide schermnibbles (bitparen 01 en 10)

// HUD-regels bewaren, kleuren voor rij 23-24 zetten, letters van de tekenset in de bitmap
melding_aan: {
        jsr onder_wis                      // rij 23-24 van de bitmap is anders oud geheugen (strepen)
        ldx #79
bewaar: lda SCHERM + 920, x
        sta hudbewaar, x
        lda #MELDKLEUR
        sta SCHERM + 920, x
        dex
        bpl bewaar
        lda #<[BITMAP + MELDRIJ * 320 + MELDKOL * 8]
        sta zp_dst
        lda #>[BITMAP + MELDRIJ * 320 + MELDKOL * 8]
        sta zp_dst + 1
        ldx #0
letter: lda meldtekst, x
        beq klaar
        sta zp_src                         // tekenadres = TEKENS + code * 8
        lda #0
        sta zp_src + 1
        asl zp_src
        rol zp_src + 1
        asl zp_src
        rol zp_src + 1
        asl zp_src
        rol zp_src + 1
        lda zp_src + 1
        clc
        adc #>TEKENS
        sta zp_src + 1
        ldy #7
regel:  lda (zp_src), y
        sta (zp_dst), y
        dey
        bpl regel
        lda zp_dst
        clc
        adc #8
        sta zp_dst
        bcc volgende
        inc zp_dst + 1
volgende:
        inx
        bne letter
klaar:  rts
}

// bitmaprij 23 weer leeg, de HUD-regels terug (de IRQ zet zo meteen rij 23-24 weer in tekstmodus)
melding_uit: {
        jsr onder_wis
        ldx #79
terug:  lda hudbewaar, x
        sta SCHERM + 920, x
        dex
        bpl terug
        rts
}

// bitmaprij 23 en 24 ($fcc0-$ff3f, 640 bytes) leeg
onder_wis: {
        lda #0
        ldx #159
wis:    sta BITMAP + 23 * 320, x
        sta BITMAP + 23 * 320 + 160, x
        sta BITMAP + 24 * 320, x
        sta BITMAP + 24 * 320 + 160, x
        dex
        cpx #$ff
        bne wis
        rts
}

meldtekst: .text "LOADING LEVEL "
meldcijfer: .text "1"
meldeind:  .byte 0
hudbewaar: .fill 80, 0
