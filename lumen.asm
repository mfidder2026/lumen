// lumen.asm — LUMEN: een eigen snij-en-claimspel voor de Commodore 64 (Kick Assembler 5.x, PAL)
//
// Het veld is donker. Je beweegt over de rand van het licht; met vuur ingedrukt snijd je een lijn het
// donker in. Sluit je de lijn op de rand, dan wordt alles aan de kant zonder de kern licht en zie je
// een stuk van het beeld. 75 % = level gehaald. De kern of een vonk die je lijn raakt kost een leven;
// sta je stil tijdens het snijden, dan brandt er een lont over je lijn naar je toe. Over de rand jaagt
// de jager: haalt die je in, dan ben je ook een leven kwijt.
//
// Ontwerp: docs/LUMEN.md. Beelden en sprites: tools/maakkunst.py (alles zelf getekend).
// Bouwen:  python3 tools/maakkunst.py && ./build.sh lumen.asm   -> build/lumen.prg + build/lumen.d64
// Testen:  python3 tools/speeltest.py

.cpu _6502
.encoding "screencode_upper"

#import "src/kaart.asm"

// diskette: het programma + de acht levelbeelden (tools/maakkunst.py) -> build/lumen.d64
// De levels staan met interleave 12: de snellader (src/schijf.asm) is ~0,1 s bezig met een sector
// (lezen, overdragen, volgende job); met 10 net te kort, dan kost elke sector een extra omwenteling.
// Het programma ook: L1 begint in de sectoren die het op zijn laatste spoor overlaat, en na interleave 10
// lagen die zo dat de snellader daar twee keer bijna een omwenteling wachtte. De KERNAL laadt het
// programma even snel met 12 als met 10 (gemeten: 42 s C64-tijd vanaf autostart).
.disk [filename="build/lumen.d64", name="LUMEN", id="26"] {
        [name="LUMEN", type="prg", interleave=12, segments="Default"],
        [name="L1", type="prg", interleave=12, prgFiles="data/lumen/l1.prg"],
        [name="L2", type="prg", interleave=12, prgFiles="data/lumen/l2.prg"],
        [name="L3", type="prg", interleave=12, prgFiles="data/lumen/l3.prg"],
        [name="L4", type="prg", interleave=12, prgFiles="data/lumen/l4.prg"],
        [name="L5", type="prg", interleave=12, prgFiles="data/lumen/l5.prg"],
        [name="L6", type="prg", interleave=12, prgFiles="data/lumen/l6.prg"],
        [name="L7", type="prg", interleave=12, prgFiles="data/lumen/l7.prg"],
        [name="L8", type="prg", interleave=12, prgFiles="data/lumen/l8.prg"],
}

BasicUpstart2(start)

*=$0810 "Code"

// ---------------------------------------------------------------- opstart
start: {
        sei
        cld
        ldx #$ff
        txs
        lda #$7f                           // CIA-interrupts uit en bevestigen
        sta $dc0d
        sta $dd0d
        lda $dc0d
        lda $dd0d
        lda #0
        sta $d01a
        sta $d015
        sta $d020
        sta $d021
        lda #$0b                           // beeld uit zolang we opbouwen
        sta $d011
        lda #$35                           // BASIC en KERNAL uit, I/O aan
        sta $01
        // het eigen font (tools/lettertype.py) omgekeerd naar $c800: in de HUD is de letter de
        // achtergrondkleur ($d021), die de IRQ per rasterlijn verandert; de rest van de cel is zwart
        ldx #0
kopie:  lda lettertype, x
        eor #$ff
        sta TEKENS, x
        lda lettertype + $100, x
        eor #$ff
        sta TEKENS + $100, x
        inx
        bne kopie
        lda $dd02
        ora #%00000011
        sta $dd02
        lda $dd00                          // VIC-bank 3; lees-wijzig-schrijf (seriële bus)
        and #%11111100
        ora #toVicBank(SCHERM)
        sta $dd00
        lda #<irq
        sta $fffe
        lda #>irq
        sta $ffff
        lda #<nmi
        sta $fffa
        lda #>nmi
        sta $fffb
        ldx #0                             // spritevormen naar $c400 (10 blokken, 3 pagina's)
spr:    lda sprdata, x
        sta SPRBLOK, x
        lda sprdata + $100, x
        sta SPRBLOK + $100, x
        lda sprdata + $200, x
        sta SPRBLOK + $200, x
        inx
        bne spr
        // zeropage-toestand
        lda #0
        sta frame
        sta irqfase
        sta testinv
        sta geensnel
        sta inv
        sta vorig
        sta toets
        sta vorigtoets
        sta muziek_aan
        sta hi
        sta hi + 1
        sta hi + 2
        lda #$a5
        sta rnd
        lda #$5a
        sta rnd + 1
        jsr schijf_voorbereiden            // drivecode en spoor/sector van de levels, nu de motor nog draait
        jsr hi_laden                       // de topscore van de schijf ("LUMEN HI"), als die er is
        jsr geluid_init
        jsr beeld_uit
        lda #D018_BITMAP
        sta boven_d018
        lda #$18
        sta boven_d016
        lda #D018_TEKST
        sta onder_d018
        lda #$08
        sta onder_d016
        lda #SPLITRIJ
        sta $d012
        lda $d011
        and #$7f                           // rasterbit 8 wissen
        sta $d011
        lda #1
        sta $d01a
        lda #$ff
        sta $d019
        cli
        jmp titel
}

// ---------------------------------------------------------------- raster-IRQ ($fffe)
// lijn 234: onder het speelveld naar tekstmodus voor de twee HUD-regels; daarna per rasterlijn een
// achtergrondkleur (het kleurverloop door de letters) en op lijn 251, in de onderrand, terug naar
// bitmap; beeldteller + geluid. Kost ongeveer 17 rasterlijnen per beeld.
irq: {
        pha
        txa
        pha
        tya
        pha
        cld                                // de hoofdlus rekent soms in BCD
        asl $d019
        lda irqfase
        bne onder
        // Omschakelen in lijn 235, onder het veld. Daar is alles zwart, in welke stand ook: bitmaprij 23 is
        // leeg (dus $d021, zwart), en in tekst zijn het kleur-RAM van rij 23 en $d021 allebei zwart, wat er
        // ook als tekenset staat. Volgorde: $d011 op tekst (die schrijfactie valt altijd vóór de badline-
        // pauze van lijn 235), $d018 op het font, en dan pas $d021 wit voor letterrij 1 (lijn 236); met het
        // font is letterrij 0 helemaal voorgrond, dus dan is $d021 nergens te zien. Na de pauze (tot cycle
        // 55) blijft hooguit 10 cycli werk over voor het beeld van lijn 236 begint.
        // Eerst schakelde de IRQ $d018 vóór $d011: daartussen las de VIC de bitmap uit $c000 (scherm-RAM),
        // een streepje rommel boven de HUD op een plek die met de IRQ-jitter verschoof.
        ldx onder_d011
        ldy #D018_TEKST                    // = onder_d018 (vast, zie start)
        lda #SPLITRIJ
wacht0: cmp $d012                          // wacht tot lijn 234 (de laatste van het veld) voorbij is
        beq wacht0
        stx $d011                          // tekst
        sty $d018                          // het font
        lda #WIT                           // = hudkleur: de kleur van letterrij 1 (lijn 236)
        sta $d021
        lda #$08                           // = onder_d016 (vast): maakt in tekst met zwart kleur-RAM
        sta $d016                          // niets uit, dus mag als laatste
        lda $d012                          // veel te laat (al in het volgende beeld)? geen verloop
        cmp #SPLITRIJ
        bcc onder
        ldy #1                             // (hudkleur 0 staat er al)
verloop:
        lda hudkleur, y
        ldx hudlijn, y
wacht:  cpx $d012                          // wacht tot lijn X + 1 begint; de schrijfactie valt
        bcs wacht                          // dan nog in de linkerrand (kolom 0 is altijd leeg)
        sta $d021
        iny
        cpy #HUDLIJNEN
        bne verloop
onder:  lda boven_d018
        sta $d018
        lda boven_d016
        sta $d016
        lda boven_d011
        sta $d011
        lda #0
        sta irqfase
        lda #SPLITRIJ
        sta $d012
        inc frame
        jsr geluid_speel
uit:    pla
        tay
        pla
        tax
        pla
        rti
}

nmi:    rti

// het kleurverloop door de HUD-letters (zelfde als VERLOOP_BOVEN/ONDER in tools/lettertype.py).
// Tekstrij 23 begint op lijn 235, rij 24 op 243; letterrij 0 is leeg (daar valt de badline).
hudlijn:  .fill 7, SPLITRIJ + 1 + i        // schrijven zodra lijn 236..242 begint: regel 1, letterrij 1-7
          .fill 7, SPLITRIJ + 9 + i        // lijn 244..250: regel 2
          .byte ONDERRIJ - 1               // lijn 251: weer zwart voor de bitmap
hudkleur: .byte WIT, GEEL, GEEL, GEEL, ORANJE, ORANJE, BRUIN
          .byte WIT, LGROEN, CYAAN, CYAAN, LBLAUW, LBLAUW, BLAUW
          .byte ZWART

beeld_uit: {
        lda #$2b                           // bitmap, DEN uit: het hele beeld blijft rand
        sta boven_d011
        lda #$0b
        sta onder_d011
        rts
}

beeld_aan: {
        lda #$3b                           // bitmap, beeld aan, 25 rijen, yscroll 3
        sta boven_d011
        lda #$1b                           // tekst
        sta onder_d011
        rts
}

wacht_beeld: {
        lda frame
wacht:  cmp frame
        beq wacht
        rts
}

// A = aantal beelden; vuur (flank) breekt af
wacht_n: {
        sta wachttel
lus:    jsr wacht_beeld
        jsr lees_invoer
        lda druk
        and #$10
        bne uit
        dec wachttel
        bne lus
uit:    rts
}

// ---------------------------------------------------------------- titel
titel: {
        jsr beeld_uit
        jsr wacht_beeld
        jsr wacht_beeld
        lda #0
        sta $d015
        lda #0
        jsr laad_beeld
        jsr kleur_init
        jsr onthul_alles
        lda #0
        sta tekstnr
        sta titeltel
        jsr titel_hud
        jsr beeld_aan
        ldx #MZ_TITEL
        jsr muziek_start
lus:    jsr wacht_beeld
        jsr lees_invoer
        inc titeltel
        lda titeltel
        cmp #150
        bne geentekst
        lda #0
        sta titeltel
        inc tekstnr
        lda tekstnr
        cmp #AANTAL_TEKSTEN
        bcc nieuw
        lda #0
        sta tekstnr
nieuw:  jsr titel_hud
geentekst:
        lda druk
        and #$10
        beq lus
        jsr muziek_stop
        lda #SFX_KLIK
        jsr sfx
        jmp nieuw_spel
}

// ---------------------------------------------------------------- spelverloop
nieuw_spel: {
        lda #0
        sta score
        sta score + 1
        sta score + 2
        sta level
        sta ronde
        lda #1
        sta levelbcd
        lda #3
        sta levens
        jmp level_start
}

level_start: {
        jsr beeld_uit
        jsr wacht_beeld
        jsr wacht_beeld
        lda #0
        sta $d015
        jsr laad_level
        jsr beeld_aan
        jsr sprites_zetten
        ldx #BER_KLAAR
        jsr hud_bericht
        lda #100
        jsr wacht_n
        jsr hud_teken
#if DIAG
        jsr diag_toon
#endif
        jmp spel_lus
}

spel_lus: {
lus:    jsr wacht_beeld
        jsr lees_invoer
        lda druktoets
        and #1
        beq geenpauze
        jsr pauze
geenpauze:
        lda toets
        and #2
        beq door
        jsr muziek_stop
        jmp titel
door:   jsr speler_stap
        lda dood
        bne sterft
        jsr lont_stap
        lda dood
        bne sterft
        jsr vijanden_stap
        lda dood
        bne sterft
        jsr jager_stap
        lda dood
        bne sterft
        jsr prisma_stap
        jsr sprites_zetten
        lda gewonnen
        bne klaar
        jmp lus
sterft: jmp doodgaan
klaar:  jmp level_klaar
}

pauze: {
        ldx #BER_PAUZE
        jsr hud_bericht
lus:    jsr wacht_beeld
        jsr lees_invoer
        lda druktoets
        and #1
        beq lus
        jmp hud_teken
}

doodgaan: {
        jsr sprites_zetten
        lda #SFX_DOOD
        jsr sfx
        lda #60
        sta doodtel
lus:    jsr wacht_beeld
        lda doodtel
        and #7
        tax
        lda doodkleur, x
        sta $d027
        lda doodtel
        and #4
        beq zwart
        lda #ROOD
zwart:  sta $d020
        dec doodtel
        bne lus
        lda #0
        sta $d020
        lda #WIT
        sta $d027
        jsr wis_spoor
        jsr jager_weg                      // de jager zo ver mogelijk weg
        lda #0
        sta dood
        sta tekent
        sta lontaan
        sta stiltel
        dec levens
        jsr hud_getallen
        jsr sprites_zetten
        lda levens
        bne verder
        jmp game_over
verder: lda #40
        jsr wacht_n
        jmp spel_lus
}
doodkleur: .byte WIT, GEEL, ORANJE, ROOD, PAARS, ROOD, ORANJE, GEEL

// De 1541 alvast laten aanlopen voor het volgende level (zie schijf_vooruit): meteen bij "level gehaald",
// zodat hij al draait als je de melding met vuur overslaat, en VOORUIT beelden voor het einde van de
// melding nog eens. Zonder onze drivecode in de 1541 (KERNAL, andere drive) gebeurt er niets.
.const VOORUIT = 60

motor_vooruit: {
        ldx level
        inx
        cpx #AANTAL_LEVELS
        bcc zelfde
        ldx #0
zelfde: jmp schijf_vooruit
}

level_klaar: {
        lda #0
        sta $d015
        ldx #MZ_KLAAR
        jsr muziek_start
        jsr motor_vooruit                  // de 1541 laat de motor na een job ~4 s draaien
        jsr onthul_wipe
        // bonus: 1000 punten per procent boven 75
        lda pct
        sec
        sbc #75
        beq geenbonus
        bcc geenbonus
        tax
bonus:  jsr score_1000
        dex
        bne bonus
geenbonus:
        ldx #BER_GEHAALD
        lda pct
        cmp #90
        bcc geenleven
        lda levens
        cmp #9
        bcs geenleven
        inc levens
        ldx #BER_EXTRA
geenleven:
        stx tmp3
        jsr hud_teken
        ldx tmp3
        jsr hud_bericht
        lda #250 - VOORUIT
        jsr wacht_n
        lda druk                           // vuur: meteen laden (de motor draait nog van het begin)
        and #$10
        bne laden
        jsr motor_vooruit                  // anders nog eens, want na ~4 s gaat hij uit
        lda #VOORUIT
        jsr wacht_n
laden:  jsr muziek_stop
        // volgend level; na het laatste opnieuw, maar sneller
        inc level
        lda level
        cmp #AANTAL_LEVELS
        bcc zelfde
        lda #0
        sta level
        inc ronde
zelfde: sed
        lda levelbcd
        clc
        adc #1
        sta levelbcd
        cld
        jmp level_start
}

game_over: {
        lda #0
        sta $d015
        sta hinieuw
        // nieuwe topscore? (alleen hoger: gelijk hoeft niet op de schijf)
        lda score + 2
        cmp hi + 2
        bcc geenhi
        bne nieuwhi
        lda score + 1
        cmp hi + 1
        bcc geenhi
        bne nieuwhi
        lda score
        cmp hi
        bcc geenhi
        beq geenhi
nieuwhi:
        lda score
        sta hi
        lda score + 1
        sta hi + 1
        lda score + 2
        sta hi + 2
        inc hinieuw
geenhi: jsr hud_getallen
        ldx #BER_OVER
        jsr hud_bericht
        ldx #MZ_GAMEOVER
        jsr muziek_start
        lda #250 - VOORUIT
        jsr wacht_n
        lda hinieuw                        // straks bewaren: de motor alvast aan en de kop op het spoor
        beq wacht                          // van LUMEN HI (plek 9; nog onbekend: de directory, ook goed)
        ldx #8
        jsr schijf_vooruit
wacht:  lda #VOORUIT
        jsr wacht_n
        jsr muziek_stop
        lda hinieuw
        beq naar_titel
        jsr hi_bewaren                     // op de schijf ("SAVING HI-SCORE")
        inc hinieuw                        // 2: bewaren gedaan (de testdriver wacht hierop)
naar_titel:
        jmp titel
}
hinieuw: .byte 0                           // 1 = nieuwe topscore, 2 = en geprobeerd te bewaren

laad_level: {
        lda level
        clc
        adc #1
        jsr laad_beeld
#if DIAG
        jsr diag_meet
#endif
        jsr bitmap_wis
        jsr kleur_init
        jsr veld_init
        jsr veld_teken
        jsr speler_init
        jsr vijanden_init
        jsr jager_init
        jsr prisma_init
        jsr sprites_init
        jmp hud_teken
}

#import "src/veld.asm"
#import "src/speler.asm"
#import "src/vijand.asm"
#import "src/jager.asm"
#import "src/scherm.asm"
#import "src/prisma.asm"
#import "src/geluid.asm"
#import "src/data.asm"
#import "src/schijf.asm"
#if DIAG
#import "src/diag.asm"
#endif

// ---------------------------------------------------------------- titelbeeld en sprites (levels: L1..L8 op de schijf)
titeldata: .import binary "data/lumen/titel.lz"
sprdata:   .import binary "data/lumen/sprites.bin"
lettertype: .import binary "data/lumen/font.bin"   // schermcode $00-$3f, rechtop (1 = letter)

.errorif * > LAADBUF, "programma loopt de laadbuffer in"
.errorif lettertype - sprdata > $300, "spritevormen passen niet in de drie pagina's die start kopieert"
