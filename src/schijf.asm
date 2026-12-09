// src/schijf.asm — een levelbeeld van de schijf laden: met de eigen snellader, anders met de KERNAL.
// Onderaan: de topscore lezen en bewaren (bestand "LUMEN HI").
//
// Het spel draait zonder KERNAL ($01 = $35) en met een eigen raster-IRQ. Voor het laden gaat de IRQ uit
// (de KERNAL-ROM zou anders zijn eigen vector op $fffe gebruiken) en de KERNAL even aan. BASIC blijft uit,
// dus KUNST op $a000 blijft gewoon RAM. Daarna alles weer zoals het was.
//
// Snellader: met de KERNAL gaat een stukje code naar het geheugen van de 1541 (M-W) en wordt gestart
// (M-E). Die code zoekt het bestand in de directory, leest de sectoren met de jobqueue van de DOS en
// stuurt ze twee bits tegelijk over CLK en DATA; de C64 geeft de maat aan met ATN. Omdat de 1541
// op elke ATN-wissel binnen 13 cycli antwoordt en de C64 pas 20 cycli later kijkt, maken badlines niets
// uit (die maken de C64 alleen trager). Draait er geen drivecode (geen 1541, of de virtuele drive van
// een emulator), dan laadt de KERNAL zoals vroeger; dat onthoudt het spel voor de volgende levels.
//
// Het beeld blijft aan: het vorige beeld blijft staan en onderin staat "LOADING LEVEL n". Zonder
// IRQ kan er geen splitsing bitmap/tekst zijn (de KERNAL houdt interrupts tijdens elke byte tegen), dus
// het hele scherm is even bitmap en de melding staat groot in bitmaprij 23-24 (de tekstregels van de
// HUD gaan zolang opzij). Sprites gaan uit: geen extra DMA tijdens het seriële laden.

.const SETMSG = $ff90
.const SETLFS = $ffba
.const SETNAM = $ffbd
.const LOAD   = $ffd5
.const SAVE   = $ffd8
.const LISTEN = $ffb1
.const SECOND = $ff93
.const CIOUT  = $ffa8
.const UNLSN  = $ffae
.const TALK   = $ffb4
.const TKSA   = $ff96
.const ACPTR  = $ffa5
.const UNTLK  = $ffab
.label ST     = $90                        // KERNAL-status: bit 7 = apparaat niet aanwezig

// snellader: de code in de 1541 staat op $0500 (zie onderaan)
.const DRIVECODE = $0500
.const D_BEZIG = %00001000                 // CLK laag
.const D_KLAAR = %00000010                 // DATA laag
.const MERK1 = $4c                         // merkteken aan het eind van de drivecode ("LU")
.const D_TABLEN = 18                       // tabel: spoor/sector van L1..L8 en van LUMEN HI
// de variabelen van de drivecode staan in buffer 1 ($0400): die heeft de DOS niet nodig zolang onze code
// loopt, en ze hoeven niet te blijven staan tot de volgende keer. Zo blijft er in $0500-$06ff ruimte.
.label d_tabel  = $0400                    // D_TABLEN bytes
.label d_ier    = $0400 + D_TABLEN
.label d_poging = $0400 + D_TABLEN + 1
.const MERK2 = $55
.function paar(p) {                        // twee bits -> $1800 (een 0-bit = lijn laag trekken)
        .var v = 0
        .if ((p & 2) == 0) .eval v = v | %00000010
        .if ((p & 1) == 0) .eval v = v | %00001000
        .return v
}

// A = level 1..8: bestand "L1".."L8" naar LAADBUF. C = 1: mislukt.
laad_schijf: {
        clc
        adc #$30                           // PETSCII '1'..'8'
        sta naam + 1
        sta meldcijfer                     // het cijfer in "LEVEL n"
        ldx #<meldtekst
        ldy #>meldtekst
        jsr schijf_begin
        jsr snel_laden                     // A = 0 gelukt, 1 mislukt, 2 probeer de KERNAL
        cmp #2
        bne klaar
        lda #0
        jsr SETMSG                         // geen meldingen op het (oude) tekstscherm
        lda #1
        ldx drive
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
klaar:  sta laadfout
        jsr schijf_eind
        lda laadfout
        lsr                                // bit 0 -> C
        rts
}
naam:   .byte $4c, $31                     // "L1" in PETSCII
drive:  .byte 8

// Voor de KERNAL (laden of de topscore bewaren): muziek, raster-IRQ en sprites uit, het hele scherm
// multicolor-bitmap (geen splitsing nodig) met onderin de melding X/Y (schermcodes, $ff aan het eind,
// even lang als meldtekst). Daarna KERNAL + I/O aan, BASIC uit, en drive = het apparaat.
schijf_begin: {
        stx melding_aan.letter + 1
        sty melding_aan.letter + 2
        jsr muziek_stop
        jsr geluid_init
        sei
        lda #0
        sta $d01a                          // raster-IRQ uit
        sta $d015                          // sprites uit
        lda #$ff
        sta $d019
        lda #$3b
        sta $d011
        lda #$18
        sta $d016
        lda #D018_BITMAP
        sta $d018
        jsr melding_aan
        lda #$36
        sta $01
        jmp kies_drive
}

// en weer terug: KERNAL uit, de HUD-regels terug, de raster-IRQ aan
schijf_eind: {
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
        rts
}

// het apparaat waarvan het spel kwam ($ba), anders 8
kies_drive: {
        ldx $ba
        cpx #8
        bcs apparaat
        ldx #8
apparaat:
        stx drive
        rts
}

// Bij het opstarten (beeld en interrupts uit): de drivecode alvast naar de 1541 en de tabel met spoor en
// sector van L1..L8 ophalen, terwijl de motor van het laden van LUMEN nog draait. Level 1 laadt dan net
// zo snel als de rest. Lukt het niet, dan probeert laad_schijf het gewoon opnieuw (of de KERNAL).
schijf_voorbereiden: {
        lda #0                             // cijfer 0: alleen de tabel, geen bestand
        sta naam + 1
        lda #$36
        sta $01
        jsr kies_drive
        jsr snel_laden
        lda #$35
        sta $01
        rts
}

// ---- snellader: C64-kant ----------------------------------------------------------------------
.const ATN_AAN = %00001000                 // $dd00: ATN laag; VIC-bank 3 (bit 0-1 = 0); CLK/DATA los
.const ATN_UIT = %00000000
.const BUS_BEZIG = $80                     // ($dd00 & $c0): CLK laag, DATA hoog = de 1541 leest
.const BUS_KLAAR = $40                     // CLK hoog, DATA laag = er staat een sector klaar

// Uit: A = 0 gelukt, 1 mislukt (niet nog eens met de KERNAL proberen), 2 laat de KERNAL het doen.
// Verwacht $01 = $36 en laat het zo achter.
//
// De eerste keer gaat de hele drivecode naar de 1541 en zoekt die het bestand in de directory; hij stuurt
// dan ook spoor en sector van L1..L8 mee (ts_tabel). Daarna blijft de code in de 1541 staan: het spel
// kijkt met M-R of het merkteken er nog is en stuurt alleen het cijfer, spoor en sector (3 bytes). De
// 1541 slaat dan de directory over: geen reis van de kop naar spoor 18 en terug.
snel_laden: {
        lda geensnel
        beq proberen
        lda #2
        rts
proberen:
#if METING
        lda $dc0e                          // TOD op 50 Hz (PAL) en vanaf 0 laten lopen
        ora #$80
        sta $dc0e
        lda #0
        sta $dc0b
        sta $dc0a
        sta $dc09
        sta $dc08                          // tienden schrijven start de klok
#endif
        Stempel(0)
        lda naam + 1                       // het cijfer (0 = alleen de tabel), en spoor/sector als we
        sta drivecode + [d_cijfer - DRIVECODE]  // die al weten (anders spoor 0: de directory)
        ldx #0
        ldy #0
        sec
        sbc #$31
        bcc param
        asl
        tax
        ldy ts_tabel + 1, x
        lda ts_tabel, x
        tax
param:  stx drivecode + [d_spoor - DRIVECODE]
        sty drivecode + [d_sec - DRIVECODE]
        lda drive_bekend                   // staat onze code nog in de 1541?
        beq heel
        jsr drive_merk
        bcs heel
        jsr drive_param                    // ja: alleen de drie bytes en starten
        jmp verstuurd
heel:   jsr drive_upload
verstuurd:
        Stempel(1)
        bcc gestart
        lda #2                             // geen apparaat: de KERNAL zal het ook niet vinden
        rts
gestart:
        sei
        lda #$35                           // de KERNAL is nu niet meer nodig
        sta $01
        lda $dd00
        sta ddbewaar
        lda #ATN_UIT
        sta $dd00
        lda #BUS_BEZIG                     // draait de drivecode? die meldt zich meteen als bezig
        ldx #1
        jsr wacht_bus
        Stempel(2)
        bcc welsnel
        inc geensnel                       // geen 1541: voortaan meteen de KERNAL
        lda #2
        jmp terug
welsnel:
        lda #<LAADBUF                      // het laadadres in het bestand slaan we over: altijd LAADBUF
        sta zp_dst
        lda #>LAADBUF
        sta zp_dst + 1
        lda #4                             // in de eerste sector staan de data vanaf byte 4
        sta eerste
        lda #0
        sta overloop
        sta slecht
sector: lda #BUS_KLAAR
        ldx #6                             // ruim: motor, zoeken, leesfouten opnieuw proberen
        jsr wacht_bus
        bcc gereed
        lda #1                             // de 1541 bleef bezig: niet ook nog de KERNAL erop loslaten
        jmp terug
gereed:
#if METING
        lda eerste                         // alleen de eerste sector
        cmp #4
        bne nietmeten
        Stempel(3)
nietmeten:
#endif
        jsr ontvang                        // status: 0 = sector, 1 = tabel, $ff = niet gevonden/leesfout
        cmp #1
        bcc goed
        beq tabel
        lda #2                             // de drivecode is al gestopt: de KERNAL mag het proberen
        jmp terug
tabel:  ldy #0                             // spoor en sector van L1..L8 en LUMEN HI (0 = niet op de schijf)
tbyte:  jsr ontvang
        sta ts_tabel, y
        iny
        cpy #D_TABLEN
        bne tbyte
        ldx #100                           // de 1541 laat na de laatste byte nog 150 cycli het laatste
wacht:  dex                                // bitpaar staan (dat kan op 'klaar' lijken): eerst 500 cycli
        bne wacht                          // wachten tot hij weer 'bezig' meldt
        lda naam + 1
        bne nogeen
        jmp terug                          // alleen de tabel: klaar (A = 0)
nogeen: jmp sector
goed:   ldy #0
blok:   jsr ontvang
        sta SEKTORBUF, y
        iny
        bne blok
        jsr ontvang                        // de controlebyte: de EOR van de 256 bytes
        sta somdrive
        tya                                // A = Y = 0
som:    eor SEKTORBUF, y
        iny
        bne som
        cmp somdrive
        beq somgoed
        inc slecht                         // kapot overgekomen: straks met de KERNAL opnieuw
somgoed:
        // bytes eerste..einde naar (zp_dst); einde = 255, of byte 1 in de laatste sector
        ldx eerste
        lda #2
        sta eerste
        lda #$ff
        ldy SEKTORBUF
        bne vol
        lda SEKTORBUF + 1
vol:    sta einde
        cpx einde
        beq kopieer
        bcs volgende                       // niets in dit blok
kopieer:
        lda zp_dst + 1                     // nooit voorbij de laadbuffer schrijven
        cmp #[>KLEURKOPIE] - 1
        bcc past
        inc overloop
        jmp volgende
past:   ldy #0
kopie:  lda SEKTORBUF, x
        sta (zp_dst), y
        iny
        cpx einde
        beq gekopieerd
        inx
        bne kopie
gekopieerd:
        tya
        clc
        adc zp_dst
        sta zp_dst
        bcc volgende
        inc zp_dst + 1
volgende:
        lda SEKTORBUF                      // spoor van de volgende sector; 0 = dit was de laatste
        beq laatste
        jmp sector
laatste:
        lda slecht                         // een sector kwam kapot over (de 1541 is klaar en geeft de bus
        beq heel_goed                      // vrij): dit bestand met de KERNAL, en voortaan meteen de KERNAL
        lda #1
        sta geensnel
        lda #2
        bne terug
heel_goed:
        lda overloop
        beq terug                          // A = 0: gelukt
        lda #1
terug:  Stempel(4)
        ldx #0                             // alleen na een geslaagde snelle lading staat onze code er
        cmp #0                             // zeker nog (de KERNAL gebruikt de buffers van de 1541 zelf)
        bne onbekend
        inx
onbekend:
        stx drive_bekend
        ldx ddbewaar
        stx $dd00
        ldx #$36
        stx $01
        rts
}
eerste:   .byte 0
einde:    .byte 0
overloop: .byte 0
slecht:   .byte 0                          // sectoren waarvan de controlebyte niet klopte
somdrive: .byte 0
ddbewaar: .byte 0
drive_bekend: .byte 0                      // 1 = onze drivecode staat nog in de 1541
ts_tabel: .fill D_TABLEN, 0                // spoor, sector van L1..L8 en LUMEN HI ("9"); 0 = niet op de schijf

// meten (bouwen met -define METING): TOD-seconden en -tienden op vijf momenten van snel_laden;
// tools/speeltest.py --scenario alle laat ze zien
.macro Stempel(n) {
#if METING
        php
        pha
        lda $dc09
        sta meting + n * 2
        lda $dc08
        sta meting + n * 2 + 1
        pla
        plp
#endif
}
#if METING
meting:   .fill 10, 0
#endif

// A = busstand ($dd00 & $c0) om op te wachten, X = maximaal aantal seconden. C = 1: niet gezien.
wacht_bus: {
        sta tmp
        stx tmp3
        ldx #0
        ldy #0
lus:    lda $dd00                          // 16 cycli per ronde: 65536 rondes is ongeveer 1 s
        and #$c0
        cmp tmp
        beq gezien
        dex
        bne lus
        dey
        bne lus
        dec tmp3
        bne lus
        sec
        rts
gezien: clc
        rts
}

// Eén byte van de 1541: vier keer ATN wisselen en na 20 cycli twee bits lezen (DATA = bit 7,
// CLK = bit 6). De 1541 stuurt eerst bit 1-0, dan 3-2, 5-4, 7-6. De cycli staan erbij: niet inkorten.
ontvang: {
        lda #ATN_AAN                       // 2
        sta $dd00                          // 4   wissel 1 (t = 0)
        nop                                // 24
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        lda $dd00                          // 4   t = 28
        and #$c0                           // 2   (bit 3 is hier de eigen ATN-uitgang)
        lsr                                // 2
        lsr                                // 2
        sta tmp2                           // 3
        lda #ATN_UIT                       // 2
        sta $dd00                          // 4   wissel 2 (t = 43)
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        lda $dd00                          // 4   t = 71
        ora tmp2                           // 3
        lsr                                // 2
        lsr                                // 2
        sta tmp2                           // 3
        lda #ATN_AAN                       // 2
        sta $dd00                          // 4   wissel 3 (t = 87)
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        lda $dd00                          // 4   t = 115
        and #$c0                           // 2
        ora tmp2                           // 3
        lsr                                // 2
        lsr                                // 2
        sta tmp2                           // 3
        lda #ATN_UIT                       // 2
        sta $dd00                          // 4   wissel 4 (t = 133)
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        nop
        lda $dd00                          // 4   t = 161
        ora tmp2                           // 3
        rts
}

// De drivecode (tot d_upload) in blokken van 32 bytes naar de 1541 (M-W) en starten (M-E).
// C = 1: geen apparaat.
drive_upload: {
        lda #<drivecode
        sta zp_src
        lda #>drivecode
        sta zp_src + 1
        lda #<DRIVECODE
        sta zp_kk
        lda #>DRIVECODE
        sta zp_kk + 1
        lda #<[d_upload - DRIVECODE]       // nog te sturen
        sta rest
        lda #>[d_upload - DRIVECODE]
        sta rest + 1
blok:   lda #32                            // blokken van 32, het laatste korter
        ldx rest + 1
        bne vol
        cmp rest
        bcc vol
        lda rest
vol:    sta tmp3
        jsr drive_mw
        bcs uit
        lda rest
        sec
        sbc tmp3
        sta rest
        bcs geenleen
        dec rest + 1
geenleen:
        lda zp_src
        clc
        adc #32
        sta zp_src
        bcc src
        inc zp_src + 1
src:    lda zp_kk
        clc
        adc #32
        sta zp_kk
        bcc dst
        inc zp_kk + 1
dst:    lda rest
        ora rest + 1
        bne blok
        jmp drive_start
uit:    rts
rest:   .word 0
}

// De code staat al in de 1541: alleen cijfer, spoor en sector erin zetten en starten. C = 1: mislukt.
drive_param: {
        lda #<[drivecode + d_cijfer - DRIVECODE]
        sta zp_src
        lda #>[drivecode + d_cijfer - DRIVECODE]
        sta zp_src + 1
        lda #<d_cijfer
        sta zp_kk
        lda #>d_cijfer
        sta zp_kk + 1
        lda #3
        sta tmp3
        jsr drive_mw
        bcs uit
        jmp drive_start
uit:    rts
}

// M-W: tmp3 bytes van (zp_src) naar zp_kk in de 1541. C = 1: geen apparaat.
drive_mw: {
        jsr kanaal15
        bcs uit
        lda #$57                           // "M-W" adres, aantal, data
        jsr mwme
        lda zp_kk
        jsr CIOUT
        lda zp_kk + 1
        jsr CIOUT
        lda tmp3
        jsr CIOUT
        lda #0
        sta tmp2
byte:   ldy tmp2
        lda (zp_src), y
        jsr CIOUT
        inc tmp2
        lda tmp2
        cmp tmp3
        bne byte
        jsr UNLSN
        clc
uit:    rts
}

// M-E: de drivecode starten. C = 1: geen apparaat.
drive_start: {
        jsr kanaal15
        bcs uit
        lda #$45                           // "M-E" adres
        jsr mwme
        lda #<DRIVECODE
        jsr CIOUT
        lda #>DRIVECODE
        jsr CIOUT
        jsr UNLSN
        clc
uit:    rts
}

// Bij "level gehaald" (motor_vooruit in lumen.asm): de motor van de 1541 alvast laten aanlopen en de kop
// op het spoor van het volgende level zetten (X = level 0..7; 8 = LUMEN HI, bij game over voor het
// bewaren van de topscore). Het laden slaat dan de ~1 s aanloop over;
// de 1541 laat de motor na een job nog ~3,8 s draaien. Staat onze drivecode niet (meer) in de 1541, dan
// gebeurt er niets (en laadt laad_schijf straks de hele code opnieuw). Alleen met de raster-IRQ aan.
//
// Het beeld en de muziek lopen door. De KERNAL houdt tijdens elke byte interrupts tegen en wacht soms
// ook met interrupts uit op de 1541; een raster-IRQ die dan valt, komt te laat en de HUD hapert. Daarom
// drie korte stappen (M-R vragen, het antwoord lezen, M-E), elk net na de IRQ, zodat elke stap klaar is
// voor de volgende IRQ (een kleine 19 ms later). Valt er toch een IRQ in een stap, dan komt hij via de
// ROM en $0314 bij kirq en loopt hij gewoon, alleen wat later.
schijf_vooruit: {
        lda drive_bekend
        beq klaar
        txa
        asl
        tax
        lda ts_tabel, x
        sta spoor
        sei
        lda #<kirq
        sta $0314
        lda #>kirq
        sta $0315
        lda #<nmi
        sta $0318
        lda #>nmi
        sta $0319
        cli
#if METING
        lda #0
        ldx #6
mwis:   sta vmeting, x                     // rasterlijnen per stap en het aantal IRQ's via de KERNAL
        dex
        bpl mwis
#endif
        ldx #0
        ldy #<merk_vraag
        lda #>merk_vraag
        jsr kernal_stap
        bcs weg
        ldx #2
        ldy #<merk_antwoord
        lda #>merk_antwoord
        jsr kernal_stap
        bcs weg
        ldx #4
        ldy #<motor_me
        lda #>motor_me
        jsr kernal_stap
        bcc klaar
weg:    lda #0                             // de code is weg (1541 gereset of uit)
        sta drive_bekend
klaar:  rts

motor_me:                                  // "M-E" d_motor, spoor
        jsr kanaal15
        bcs uit
        lda #$45
        jsr mwme
        lda #<d_motor
        jsr CIOUT
        lda #>d_motor
        jsr CIOUT
        lda spoor
        jsr CIOUT
        jsr UNLSN
        clc
uit:    rts
spoor:  .byte 0
}

// Eén stap met de KERNAL (routine A/Y = hoog/laag), net na de raster-IRQ. C komt uit de routine.
kernal_stap: {
        sty doe + 1
        sta doe + 2
        lda frame
w:      cmp frame
        beq w
        sei
#if METING
        stx stapnr
        lda $d012
        sta vmeting, x                     // rasterlijn bij begin en eind (X = 0, 2, 4)
#endif
        lda #$36
        sta $01
doe:    jsr $ffff
        sei                                // (de KERNAL zet interrupts weer aan)
#if METING
        ldx stapnr
        lda $d012
        sta vmeting + 1, x
#endif
        lda #$35
        sta $01
        cli
        rts
}
#if METING
vmeting: .fill 7, 0                        // per stap rasterlijn begin en eind; IRQ's via de KERNAL
stapnr:  .byte 0
#endif

// de raster-IRQ terwijl de KERNAL aan staat: de ROM heeft A, X en Y al bewaard en springt via $0314
// hierheen. Een nagemaakt terugkeeradres laat de rti van irq bij kterug uitkomen; de KERNAL-routine op
// $ea81 haalt dan Y, X en A terug en doet de echte rti.
kirq:
#if METING
        inc vmeting + 6
#endif
        lda #>kterug
        pha
        lda #<kterug
        pha
        php
        jmp irq
kterug: jmp $ea81

// Staat onze drivecode nog in de 1541? M-R van het merkteken (2 bytes). C = 0: ja.
drive_merk: {
        jsr merk_vraag
        bcs uit
        jmp merk_antwoord
uit:    rts
}

// M-R van het merkteken sturen. C = 1: geen apparaat.
merk_vraag: {
        jsr kanaal15
        bcs uit
        lda #$52                           // "M-R" adres, aantal
        jsr mwme
        lda #<d_merk
        jsr CIOUT
        lda #>d_merk
        jsr CIOUT
        lda #2
        jsr CIOUT
        jsr UNLSN
        clc
uit:    rts
}

// het antwoord op M-R lezen en vergelijken. C = 0: het merkteken staat er.
merk_antwoord: {
        lda #0
        sta ST
        lda drive
        jsr TALK
        lda #$6f
        jsr TKSA
        jsr ACPTR
        sta tmp
        jsr ACPTR
        sta tmp2
        jsr UNTLK
        lda tmp
        cmp #MERK1
        bne nee
        lda tmp2
        cmp #MERK2
        bne nee
        clc
        rts
nee:    sec
        rts
}

mwme:   pha                                // "M-" en dan A (PETSCII)
        lda #$4d
        jsr CIOUT
        lda #$2d
        jsr CIOUT
        pla
        jmp CIOUT

// LISTEN + SECOND 15 (het commandokanaal). C = 1: er antwoordt niemand.
kanaal15: {
        lda #0
        sta ST
        lda drive
        jsr LISTEN
        lda #$6f
        jsr SECOND
        lda ST
        bmi weg
        clc
        rts
weg:    jsr UNLSN
        sec
        rts
}

// ---- snellader: de code in de 1541 ($0500-$06ff, buffer 2 en 3) ---------------------------------
// VIA1 $1800: bit 1 DATA uit, bit 3 CLK uit (1 = lijn laag), bit 4 ATNA, bit 7 ATN in (1 = laag).
// Zolang ATN laag is en ATNA 0, trekt de 1541 DATA zelf laag; daarom zet elke schrijfactie tijdens
// het sturen ATNA gelijk aan de ATN-stand die er op dat moment hoort.

drivecode:
.pseudopc DRIVECODE {
d_start:
        sei
        lda $180e                          // VIA1-interrupts (ATN) uit, de oude stand bewaren
        sta d_ier
        lda #$7f
        sta $180e
        lda #D_BEZIG
        sta $1800
        cli                                // loopt de zoekjob van d_motor nog? eerst laten afmaken
d_vrij: lda $00                            // (alleen de controller-IRQ loopt, ATN staat uit)
        bmi d_vrij
        sei
        lda d_spoor                        // weet de C64 al waar het bestand begint?
        beq d_zoek
        sta $06
        lda d_sec
        sta $07
        jsr d_lees
        bcs d_zoek
        lda $0302                          // begint daar wel een levelbestand (laadadres)? anders
        cmp #<LAADBUF                      // toch de directory (bijvoorbeeld een andere diskette)
        bne d_zoek
        lda $0303
        cmp #>LAADBUF
        bne d_zoek
        jmp d_heeft                        // de eerste sector staat al in de buffer

// de hele directory doorlopen: spoor/sector van elk bestand "L1".."L8" in d_tabel, en van "LUMEN HI"
// (de topscore) erachter, als negende
d_zoek: ldx #D_TABLEN - 1
        lda #0
d_wis:  sta d_tabel, x
        dex
        bpl d_wis
        lda #18                            // spoor 18, sector 1
        sta $06
        lda #1
        sta $07
d_dir:  jsr d_lees
        bcc d_gelezen
        jmp d_fout
d_gelezen:
        ldx #0
d_item: lda $0302, x                       // bestandstype 0 = leeg
        beq d_verder
        lda $0305, x
        cmp #$4c                           // "L"
        bne d_verder
        lda $0307, x                       // de naam is twee tekens lang
        cmp #$a0
        bne d_hi
        lda $0306, x                       // "1".."8" -> 0..7
        sec
        sbc #$31
        cmp #8
        bcs d_verder
        asl
        tay
        lda $0303, x
        sta d_tabel, y
        lda $0304, x
        sta d_tabel + 1, y
        bcc d_verder                       // (C = 0 sinds de asl)
d_hi:   txa                                // "L" + "UMEN HI"?
        pha
        ldy #0
d_hn:   lda $0306, x
        cmp d_hinaam, y
        bne d_hnee
        inx
        iny
        cpy #8
        bne d_hn
        lda $0303 - 8, x
        sta d_tabel + 16
        lda $0304 - 8, x
        sta d_tabel + 17
d_hnee: pla
        tax
d_verder:
        txa
        clc
        adc #32
        tax
        bne d_item
        lda $0300                          // volgende directorysector
        beq d_gezocht
        sta $06
        lda $0301
        sta $07
        jmp d_dir
d_gezocht:
        lda #D_KLAAR                       // de tabel naar de C64 (status 1 + D_TABLEN bytes)
        sta $1800
        lda #1
        jsr d_stuur
        ldx #0
d_tab:  lda d_tabel, x
        jsr d_stuur
        inx
        cpx #D_TABLEN
        bne d_tab
        jsr d_pauze
        lda #D_BEZIG
        sta $1800
        lda d_cijfer                       // en ons eigen bestand (cijfer 0: alleen de tabel)
        bne d_eigen
        jmp d_eind
d_eigen:
        sec
        sbc #$31
        asl
        tax
        lda d_tabel, x
        beq d_fout
        sta $06
        lda d_tabel + 1, x
        sta $07
d_sector:
        jsr d_lees
        bcs d_fout
d_heeft:
        ldx #0                             // de controlebyte (EOR van de 256 bytes) alvast uitrekenen:
        txa                                // die gaat direct achter de sector aan, zonder pauze
d_eor:  eor $0300, x
        inx
        bne d_eor
#if KAPOTTESOM
        eor #1                             // test: elke sector lijkt kapot (de terugval op de KERNAL)
#endif
        pha
        lda #D_KLAAR
        sta $1800
        lda #0                             // status: een sector
        jsr d_stuur
        ldx #0
d_data: lda $0300, x
        jsr d_stuur
        inx
        bne d_data
        pla                                // en de controlebyte
        jsr d_stuur
        jsr d_pauze                        // de C64 moet het laatste bitpaar nog kunnen lezen
        lda #D_BEZIG
        sta $1800
        lda $0300                          // de keten volgen
        beq d_eind
        sta $06
        lda $0301
        sta $07
        jmp d_sector
d_fout: lda #D_KLAAR
        sta $1800
        lda #$ff                           // status: mislukt
        jsr d_stuur
d_eind: jsr d_pauze
        lda #0
        sta $1800                          // bus vrij
        lda #$7f
        sta $180d                          // ATN-vlaggen van het sturen wissen
        lda d_ier
        ora #$80
        sta $180e
        cli
        rts                                // terug naar de DOS; de code blijft staan voor de volgende keer

// tweede ingang (M-E d_motor, spoor): de motor alvast laten aanlopen. Het spoor staat achter het adres
// in de commandobuffer van de DOS ($0200 = "M-E", lo, hi, spoor). Alleen een zoekjob in de wachtrij:
// de controller zet de motor aan, wacht tot hij op toeren is en zet de kop op het spoor. We wachten er
// niet op (de C64 gaat door met zijn beeld); d_start wacht wel tot de job klaar is.
d_motor:
        lda $0205
        bne d_m1
        lda #18                            // spoor onbekend: de directory
d_m1:   sta $06
        lda #0
        sta $07
        lda #$b0                           // job: zoeken
        sta $00
        rts

// na de laatste byte: de C64 leest het laatste paar uiterlijk ~80 cycli na zijn ATN-wissel (badline,
// NMI); pas daarna mag de bus iets anders laten zien
d_pauze:
        ldy #30                            // 30 x 5 cycli
d_p:    dey
        bne d_p
        rts

// sector ($06/$07) naar buffer 0 ($0300) met een job; de controller doet het werk in de IRQ.
// Mislukt het, dan eerst een zoekjob: die leest de ID van de schijf uit een sectorkop ($16/$17) en die
// wordt de verwachte ID ($12/$13). Na een reset van de 1541 staat daar 0 en weigert hij elke sector.
d_lees: lda #5
        sta d_poging
d_opnieuw:
        lda #$80                           // job: lezen
        jsr d_job
        cmp #2                             // 1 = goed
        bcc d_ok
        lda #$b0                           // job: zoeken (spoor $06)
        jsr d_job
        lda $16
        sta $12
        lda $17
        sta $13
        dec d_poging
        bne d_opnieuw
        sec
d_ok:   rts                                // C = 1: fout

d_job:  sta $00
        cli
d_wacht:
        lda $00
        bmi d_wacht
        sei
        rts

// A naar de C64: per ATN-wissel twee bits; ATNA volgt ATN (aan bij wissel 1 en 3)
d_stuur:
        pha                                // 3
        and #$0f                           // 2
        tay                                // 2
        lda d_paara, y                     // 4   bit 1-0
d_w1:   bit $1800                          // 4
        bpl d_w1                           // 2/3
        sta $1800                          // 4   uiterlijk 13 cycli na de wissel
        lda d_paarb, y                     // 4   bit 3-2
d_w2:   bit $1800
        bmi d_w2
        sta $1800
        pla                                // 4
        lsr                                // 8
        lsr
        lsr
        lsr
        tay                                // 2
        lda d_paara, y                     // 4   bit 5-4
d_w3:   bit $1800
        bpl d_w3
        sta $1800
        lda d_paarb, y                     // bit 7-6
d_w4:   bit $1800
        bmi d_w4
        sta $1800
        rts

d_paara:  .fill 16, paar(i & 3) | %00010000
d_paarb:  .fill 16, paar((i >> 2) & 3)
d_cijfer: .byte $31                        // parameters van de C64 (M-W, drie bytes achter elkaar):
d_spoor:  .byte 0                          //   het levelcijfer en spoor/sector van het bestand
d_sec:    .byte 0                          //   (spoor 0 = onbekend: zoek in de directory)
d_merk:   .byte MERK1, MERK2               // M-R kijkt hiernaar: staat de code er nog?
d_hinaam: .byte $55, $4d, $45, $4e, $20, $48, $49, $a0   // "UMEN HI" en het eind van de naam
d_upload:                                  // tot hier gaat het naar de 1541
d_eindcode:
}
.errorif d_spoor != d_cijfer + 1 || d_sec != d_cijfer + 2, "drive_param stuurt d_cijfer..d_sec in één keer"
// de snellader controleert het laadadres van de levelbestanden en slaat het daarna over
.for (var n = 1; n <= 8; n++) {
        .var lv = LoadBinary("data/lumen/l" + n + ".prg")
        .errorif [lv.uget(0) | [lv.uget(1) << 8]] != LAADBUF, "L" + n + " heeft niet LAADBUF als laadadres"
}
.errorif d_eindcode > $0700, "drivecode raakt de BAM-buffer ($0700)"

// ---- de melding tijdens het laden --------------------------------------------------------------
// In multicolor-bitmap is een beeldpunt twee keer zo breed, dus elke letter van het font wordt twee
// cellen breed (elk bit -> een bitpaar) en ook twee cellen hoog (elke letterrij -> twee lijnen):
// letterrij 0-3 in bitmaprij 23, 4-7 in rij 24. Per letterrij kiest het bitpaar de kleur, zo krijgt de
// tekst hetzelfde goudverloop als de HUD: 01 = hoge schermnibble, 10 = lage, 11 = kleur-RAM.
.const MELDRIJ = 23
.const MELDKOL = [40 - 2 * [meldeind - meldtekst]] / 2
.const MELDSCHERM1 = [WIT << 4] | GEEL     // rij 23: letterrij 1 wit, 2 geel, 3 geel
.const MELDKLEUR1  = GEEL
.const MELDSCHERM2 = [GEEL << 4] | ORANJE  // rij 24: letterrij 4 geel, 5-6 oranje, 7 bruin
.const MELDKLEUR2  = BRUIN

// HUD-regels bewaren, kleuren voor rij 23-24 zetten, de letters groot in de bitmap
melding_aan: {
        jsr onder_wis                      // rij 23-24 van de bitmap is anders oud geheugen (strepen)
        ldx #39
bewaar: lda SCHERM + 920, x
        sta hudbewaar, x
        lda SCHERM + 960, x
        sta hudbewaar + 40, x
        lda #MELDSCHERM1
        sta SCHERM + 920, x
        lda #MELDSCHERM2
        sta SCHERM + 960, x
        lda #MELDKLEUR1
        sta KLEURRAM + 920, x
        lda #MELDKLEUR2
        sta KLEURRAM + 960, x
        dex
        bpl bewaar
        lda #<[BITMAP + MELDRIJ * 320 + MELDKOL * 8]
        sta zp_dst
        lda #>[BITMAP + MELDRIJ * 320 + MELDKOL * 8]
        sta zp_dst + 1
        ldx #0
letter: lda meldtekst, x                   // (schijf_begin zet hier de tekst neer)
        cmp #$ff
        bne teken
        rts
teken:  stx tmp3
        sta zp_src                         // letteradres = lettertype + code * 8
        lda #0
        sta zp_src + 1
        asl zp_src
        rol zp_src + 1
        asl zp_src
        rol zp_src + 1
        asl zp_src
        rol zp_src + 1
        lda zp_src
        clc
        adc #<lettertype
        sta zp_src
        lda zp_src + 1
        adc #>lettertype
        sta zp_src + 1
        lda zp_dst                         // zp_kk: de bitmapcellen van deze letter (eerst rij 23)
        sta zp_kk
        lda zp_dst + 1
        sta zp_kk + 1
        ldx #1                             // letterrij 1-7 (rij 0 is leeg)
rij:    cpx #4
        bne zelfde
        lda zp_dst                         // vanaf letterrij 4: bitmaprij 24
        clc
        adc #<320
        sta zp_kk
        lda zp_dst + 1
        adc #>320
        sta zp_kk + 1
zelfde: txa
        tay
        lda (zp_src), y
        sta tmp
        lsr
        lsr
        lsr
        lsr
        tay
        lda breed, y                       // linker vier punten -> linkercel
        and masker, x
        sta tmp2
        lda tmp
        and #$0f
        tay
        lda breed, y                       // rechter vier punten -> rechtercel
        and masker, x
        sta tmp
        ldy celrij, x
        lda tmp2
        sta (zp_kk), y
        iny
        sta (zp_kk), y
        tya
        clc
        adc #7
        tay
        lda tmp
        sta (zp_kk), y
        iny
        sta (zp_kk), y
        inx
        cpx #8
        bne rij
        lda zp_dst                         // twee cellen verder
        clc
        adc #16
        sta zp_dst
        bcc volgende
        inc zp_dst + 1
volgende:
        ldx tmp3
        inx
        jmp letter
}

// vier beeldpunten -> vier bitparen 11
breed:  .byte $00, $03, $0c, $0f, $30, $33, $3c, $3f, $c0, $c3, $cc, $cf, $f0, $f3, $fc, $ff
// per letterrij het bitpaar (dus de kleur): rij 1 = 01, 2-3 = 10/11 ... zie MELDSCHERM/MELDKLEUR
masker: .byte $00, $55, $aa, $ff, $55, $aa, $aa, $ff
// de eerste lijn van letterrij n in de cel (elke rij is twee lijnen hoog)
celrij: .byte 0, 2, 4, 6, 0, 2, 4, 6

// bitmaprij 23-24 weer leeg, de HUD-regels en hun kleuren terug (de IRQ zet ze zo weer in tekstmodus)
melding_uit: {
        jsr onder_wis
        ldx #79
terug:  lda hudbewaar, x
        sta SCHERM + 920, x
        lda #ZWART
        sta KLEURRAM + 920, x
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
meldeind:  .byte $ff
hitekst:   .text "SAVING HI-SCORE"
           .byte $ff
.errorif * - hitekst != meldeind + 1 - meldtekst, "de meldingen zijn even lang (MELDKOL)"
hudbewaar: .fill 80, 0

// ---- de topscore op de schijf ------------------------------------------------------------------
// Het bestand "LUMEN HI" (PRG, laadadres $5000) is 6 bytes: "LH", de topscore (3 bytes BCD, laag eerst)
// en een controlebyte. Op een nieuwe schijf staat het er niet: dan is de topscore 0.
// Met de snellader: de drivecode vindt het bij het opstarten in de directory (plek 9 van ts_tabel), het
// spel leest het als "bestand 9" en bewaart door die ene sector ter plekke te overschrijven. Zonder
// snellader (geen 1541, virtuele drive): lezen en bewaren met de KERNAL.
.const HIMERK1 = $4c                       // "LH" in PETSCII
.const HIMERK2 = $48
.const HILEN   = 6                         // zonder het laadadres
.const HIPLEK  = 2 * 8                     // LUMEN HI in ts_tabel

// Bij het opstarten, na schijf_voorbereiden (interrupts uit, $01 = $35): de topscore van de schijf.
hi_laden: {
        lda #$36
        sta $01
        jsr kies_drive
        lda #0
        sta hi_hoe
        lda drive_bekend                   // de snellader draait en de tabel is er
        beq kernal
        lda ts_tabel + HIPLEK
        beq klaar                          // geen LUMEN HI in de directory: topscore 0
        lda #$39                           // "9": plek 9 van de tabel
        sta naam + 1
        jsr snel_laden
        cmp #0
        bne kernal
        lda zp_dst                         // precies HILEN bytes?
        cmp #<[LAADBUF + HILEN]
        bne klaar
        lda zp_dst + 1
        cmp #>[LAADBUF + HILEN]
        bne klaar
        ldx #HILEN - 1
kopie:  lda LAADBUF, x
        sta hibuf + 2, x
        dex
        bpl kopie
        inc hi_hoe                         // 1 = met de snellader
        jsr hi_neem
        jmp klaar
kernal: lda #2
        sta hi_hoe                         // 2 = met de KERNAL
        jsr hi_kernal
klaar:  lda #$35
        sta $01
        rts
}

// Net als LOAD: kanaal 0 openen (de 1541 zoekt dan een PRG), lezen, sluiten. Hooguit 2 + HILEN bytes,
// dus een vreemd bestand met die naam kan niets overschrijven. Daarna het foutkanaal lezen: ook na
// "62, FILE NOT FOUND" stopt het lampje dan met knipperen.
hi_kernal: {
        lda #0
        sta ST
        lda drive
        jsr LISTEN
        lda #$f0                           // OPEN kanaal 0
        jsr SECOND
        lda ST
        bmi weg                            // geen apparaat
        jsr hi_naam
        jsr UNLSN
        lda #0
        sta ST
        sta hi_i
        lda drive
        jsr TALK
        lda #$60
        jsr TKSA
lees:   jsr ACPTR
        ldx hi_i
        sta hibuf, x
        inc hi_i
        lda ST                             // $40 = de laatste byte; $02 bij de eerste = niet gevonden
        bne op
        lda hi_i
        cmp #2 + HILEN
        bne lees
op:     jsr UNTLK
        lda #$e0                           // CLOSE kanaal 0
        jsr hi_kanaal
        lda hi_i
        cmp #2 + HILEN
        bne status
        jsr hi_neem
status: jmp lees_status
weg:    jmp UNLSN
}

// hibuf + 2.. is een goed record: dan is dat de topscore
hi_neem: {
        jsr hi_controle
        bcs uit
        ldx #2
over:   lda hibuf + 4, x
        sta hi, x
        dex
        bpl over
uit:    rts
}

// Na game over met een nieuwe topscore. Weet het spel waar LUMEN HI staat, dan alleen die sector
// overschrijven (hi_ter_plekke). Anders, of als daar iets anders staat: weggooien (S0:) en opnieuw
// bewaren, en daarna de tabel opnieuw ophalen, zodat het de volgende keer ter plekke kan. Mislukt het
// (schijf beveiligd, geen apparaat), dan gaat het spel gewoon door; hifout zegt wat de 1541 meldde
// ("??" = geen apparaat), hi_weg welke weg het nam. Vervangen met "@0:" doet het spel niet: daar zit in
// de 1541-DOS een bekende fout in.
hi_bewaren: {
        ldx #<hitekst
        ldy #>hitekst
        jsr schijf_begin
        lda #HIMERK1                       // het record: "LH", topscore, controle
        sta hibuf + 2
        lda #HIMERK2
        sta hibuf + 3
        ldx #2
rec:    lda hi, x
        sta hibuf + 4, x
        dex
        bpl rec
        jsr hi_som
        sta hibuf + 7
        ldx #HILEN - 1                     // en in LAADBUF: SAVE schrijft dat adres als laadadres, en
kopie:  lda hibuf + 2, x                   // de drivecode leest alleen bestanden die daar horen
        sta LAADBUF, x
        dex
        bpl kopie
        lda #$3f                           // "??": nog geen antwoord van de 1541
        sta hifout
        sta hifout + 1
        lda #0
        sta drive_bekend                   // de DOS gaat zijn buffers gebruiken, ook die van de snellader
        lda ts_tabel + HIPLEK
        beq weggooien
        jsr hi_ter_plekke
        bcc klaar
weggooien:
        lda #0
        sta hi_weg
        jsr kanaal15
        bcs klaar                          // geen apparaat
        lda #2
        sta hi_weg                         // 2 = weggooien en opnieuw bewaren
        lda #0                             // "S0:LUMEN HI"
        jsr hi_naam_vanaf
        jsr UNLSN
        jsr lees_status                    // "01, FILES SCRATCHED" (ook als het er niet was); 26 = beveiligd
        lda hifout
        cmp #$30
        bne klaar                          // dan ook niet bewaren
        lda #0
        jsr SETMSG
        lda #1
        ldx drive
        ldy #0
        jsr SETLFS
        lda #hinaam_eind - hinaam
        ldx #<hinaam
        ldy #>hinaam
        jsr SETNAM
        lda #<LAADBUF                      // SAVE van (zp_src) tot X/Y
        sta zp_src
        lda #>LAADBUF
        sta zp_src + 1
        lda #zp_src
        ldx #<[LAADBUF + HILEN]
        ldy #>[LAADBUF + HILEN]
        jsr SAVE
        jsr lees_status                    // "00, OK" als het gelukt is
        jsr hi_goed
        bne klaar
        lda #0                             // de snellader weer in de 1541 en de tabel opnieuw: nu met
        sta naam + 1                       // de plek van LUMEN HI (zonder snellader gebeurt er niets)
        jsr snel_laden
klaar:  jmp schijf_eind
}

// Z = 1: hifout is "00"
hi_goed: {
        lda hifout
        cmp #$30
        bne uit
        lda hifout + 1
        cmp #$30
uit:    rts
}

// LUMEN HI ter plekke overschrijven: de sector (spoor/sector uit ts_tabel) in een buffer van de 1541
// lezen (U1), nakijken of het echt ons bestand is (één sector: 00 09, laadadres $5000, "LH"), het record
// erin (B-P naar byte 4) en de sector terugschrijven (U2). Geen BAM of directory, dus snel; en wie intussen
// een andere diskette in de drive deed, krijgt daar niets op overschreven.
// C = 1: niet ons bestand (dan de gewone weg); C = 0: geschreven, het antwoord van de 1541 in hifout.
hi_ter_plekke: {
        lda #1
        sta hi_weg                         // 1 = ter plekke
        lda drive                          // OPEN kanaal 2: "#", een buffer in de 1541
        jsr LISTEN
        lda #$f2
        jsr SECOND
        lda #$23
        jsr CIOUT
        jsr UNLSN
        lda #$31                           // "U1 2 0 spoor sector"
        jsr hi_u
        jsr lees_status
        jsr hi_goed
        bne niet
        ldx #<[hibp0 - hicmd]              // "B-P 2 0" en de eerste 6 bytes lezen
        jsr hi_cmd
        lda #0
        sta ST
        lda drive
        jsr TALK
        lda #$62
        jsr TKSA
        lda #0
        sta hi_i
lees:   jsr ACPTR
        ldx hi_i
        cmp hikop, x
        bne anders
        inx
        stx hi_i
        cpx #6
        bne lees
        jsr UNTLK
        ldx #<[hibp4 - hicmd]              // "B-P 2 4" en het record erin
        jsr hi_cmd
        lda drive
        jsr LISTEN
        lda #$62
        jsr SECOND
        ldx #0
        stx hi_i
schrijf:
        lda hibuf + 2, x
        jsr CIOUT
        inc hi_i
        ldx hi_i
        cpx #HILEN
        bne schrijf
        jsr UNLSN
        lda #$32                           // "U2 2 0 spoor sector"
        jsr hi_u
        jsr lees_status                    // "00, OK", of bijvoorbeeld 26 (beveiligd)
        jsr dicht
        clc
        rts
anders: jsr UNTLK
niet:   jsr dicht
        sec
        rts
dicht:  lda #$e2                           // CLOSE kanaal 2
        jmp hi_kanaal
}
// zo begint de sector van LUMEN HI: geen volgende sector, laatste byte 9, laadadres $5000, "LH"
hikop:  .byte $00, $09, <LAADBUF, >LAADBUF, HIMERK1, HIMERK2

// LISTEN, SECOND A, UNLSN (bijvoorbeeld een kanaal sluiten)
hi_kanaal: {
        pha
        lda drive
        jsr LISTEN
        pla
        jsr SECOND
        jmp UNLSN
}

// "U1 2 0 t s" of "U2 2 0 t s" (A = "1" of "2") naar het commandokanaal; t/s van LUMEN HI
hi_u: {
        pha
        jsr kanaal15
        lda #$55                           // "U"
        jsr CIOUT
        pla
        jsr CIOUT
        ldx #<[hiu - hicmd]                // " 2 0 "
        jsr hi_tekst
        lda ts_tabel + HIPLEK
        jsr hi_getal
        lda #$20
        jsr CIOUT
        lda ts_tabel + HIPLEK + 1
        jsr hi_getal
        jmp UNLSN
}

// een commando uit hicmd (X = begin, $00 = eind) naar het commandokanaal
hi_cmd: {
        txa
        pha
        jsr kanaal15
        pla
        tax
        jsr hi_tekst
        jmp UNLSN
}

// tekst uit hicmd vanaf X tot de $00 met CIOUT (X wordt bewaard in hi_i: de KERNAL mag X gebruiken)
hi_tekst: {
        stx hi_i
lus:    ldx hi_i
        lda hicmd, x
        beq uit
        jsr CIOUT
        inc hi_i
        bne lus
uit:    rts
}

// A (0-99) als getal zonder voorloopnul met CIOUT
hi_getal: {
        ldx #$2f
tien:   inx
        sec
        sbc #10
        bcs tien
        adc #$3a                           // de rest + "0"
        pha
        cpx #$30
        beq een
        txa
        jsr CIOUT
een:    pla
        jmp CIOUT
}

// C = 0: hibuf (na het laadadres) is een goed record
hi_controle: {
        lda hibuf + 2
        cmp #HIMERK1
        bne fout
        lda hibuf + 3
        cmp #HIMERK2
        bne fout
        jsr hi_som
        cmp hibuf + 7
        bne fout
        ldx #2                             // en echte BCD: elke nibble 0-9
bcd:    lda hibuf + 4, x
        cmp #$a0
        bcs fout
        and #$0f
        cmp #10
        bcs fout
        dex
        bpl bcd
        clc
        rts
fout:   sec
        rts
}

// A = de controlebyte van de topscore in hibuf + 4..6
hi_som: {
        lda #$5a
        eor hibuf + 4
        eor hibuf + 5
        eor hibuf + 6
        rts
}

// de naam "LUMEN HI" naar de 1541 (of met A = 0: "S0:LUMEN HI"); LISTEN staat al
hi_naam:
        lda #hinaam - hiwis
hi_naam_vanaf: {
        sta hi_i
lus:    ldx hi_i
        lda hiwis, x
        jsr CIOUT
        inc hi_i
        lda hi_i
        cmp #hinaam_eind - hiwis
        bne lus
        rts
}

// Het foutkanaal lezen ("00, OK,00,00" of bijv. "26,WRITE PROTECT ON,..."); de eerste twee tekens in
// hifout. Daarna is de fout gemeld en stopt het lampje van de 1541 met knipperen. (Gebruikt hi_i.)
lees_status: {
        lda #0
        sta ST
        sta hi_i
        lda drive
        jsr TALK
        lda #$6f
        jsr TKSA
lus:    jsr ACPTR
        ldx hi_i
        cpx #2
        bcs verder
        sta hifout, x
verder: inc hi_i
        lda ST
        bne klaar
        lda hi_i
        cmp #60                            // nooit eindeloos
        bne lus
klaar:  jmp UNTLK
}

.encoding "petscii_upper"
hiwis:  .text "S0:"
hinaam: .text "LUMEN HI"
hinaam_eind:
hicmd:
hiu:    .text " 2 0 "
        .byte 0
hibp0:  .text "B-P 2 0"
        .byte 0
hibp4:  .text "B-P 2 4"
        .byte 0
.encoding "screencode_upper"
.errorif * - hicmd > 255, "hicmd past niet in X"
hibuf:  .fill 2 + HILEN, 0                 // laadadres + record
hi_i:   .byte 0
hifout: .byte 0, 0                         // de eerste twee tekens van het foutkanaal (PETSCII)
hi_hoe: .byte 0                            // opstarten: 0 = niets te lezen, 1 = met de snellader, 2 = de KERNAL
hi_weg: .byte 0                            // bewaren: 1 = ter plekke, 2 = weggooien + SAVE
