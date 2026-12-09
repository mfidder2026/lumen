// src/diag.asm — alleen met -define DIAG: wat het laden van een level deed, in de HUD op de plek van
// "GOAL 75%" (14 tekens), om op echte hardware te zien waar het misgaat:
//   E<laadfout> S<geensnel> B<drive_bekend>  T = titeldata in het geheugen klopt nog,
//   L = de laadbuffer is gelijk aan het bestand L<n>, K = het uitgepakte beeld ($a000) klopt.
//   '+' = goed, '-' = fout. Het laatste cijfer: zoveel sectoren kwamen kapot over bij de snellader
//   (dan laadde de KERNAL het bestand opnieuw, en daarna is S1). Bij een terugval op het titelbeeld (E1) hoort K bij het titelbeeld.
// De verwachte sommen rekent de assembler uit de bestanden in data/lumen/ (16 bits, alle bytes opgeteld).

.function bytesom(bin, van) {
        .var s = 0
        .for (var i = van; i < bin.getSize(); i++) .eval s = s + bin.uget(i)
        .return s & $ffff
}
// de bitmapstroom (de eerste LZ-stroom) uitpakken en optellen; zie lz_uitpak
.function kunstsom(bin, van) {
        .var uit = List()
        .var p = van
        .var s = 0
        .var t = bin.uget(p)
        .while (t != 0) {
                .eval p = p + 1
                .if (t < 128) {
                        .for (var i = 0; i < t; i++) {
                                .eval uit.add(bin.uget(p + i))
                        }
                        .eval p = p + t
                } else {
                        .var a = bin.uget(p) | [bin.uget(p + 1) << 8]
                        .eval p = p + 2
                        .for (var i = 0; i < t - 128 + 3; i++) {
                                .eval uit.add(uit.get(uit.size() - a))
                        }
                }
                .eval t = bin.uget(p)
        }
        .for (var i = 0; i < uit.size(); i++) .eval s = s + uit.get(i)
        .return s & $ffff
}

.var dg_titel = LoadBinary("data/lumen/titel.lz")
.const DG_TITELLEN = dg_titel.getSize()
.const DG_TITELSOM = bytesom(dg_titel, 0)
.const DG_TITELKUNST = kunstsom(dg_titel, 0)
.const DG_KUNSTLEN = 23 * 40 * 8
.var dg_len = List()
.var dg_som = List()
.var dg_kunst = List()
.for (var n = 1; n <= 8; n++) {
        .var lv = LoadBinary("data/lumen/l" + n + ".prg")
        .eval dg_len.add(lv.getSize() - 2)
        .eval dg_som.add(bytesom(lv, 2))
        .eval dg_kunst.add(kunstsom(lv, 2))
}

// meteen na laad_beeld (level 0..7 in `level`): alles meten en de tekst klaarzetten
diag_meet: {
        lda laadfout
        ora #$30
        sta dg_tekst + 1
        lda geensnel
        ora #$30
        sta dg_tekst + 3
        lda drive_bekend
        ora #$30
        sta dg_tekst + 5
        lda slecht                         // kapotte sectoren bij de laatste snelle lading (hooguit 9)
        cmp #10
        bcc tien
        lda #9
tien:   ora #$30
        sta dg_tekst + 13
        // T: titeldata
        lda #<titeldata
        ldx #>titeldata
        ldy #<DG_TITELLEN
        sty zp_t
        ldy #>DG_TITELLEN
        sty zp_t + 1
        jsr dg_tel
        ldx #<DG_TITELSOM
        ldy #>DG_TITELSOM
        jsr dg_vergelijk
        sta dg_tekst + 8
        // L: de laadbuffer tegen het bestand van dit level
        ldx level
        lda dg_lenlo, x
        sta zp_t
        lda dg_lenhi, x
        sta zp_t + 1
        lda #<LAADBUF
        ldx #>LAADBUF
        jsr dg_tel
        ldy level
        ldx dg_somlo, y
        lda dg_somhi, y
        tay
        jsr dg_vergelijk
        sta dg_tekst + 10
        // K: het uitgepakte beeld, tegen het level of (bij een laadfout) tegen de titel
        lda #<DG_KUNSTLEN
        sta zp_t
        lda #>DG_KUNSTLEN
        sta zp_t + 1
        lda #<KUNST
        ldx #>KUNST
        jsr dg_tel
        ldx #<DG_TITELKUNST
        ldy #>DG_TITELKUNST
        lda laadfout
        bne kvgl
        ldy level
        ldx dg_kunstlo, y
        lda dg_kunsthi, y
        tay
kvgl:   jsr dg_vergelijk
        sta dg_tekst + 12
        rts
}

// A/X = begin, zp_t = aantal bytes: de som in dg_lo/dg_hi
dg_tel: {
        sta zp_src
        stx zp_src + 1
        lda #0
        sta dg_lo
        sta dg_hi
        ldy #0
lus:    lda zp_t
        ora zp_t + 1
        beq klaar
        lda (zp_src), y
        clc
        adc dg_lo
        sta dg_lo
        bcc geencarry
        inc dg_hi
geencarry:
        inc zp_src
        bne geenpagina
        inc zp_src + 1
geenpagina:
        lda zp_t
        bne laag
        dec zp_t + 1
laag:   dec zp_t
        jmp lus
klaar:  rts
}

// X/Y = verwacht (laag/hoog): A = '+' als dg_lo/dg_hi gelijk is, anders '-'
dg_vergelijk: {
        cpx dg_lo
        bne fout
        cpy dg_hi
        bne fout
        lda #'+'
        rts
fout:   lda #'-'
        rts
}

// na hud_teken: de tekst op de plek van "GOAL 75%"
diag_toon: {
        ldy #13
lus:    lda dg_tekst, y
        sta MLDPLEK, y
        dey
        bpl lus
        rts
}

dg_lo:    .byte 0
dg_hi:    .byte 0
//                 01234567890123
dg_tekst: .text   "E0S0B0 T?L?K?0"
dg_lenlo: .fill 8, <dg_len.get(i)
dg_lenhi: .fill 8, >dg_len.get(i)
dg_somlo: .fill 8, <dg_som.get(i)
dg_somhi: .fill 8, >dg_som.get(i)
dg_kunstlo: .fill 8, <dg_kunst.get(i)
dg_kunsthi: .fill 8, >dg_kunst.get(i)
