// src/jager.asm — de jager: een vonk die over de rand van het licht jaagt
//
// Hij loopt cel voor cel over randcellen (BEZET met een open buur, zie is_rand), net als de speler, en
// komt nooit in het donker of op de snijlijn. Op een splitsing neemt hij meestal de tak die het dichtst
// bij de speler uitkomt, een op de vier keer een willekeurige; omkeren doet hij alleen op een doodlopend
// stuk. Staat hij op dezelfde cel als de speler, dan kost dat een leven. Kan hij nergens heen (de
// snijlijn heeft zijn stuk rand van het donker afgesloten), dan wacht hij.
// Snelheid in zestienden van een cel per beeld (de speler: 8).

.const VRIJ = 6                            // springt hij, dan niet dichter bij de speler dan dit (|dx| + |dy|)

jager_init: {
        lda #KW / 2                        // midden bovenaan; de speler begint midden onderaan
        sta jx
        lda #0
        sta jy
        sta jacc
        lda #1
        sta jag_aan
        jsr rnd8
        and #1
        clc
        adc #3                             // 3 = links, 4 = rechts
        sta jr
        ldx level
        lda jagersnel, x
        clc
        adc ronde
        cmp #9
        bcc snelok
        lda #8
snelok: sta jsnel
        rts
}

jager_stap: {
        lda jag_aan
        beq uit
        jsr jager_raakt                    // de speler kan net op zijn cel zijn gestapt
        bcs geraakt
        lda bevroren                       // bevroren (prisma): hij staat stil, maar raakt nog
        bne uit
        lda jacc
        clc
        adc jsnel
        tax
        and #15
        sta jacc
        txa
        lsr
        lsr
        lsr
        lsr
        sta jstap
        beq uit
lus:    jsr jager_zet
        jsr jager_raakt
        bcs geraakt
        dec jstap
        bne lus
uit:    rts
geraakt:
        lda #1
        sta dood
        rts
}

// C = 1 als de jager op de cel van de speler staat
jager_raakt: {
        lda jx
        cmp px
        bne nee
        lda jy
        cmp py
        bne nee
        sec
        rts
nee:    clc
        rts
}

// één cel verder: rechtdoor en de twee zijwegen zijn kandidaten (jager_proef), terug alleen als die
// er geen van drieën is
jager_zet: {
        lda #0
        sta jn
        lda jr
        asl
        clc
        adc jr
        sta ji                             // 3 * richting: de rij in jkand
        lda #3
        sta jt
kand:   ldx ji
        lda jkand, x
        jsr jager_proef
        inc ji
        dec jt
        bne kand
        lda jn
        bne gekozen
        ldx jr
        lda jtegen, x
        jsr jager_proef
        lda jn
        bne gekozen
        rts                                // nergens heen: wachten
gekozen:
        ldx #0
        cmp #1
        beq ga
        jsr rnd8
        and #3
        bne dichtst
        jsr rnd8                           // willekeurig: 0..3, te groot = 1
        and #3
        cmp jn
        bcc willek
        lda #1
willek: tax
        jmp ga
dichtst:
        ldy #1                             // de kortste afstand; bij gelijk de eerste (rechtdoor)
zoek:   cpy jn
        beq ga
        lda jafst, y
        cmp jafst, x
        bcs niet
        tya
        tax
niet:   iny
        jmp zoek
ga:     lda jgeldig, x
        tax
        jmp jager_naar
}

// X = richting: de stap zelf (een eigen label, zodat de test hier kan stoppen)
jager_naar: {
        stx jr
        lda jx
        clc
        adc dxtab, x
        sta jx
        lda jy
        clc
        adc dytab, x
        sta jy
        rts
}

// A = richting; is de cel daar een randcel, dan komt hij in jgeldig/jafst (afstand tot de speler)
jager_proef: {
        sta jk
        tax
        lda jx
        clc
        adc dxtab, x
        sta cc
        cmp #KW                            // links van kolom 0 = 255: ook buiten
        bcs nee
        lda jy
        clc
        adc dytab, x
        sta cr
        cmp #KH
        bcs nee
        jsr cel_lees
        cmp #BEZET
        bne nee
        jsr is_rand
        beq nee
        ldx px
        ldy py
        jsr celafstand
        ldx jn
        sta jafst, x
        lda jk
        sta jgeldig, x
        inc jn
nee:    rts
}

// A = |cc - X| + |cr - Y|
celafstand: {
        stx jt2
        lda cc
        sec
        sbc jt2
        bcs xpos
        eor #$ff                           // C = 0: +1 maakt het positief
        adc #1
xpos:   sta jt2
        sty jt3
        lda cr
        sec
        sbc jt3
        bcs ypos
        eor #$ff
        adc #1
ypos:   clc
        adc jt2
        rts
}

// Na een vulling: staat de jager niet meer op de rand, dan gaat hij naar de dichtstbijzijnde randcel
// van de lijn die net gesloten is (die grenst aan het donker dat overbleef), maar niet vlak bij de
// speler. Is daar geen, dan het hele veld door.
jager_na_claim: {
        lda jag_aan
        beq uit
        lda jx
        sta cc
        lda jy
        sta cr
        jsr is_rand
        bne uit
        lda #$ff
        sta jbest
        ldx #0
lus:    cpx jlijn
        beq klaar
        stx ji
        lda SPOORX, x
        sta cc
        lda SPOORY, x
        sta cr
        jsr is_rand
        beq volgende
        ldx px
        ldy py
        jsr celafstand
        cmp #VRIJ
        bcc volgende
        ldx jx
        ldy jy
        jsr celafstand
        cmp jbest
        bcs volgende
        sta jbest
        lda cc
        sta jbx
        lda cr
        sta jby
volgende:
        ldx ji
        inx
        jmp lus
klaar:  lda jbest
        cmp #$ff
        beq overal
        lda jbx
        sta jx
        lda jby
        sta jy
uit:    rts
overal: lda jx
        sta jdx
        lda jy
        sta jdy
        lda #0
        sta jver
        jmp jager_zoek
}

// Na een leven kwijt: zo ver mogelijk van de speler
jager_weg: {
        lda jag_aan
        beq uit
        lda px
        sta jdx
        lda py
        sta jdy
        lda #$ff
        sta jver
        jmp jager_zoek
uit:    rts
}

// Het hele veld door naar de randcel met de laagste kosten = afstand tot (jdx, jdy) EOR jver: met
// jver = 0 zo dichtbij mogelijk, met $ff zo ver mogelijk weg; nooit vlak bij de speler. Duurt lang (bij
// 57 % licht 17,6 beelden), dus alleen na een leven kwijt of als de lijn geen plek bood. Geen rand: jager uit.
jager_zoek: {
        lda #$ff
        sta jbest
        lda #0
        sta cr
rij:    ldx cr
        lda veldlo, x
        sta zp_t
        lda veldhi, x
        sta zp_t + 1
        lda #0
        sta cc
kol:    ldy cc
        lda (zp_t), y
        cmp #BEZET
        bne volgende
        ldx jdx
        ldy jdy
        jsr celafstand
        eor jver
        cmp jbest
        bcs volgende
        sta jt
        ldx px
        ldy py
        jsr celafstand
        cmp #VRIJ
        bcc volgende
        jsr is_rand
        beq volgende
        lda jt
        sta jbest
        lda cc
        sta jbx
        lda cr
        sta jby
volgende:
        inc cc
        lda cc
        cmp #KW
        bne kol
        inc cr
        lda cr
        cmp #KH
        bne rij
        lda jbest
        cmp #$ff
        beq geen
        lda jbx
        sta jx
        lda jby
        sta jy
        rts
geen:   lda #0
        sta jag_aan
        rts
}

// kandidaten per richting (1 op, 2 neer, 3 links, 4 rechts): rechtdoor, dan de zijwegen
jkand:  .byte 0, 0, 0
        .byte 1, 3, 4
        .byte 2, 4, 3
        .byte 3, 1, 2
        .byte 4, 2, 1
jtegen: .byte 0, 2, 1, 4, 3

// snelheid per level in zestienden van een cel per beeld (de speler: 8); elke ronde +1, hooguit 8
jagersnel: .byte 4, 4, 5, 5, 6, 6, 7, 7

// knippert tussen licht en donker, zodat hij op elk stuk beeld te zien is
jagerkleur: .byte WIT, WIT, GEEL, ORANJE, ROOD, ZWART, ROOD, GEEL

jag_aan: .byte 0
jx:      .byte 0
jy:      .byte 0
jr:      .byte 0
jsnel:   .byte 0
jacc:    .byte 0
jstap:   .byte 0
jlijn:   .byte 0                           // lengte van de lijn die net gesloten is
jn:      .byte 0
ji:      .byte 0
jt:      .byte 0
jk:      .byte 0
jt2:     .byte 0
jt3:     .byte 0
jbest:   .byte 0
jbx:     .byte 0
jby:     .byte 0
jdx:     .byte 0
jdy:     .byte 0
jver:    .byte 0
jgeldig: .fill 3, 0
jafst:   .fill 3, 0
