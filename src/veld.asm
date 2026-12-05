// src/veld.asm — het veld: cellen lezen en tekenen, de rand, en claimen met een vloedvulling
//
// Een cel is 4x4 beeldpunten = een halve multicolorbyte breed (twee dikke pixels) en vier bitmaplijnen
// hoog. Kolom c, rij r: bitmapbyte BITMAP + (r/2)*320 + (r&1)*4 + (c/2)*8, nibble hoog als c even is.
// Toestanden: OPEN (donker), BEZET (licht: het beeld), SPOOR (de lijn die je nu snijdt, wit).

// ---- cel lezen/schrijven: cc = kolom, cr = rij --------------------------------
cel_lees: {
        ldx cr
        lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        ldy cc
        lda (zp_p), y
        rts
}

// A = nieuwe toestand
cel_zet: {
        pha
        ldx cr
        lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        ldy cc
        pla
        sta (zp_p), y
        rts
}

// ---- bitmapadres + masker van cel (cc, cr) -------------------------------------
cel_adres: {
        ldx cr
        ldy cc
        lda rijlo, x
        clc
        adc kollo, y
        sta zp_bp
        sta zp_ap
        lda rijhi, x
        adc kolhi, y
        sta zp_bp + 1
        sec
        sbc #>[BITMAP - KUNST]
        sta zp_ap + 1
        tya
        and #1
        tax
        lda maskers, x
        sta zp_mk
        eor #$ff
        sta zp_nmk
        rts
}

// cel toont het beeld
toon_kunst: {
        jsr cel_adres
        ldy #3
lus:    lda (zp_ap), y
        and zp_mk
        sta tmp
        lda (zp_bp), y
        and zp_nmk
        ora tmp
        sta (zp_bp), y
        dey
        bpl lus
        rts
}

// cel wordt snijlijn: code %11; het kleur-RAM van dat vakje wordt even wit
toon_spoor: {
        jsr cel_adres
        ldy #3
lus:    lda (zp_bp), y
        ora zp_mk
        sta (zp_bp), y
        dey
        bpl lus
        jsr kleur_adres
        ldy #0
        lda #WIT
        sta (zp_kl), y
        rts
}

// cel wordt weer donker: code %00, kleur van het beeld terug
toon_leeg: {
        jsr cel_adres
        ldy #3
lus:    lda (zp_bp), y
        and zp_nmk
        sta (zp_bp), y
        dey
        bpl lus
        jmp kleur_terug
}

// kleur-RAM onder cel (cc, cr): zp_kl = het vakje in het kleur-RAM, zp_kk = dezelfde plek in KLEURKOPIE
kleur_adres: {
        lda cr
        lsr
        tax
        lda cc
        lsr
        clc
        adc krijlo, x
        sta zp_kl
        sta zp_kk
        lda krijhi, x
        adc #0
        sta zp_kl + 1
        clc
        adc #>KOPIEOFS                     // laag byte van KOPIEOFS is 0 (kaart.asm bewaakt dat)
        sta zp_kk + 1
        rts
}

kleur_terug: {
        jsr kleur_adres
        ldy #0
        lda (zp_kk), y
        sta (zp_kl), y
        rts
}

// ---- veld opbouwen --------------------------------------------------------------
veld_init: {
        lda #BEZET                         // alles bezet (ook de rijen boven en onder het veld)
        ldx #0
lus:
        .for (var p = 0; p < 15; p++) {
        sta VELDBLOK + p * $100, x
        }
        inx
        bne lus
        ldx #1                             // binnen de rand: open
rij:    lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        lda #OPEN
        ldy #KW - 2
kol:    sta (zp_p), y
        dey
        bne kol
        inx
        cpx #KH - 1
        bne rij
        lda #0
        sta geclaimd
        sta geclaimd + 1
        sta pct
        sta gewonnen
        rts
}

// teken elke bezette cel (bij de start van een level: de rand)
veld_teken: {
        lda #0
        sta cr
rij:    ldx cr
        lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        ldy #0
kol:    lda (zp_p), y
        cmp #BEZET
        bne volgende
        sty cc
        jsr toon_kunst
        ldy cc
volgende:
        iny
        cpy #KW
        bne kol
        inc cr
        lda cr
        cmp #KH
        bne rij
        rts
}

// ---- rand: is (cc, cr) een cel met een open buur (ook schuin)? A <> 0 = ja ------------
is_rand: {
        ldx cr
        lda veldlo, x
        sec
        sbc #KW + 1
        sta zp_u
        lda veldhi, x
        sbc #0
        sta zp_u + 1
        lda zp_u
        clc
        adc cc
        sta zp_u
        bcc geenover
        inc zp_u + 1
geenover:
        ldx #7
lus:    ldy buurofs, x
        lda (zp_u), y
        beq ja
        dex
        bpl lus
        lda #0
        rts
ja:     lda #1
        rts
}
buurofs: .byte 0, 1, 2, KW, KW + 2, 2 * KW, 2 * KW + 1, 2 * KW + 2

// ---- claimen ---------------------------------------------------------------------
// 1. de snijlijn wordt licht; 2. vloedvulling vanuit de kern over open cellen (BEZOCHT);
// 3. elke open cel die de kern niet bereikt wordt licht, BEZOCHT wordt weer OPEN.
sluit_spoor: {
        lda frame
        sta vulstart
        ldx #0
lijn:   cpx slen
        beq lijnklaar
        stx tmp3
        lda SPOORX, x
        sta cc
        lda SPOORY, x
        sta cr
        lda #BEZET
        jsr cel_zet
        jsr toon_kunst
        jsr kleur_terug
        jsr tel_cel
        ldx tmp3
        inx
        jmp lijn
lijnklaar:
        lda #0
        sta slen
        jsr kern_cel
        jsr cel_lees
        bne geenvloed                      // hoort niet: dan alleen de lijn
        lda cc
        clc
        adc zp_p
        sta zp_t
        lda zp_p + 1
        adc #0
        sta zp_t + 1
        jsr vloed
        jsr claim_scan
geenvloed:
        jsr vonken_vangen
        jsr bereken_pct
        lda geclaimd
        cmp #<DOEL
        lda geclaimd + 1
        sbc #>DOEL
        bcc nietklaar
        lda #1
        sta gewonnen
nietklaar:
        lda frame
        sec
        sbc vulstart
        sta vultijd
        jsr hud_getallen
        lda #SFX_VUL
        jmp sfx
}

// een cel licht erbij: teller + 10 punten
tel_cel: {
        inc geclaimd
        bne geenover
        inc geclaimd + 1
geenover:
        sed
        clc
        lda score
        adc #$10
        sta score
        lda score + 1
        adc #0
        sta score + 1
        lda score + 2
        adc #0
        sta score + 2
        cld
        rts
}

// cc/cr = cel onder het midden van de kern
kern_cel: {
        lda vij_xlo
        clc
        adc #20
        sta zp_t
        lda vij_xhi
        adc #0
        lsr
        lda zp_t
        ror
        lsr
        sta cc
        lda vij_y
        clc
        adc #18
        lsr
        lsr
        sta cr
        rts
}

// vloedvulling vanuit celadres zp_t (breedte eerst, ringbuffer van 4 KB)
vloed: {
        ldy #0
        lda #BEZOCHT
        sta (zp_t), y
        lda #<RIJBUF
        sta zp_qr
        sta zp_qw
        lda #>RIJBUF
        sta zp_qr + 1
        sta zp_qw + 1
        lda zp_t
        sta (zp_qw), y
        iny
        lda zp_t + 1
        sta (zp_qw), y
        jsr qw_door
lus:    lda zp_qr
        cmp zp_qw
        bne niet_leeg
        lda zp_qr + 1
        cmp zp_qw + 1
        bne niet_leeg
        rts
niet_leeg:
        ldy #0                             // zp_p = cel - KW: dan boven = +0, links = +79,
        lda (zp_qr), y                     // rechts = +81, onder = +160
        sec
        sbc #KW
        sta zp_p
        iny
        lda (zp_qr), y
        sbc #0
        sta zp_p + 1
        lda zp_qr
        clc
        adc #2
        sta zp_qr
        bcc gelezen
        inc zp_qr + 1
        lda zp_qr + 1
        cmp #>[RIJBUF + $1000]
        bne gelezen
        lda #>RIJBUF
        sta zp_qr + 1
gelezen:
        ldy #0
        jsr probeer
        ldy #KW - 1
        jsr probeer
        ldy #KW + 1
        jsr probeer
        ldy #2 * KW
        jsr probeer
        jmp lus

probeer:
        lda (zp_p), y
        bne terug
        lda #BEZOCHT
        sta (zp_p), y
        tya
        clc
        adc zp_p
        ldy #0
        sta (zp_qw), y
        lda zp_p + 1
        adc #0
        iny
        sta (zp_qw), y
qw_door:
        lda zp_qw
        clc
        adc #2
        sta zp_qw
        bcc terug
        inc zp_qw + 1
        lda zp_qw + 1
        cmp #>[RIJBUF + $1000]
        bne terug
        lda #>RIJBUF
        sta zp_qw + 1
terug:  rts
}

claim_scan: {
        lda #1
        sta cr
rij:    ldx cr
        lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        ldy #1
kol:    lda (zp_p), y
        beq claim
        bpl volgende
        lda #OPEN
        sta (zp_p), y
        jmp volgende
claim:  lda #BEZET
        sta (zp_p), y
        sty cc
        jsr toon_kunst
        jsr tel_cel
        ldy cc
volgende:
        iny
        cpy #KW - 1
        bne kol
        inc cr
        lda cr
        cmp #KH - 1
        bne rij
        rts
}

// pct = geclaimd * 100 / 3432
bereken_pct: {
        lda geclaimd
        sta a0
        lda geclaimd + 1
        sta a1
        lda #0
        sta a2
        asl a0                             // x4
        rol a1
        rol a2
        asl a0
        rol a1
        rol a2
        lda a0
        sta s0
        lda a1
        sta s1
        lda a2
        sta s2
        ldx #3                             // x32
maal8:  asl a0
        rol a1
        rol a2
        dex
        bne maal8
        jsr optellen
        asl a0                             // x64
        rol a1
        rol a2
        jsr optellen
        ldx #0
deel:   lda s0
        sec
        sbc #<BINNEN
        sta a0
        lda s1
        sbc #>BINNEN
        sta a1
        lda s2
        sbc #0
        bcc klaar
        sta s2
        lda a1
        sta s1
        lda a0
        sta s0
        inx
        jmp deel
klaar:  stx pct
        rts
optellen:
        lda s0
        clc
        adc a0
        sta s0
        lda s1
        adc a1
        sta s1
        lda s2
        adc a2
        sta s2
        rts
}

// ---- tabellen ----------------------------------------------------------------------
veldlo: .fill KH, <[VELD + i * KW]
veldhi: .fill KH, >[VELD + i * KW]
rijlo:  .fill KH, <[BITMAP + [i >> 1] * 320 + [i & 1] * 4]
rijhi:  .fill KH, >[BITMAP + [i >> 1] * 320 + [i & 1] * 4]
kollo:  .fill KW, <[[i >> 1] * 8]
kolhi:  .fill KW, >[[i >> 1] * 8]
maskers: .byte $f0, $0f
krijlo:  .fill 23, <[KLEURRAM + i * 40]
krijhi:  .fill 23, >[KLEURRAM + i * 40]
