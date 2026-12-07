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

// cel wordt snijlijn: code %11; het kleur-RAM van dat vakje wordt even wit. Lichte beeldpunten met code
// %11 in hetzelfde vakje zouden dan mee wit worden; komt de lijn voor het eerst in een vakje, dan krijgen
// ze eerst de naaste andere kleur van het vakje, tenzij wit er zelf het dichtst bij ligt.
toon_spoor: {
        jsr kleur_adres
        ldy #0
        lda (zp_kl), y
        and #$0f
        cmp #WIT
        beq alwit                          // lijn was hier al (of het beeld is hier zelf wit)
        jsr vervanger
        lda vk_pat
        cmp #$ff
        beq wordtwit                       // wit ligt het dichtst bij: niets omcoderen
        lda #0
        jsr vakje_licht                    // omcoderen
wordtwit:
        jsr kleur_adres
        ldy #0
        lda #WIT
        sta (zp_kl), y
alwit:  jsr cel_adres
        ldy #3
lus:    lda (zp_bp), y
        ora zp_mk
        sta (zp_bp), y
        dey
        bpl lus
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

// kleur van het beeld terug onder cel (cc, cr). De eerste keer per vakje (kleur-RAM nog wit) worden ook
// de lichte cellen van dat vakje opnieuw uit het beeld getekend als toon_spoor ze had omgecodeerd.
kleur_terug: {
        jsr kleur_adres
        ldy #0
        lda (zp_kl), y
        and #$0f
        cmp #WIT
        bne klaar                          // dit vakje is al terug
        lda (zp_kk), y
        sta (zp_kl), y
        and #$0f
        cmp #WIT
        beq klaar                          // beeld is hier zelf wit: niets omgecodeerd
        jsr vervanger                      // zelfde keus als toon_spoor toen
        lda vk_pat
        cmp #$ff
        beq klaar
        lda #1
        jmp vakje_licht                    // opnieuw uit het beeld
klaar:  rts
}

// vk_pat = de code die beeldpunten met %11 in dit vakje (zp_kl/zp_kk van kleur_adres) tijdelijk krijgen,
// als bitpaar herhaald over de byte: van wit (%11 blijft: $ff), zwart (%00: $00) en de twee kleuren uit
// het scherm-RAM (%01: $55, %10: $aa) degene die het dichtst bij de kleur uit het kleur-RAM ligt
vervanger: {
        ldy #0
        lda (zp_kk), y
        asl
        asl
        asl
        asl
        sta vk_rij                         // kleur * 16: rij in de afstandstabel
        ora #WIT
        tax
        lda afstand, x                     // afstand tot wit
        sta vk_best
        lda #$ff
        sta vk_pat
        ldx vk_rij
        lda afstand, x                     // tot zwart
        cmp vk_best
        bcs niet00
        sta vk_best
        sty vk_pat
niet00:
        lda zp_kl
        sta zp_u
        lda zp_kl + 1
        sec
        sbc #>[KLEURRAM - SCHERM]          // laag byte van het verschil is 0
        sta zp_u + 1
        lda (zp_u), y
        sta vk_sch
        lsr
        lsr
        lsr
        lsr
        ora vk_rij
        tax
        lda afstand, x                     // %01: hoge nibble van het scherm-RAM
        cmp vk_best
        bcs niet01
        sta vk_best
        lda #$55
        sta vk_pat
niet01: lda vk_sch
        and #$0f
        ora vk_rij
        tax
        lda afstand, x                     // %10: lage nibble
        cmp vk_best
        bcs niet10
        lda #$aa
        sta vk_pat
niet10: rts
}

// elke lichte cel in het vakje (2x2 cellen) van (cc, cr): A = 0 -> code %11 wordt vk_pat,
// A = 1 -> opnieuw uit het beeld. cc en cr blijven heel; tmp3 (lusteller van de aanroepers) ook.
vakje_licht: {
        sta vk_doel
        lda cc
        sta vk_cc
        and #$fe
        sta vk_c0
        lda cr
        sta vk_cr
        and #$fe
        sta vk_r0
        lda #0
        sta vk_i
lus:    lda vk_i
        and #1
        ora vk_c0
        sta cc
        lda vk_i
        lsr
        ora vk_r0
        sta cr
        jsr cel_lees
        cmp #BEZET
        bne volgende
        lda vk_doel
        bne herstel
        jsr omcoderen
        jmp volgende
herstel:
        jsr toon_kunst
volgende:
        inc vk_i
        lda vk_i
        cmp #4
        bne lus
        lda vk_cc
        sta cc
        lda vk_cr
        sta cr
        rts

// in cel (cc, cr): elk bitpaar %11 wordt vk_pat
omcoderen:
        jsr cel_adres
        ldy #3
ol:     lda (zp_bp), y
        sta tmp
        lsr
        and tmp
        and #$55                           // laag bit van elk paar dat %11 is
        sta tmp2
        asl
        ora tmp2
        and zp_mk                          // alleen de paren van deze cel
        sta tmp2
        eor #$ff
        and tmp
        sta tmp
        lda tmp2
        and vk_pat
        ora tmp
        sta (zp_bp), y
        dey
        bpl ol
        rts
}

vk_doel: .byte 0
vk_cc:   .byte 0
vk_cr:   .byte 0
vk_c0:   .byte 0
vk_r0:   .byte 0
vk_i:    .byte 0
vk_rij:  .byte 0
vk_best: .byte 0
vk_pat:  .byte 0
vk_sch:  .byte 0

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
        sta VELDBLOK - 1                   // linksboven van cel (0, 0): is_rand kijkt ook daar
        sta HOEKBUUR                       // en rechtsonder van cel (79, 45)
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
// 3. elke open cel die de kern niet bereikt wordt licht, BEZOCHT wordt weer OPEN. De nieuwe lichte
// cellen worden geteld (nieuw) en pas aan het eind opgeteld bij geclaimd en de score (punten_bij).
sluit_spoor: {
        lda frame
        sta vulstart
        lda #0
        sta nieuw
        sta nieuw + 1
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
        inc nieuw
        bne geteld
        inc nieuw + 1
geteld: ldx tmp3
        inx
        jmp lijn
lijnklaar:
        lda slen                           // voor de jager (jager_na_claim)
        sta jlijn
        lda #0
        sta slen
        jsr kern_cel
        jsr cel_lees
        bne geenvloed                      // hoort niet: dan alleen de lijn
        jsr vloed                          // vanuit (cc, cr)
        jsr claim_scan
geenvloed:
        jsr punten_bij
        jsr vonken_vangen
        jsr jager_na_claim
        jsr prisma_claim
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

// geclaimd += nieuw; score += 10 * nieuw. nieuw (hooguit 3432) eerst naar BCD: 16 keer verdubbelen in
// decimale modus (pb0/pb1 = vier cijfers), dan een cijfer opschuiven en optellen.
punten_bij: {
        lda geclaimd
        clc
        adc nieuw
        sta geclaimd
        lda geclaimd + 1
        adc nieuw + 1
        sta geclaimd + 1
        lda #0
        sta pb0
        sta pb1
        ldx #16
        sed
bcd:    asl nieuw
        rol nieuw + 1
        lda pb0
        adc pb0
        sta pb0
        lda pb1
        adc pb1
        sta pb1
        dex
        bne bcd
        lda pb1                            // x 10: pb1 pb0 = d3 d2 | d1 d0 -> d3 | d2 d1 | d0 0
        asl                                // (eerst schuiven: dat raakt de carry, het optellen niet)
        asl
        asl
        asl
        sta pb2
        lda pb0
        lsr
        lsr
        lsr
        lsr
        ora pb2
        sta pb2                            // d2 d1
        lda pb1
        lsr
        lsr
        lsr
        lsr
        sta pb1                            // 0 d3
        lda pb0
        asl
        asl
        asl
        asl                                // d0 0
        clc
        adc score
        sta score
        lda pb2
        adc score + 1
        sta score + 1
        lda pb1
        adc score + 2
        sta score + 2
        cld
        rts
}
pb0:    .byte 0
pb1:    .byte 0
pb2:    .byte 0
nieuw:  .word 0                            // cellen die bij deze vulling licht werden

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

// Vloedvulling vanuit (cc, cr) over open cellen, die BEZOCHT worden; regel voor regel. Een stapel
// zaadjes (rij, kolom): per zaadje de hele open strook in die rij (eerst naar links, dan naar rechts),
// en in de rij erboven en eronder één zaadje per open stuk dat aan de strook grenst. Ongeveer 45 cycli
// per cel (de vulling met een rij van celadressen kostte er 215). Is de stapel vol, dan wordt een zaadje
// overgeslagen (vl_vol); vl_herstel zoekt daarna de open cellen naast bezochte op en de vulling gaat door.
vloed: {
        lda #0
        sta vl_vol
        sta vl_sp
        lda cr
        ldy cc
        jsr zaai
pak:    ldx vl_sp
        beq leeg
        dex
        stx vl_sp
        ldy STAPELK, x
        lda STAPELR, x
        sta vl_r
        tax
        lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        lda (zp_p), y
        bne pak                            // al gevuld
        lda veldlo - 1, x                  // de rij erboven en eronder (zaadjes liggen in rij 1..KH-2)
        sta zp_u
        lda veldhi - 1, x
        sta zp_u + 1
        lda veldlo + 1, x
        sta zp_t
        lda veldhi + 1, x
        sta zp_t + 1
links:  dey                                // naar het begin van de strook (de rand is nooit open)
        lda (zp_p), y
        beq links
        iny
        lda #0
        sta vl_boven                       // 1 = het open stuk erboven heeft al een zaadje
        sta vl_onder
strook: lda #BEZOCHT
        sta (zp_p), y
        lda (zp_u), y
        bne bdicht
        lda vl_boven
        bne bklaar
        inc vl_boven
        ldx vl_r
        dex
        txa
        jsr zaai
        jmp bklaar
bdicht: lda #0
        sta vl_boven
bklaar: lda (zp_t), y
        bne odicht
        lda vl_onder
        bne oklaar
        inc vl_onder
        ldx vl_r
        inx
        txa
        jsr zaai
        jmp oklaar
odicht: lda #0
        sta vl_onder
oklaar: iny
        lda (zp_p), y
        beq strook
        jmp pak
leeg:   lda vl_vol
        beq klaar
        jsr vl_herstel
        jmp pak
klaar:  rts
}

// A = rij, Y = kolom: op de stapel (Y blijft heel)
zaai: {
        ldx vl_sp
        cpx #STAPELMAX
        bcs vol
        sta STAPELR, x
        tya
        sta STAPELK, x
        inc vl_sp
        rts
vol:    lda #1
        sta vl_vol
        rts
}

// na een volle stapel: elke open cel met een bezochte buur wordt een zaadje (tot de stapel weer vol is)
vl_herstel: {
        lda #0
        sta vl_vol
        ldx #1
rij:    stx vl_r
        lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        lda veldlo - 1, x
        sta zp_u
        lda veldhi - 1, x
        sta zp_u + 1
        lda veldlo + 1, x
        sta zp_t
        lda veldhi + 1, x
        sta zp_t + 1
        ldy #1
kol:    lda (zp_p), y
        bne volgende
        lda (zp_u), y
        bmi zaad
        lda (zp_t), y
        bmi zaad
        dey
        lda (zp_p), y
        iny
        cmp #BEZOCHT
        beq zaad
        iny
        lda (zp_p), y
        dey
        cmp #BEZOCHT
        bne volgende
zaad:   lda vl_r
        jsr zaai
        lda vl_vol
        bne uit
volgende:
        iny
        cpy #KW - 1
        bne kol
        ldx vl_r
        inx
        cpx #KH - 1
        bne rij
uit:    rts
}

vl_sp:  .byte 0                            // aantal zaadjes op de stapel
vl_r:   .byte 0
vl_vol: .byte 0                            // 1 = er is een zaadje overgeslagen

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
        lda #OPEN                          // bezocht: weer gewoon open
        sta (zp_p), y
volgende:
        iny
        cpy #KW - 1
        bne kol
        inc cr
        lda cr
        cmp #KH - 1
        bne rij
        rts
claim:  lda #BEZET
        sta (zp_p), y
        sty cc
        inc nieuw
        bne n1
        inc nieuw + 1
n1:     tya                                // even kolom en de buur rechts ook open: samen één
        lsr                                // bitmapbyte, in één keer getekend
        bcs enkel
        iny
        lda (zp_p), y
        bne enkel
        lda #BEZET
        sta (zp_p), y
        inc nieuw
        bne n2
        inc nieuw + 1
n2:     jsr teken_paar
        ldy cc
        iny
        jmp volgende
enkel:  jsr toon_kunst
        ldy cc
        jmp volgende
}

// cel (cc, cr) en die rechts ervan (cc even: samen een hele bitmapbyte) tonen het beeld
teken_paar: {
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
        ldy #0
        lda (zp_ap), y
        sta (zp_bp), y
        iny
        lda (zp_ap), y
        sta (zp_bp), y
        iny
        lda (zp_ap), y
        sta (zp_bp), y
        iny
        lda (zp_ap), y
        sta (zp_bp), y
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

// afstand tussen twee C64-kleuren (rij = kleur * 16, kolom = kleur): Lab-waarden van het palet dat
// tools/c64omzet.py gebruikt, zelfde weging (L telt zwaarder dan a en b), wortel, afgekapt op 255
.var labL = List().add(0.0, 100.0, 42.8, 88.6, 50.5, 76.3, 37.7, 97.3, 50.8, 38.0, 65.4, 41.6, 61.3, 93.1, 59.6, 82.4)
.var labA = List().add(0.0, 0.0, 48.9, -40.0, 71.6, -59.8, 54.8, -20.1, 29.1, 8.5, 46.8, 0.0, 0.0, -42.5, 27.5, 0.0)
.var labB = List().add(0.0, 0.0, 9.3, 3.8, -71.8, 65.5, -88.1, 82.3, 50.7, 46.5, 6.5, 0.0, 0.0, 50.5, -62.9, 0.0)
.function kleurafstand(k1, k2) {
        .var dl = labL.get(k1) - labL.get(k2)
        .var da = labA.get(k1) - labA.get(k2)
        .var db = labB.get(k1) - labB.get(k2)
        .return min(255, round(sqrt(dl * dl + 0.6 * da * da + 0.6 * db * db)))
}
afstand: .fill 256, kleurafstand(i >> 4, i & 15)
