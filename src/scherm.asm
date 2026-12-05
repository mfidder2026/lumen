// src/scherm.asm — beelden uitpakken en tonen, de HUD-regels, punten

// ---- LZ-decoder (formaat: tools/maakkunst.py, functie lz) ------------------------------
// token t: 0 = einde; 1..127 = zoveel letterlijke bytes; 128..255 = (t-128)+3 bytes kopiëren van
// 'afstand' terug (2 bytes, laag eerst). zp_src = bron, zp_dst = doel.
lz_uitpak: {
lus:    ldy #0
        lda (zp_src), y
        bne door
        rts
door:   inc zp_src
        bne geenover
        inc zp_src + 1
geenover:
        cmp #$80
        bcs kopie
        sta tmp                            // letterlijk
        tax
lit:    lda (zp_src), y
        sta (zp_dst), y
        iny
        dex
        bne lit
        lda tmp
        clc
        adc zp_src
        sta zp_src
        bcc srcok
        inc zp_src + 1
srcok:  jmp dst_door
kopie:  and #$7f
        clc
        adc #3
        sta tmp
        lda (zp_src), y                    // afstand
        sta zp_t
        iny
        lda (zp_src), y
        sta zp_t + 1
        lda zp_src
        clc
        adc #2
        sta zp_src
        bcc srcok2
        inc zp_src + 1
srcok2: lda zp_dst
        sec
        sbc zp_t
        sta zp_mp
        lda zp_dst + 1
        sbc zp_t + 1
        sta zp_mp + 1
        ldy #0
        ldx tmp
kop:    lda (zp_mp), y
        sta (zp_dst), y
        iny
        dex
        bne kop
dst_door:
        lda tmp
        clc
        adc zp_dst
        sta zp_dst
        bcc lus
        inc zp_dst + 1
        jmp lus
}

// A = beeldnummer: 0 = titel (in het programma), 1..8 = level (bestand L1..L8 van de schijf; lukt dat niet,
// dan het titelbeeld). Drie LZ-stromen achter elkaar: bitmap -> KUNST, kleuren -> SCHERM rij 0-22,
// kleur-RAM -> KLEURKOPIE (kleur_init zet die in het kleur-RAM).
laad_beeld: {
        cmp #0
        beq titelbeeld
        jsr laad_schijf
        lda #<LAADBUF
        ldx #>LAADBUF
        bcc uitpak
titelbeeld:
        lda #<titeldata
        ldx #>titeldata
uitpak: sta zp_src
        stx zp_src + 1
        lda #<KUNST
        ldx #>KUNST
        jsr stroom
        lda #<SCHERM
        ldx #>SCHERM
        jsr stroom
        lda #<KLEURKOPIE
        ldx #>KLEURKOPIE
stroom: sta zp_dst
        stx zp_dst + 1
        jsr lz_uitpak
        inc zp_src                         // voorbij het eindteken: de volgende stroom
        bne klaar
        inc zp_src + 1
klaar:  rts
}

// bitmap $e000-$ff3f leeg (de vectoren op $fffa blijven staan)
bitmap_wis: {
        lda #0
        ldx #0
lus:
        .for (var p = 0; p < 31; p++) {
        sta BITMAP + p * $100, x
        }
        inx
        bne lus
        ldx #$3f
rest:   sta BITMAP + $1f00, x
        dex
        bpl rest
        rts
}

// kleur-RAM: rij 0-22 uit het beeld (KLEURKOPIE), rij 23-24 zwart (de HUD-letters zijn omgekeerd:
// de letter zelf krijgt de achtergrondkleur uit het kleurverloop van de IRQ)
kleur_init: {
        ldx #0
lus:    lda KLEURKOPIE, x
        sta KLEURRAM, x
        lda KLEURKOPIE + $100, x
        sta KLEURRAM + $100, x
        lda KLEURKOPIE + $200, x
        sta KLEURRAM + $200, x
        inx
        bne lus
rest:   lda KLEURKOPIE + $300, x
        sta KLEURRAM + $300, x
        inx
        cpx #920 - $300
        bne rest
        ldx #39
        lda #ZWART
hud:    sta KLEURRAM + 920, x
        sta KLEURRAM + 960, x
        dex
        bpl hud
        rts
}

// het hele beeld in één keer (titel)
onthul_alles: {
        lda #<KUNST
        sta zp_ap
        lda #>KUNST
        sta zp_ap + 1
        lda #<BITMAP
        sta zp_bp
        lda #>BITMAP
        sta zp_bp + 1
        ldx #29                            // 29 pagina's dekt 23 x 320 = 7360 bytes
        ldy #0
lus:    lda (zp_ap), y
        sta (zp_bp), y
        iny
        bne lus
        inc zp_ap + 1
        inc zp_bp + 1
        dex
        bne lus
        rts
}

// level gehaald: het beeld van boven naar onder, één tekenrij per beeld
onthul_wipe: {
        lda #0
        sta tmp3
rij:    jsr wacht_beeld
        ldx tmp3
        lda brijlo, x
        sta zp_bp
        sta zp_ap
        lda brijhi, x
        sta zp_bp + 1
        sec
        sbc #>[BITMAP - KUNST]
        sta zp_ap + 1
        ldy #0
een:    lda (zp_ap), y
        sta (zp_bp), y
        iny
        bne een
        inc zp_ap + 1
        inc zp_bp + 1
        ldy #63
twee:   lda (zp_ap), y
        sta (zp_bp), y
        dey
        bpl twee
        inc tmp3
        lda tmp3
        cmp #23
        bne rij
        rts
}
brijlo: .fill 23, <[BITMAP + i * 320]
brijhi: .fill 23, >[BITMAP + i * 320]

// ---- HUD --------------------------------------------------------------------------------
.const HUD = SCHERM + 920

hud_teken: {
        ldx #79
lus:    lda hudsjabloon, x
        sta HUD, x
        dex
        bpl lus
        jmp hud_getallen
}

hud_getallen: {
        lda #<HUD
        sta zp_dst
        lda #>HUD
        sta zp_dst + 1
        ldy #7
        lda score + 2
        jsr bcd_uit
        lda score + 1
        jsr bcd_uit
        lda score
        jsr bcd_uit
        ldy #20
        lda hi + 2
        jsr bcd_uit
        lda hi + 1
        jsr bcd_uit
        lda hi
        jsr bcd_uit
        ldy #36
        lda levelbcd
        jsr bcd_uit
        ldy #40 + 7
        lda levens
        ora #$30
        sta (zp_dst), y
        ldy #40 + 18
        lda pct
        ldx #$20                           // honderdtal: spatie of 1
        cmp #100
        bcc onder100
        sbc #100
        ldx #$31
onder100:
        pha
        txa
        sta (zp_dst), y
        iny
        pla
        ldx #$30
tien:   cmp #10
        bcc een
        sbc #10
        inx
        jmp tien
een:    pha
        txa
        sta (zp_dst), y
        iny
        pla
        ora #$30
        sta (zp_dst), y
        rts
}

// A = BCD-byte -> twee cijfers op (zp_dst),y; y += 2
bcd_uit: {
        pha
        lsr
        lsr
        lsr
        lsr
        ora #$30
        sta (zp_dst), y
        iny
        pla
        and #$0f
        ora #$30
        sta (zp_dst), y
        iny
        rts
}

// X = bericht: vervangt de tweede HUD-regel tot hud_teken
hud_bericht: {
        lda berichtlo, x
        sta zp_src
        lda berichthi, x
        sta zp_src + 1
        ldy #39
lus:    lda (zp_src), y
        sta HUD + 40, y
        dey
        bpl lus
        rts
}

titel_hud: {
        ldx #39
lus:    lda titelrij, x
        sta HUD, x
        dex
        bpl lus
        lda #<HUD
        sta zp_dst
        lda #>HUD
        sta zp_dst + 1
        ldy #30
        lda hi + 2
        jsr bcd_uit
        lda hi + 1
        jsr bcd_uit
        lda hi
        jsr bcd_uit
        ldx tekstnr
        lda tekstlo, x
        sta zp_src
        lda teksthi, x
        sta zp_src + 1
        ldy #39
tekst:  lda (zp_src), y
        sta HUD + 40, y
        dey
        bpl tekst
        rts
}

// score += 1000
score_1000: {
        sed
        clc
        lda score + 1
        adc #$10
        sta score + 1
        lda score + 2
        adc #0
        sta score + 2
        cld
        rts
}
