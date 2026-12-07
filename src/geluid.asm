// src/geluid.asm — SID: korte effecten tijdens het spel, eigen melodietjes op titel en tussen levels
//
// Effecten: per stem een frequentie die elk beeld met 'delta' verschuift, 'duur' beelden lang.
// Muziek: per stem een rij (noot, duur)-paren; noot 0 = rust, $ff = opnieuw vanaf het begin,
// $fe = einde van deze stem. Zolang er muziek speelt, zwijgen de effecten.

geluid_init: {
        lda #0
        ldx #$18
wis:    sta $d400, x
        dex
        bpl wis
        ldx #2
stem:   ldy stemofs, x
        lda #$00
        sta $d402, y
        lda #$08                           // pulsbreedte 50 %
        sta $d403, y
        lda #0
        sta sfx_duur, x
        sta mz_actief, x
        dex
        bpl stem
        lda #$0f
        sta $d418
        rts
}

// A = effect (SFX_...)
sfx: {
        ldx muziek_aan
        beq mag
        rts
mag:    sta sfxnr
        asl                                // x 8
        asl
        asl
        tay
        sei
        ldx sfxtab, y                      // stem
        lda sfxtab + 1, y
        sta sfx_golf, x
        lda sfxtab + 4, y
        sta sfx_flo, x
        lda sfxtab + 5, y
        sta sfx_fhi, x
        lda sfxtab + 6, y
        sta sfx_dlo, x
        lda sfxtab + 7, y
        sta sfx_dhi, x
        ldx sfxnr                          // duur staat apart (sfxduur)
        lda sfxduur, x
        ldx sfxtab, y
        sta sfx_duur, x
        lda stemofs, x
        tax
        lda sfxtab + 2, y
        sta $d405, x
        lda sfxtab + 3, y
        sta $d406, x
        lda sfxtab + 4, y
        sta $d400, x
        lda sfxtab + 5, y
        sta $d401, x
        lda sfxtab + 1, y
        and #$fe
        sta $d404, x                       // gate uit, dan aan: opnieuw aanslaan
        lda sfxtab + 1, y
        sta $d404, x
        cli
        rts
}

geluid_speel: {
        lda muziek_aan
        beq effecten
        jmp muziek_speel
effecten:
        ldx #0
lus:    lda sfx_duur, x
        beq volgende
        dec sfx_duur, x
        bne door
        ldy stemofs, x
        lda sfx_golf, x
        and #$fe
        sta $d404, y
        jmp volgende
door:   lda sfx_flo, x
        clc
        adc sfx_dlo, x
        sta sfx_flo, x
        lda sfx_fhi, x
        adc sfx_dhi, x
        sta sfx_fhi, x
        ldy stemofs, x
        lda sfx_flo, x
        sta $d400, y
        lda sfx_fhi, x
        sta $d401, y
volgende:
        inx
        cpx #3
        bne lus
        rts
}

// X = melodie (MZ_...)
muziek_start: {
        sei
        txa
        asl
        asl
        asl                                // 8 bytes per melodie: 3 pointers + 2 vulbytes
        tay
        ldx #0
stem:   lda mztab, y
        sta mz_lo, x
        sta mz_beglo, x
        lda mztab + 1, y
        sta mz_hi, x
        sta mz_beghi, x
        lda #0
        sta mz_actief, x
        lda mz_hi, x
        beq leeg
        lda #1
        sta mz_actief, x
        sta mz_tel, x
leeg:   iny
        iny
        inx
        cpx #3
        bne stem
        ldx #2                             // instrumenten
inst:   ldy stemofs, x
        lda #0
        sta $d404, y
        lda mz_ad, x
        sta $d405, y
        lda mz_sr, x
        sta $d406, y
        dex
        bpl inst
        lda #0
        sta sfx_duur
        sta sfx_duur + 1
        sta sfx_duur + 2
        lda #1
        sta muziek_aan
        cli
        rts
}

muziek_stop: {
        sei
        lda #0
        sta muziek_aan
        sta mz_actief
        sta mz_actief + 1
        sta mz_actief + 2
        sta $d404
        sta $d40b
        sta $d412
        cli
        rts
}

muziek_speel: {
        ldx #0
lus:    lda mz_actief, x
        beq volgende
        dec mz_tel, x
        lda mz_tel, x
        cmp #2
        bne geenlos
        ldy stemofs, x                     // twee beelden voor de volgende noot loslaten
        lda mz_golf, x
        sta $d404, y
geenlos:
        lda mz_tel, x
        bne volgende
        jsr noot
volgende:
        inx
        cpx #3
        bne lus
        lda mz_actief                      // alle stemmen klaar: muziek uit
        ora mz_actief + 1
        ora mz_actief + 2
        bne klaar
        sta muziek_aan
klaar:  rts

noot:   lda mz_lo, x
        sta zp_irq
        lda mz_hi, x
        sta zp_irq + 1
        ldy #0
        lda (zp_irq), y
        cmp #$ff
        bne geenlus
        lda mz_beglo, x                    // opnieuw vanaf het begin
        sta mz_lo, x
        sta zp_irq
        lda mz_beghi, x
        sta mz_hi, x
        sta zp_irq + 1
        lda (zp_irq), y
geenlus:
        cmp #$fe
        bne speel
        lda #0
        sta mz_actief, x
        ldy stemofs, x
        lda mz_golf, x
        sta $d404, y
        rts
speel:  sta irq_a
        iny
        lda (zp_irq), y
        sta mz_tel, x
        lda mz_lo, x
        clc
        adc #2
        sta mz_lo, x
        bcc hiok
        inc mz_hi, x
hiok:   ldy stemofs, x
        lda irq_a
        beq rust
        stx irq_b
        tax
        lda freqlo, x
        sta $d400, y
        lda freqhi, x
        sta $d401, y
        ldx irq_b
        lda mz_golf, x
        sta $d404, y                       // gate uit ...
        ora #1
        sta $d404, y                       // ... en aan
        rts
rust:   lda mz_golf, x
        sta $d404, y
        rts
}

stemofs: .byte 0, 7, 14

// effecten: stem, golfvorm (met gate), AD, SR, freq lo, freq hi, delta lo, delta hi
sfxtab:
        .byte 0, $41, $00, $50, <$1c00, >$1c00, <0, >0                 // TIK: korte puls bij elke snijstap
        .byte 1, $11, $09, $00, <$0800, >$0800, <$0060, >$0060         // VUL: stijgende driehoek
        .byte 2, $21, $0a, $00, <$2800, >$2800, <-$00c0, >-$00c0       // DOOD: dalende zaagtand
        .byte 1, $81, $08, $00, <$4000, >$4000, <-$0200, >-$0200       // VANG: ruisvlaag
        .byte 2, $81, $00, $30, <$c000, >$c000, <-$0400, >-$0400       // LONT: sissen
        .byte 0, $11, $00, $40, <$3000, >$3000, <$0200, >$0200         // KLIK: menu
        .byte 0, $11, $0a, $00, <$2400, >$2400, <$0380, >$0380         // PRISMA: heldere stijgende toon
sfxduur: .byte 2, 32, 48, 16, 3, 6, 28

// toestand
sfx_duur:  .fill 3, 0
sfx_golf:  .fill 3, 0
sfx_flo:   .fill 3, 0
sfx_fhi:   .fill 3, 0
sfx_dlo:   .fill 3, 0
sfx_dhi:   .fill 3, 0
mz_actief: .fill 3, 0
mz_tel:    .fill 3, 0
mz_lo:     .fill 3, 0
mz_hi:     .fill 3, 0
mz_beglo:  .fill 3, 0
mz_beghi:  .fill 3, 0
// instrumenten per stem: golfvorm zonder gate, AD, SR
mz_golf:   .byte $40, $20, $10
mz_ad:     .byte $09, $08, $09
mz_sr:     .byte $84, $60, $70

freqlo: .fill 96, <nootfreq(i)
freqhi: .fill 96, >nootfreq(i)

// ---- melodieën (eigen composities) ------------------------------------------------------
.const C3 = 36
.const D3 = 38
.const E3 = 40
.const F3 = 41
.const G3 = 43
.const A3 = 45
.const B3 = 47
.const C4 = 48
.const D4 = 50
.const E4 = 52
.const F4 = 53
.const G4 = 55
.const GS4 = 56
.const A4 = 57
.const B4 = 59
.const C5 = 60
.const D5 = 62
.const E5 = 64
.const F5 = 65
.const G5 = 67
.const GS5 = 68
.const A5 = 69
.const B5 = 71
.const C6 = 72
.const D6 = 74
.const A1 = 21
.const E2 = 28
.const F2 = 29
.const G2 = 31
.const A2 = 33

mztab:  .word titel_lead, titel_bas, 0, 0
        .word klaar_lead, klaar_bas, 0, 0
        .word over_lead, over_bas, 0, 0

titel_lead:
        .byte A4, 8, C5, 8, E5, 8, A5, 8, G5, 8, E5, 8, C5, 8, E5, 8
        .byte F5, 16, E5, 8, D5, 8, C5, 16, B4, 16
        .byte A4, 8, C5, 8, E5, 8, G5, 8, F5, 8, D5, 8, B4, 8, D5, 8
        .byte C5, 16, B4, 8, GS4, 8, A4, 32
        .byte E5, 8, A5, 8, B5, 8, C6, 8, B5, 8, A5, 8, G5, 8, E5, 8
        .byte F5, 16, G5, 8, A5, 8, E5, 32
        .byte D5, 8, F5, 8, A5, 8, D6, 8, C6, 8, A5, 8, F5, 8, A5, 8
        .byte GS5, 16, B5, 16, A5, 32
        .byte $ff
titel_bas:
        .byte A2, 8, A3, 8, A2, 8, A3, 8, A2, 8, A3, 8, A2, 8, A3, 8
        .byte F2, 8, F3, 8, F2, 8, F3, 8, G2, 8, G3, 8, G2, 8, G3, 8
        .byte A2, 8, A3, 8, A2, 8, A3, 8, D3, 8, D4, 8, D3, 8, D4, 8
        .byte E2, 8, E3, 8, E2, 8, E3, 8, A2, 8, A3, 8, A2, 8, A3, 8
        .byte A2, 8, A3, 8, A2, 8, A3, 8, C3, 8, C4, 8, C3, 8, C4, 8
        .byte F2, 8, F3, 8, F2, 8, F3, 8, C3, 8, C4, 8, C3, 8, C4, 8
        .byte D3, 8, D4, 8, D3, 8, D4, 8, F2, 8, F3, 8, F2, 8, F3, 8
        .byte E2, 8, E3, 8, E2, 8, E3, 8, A2, 8, A3, 8, A2, 8, A3, 8
        .byte $ff
klaar_lead:
        .byte C5, 7, E5, 7, G5, 7, C6, 7, G5, 7, C6, 28, $fe
klaar_bas:
        .byte C3, 14, G3, 14, C4, 28, C3, 28, $fe
over_lead:
        .byte E4, 12, D4, 12, C4, 12, B3, 12, A3, 48, $fe
over_bas:
        .byte A2, 24, E2, 24, A1, 48, $fe
