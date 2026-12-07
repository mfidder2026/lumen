// src/vijand.asm — de kern en de vonken: stuiteren in het donker, de lijn raken = een leven kwijt
//
// Elk object heeft een vak (x, y, breedte, hoogte) in beeldpunten van het speelveld (0..319, 0..183).
// Het beweegt beeldpunt voor beeldpunt; vóór elke stap kijkt het naar de cellen aan de voorkant van
// het vak: een bezette cel = stuiteren, een cel van de snijlijn = de speler is geraakt.
// Snelheid in kwart beeldpunten per beeld (4 = 1 beeldpunt per beeld).

vijanden_init: {
        // de kern
        lda #1
        sta vij_aan
        lda #140
        sta vij_xlo
        lda #0
        sta vij_xhi
        sta vij_acc
        lda #70
        sta vij_y
        lda #1
        sta vij_dx
        sta vij_dy
        lda #40
        sta vij_w
        lda #36
        sta vij_h
        ldx level
        lda ronde
        asl
        clc
        adc kernsnel, x
        cmp #12
        bcc kernok
        lda #12
kernok: sta vij_snel
        // de vonken
        ldx level
        lda aantalvonken, x
        clc
        adc ronde
        cmp #NVIJ
        bcc aantok
        lda #NVIJ - 1
aantok: sta tmp2
        ldx level
        lda vonksnel, x
        clc
        adc ronde
        cmp #10
        bcc snelok
        lda #10
snelok: sta tmp3
        ldx #1
lus:    lda #0
        sta vij_aan, x
        sta vij_acc, x
        cpx tmp2
        beq aan
        bcs uit
aan:    lda #1
        sta vij_aan, x
uit:    lda vstart_x - 1, x
        sta vij_xlo, x
        lda #0
        sta vij_xhi, x
        lda vstart_xhi - 1, x
        sta vij_xhi, x
        lda vstart_y - 1, x
        sta vij_y, x
        lda vstart_dx - 1, x
        sta vij_dx, x
        lda vstart_dy - 1, x
        sta vij_dy, x
        lda #6
        sta vij_w, x
        sta vij_h, x
        lda tmp3
        sta vij_snel, x
        inx
        cpx #NVIJ
        bne lus
        rts
}

vijanden_stap: {
        inc anim
        lda px                             // spelervak in beeldpunten
        asl
        asl
        sta spx
        lda #0
        rol
        sta spx + 1
        lda py
        asl
        asl
        sta spy
        ldx #0
lus:    stx vi
        lda vij_aan, x
        beq volgende
        jsr rnd8                           // af en toe van koers
        and #$7f
        bne geenwissel
        ldx vi
        lda vij_dy, x
        eor #$ff
        clc
        adc #1
        sta vij_dy, x
geenwissel:
        lda bevroren                       // bevroren (prisma): niet bewegen, wel nog raken
        bne botsing
        ldx vi
        lda vij_acc, x
        clc
        adc vij_snel, x
        pha
        and #3
        sta vij_acc, x
        pla
        lsr
        lsr
        sta stappen
        beq botsing
stap:   jsr stap_x
        lda dood
        bne uit
        jsr stap_y
        lda dood
        bne uit
        dec stappen
        bne stap
botsing:
        lda tekent
        beq volgende
        ldx vi
        jsr raakt_speler
        bcc volgende
        lda #1
        sta dood
uit:    rts
volgende:
        ldx vi
        inx
        cpx #NVIJ
        bne lus
        rts
}

stap_x: {
        ldx vi
        lda vij_dx, x
        bmi links
        lda vij_xlo, x                     // rechts: nieuwe rechterkolom = x + w
        clc
        adc vij_w, x
        sta zp_t
        lda vij_xhi, x
        adc #0
        sta zp_t + 1
        jmp kolom
links:  lda vij_xlo, x                     // links: x - 1
        sec
        sbc #1
        sta zp_t
        lda vij_xhi, x
        sbc #0
        sta zp_t + 1
kolom:  lda zp_t + 1
        lsr
        lda zp_t
        ror
        lsr
        sta cc
        lda vij_y, x
        lsr
        lsr
        sta r0
        lda vij_y, x
        clc
        adc vij_h, x
        sec
        sbc #1
        lsr
        lsr
        sta r1
        jsr scan_kolom
        beq vrij
        and #SPOOR
        beq kaats
        lda #1
        sta dood
kaats:  ldx vi
        lda vij_dx, x
        eor #$ff
        clc
        adc #1
        sta vij_dx, x
        rts
vrij:   ldx vi
        lda vij_dx, x
        bmi min
        inc vij_xlo, x
        bne klaar
        inc vij_xhi, x
klaar:  rts
min:    lda vij_xlo, x
        bne geenleen
        dec vij_xhi, x
geenleen:
        dec vij_xlo, x
        rts
}

stap_y: {
        ldx vi
        lda vij_dy, x
        bmi op
        lda vij_y, x                       // omlaag: nieuwe onderrij = y + h
        clc
        adc vij_h, x
        lsr
        lsr
        sta cr
        jmp rij
op:     lda vij_y, x
        sec
        sbc #1
        lsr
        lsr
        sta cr
rij:    lda vij_xhi, x
        lsr
        lda vij_xlo, x
        ror
        lsr
        sta c0
        lda vij_xlo, x                     // rechterkolom = (x + w - 1) / 4
        clc
        adc vij_w, x
        sta zp_t
        lda vij_xhi, x
        adc #0
        sta zp_t + 1
        lda zp_t
        sec
        sbc #1
        sta zp_t
        lda zp_t + 1
        sbc #0
        lsr
        lda zp_t
        ror
        lsr
        sta c1
        jsr scan_rij
        beq vrij
        and #SPOOR
        beq kaats
        lda #1
        sta dood
kaats:  ldx vi
        lda vij_dy, x
        eor #$ff
        clc
        adc #1
        sta vij_dy, x
        rts
vrij:   ldx vi
        lda vij_dy, x
        bmi min
        inc vij_y, x
        rts
min:    dec vij_y, x
        rts
}

// OF van de toestanden in kolom cc, rijen r0..r1
scan_kolom: {
        lda #0
        sta tmp
        ldx r0
lus:    lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        ldy cc
        lda (zp_p), y
        ora tmp
        sta tmp
        cpx r1
        beq klaar
        inx
        jmp lus
klaar:  lda tmp
        rts
}

// OF van de toestanden in rij cr, kolommen c0..c1
scan_rij: {
        ldx cr
        lda veldlo, x
        sta zp_p
        lda veldhi, x
        sta zp_p + 1
        lda #0
        sta tmp
        ldy c0
lus:    lda (zp_p), y
        ora tmp
        sta tmp
        cpy c1
        beq klaar
        iny
        jmp lus
klaar:  lda tmp
        rts
}

// X = object; C = 1 als zijn vak het spelervak (spx, spy, 4x4) overlapt
raakt_speler: {
        lda spx                            // obj.x < spx + 4 ?
        clc
        adc #4
        sta zp_t
        lda spx + 1
        adc #0
        sta zp_t + 1
        lda vij_xlo, x
        cmp zp_t
        lda vij_xhi, x
        sbc zp_t + 1
        bcs nee
        lda vij_xlo, x                     // spx < obj.x + w ?
        clc
        adc vij_w, x
        sta zp_t
        lda vij_xhi, x
        adc #0
        sta zp_t + 1
        lda spx
        cmp zp_t
        lda spx + 1
        sbc zp_t + 1
        bcs nee
        lda spy                            // obj.y < spy + 4 ?
        clc
        adc #4
        sta zp_t
        lda vij_y, x
        cmp zp_t
        bcs nee
        lda vij_y, x                       // spy < obj.y + h ?
        clc
        adc vij_h, x
        sta zp_t
        lda spy
        cmp zp_t
        bcs nee
        sec
        rts
nee:    clc
        rts
}

// vonken die in het licht zijn komen te staan, zijn gevangen: 2000 punten
vonken_vangen: {
        ldx #1
lus:    stx vi
        lda vij_aan, x
        beq volgende
        lda vij_xlo, x
        clc
        adc #3
        sta zp_t
        lda vij_xhi, x
        adc #0
        lsr
        lda zp_t
        ror
        lsr
        sta cc
        lda vij_y, x
        clc
        adc #3
        lsr
        lsr
        sta cr
        jsr cel_lees
        cmp #BEZET
        bne volgende
        ldx vi
        lda #0
        sta vij_aan, x
        sed
        clc
        lda score + 1
        adc #$20
        sta score + 1
        lda score + 2
        adc #0
        sta score + 2
        cld
        lda #SFX_VANG
        jsr sfx
volgende:
        ldx vi
        inx
        cpx #NVIJ
        bne lus
        rts
}

// 16-bit Galois-LFSR; A = willekeurige byte
rnd8: {
        lsr rnd + 1
        ror rnd
        bcc klaar
        lda rnd + 1
        eor #$b4
        sta rnd + 1
klaar:  lda rnd
        rts
}

// ---- sprites ----------------------------------------------------------------------------
sprites_init: {
        lda #WIT
        sta $d027                          // speler
        lda #PAARS
        sta $d028                          // kern: eigen kleur
        lda #ROZE
        sta $d025                          // kern: stekels
        lda #GEEL
        sta $d026                          // kern: oog
        lda #CYAAN
        sta $d029
        lda #LGROEN
        sta $d02a
        lda #GEEL
        sta $d02b
        lda #ROZE
        sta $d02c
        lda #ORANJE
        sta $d02e                          // lont
        lda #%00000010
        sta $d01c                          // alleen de kern multicolor
        sta $d017                          // en 2x hoog
        sta $d01d                          // en 2x breed
        lda #0
        sta $d01b                          // sprites voor de achtergrond
        rts
}

sprites_zetten: {
        lda #0
        sta msb
        lda px                             // speler: x = 22 + 4 * px, y = 48 + 4 * py
        asl
        asl
        sta zp_t
        lda #0
        rol
        sta zp_t + 1
        lda zp_t
        clc
        adc #22
        sta $d000
        lda zp_t + 1
        adc #0
        beq s0laag
        lda msb
        ora #%00000001
        sta msb
s0laag: lda py
        asl
        asl
        clc
        adc #48
        sta $d001
        lda vij_xlo                        // kern: x = 20 + x, y = 47 + y (vak 40x36 in 48x42)
        clc
        adc #20
        sta $d002
        lda vij_xhi
        adc #0
        beq s1laag
        lda msb
        ora #%00000010
        sta msb
s1laag: lda vij_y
        clc
        adc #47
        sta $d003
        ldx #1                             // vonken: sprite x+1, x = 23 + x, y = 49 + y
vonk:   txa
        asl
        tay
        lda vij_xlo, x
        clc
        adc #23
        sta $d002, y
        lda vij_xhi, x
        adc #0
        beq vlaag
        lda msb
        ora spritebit + 1, x
        sta msb
vlaag:  lda vij_y, x
        clc
        adc #49
        sta $d003, y
        inx
        cpx #NVIJ
        bne vonk
        lda lontaan                        // lont: op de lijn, net als de speler
        beq geenlont
        ldx lontpos
        lda SPOORX, x
        asl
        asl
        sta zp_t
        lda #0
        rol
        sta zp_t + 1
        lda zp_t
        clc
        adc #22
        sta $d00e
        lda zp_t + 1
        adc #0
        beq s7laag
        lda msb
        ora #%10000000
        sta msb
s7laag: lda SPOORY, x
        asl
        asl
        clc
        adc #48
        sta $d00f
        jmp s7klaar
geenlont:
        lda pr_aan                         // anders het prisma: x = 20 + 4 * prx, y = 46 + 4 * pry
        beq s7klaar
        lda prx
        asl
        asl
        sta zp_t
        lda #0
        rol
        sta zp_t + 1
        lda zp_t
        clc
        adc #20
        sta $d00e
        lda zp_t + 1
        adc #0
        beq p7laag
        lda msb
        ora #%10000000
        sta msb
p7laag: lda pry
        asl
        asl
        clc
        adc #46
        sta $d00f
s7klaar:
        lda jx                             // jager: op een cel, net als de speler
        asl
        asl
        sta zp_t
        lda #0
        rol
        sta zp_t + 1
        lda zp_t
        clc
        adc #22
        sta $d00c
        lda zp_t + 1
        adc #0
        beq s6laag
        lda msb
        ora #%01000000
        sta msb
s6laag: lda jy
        asl
        asl
        clc
        adc #48
        sta $d00d
        lda msb
        sta $d010
        lda #%00000011                     // aan: speler, kern, levende vonken, lont, jager
        sta tmp
        ldx #1
aan:    lda vij_aan, x
        beq nietaan
        lda tmp
        ora spritebit + 1, x
        sta tmp
nietaan:
        inx
        cpx #NVIJ
        bne aan
        lda lontaan
        ora pr_aan
        beq geenlont2
        lda tmp
        ora #%10000000
        sta tmp
geenlont2:
        lda jag_aan
        beq geenjager
        lda tmp
        ora #%01000000
        sta tmp
geenjager:
        lda tmp
        sta $d015
        // vormen
        ldy #PTR_SPELER                    // snijdend: om de 4 beelden de andere vorm (Y, want A test anim)
        lda tekent
        beq spvorm
        lda anim
        and #4
        beq spvorm
        ldy #PTR_SPELER2
spvorm: sty SCHERM + $3f8
        lda anim
        lsr
        lsr
        lsr
        and #1
        clc
        adc #PTR_KERN
        sta SCHERM + $3f9
        lda anim
        lsr
        lsr
        and #1
        clc
        adc #PTR_VONK
        ldx #NVIJ - 2
vorm:   sta SCHERM + $3fa, x
        dex
        bpl vorm
        lda anim
        lsr
        lsr
        and #1
        clc
        adc #PTR_JAGER
        sta SCHERM + $3fe
        lda anim
        lsr
        and #7
        tax
        lda jagerkleur, x
        ldy bevroren
        beq jkleur
        lda #LBLAUW                        // bevroren
jkleur: sta $d02d
        lda lontaan
        beq prvorm
        lda anim
        lsr
        and #1
        clc
        adc #PTR_LONT
        sta SCHERM + $3ff
        lda #ORANJE
        sta $d02e
        rts
prvorm: lda anim                           // het prisma: twee vormen, de kleur van wat het belooft
        lsr
        lsr
        lsr
        and #1
        clc
        adc #PTR_PRISMA
        sta SCHERM + $3ff
        ldx prsoort
        ldy prkleur, x                     // Y = de kleur
        lda prtel + 1
        bne rustig
        lda prtel
        cmp #PR_KNIPPER
        bcs rustig
        lda anim                           // de laatste PR_KNIPPER beelden: om de 2 beelden uit
        and #2
        beq pkleur
        lda #ZWART
        jmp pzet
rustig: lda anim                           // anders om de 32 beelden even wit
        and #$1c
        bne pkleur
        lda #WIT
        jmp pzet
pkleur: tya
pzet:   sta $d02e
        rts
}

spritebit: .byte $01, $02, $04, $08, $10, $20, $40, $80

// ---- objecttabellen ------------------------------------------------------------------------
vij_aan:  .fill NVIJ, 0
vij_xlo:  .fill NVIJ, 0
vij_xhi:  .fill NVIJ, 0
vij_y:    .fill NVIJ, 0
vij_dx:   .fill NVIJ, 0
vij_dy:   .fill NVIJ, 0
vij_w:    .fill NVIJ, 0
vij_h:    .fill NVIJ, 0
vij_snel: .fill NVIJ, 0
vij_acc:  .fill NVIJ, 0

// beginplaatsen van de vonken (binnen de rand, weg van de kern en van de speler)
vstart_x:   .byte 40, <260, 80, <230
vstart_xhi: .byte 0, >260, 0, >230
vstart_y:   .byte 30, 40, 130, 120
vstart_dx:  .byte 1, $ff, 1, $ff
vstart_dy:  .byte 1, 1, $ff, $ff
.errorif vstart_xhi - vstart_x != NVIJ - 1, "een beginplaats per vonk"

// moeilijkheid per level (daarbij de jager, src/jager.asm); elke ronde een vonk meer, hooguit NVIJ - 1
kernsnel:     .byte 4, 4, 5, 5, 6, 6, 7, 7
aantalvonken: .byte 1, 2, 2, 3, 3, 3, 4, 4
vonksnel:     .byte 4, 5, 5, 5, 6, 6, 6, 7
