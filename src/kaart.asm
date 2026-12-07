// src/kaart.asm — LUMEN: geheugenkaart, constanten en zeropage
//
// De machine is helemaal van ons: BASIC en KERNAL staan uit ($01 = $35), de IRQ loopt via $fffe.
// VIC-bank 3 ($c000-$ffff). Wat de VIC moet zien staat daar; de rest van het RAM is vrij.
//
//   $0801-$4fff  programma + gecomprimeerd titelbeeld + sprites (de build bewaakt de grens)
//   $5000-$79ff  laadbuffer: het levelbeeld zoals het van de schijf komt (bestand L1..L8)
//   $7a00-$7d97  kleur-RAM van het beeld (rij 0-22): om terug te zetten waar de snijlijn liep
//   $7e00-$7eff  spoor: kolommen      $7f00-$7fff  spoor: rijen  (max. MAXSPOOR cellen)
//   $8100-$8fff  het veld: 46 rijen x 80 cellen, met een rij BEZET erboven en eronder
//   $9000        BEZET: de buur rechtsonder van cel (79, 45), voor is_rand
//   $9100-$92ff  stapel van de vloedvulling: rijen, kolommen (STAPELMAX zaadjes)
//   $a000-$bcbf  het beeld van dit level (bitmap, 23 tekenrijen) — onder de BASIC-ROM
//   $c000-$c3e7  scherm: rij 0-22 = bitmapkleuren, rij 23-24 = tekstregels (HUD)
//   $c3f8-$c3ff  spritepointers
//   $c400-$c7ff  spritevormen (pointer $10-$1f; $10-$1b in gebruik)
//   $c800-$c9ff  tekenset: het eigen font, schermcode $00-$3f, omgekeerd (tools/lettertype.py)
//   $ca00-$caff  sectorbuffer van de snellader
//   $e000-$ff3f  bitmap (onder de KERNAL-ROM; met $01 = $35 gewoon RAM)
//   $fffa-$ffff  NMI-/IRQ-vectoren

// ---- §13.10: VIC-waarden uit labeladressen ---------------------------------
.function screenToD018(addr)  { .return ((addr & $3fff) / $400) << 4 }
.function charsetToD018(addr) { .return ((addr & $3fff) / $800) << 1 }
.function bitmapToD018(addr)  { .return ((addr & $3fff) / $2000) << 3 }
.function toSpritePtr(addr)   { .return (addr & $3fff) / $40 }
.function toVicBank(addr)     { .return 3 - (addr >> 14) }

// SID-frequentie (PAL) van nootnummer n: n = 12 * octaaf + halve toon, A4 = 57 = 440 Hz
.function nootfreq(n) { .return min(65535, round(440 * pow(2, (n - 57) / 12) * 16777216 / 985248)) }

.const SCHERM    = $c000
.const SPRBLOK   = $c400
.const TEKENS    = $c800
.const BITMAP    = $e000
.const KLEURRAM  = $d800
.const KUNST     = $a000
.const SPOORX    = $7e00
.const SPOORY    = $7f00
.const VELDBLOK  = $8100
.const VELD      = $8150
.const STAPELR   = $9100                 // vloedvulling: rij van elk zaadje
.const STAPELK   = $9200                 // en de kolom
#if KLEINESTAPEL
.const STAPELMAX = 4                     // alleen om vl_herstel te testen (./build.sh lumen.asm -define KLEINESTAPEL)
#else
.const STAPELMAX = 255
#endif
.const LAADBUF   = $5000                 // een level van schijf: drie LZ-stromen (bitmap, scherm, kleur)
.const KLEURKOPIE = $7a00                // 920 bytes kleur-RAM van het beeld
.const SEKTORBUF = $ca00                 // snellader: één sector van 256 bytes
.const KOPIEOFS  = [KLEURKOPIE - KLEURRAM] & $ffff

.const D018_BITMAP = screenToD018(SCHERM) | bitmapToD018(BITMAP)      // $08
.const D018_TEKST  = screenToD018(SCHERM) | charsetToD018(TEKENS)     // $02

.const KW        = 80                    // cellen per rij (een cel = 4x4 beeldpunten)
.const KH        = 46                    // rijen
.const BINNEN    = [KW - 2] * [KH - 2]   // 3432 cellen binnen de rand
.const DOEL      = BINNEN * 3 / 4        // 2574 = 75 %
.const MAXSPOOR  = 250
.const SPLITRIJ  = 234                   // laatste lijn van bitmaprij 22: daarna tekst
.const ONDERRIJ  = 251                   // in de onderrand: terug naar bitmap
.const HUDLIJNEN = 15                    // kleurwissels in de HUD (zie hudlijn in lumen.asm)
.const SPELERTEMPO = 2                   // beelden per stap
.const LONTSTART = 25                    // stilstand (in stappen van 2 beelden) voor de lont gaat branden
.const AANTAL_LEVELS = 8
.const NVIJ      = 5                     // 0 = de kern, 1..4 = vonken (sprite 6 = de jager)

// het prisma (src/prisma.asm), in beelden
.const PR_WACHT   = 400                  // tot het volgende prisma (+ 0..255)
.const PR_DUUR    = 500                  // zo lang blijft het staan
.const PR_KNIPPER = 100                  // de laatste beelden knippert het snel
.const PR_AFSTAND = 12                   // niet dichter bij de speler dan dit (|dx| + |dy|)
.const STILDUUR   = 250                  // bevriezen: 5 seconden
.const MLDDUUR    = 150                  // de melding bij punten of een leven
.const PR_STIL    = 0                    // soorten
.const PR_PUNTEN  = 1
.const PR_LEVEN   = 2

.errorif DOEL != 2574, "DOEL hoort 2574 te zijn"
.const HOEKBUUR  = VELD + KH * KW + KW  // $9000: schuin rechtsonder van cel (79, 45), net na het veld
.errorif HOEKBUUR >= STAPELR, "veld past niet"
.errorif KLEURKOPIE + 920 > SPOORX, "kleurkopie past niet"
.errorif [KLEURKOPIE & $ff] != 0, "kleurkopie hoort op een paginagrens"

// toestanden van een cel
.const OPEN      = 0
.const BEZET     = 1
.const SPOOR     = 2
.const BEZOCHT   = $80

// spritepointers (blokken in de volgorde van tools/maakkunst.py)
.const PTR_SPELER  = toSpritePtr(SPRBLOK)
.const PTR_KERN    = PTR_SPELER + 1
.const PTR_VONK    = PTR_SPELER + 3
.const PTR_LONT    = PTR_SPELER + 5
.const PTR_SPELER2 = PTR_SPELER + 7
.const PTR_JAGER   = PTR_SPELER + 8
.const PTR_PRISMA  = PTR_SPELER + 10

// geluidseffecten (index in sfxtab)
.const SFX_TIK   = 0
.const SFX_VUL   = 1
.const SFX_DOOD  = 2
.const SFX_VANG  = 3
.const SFX_LONT  = 4
.const SFX_KLIK  = 5
.const SFX_PRISMA = 6

// melodieën
.const MZ_TITEL    = 0
.const MZ_KLAAR    = 1
.const MZ_GAMEOVER = 2

// berichten (src/data.asm) en titelteksten
.const BER_KLAAR   = 0
.const BER_GEHAALD = 1
.const BER_EXTRA   = 2
.const BER_OVER    = 3
.const BER_PAUZE   = 4
.const AANTAL_TEKSTEN = 9

// kleuren
.const ZWART = 0
.const WIT = 1
.const ROOD = 2
.const CYAAN = 3
.const PAARS = 4
.const GROEN = 5
.const BLAUW = 6
.const GEEL = 7
.const ORANJE = 8
.const BRUIN = 9
.const ROZE = 10
.const LGROEN = 13
.const LBLAUW = 14

// ---- zeropage (KERNAL staat uit: $02-$ff is vrij) --------------------------
.label zp_p      = $02      // veldwijzer
.label zp_bp     = $04      // bitmapwijzer
.label zp_ap     = $06      // beeldwijzer (bitmap - $4000)
.label vl_boven  = $08      // vloedvulling: het open stuk erboven heeft al een zaadje
.label vl_onder  = $09      // en eronder
.label zp_src    = $0c
.label zp_dst    = $0e
.label zp_t      = $10
.label zp_u      = $12
.label zp_mp     = $14
.label zp_mk     = $16      // masker van de cel in de bitmapbyte
.label zp_nmk    = $17
.label cc        = $18      // celkolom
.label cr        = $19      // celrij
.label tmp       = $1a
.label tmp2      = $1b
.label tmp3      = $1c
.label frame     = $1d
.label irqfase   = $1e
.label boven_d011 = $1f
.label boven_d016 = $20
.label boven_d018 = $21
.label onder_d011 = $22
.label onder_d016 = $23
.label onder_d018 = $24
.label inv       = $25      // invoer: bit0 op, 1 neer, 2 links, 3 rechts, 4 vuur
.label vorig     = $26
.label toets     = $27      // bit0 P, bit1 RUN/STOP
.label vorigtoets = $28
.label testinv   = $29      // <> 0: vervangt de invoer (voor de geautomatiseerde test)
.label px        = $2a
.label py        = $2b
.label nx        = $2c
.label ny        = $2d
.label tekent    = $2e
.label startx    = $2f
.label starty    = $30
.label slen      = $31
.label sptel     = $32
.label stiltel   = $33
.label lontaan   = $34
.label lontpos   = $35
.label lonttel   = $36
.label dood      = $37
.label gewonnen  = $38
.label doelst    = $39
.label richting  = $3a
.label geclaimd  = $3b      // 2 bytes
.label pct       = $3d
.label score     = $3e      // 3 bytes BCD, laag eerst
.label hi        = $41      // 3 bytes BCD
.label levens    = $44
.label level     = $45      // 0..7
.label levelbcd  = $46
.label ronde     = $47
.label vi        = $48
.label stappen   = $49
.label r0        = $4a
.label r1        = $4b
.label c0        = $4c
.label c1        = $4d
.label rnd       = $4e      // 2 bytes
.label spx       = $50      // 2 bytes: speler in beeldpunten
.label spy       = $52
.label msb       = $53
.label anim      = $54
.label muziek_aan = $55
.label druk      = $56      // nieuw ingedrukt (flank)
.label druktoets = $57
.label pr        = $58
.label ri        = $59
.label tekstnr   = $5a
.label titeltel  = $5b
.label doodtel   = $5c
.label zp_irq    = $5d      // 2 bytes, alleen voor de muziek in de IRQ
.label sfxnr     = $5f
.label a0        = $60      // rekenregisters voor het percentage
.label a1        = $61
.label a2        = $62
.label s0        = $63
.label s1        = $64
.label s2        = $65
.label wachttel  = $66
.label irq_a     = $67      // alleen voor de IRQ
.label irq_b     = $68
.label vulstart  = $69      // meting: beeldteller bij het begin van een vulling
.label vultijd   = $6a      // meting: duur van de laatste vulling in beelden
.label zp_kl     = $6b      // 2 bytes: kleur-RAM onder een cel
.label zp_kk     = $6d      // 2 bytes: dezelfde plek in KLEURKOPIE
.label laadfout  = $6f      // 0 = laatste level van schijf gelukt
.label geensnel  = $70      // 1 = de snellader vond geen 1541: voortaan de KERNAL
