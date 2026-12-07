// src/prisma.asm — het prisma: af en toe verschijnt het in het donker en blijft het een tijd staan.
// Claim je het stuk waar het in staat (zijn cel wordt licht), dan krijg je wat het belooft; de kleur
// zegt wat: lichtblauw = alles bevriest 5 seconden, geel = 5000 punten, groen = een leven erbij.
// Het deelt sprite 7 met de lont: brandt die, dan is het prisma zolang onzichtbaar.

// (de getallen: PR_... en STILDUUR in src/kaart.asm)
.const MLDPLEK    = HUD + 40 + 26          // waar "GOAL 75%" staat (14 tekens)

prisma_init: {
        lda #0
        sta pr_aan
        sta bevroren
        sta mldtel
        jmp pr_wachttijd
}

// prtel = PR_WACHT + 0..255
pr_wachttijd: {
        jsr rnd8
        clc
        adc #<PR_WACHT
        sta prtel
        lda #>PR_WACHT
        adc #0
        sta prtel + 1
        rts
}

// elk beeld (spel_lus): bevriezen en melding aftellen, prisma laten komen en gaan
prisma_stap: {
        lda bevroren
        beq nietstil
        dec bevroren
        bne nietstil
        jsr sprites_init                   // de gewone kleuren terug
nietstil:
        lda mldtel
        beq geenmld
        dec mldtel
        bne geenmld
        jsr melding_weg
geenmld:
        lda prtel                          // 16 bits aftellen
        bne tel
        lda prtel + 1
        beq om
        dec prtel + 1
tel:    dec prtel
        rts
om:     lda pr_aan
        beq komt
        lda #0                             // te lang blijven staan: weg
        sta pr_aan
        jmp pr_wachttijd
komt:   jsr pr_plek
        bcc uit                            // geen plek gevonden: volgend beeld opnieuw
        lda #1
        sta pr_aan
        lda #<PR_DUUR
        sta prtel
        lda #>PR_DUUR
        sta prtel + 1
        jsr rnd_vers                       // 4 op 8 bevriezen, 3 op 8 punten, 1 op 8 een leven
        and #7
        tax
        lda prkans, x
        sta prsoort
uit:    rts
}
prkans: .byte PR_STIL, PR_STIL, PR_STIL, PR_STIL, PR_PUNTEN, PR_PUNTEN, PR_PUNTEN, PR_LEVEN

// A = een verse willekeurige byte. rnd8 schuift maar één bit per keer: twee keer rnd8 achter elkaar
// geeft bijna hetzelfde getal, en dan zouden de prisma's op een schuine lijn verschijnen.
rnd_vers: {
        ldx #8
lus:    jsr rnd8
        dex
        bne lus
        rts
}

// C = 1: een open cel gevonden (prx, pry), niet tegen de rand en niet vlak bij de speler; 8 pogingen
pr_plek: {
        lda #8
        sta pr_n
lus:    jsr rnd_vers
        and #$7f
        cmp #KW - 2
        bcs volgende
        cmp #2
        bcc volgende
        sta cc
        jsr rnd_vers
        and #$3f
        cmp #KH - 2
        bcs volgende
        cmp #2
        bcc volgende
        sta cr
        jsr cel_lees
        cmp #OPEN
        bne volgende
        ldx px
        ldy py
        jsr celafstand
        cmp #PR_AFSTAND
        bcc volgende
        lda cc
        sta prx
        lda cr
        sta pry
        sec
        rts
volgende:
        dec pr_n
        bne lus
        clc
        rts
}

// na een vulling (sluit_spoor): is de cel van het prisma licht geworden, dan is het van jou
prisma_claim: {
        lda pr_aan
        bne aan
        rts
aan:    lda prx
        sta cc
        lda pry
        sta cr
        jsr cel_lees
        cmp #BEZET
        beq gepakt
        rts
gepakt: lda #0
        sta pr_aan
        jsr pr_wachttijd
        lda #SFX_PRISMA
        jsr sfx
        lda prsoort
        cmp #PR_STIL
        bne geenstil
        lda #STILDUUR
        sta bevroren
        jsr ijs
        ldx #0
        lda #STILDUUR
        jmp melding
geenstil:
        cmp #PR_LEVEN
        bne punten
        lda levens
        cmp #9
        bcs punten                         // al 9 levens: dan de punten
        inc levens
        ldx #2
        lda #MLDDUUR
        jmp melding
punten: ldx #5
pl:     jsr score_1000
        dex
        bne pl
        ldx #1
        lda #MLDDUUR
        jmp melding
}

// bevroren: de kern, de vonken (en de jager, zie sprites_zetten) ijsblauw
ijs: {
        lda #LBLAUW
        sta $d028
        sta $d029
        sta $d02a
        sta $d02b
        sta $d02c
        lda #WIT
        sta $d025
        lda #BLAUW
        sta $d026
        rts
}

// X = melding (0..2), A = hoe lang: in de HUD op de plek van "GOAL 75%"
melding: {
        sta mldtel
        lda mldlo, x
        sta zp_src
        lda mldhi, x
        sta zp_src + 1
        ldy #13
lus:    lda (zp_src), y
        sta MLDPLEK, y
        dey
        bpl lus
        rts
}

melding_weg: {
        ldy #13
lus:    lda hudsjabloon + MLDPLEK - HUD, y
        sta MLDPLEK, y
        dey
        bpl lus
        rts
}

//               01234567890123
mld0:   .text   "FROZEN!       "
mld1:   .text   "BONUS 5000!   "
mld2:   .text   "EXTRA LIFE!   "
mldlo:  .byte <mld0, <mld1, <mld2
mldhi:  .byte >mld0, >mld1, >mld2
.errorif mld1 - mld0 != 14 || mldlo - mld2 != 14, "meldingen zijn 14 tekens"

// knippert: meestal de kleur van wat het belooft, even wit
prkleur: .byte LBLAUW, GEEL, LGROEN

pr_aan:  .byte 0
prx:     .byte 0
pry:     .byte 0
prsoort: .byte 0
prtel:   .word 0                           // aftellen tot het komt, of tot het weer gaat
pr_n:    .byte 0
bevroren: .byte 0                          // <> 0: alles bevroren (beelden)
mldtel:  .byte 0                           // <> 0: er staat een melding (beelden)
