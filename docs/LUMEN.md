# LUMEN — ontwerp en stand van zaken

**Wat:** een eigen snij-en-claimspel (Qix-genre) voor de Commodore 64, in 6502-assembly met Kick
Assembler 5.x, PAL. Geen omzetting van een bestaand spel: naam, beelden, sprites, levels, muziek en
regels zijn voor dit project gemaakt. Bouwen gaat met `build.sh` (Kick Assembler), testen met
`tools/speeltest.py` in VICE; GitHub Actions bouwt bij elke push de diskette en maakt bij een tag een
release (zie "Bouwen en testen").

## Het spel

- Het veld is donker. Je staat op de rand van het licht (het begint als een lijst rond het veld).
- **Vuur + richting** het donker in: je snijdt een witte lijn. Je hoeft vuur alleen bij de eerste stap
  vast te houden.
- Kom je terug op het licht, dan wordt alles aan de kant **zonder de kern** licht: daar verschijnt een
  stuk van het beeld. Vonken die in dat stuk zitten, zijn gevangen (2000 punten).
- **75 %** licht = level gehaald. Elk procent daarboven = 1000 punten bonus; vanaf 90 % een extra leven.
- Een leven kwijt als de kern of een vonk je lijn of je marker raakt terwijl je snijdt, of als de
  **lont** je inhaalt. Die gaat branden als je tijdens het snijden 1 seconde stilstaat, en loopt vanaf
  het begin van je lijn naar je toe. Weer bewegen dooft hem.
- Over de rand loopt de **jager**, een knipperende ster. Staat hij op jouw cel, dan ben je ook een leven
  kwijt; op de rand ben je dus niet meer vanzelf veilig. Snijden brengt je bij hem weg: in het donker en
  op je lijn komt hij niet (zie "De jager" hieronder).
- Af en toe verschijnt een **prisma** in het donker, een geslepen steentje. Claim het stuk waar het in
  staat en je krijgt wat zijn kleur belooft: **lichtblauw** = de kern, de vonken en de jager bevriezen
  5 seconden, **geel** = 5000 punten, **groen** = een leven erbij. Na 10 seconden knippert het weg (zie
  "Het prisma" hieronder).
- De **topscore** blijft bewaard: na game over met een nieuwe topscore schrijft het spel hem op de
  diskette (bestand `LUMEN HI`), bij het opstarten leest het hem terug (zie "De topscore op de schijf").
- 8 levels met elk een eigen beeld; daarna opnieuw, sneller. Per level meer en snellere vonken (hooguit
  vier) en een snellere jager.
- Besturing: joystick poort 2, de cursortoetsen (pijltjes) of W A S D, met SPATIE als vuur. P = pauze,
  RUN/STOP = terug naar de titel.

## Scherm

| Deel | Hoe |
|---|---|
| Speelveld | multicolor bitmap, tekenrij 0–22 (184 lijnen), VIC-bank 3, bitmap `$e000` |
| Kleuren per vakje van 4×8 | `%00` = zwart (het donker), `%01`/`%10` = twee kleuren uit het scherm-RAM, `%11` = kleur-RAM (een derde eigen kleur per vakje) |
| Snijlijn | code `%11`; zolang de lijn door een vakje loopt is het kleur-RAM daar wit, daarna komt de beeldkleur terug uit `KLEURKOPIE`. Lichte beeldpunten met `%11` in zo'n vakje krijgen zolang de naaste andere kleur van het vakje, tenzij wit er het dichtst bij ligt (zie hieronder) |
| HUD | twee tekstregels (rij 23–24) in het eigen font (`$c800`), met een kleurverloop door de letters |
| Split | raster-IRQ op lijn 234; in lijn 235 → tekstmodus (`$d011`, dan `$d018 = $02`, dan `$d021`), dan per lijn `$d021`, op lijn 251 → bitmap (`$d018 = $08`) |
| Sprites | 0 = speler, 1 = de kern (multicolor, 2×2 vergroot), 2–5 = vonken, 6 = de jager, 7 = de lont als die brandt, anders het prisma |

### Het font

`tools/lettertype.py` bevat een eigen 8×8-font (schermcodes `$00`–`$3f`): vet en hoekig, staanders van
twee beeldpunten, afgeschuinde hoeken bij ronde letters, een doorgestreepte nul, en cursief met één trede
(de bovenste drie rijen een punt naar rechts). Elke letter is 7 hoog; rij 0 blijft leeg.

- **HUD:** het font staat *omgekeerd* in de tekenset en het kleur-RAM van rij 23–24 is zwart. De letter
  zelf is dus de achtergrondkleur, en die zet de IRQ per rasterlijn uit een tabel (`hudkleur`): goud
  (wit → geel → oranje → bruin) voor de bovenste regel, ijs (wit → cyaan → lichtblauw → blauw) voor de
  onderste. De wissel valt in de linkerrand (kolom 0 is altijd leeg); op letterrij 0, de badline, is
  niets van de letter te zien. Kost ongeveer 17 rasterlijnen per beeld.
- **Laadmelding:** in multicolor-bitmap wordt elke letter twee cellen breed en twee hoog (elk bit een
  bitpaar, elke rij twee lijnen); per letterrij kiest het bitpaar een van de drie celkleuren, zo krijgt
  ook `LOADING LEVEL n` het goudverloop.
- `python3 tools/lettertype.py` maakt `data/lumen/font.bin` en een voorbeeld `build/font-voorbeeld.png`.

De oude engine liet `$d018` in beide helften gelijk; met de bitmapbit aan las de tekstmodus de tekens
dan uit `$e800` (midden in de bitmap) en werd de HUD rommel. Hier krijgt elke helft zijn eigen waarde.

**De omschakeling** (sinds 9 dec 2026): de IRQ wacht tot lijn 234, de laatste van het veld, voorbij is en
schakelt in lijn 235. Daar is alles zwart, in welke stand ook: bitmaprij 23 is leeg, en in tekst zijn het
kleur-RAM van rij 23 en `$d021` allebei zwart, welke tekenset er ook staat. De volgorde is `$d011` (tekst;
die schrijfactie valt altijd vóór de badline-pauze van lijn 235), `$d018` (het font), en dan pas `$d021`
wit voor letterrij 1. Met het font is letterrij 0 helemaal voorgrond, dus `$d021` is dan nergens te zien.
Na de pauze (tot cycle 55) blijft hooguit 10 cycli werk over voor lijn 236 begint. Eerst schreef de IRQ
`$d018` vóór `$d011`; daartussen las de VIC de bitmap uit `$c000` (scherm-RAM). Dat gaf een streepje
rommel boven de HUD, op een plek die met de IRQ-jitter verschoof: het knipperen dat op de C64 Ultimate
opviel. In VICE nagemeten over 30 beelden: lijn 234 en 235 altijd schoon, letterrij 1 in 29 beelden
helemaal; één keer, met veel sprites op lijn 236 (sprite-DMA), begon hij twee tekens later.

## Het veld als cellen

80 × 46 cellen van 4×4 beeldpunten (een halve multicolorbyte breed, vier lijnen hoog), één byte per cel
op `$8150`, met een rij `BEZET` erboven en eronder zodat buren nooit buiten de tabel vallen. De twee
schuine buren daarbuiten, linksboven van (0, 0) en rechtsonder van (79, 45), zijn ook `BEZET` (`$80ff`
en `$9000`).

| Toestand | Betekenis | Tekenen |
|---|---|---|
| `OPEN` (0) | donker | nibble `%00 %00` |
| `BEZET` (1) | licht | nibble uit het levelbeeld op `$a000` |
| `SPOOR` (2) | de lijn die je nu snijdt | nibble `%11 %11`, kleur-RAM van dat vakje wit |
| `BEZOCHT` ($80) | alleen tijdens de vloedvulling | — |

- **Rand:** een bezette cel met een open buur (ook schuin). Alleen daarover mag je lopen.
- **Claimen:** lijn → `BEZET`; dan een vulling vanuit de cel onder de kern over open cellen (`vloed`),
  en elke open cel die niet bereikt is wordt licht (`claim_scan`).
  - `vloed` vult regel voor regel: een stapel zaadjes (rij, kolom; `$9100`/`$9200`, 255 plaatsen); per
    zaadje de hele open strook in die rij, en in de rij erboven en eronder één zaadje per open stuk dat
    eraan grenst. Ongeveer 50 cycli per cel, de breedte-eerst-vulling van eerst kostte er 215. Met
    alleen lijnen in het veld wordt de stapel hooguit ~30 diep (nagebootst op 400 velden). Raakt hij toch
    vol, dan wordt het zaadje overgeslagen en zoekt `vl_herstel` daarna elke open cel naast een bezochte
    op als nieuw zaadje; te testen met `./build.sh lumen.asm -define KLEINESTAPEL` (stapel van 4).
  - `claim_scan` tekent twee nieuwe cellen naast elkaar in dezelfde bitmapbyte in één keer
    (`teken_paar`: vier bytes kopiëren in plaats van twee keer maskeren).
  - De punten komen er pas aan het eind bij (`punten_bij`): het aantal nieuwe cellen in één keer naar
    BCD en × 10 bij de score, in plaats van per cel een BCD-optelling.
- **Lichte buren van de lijn:** een vakje van 4×8 is 2×2 cellen. Gaat de lijn erdoor, dan wordt het
  kleur-RAM wit en zouden de lichte beeldpunten met code `%11` daar mee wit worden. `toon_spoor` kiest
  daarom de eerste keer per vakje (`vervanger`): van wit, zwart en de twee kleuren uit het scherm-RAM de
  kleur die het dichtst bij de beeldkleur ligt (tabel `afstand`: de Lab-afstand van de omzetter, 256
  bytes, berekend door de assembler). Is dat niet wit, dan krijgen die beeldpunten in de lichte cellen
  van het vakje zolang die code (`vakje_licht`). `kleur_terug` (bij sluiten en wissen) zet het kleur-RAM
  terug en tekent die cellen dan opnieuw uit het beeld.
- **Meting** (monitor-stopwatch, met de IRQ erbij): een klein vak (204 cellen licht, de kern vult er
  3228) kost 16,6 beelden, eerst 45,4; een groot vak (1700 cellen licht) 18,3, eerst 49,6. Daarvan bij
  het kleine vak 9,0 de vulling en 5,6 het claimen, bij het grote 5,1 en 10,9; de lijn zelf 2.

## De jager

`src/jager.asm`. Hij staat op een cel en loopt net als de speler cel voor cel, maar alleen over
randcellen (`is_rand`); in het donker en op de snijlijn komt hij niet.

- **Lopen:** kandidaten zijn rechtdoor en de twee zijwegen, alleen randcellen. Is er maar één, dan neemt
  hij die. Zijn er meer, dan meestal de cel die het dichtst bij de speler ligt (|dx| + |dy|, bij gelijk
  rechtdoor) en een op de vier keer een willekeurige; zo loopt hij ook eens een uitstekend stuk licht in
  en blijft hij niet tussen twee keuzes heen en weer gaan. Terug alleen als er geen kandidaat is. Kan
  hij ook niet terug (de snijlijn heeft zijn stuk rand van het donker afgesloten), dan wacht hij.
- **Snelheid:** in zestienden van een cel per beeld (de speler: 8): level 1–8 = 4, 4, 5, 5, 6, 6, 7, 7,
  elke ronde 1 meer, hooguit 8. Even snel als de speler, nooit sneller.
- **Raken:** voor en na elke stap van de jager wordt vergeleken met de cel van de speler; zo telt het ook
  als jij op hem stapt of als jullie langs elkaar heen willen.
- **Na een vulling:** ligt zijn cel niet meer aan het donker, dan springt hij naar de randcel van de net
  gesloten lijn die het dichtst bij hem ligt (die lijn grenst altijd aan het donker dat overbleef), maar
  niet binnen 6 cellen van de speler. Gemeten: 13.651 cycli (0,7 beeld) voor een lijn van 44 cellen, dus
  hooguit ongeveer 4 beelden voor de langste lijn (250).
- **Na een leven kwijt:** naar de randcel die het verst van de speler ligt (het hele veld door,
  `jager_zoek`; bij 57 % licht 17,6 beelden, in de pauze na het knipperen). Ving hij je op de rand, dan blijf je staan waar je stond (`wis_spoor` zet je alleen terug
  als je aan het snijden was).
- Knippert tussen wit, geel, oranje, rood en zwart, zodat hij op elk stuk beeld te zien is. Er zijn maar
  acht sprites; voor de jager gaat de vijfde vonk eraf.

## Het prisma

`src/prisma.asm`, de getallen in `src/kaart.asm` (`PR_...`, `STILDUUR`).

- **Komen en gaan:** 400–655 beelden (8–13 s) na het vorige verschijnt er een op een willekeurige open
  cel, niet tegen de rand (kolom 2–77, rij 2–43) en minstens 12 cellen (|dx| + |dy|) van de speler. Het
  blijft 500 beelden (10 s) staan; de laatste 100 knippert het snel aan en uit, dan is het weg en begint
  het wachten opnieuw. De plek komt uit `rnd_vers` (acht keer `rnd8`): `rnd8` schuift maar één bit per
  keer, en twee getallen direct na elkaar zouden de prisma's op een schuine lijn zetten.
- **Soort:** 4 op 8 bevriezen (lichtblauw), 3 op 8 punten (geel), 1 op 8 een leven (lichtgroen). Het
  knippert in die kleur, om de 32 beelden even wit.
- **Pakken:** na elke vulling kijkt `prisma_claim` naar zijn cel. Is die licht (het stuk is geclaimd, of
  je lijn liep er zelf overheen), dan is het van jou: een eigen geluid en een melding van 14 tekens in de
  HUD op de plek van `GOAL 75%` (`FROZEN!`, `BONUS 5000!`, `EXTRA LIFE!`), die na 3 s (bevriezen: 5 s)
  weer `GOAL 75%` wordt. Met 9 levens krijg je bij groen de punten. Gaat de lijn eroverheen maar wordt
  die gewist (lont, een leven kwijt), dan blijft het prisma gewoon staan.
- **Bevriezen:** zolang `bevroren` loopt, bewegen de kern, de vonken en de jager niet, maar raken ze nog
  wel: snijd je door een bevroren vonk, dan ben je een leven kwijt. Ze worden ijsblauw (kern lichtblauw
  met witte stekels en een blauw oog); daarna zet `sprites_init` de gewone kleuren terug. De lont brandt
  gewoon door.
- **Sprite 7:** de lont en het prisma delen die. Brandt de lont, dan is het prisma zolang onzichtbaar.

## Geheugen

| Adres | Inhoud |
|---|---|
| `$0801–$4c89` | programma + drivecode + gecomprimeerd titelbeeld + sprites + font (grens: `$5000`) |
| `$5000–$79ff` | laadbuffer: het levelbeeld zoals het van de schijf komt |
| `$7a00–$7d97` | kleur-RAM van het beeld (`KLEURKOPIE`), om onder de snijlijn terug te zetten |
| `$7e00–$7fff` | de lijn: kolommen en rijen (max. 250 cellen) |
| `$80ff` | `BEZET`: de buur linksboven van cel (0, 0), voor `is_rand` |
| `$8100–$8fff` | het veld |
| `$9000` | `BEZET`: de buur rechtsonder van cel (79, 45), voor `is_rand` |
| `$9100–$92ff` | stapel van de vulling (rijen, kolommen); `$9300–$9fff` is vrij |
| `$a000–$bcbf` | het beeld van het huidige level (onder de BASIC-ROM) |
| `$c000–$c7ff` | scherm, spritepointers, spritevormen (12 van de 16 blokken) |
| `$c800–$c9ff` | tekenset: het eigen font, omgekeerd |
| `$ca00–$caff` | sectorbuffer van de snellader |
| `$e000–$ff3f` | bitmap (onder de KERNAL-ROM) |

BASIC en KERNAL staan uit (`$01 = $35`); de IRQ loopt via `$fffe`, het toetsenbord wordt zelf via de
CIA-matrix gelezen.

## Diskette en laden

De negen beelden samen zijn ongeveer 43 KB gecomprimeerd; dat past niet naast het spel in het geheugen.
Daarom staat alleen het titelbeeld in het programma en laadt het spel bij elk level het bestand `L1`..`L8`
van de diskette (`build/lumen.d64`, gemaakt door de `.disk`-regel in `lumen.asm`).

- `laad_schijf` (`src/schijf.asm`): muziek stil, raster-IRQ en sprites uit, `$01 = $36` (KERNAL aan, BASIC
  blijft uit zodat `$a000` RAM blijft), dan eerst de snellader, anders `SETLFS`/`SETNAM`/`LOAD` van het
  apparaat waar het spel vandaan kwam (`$ba`, anders 8), daarna alles terug. Lukt het laden niet
  (`laadfout` = 1), dan speel je dat level op het titelbeeld. Bij het opstarten zet
  `schijf_voorbereiden` de snellader alvast klaar (zie hieronder).
- Tijdens het laden blijft het vorige beeld staan (titel of het net gehaalde level) met onderin
  `LOADING LEVEL n`. Een raster-split kan dan niet (de KERNAL houdt interrupts tegen, en de snellader
  telt cycli), dus het hele scherm is even multicolor-bitmap en de melding staat groot in bitmaprij 23–24
  (`melding_aan`); de HUD-regels gaan zolang opzij en komen daarna terug (`melding_uit`).
- Een beeldbestand = drie LZ-stromen achter elkaar: bitmap → `$a000`, schermkleuren → `$c000` (rij 0–22),
  kleur-RAM → `KLEURKOPIE`. `kleur_init` zet die kopie in het kleur-RAM.

### De snellader

1. **Bij het opstarten** (`schijf_voorbereiden`, beeld en interrupts nog uit) stuurt de C64 de drivecode
   (489 bytes, `M-W` in blokken van 32) naar `$0500` in de 1541 en start die met `M-E`, nog via de
   KERNAL. Die code leest de hele directory en stuurt spoor en sector van `L1`..`L8` terug (`ts_tabel`),
   en van `LUMEN HI` (zie "De topscore op de schijf").
   De motor draait dan nog van het laden van LUMEN; het scherm blijft ~1,5 s langer zwart.
2. **Bij elk level** kijkt de C64 met `M-R` of het merkteken aan het eind van de drivecode er nog staat
   (`drive_merk`) en stuurt dan alleen het levelcijfer, spoor en sector (3 bytes, `drive_param`) en `M-E`:
   samen minder dan 0,1 s. `drive_bekend` is alleen 1 na een geslaagde snelle lading; na een terugval op
   de KERNAL (die gebruikt de buffers van de 1541 zelf) of als het merkteken weg is (de 1541 is gereset),
   gaat de hele code opnieuw.
3. De drivecode zet de ATN-interrupt van VIA1 uit, meldt *bezig* (CLK laag), laat een zoekjob van
   `d_motor` (zie 6) eerst afmaken en leest dan meteen de eerste sector op het spoor en de sector van de C64 (jobqueue van de DOS, buffer `$0300`, tot vijf pogingen).
   Is het spoor 0, of staat daar geen levelbestand (laadadres niet `$5000`, bijvoorbeeld een andere
   diskette), dan zoekt hij toch in de directory en stuurt een nieuwe tabel mee. Mislukt een sector, dan
   leest eerst een zoekjob (`$B0`) de ID van de schijf uit een sectorkop en neemt de 1541 die over
   (`$16/$17` → `$12/$13`): na een reset van de 1541 staat daar 0 en weigert hij elke sector.
4. Per blok: *klaar* (DATA laag) en een statusbyte: 0 = er volgt een sector (256 bytes en een
   controlebyte, zie hieronder), 1 = de tabel (18 bytes), `$ff` = niet gevonden of leesfout. Elke byte
   gaat in vier keer twee bits over DATA en CLK; de C64 geeft de maat met ATN. De 1541 zet ATNA bij elke
   schrijfactie gelijk aan de ATN-stand (anders trekt hij DATA zelf laag) en antwoordt uiterlijk 13 cycli
   na een wissel; de C64 leest pas na 28 cycli (tot 9 dec 2026: 20).
   Badlines maken de C64 alleen trager, dus het scherm mag aan blijven. Na de laatste byte wacht de 1541
   150 cycli voor hij weer *bezig* meldt: de C64 moet het laatste bitpaar nog kunnen lezen (een badline of
   NMI kan dat ~80 cycli uitstellen). Zonder die pauze ging 1 op de ~5000 bytes mis, telkens de laatste
   van een sector. Na de tabel wacht de C64 zelf 500 cycli: dat laatste bitpaar kan op *klaar* lijken.
   **Controlebyte:** de drive rekent de EOR van de 256 bytes uit voor hij de sector stuurt en stuurt die
   er direct achteraan. Klopt hij bij de C64 niet, dan telt `slecht` op; de C64 ontvangt de rest van het
   bestand gewoon (anders blijft de 1541 op de bus wachten), geeft dan `geensnel = 1` en laat de KERNAL het
   bestand opnieuw laden. Voortaan laadt het spel dan meteen met de KERNAL. Aanleiding: op een C64
   Ultimate kwam level 1 met de snellader kapot binnen (testversie `-define DIAG`: `E0S0B1 T+L-K-`),
   terwijl VICE (PAL en NTSC, echte 1541) foutloos laadt. Waarom precies is daar nog niet bekend.
   De variabelen van de drivecode (`d_tabel`, `d_ier`, `d_poging`) staan nu in buffer 1 (`$0400`): de DOS
   gebruikt die niet zolang onze code loopt, en ze hoeven niet tot de volgende keer te blijven. Zo was er
   plek voor de controlebyte; de drivecode eindigt nu op `$06f7`.
5. De C64 schrijft altijd naar `LAADBUF` en nooit voorbij `$79ff`; na de laatste sector geeft de
   drivecode de bus vrij en keert terug naar de DOS. De code blijft in buffer 2 en 3 staan voor het
   volgende level.
6. **Motor alvast aan** (`schijf_vooruit`, bij "level gehaald"): de C64 stuurt `M-E d_motor` met het
   spoor van het volgende level erachter; de drivecode leest dat uit de commandobuffer van de DOS
   (`$0205`), zet een zoekjob (`$B0`) in de wachtrij en gaat meteen terug naar de DOS. De controller zet
   de motor aan, wacht tot hij op toeren is en zet de kop op het spoor; daarna laat de 1541 de motor nog
   ~3,8 s draaien. Het spel doet dit meteen bij "level gehaald" (dan draait de motor al als je de melding
   met vuur overslaat) en nog eens 60 beelden voor het einde van de melding (`VOORUIT`). Staat de
   drivecode er niet (meer), dan gebeurt er niets en zet `schijf_vooruit` `drive_bekend` op 0.
   Beeld en muziek lopen intussen door. De KERNAL houdt tijdens elke byte interrupts tegen en wacht soms
   met interrupts uit op de 1541. Daarom zijn het drie korte stappen (`kernal_stap`: M-R vragen, het
   antwoord lezen, M-E), elk net na de raster-IRQ. Elke stap is ~50 rasterlijnen voor de volgende IRQ
   klaar. Valt er toch een IRQ in een stap, dan komt die via de ROM en `$0314` bij `kirq` en loopt
   gewoon, alleen later.
- **Terugval:** meldt de drive zich niet binnen een seconde als bezig (geen 1541, of VICE zonder echte
  drive-emulatie), dan laadt de KERNAL; `geensnel` onthoudt dat (al vanaf het opstarten). Status `$ff`
  → ook de KERNAL. Blijft de 1541 langer dan 6 s bezig, dan geeft het spel het op (`laadfout`).
- **Interleave 12:** lezen, overdragen (~40 ms) en de volgende job duren samen iets langer dan 10
  sectoren; met de gewone interleave 10 kostte elke sector een extra omwenteling. De levels staan daarom
  met `interleave=12` op de diskette, en het programma ook: L1 begint in de sectoren die het programma op
  zijn laatste spoor overlaat, en na interleave 10 lagen die zo dat de drive daar twee keer bijna een hele
  omwenteling wachtte. De KERNAL laadt het programma met 12 even snel (42 s C64-tijd vanaf autostart).
- **Meting (VICE 3.10, echte 1541-emulatie):** level 2–8 laden in 1,4–2,4 s: de eerste sector is er na
  0,1–0,3 s en daarna kost elke sector ~0,12 s. Zonder de vooraf gestarte motor was dat 2,3–3,5 s, met
  ~1,1 s vóór de eerste sector; daarvoor 4,0–5,7 s, en met de KERNAL ongeveer 15 s. Level 1 vanaf de
  titel duurt ~3,4 s (21 sectoren): de motor staat dan meestal stil.
  De seconden die `alle` vooraan zet zijn kloktijd van de testdriver en schommelen met de drukte op de
  Mac; vergelijk versies met de TOD-stempels (hieronder).
  Bouwen met `./build.sh lumen.asm -define METING` zet vijf TOD-stempels in `snel_laden` (upload, bezig,
  eerste sector, klaar). Het zet ook per stap van `schijf_vooruit` de rasterlijn van begin en eind, plus
  het aantal IRQ's dat via de KERNAL kwam. `--scenario alle` laat beide zien.

### De topscore op de schijf

- Het bestand `LUMEN HI` (PRG, laadadres `$5000`, één sector) bevat 6 bytes: `LH`, de topscore (3 bytes
  BCD, laag eerst) en een controlebyte (`$5a` EOR de drie scorebytes). Op een nieuwe diskette staat het
  er niet; dan is de topscore 0. Een record telt alleen als het precies 6 bytes zijn, `LH` en de
  controlebyte kloppen en elke nibble 0–9 is.
- **Met de snellader** (een 1541): de drivecode leest bij het opstarten toch al de hele directory; hij
  onthoudt ook spoor en sector van `LUMEN HI`, als negende plek in de tabel (`d_tabel`/`ts_tabel`, nu
  18 bytes; de drivecode eindigt op `$06fd`, de grens is `$0700`). `hi_laden` (na `schijf_voorbereiden`)
  leest het dan als "bestand 9" met de snellader naar `LAADBUF`. Staat het er niet, dan valt er niets te
  lezen.
- **Bewaren** (`hi_bewaren`, na game over, alleen bij een echt hogere score; RUN/STOP telt niet als game
  over): `SAVING HI-SCORE` in beeld, op dezelfde manier als `LOADING LEVEL n` (`schijf_begin` en
  `schijf_eind`, die `laad_schijf` ook gebruikt). Weet het spel waar `LUMEN HI` staat, dan overschrijft
  het alleen die sector (`hi_ter_plekke`): kanaal 2 openen als buffer (`#`), de sector lezen (`U1`),
  nakijken of het echt ons bestand is (`00 09`: geen volgende sector, laatste byte 9; laadadres `$5000`;
  `LH`), met `B-P 2 4` het record erin en de sector terugschrijven (`U2`). Geen BAM of directory. Staat
  daar iets anders (bijvoorbeeld een andere diskette in de drive), dan schrijft het spel daar niets.
- Anders (nog geen bestand, geen snellader, of de sector was niet van ons): `S0:LUMEN HI` op het
  commandokanaal en het foutkanaal lezen. Begint dat niet met `0` (bijvoorbeeld `26, WRITE PROTECT ON`),
  dan bewaart het spel niets en gaat het gewoon door naar de titel. Anders `SAVE` van `$5000` (het
  laadadres dat de drivecode verwacht) en nog eens het foutkanaal (`00, OK`). Daarna haalt het meteen de
  tabel opnieuw op (de drivecode opnieuw naar de 1541 en de directory door): dan staat de plek van het
  nieuwe bestand erin en gaat de volgende keer ter plekke. Vervangen met `@0:` doet het spel niet: daar
  zit in de 1541-DOS een bekende fout in.
- **Zonder snellader** (geen 1541, of VICE zonder echte drive-emulatie): lezen met de KERNAL (`hi_kernal`):
  net als `LOAD` kanaal 0 openen (de 1541 zoekt dan een PRG), maar met `TALK`/`ACPTR` hooguit 8 bytes
  (laadadres + record), zodat een vreemd bestand met die naam niets kan overschrijven. Bewaren altijd
  met weggooien + `SAVE`.
- Na elk antwoord van de 1541 leest het spel het foutkanaal (`lees_status`, de eerste twee tekens in
  `hifout`), zodat het lampje niet blijft knipperen. Na bewaren staat de snellader niet meer zeker in de
  1541 (de DOS gebruikt zijn buffers): `drive_bekend` is dan 0 en `laad_schijf` stuurt de drivecode
  opnieuw. De plekken van L1..L8 blijven goed: die bestanden veranderen niet. Voor de testdriver:
  `hi_hoe` (0 = niets gelezen, 1 = snellader, 2 = KERNAL), `hi_weg` (1 = ter plekke, 2 = weggooien +
  `SAVE`) en `hinieuw` (2 = bewaren gedaan).
- **Motor alvast aan:** bij een nieuwe topscore roept `game_over` `VOORUIT` beelden voor het einde van
  `GAME OVER` `schijf_vooruit` aan met plek 9: de motor loopt al en de kop staat op het spoor van
  `LUMEN HI` (nog onbekend: spoor 18, de directory, waar weggooien en `SAVE` toch heen moeten).
- **Meting (VICE 3.10, echte 1541-emulatie, monitor-stopwatch):** bewaren ter plekke 0,92 s (eerst, met
  de KERNAL: 6,4 s; zonder de motor vooraf: 2,2 s). De eerste keer op een nieuwe diskette (weggooien +
  `SAVE` + de tabel opnieuw) 4,4 s. Bij het opstarten kost de topscore 0,35 s (geen bestand: niets);
  `schijf_voorbereiden` duurt 1,76 s. Samen 1,76–2,09 s, was 2,2–2,6 s met de KERNAL.

## De beelden

Alle beelden zijn eigen ontwerpen, gemaakt in drie stappen:

1. `tools/beelden.py` beschrijft negen 3D-scènes (titel met gouden letters LUMEN voor een zonsopkomst,
   vuurtoren, molen bij de bollenvelden, onder water, stad bij nacht, canyon, bergmeer, vulkaan, vreemde
   planeet). `tools/render3d.py` rendert ze met afstandsvelden: zon, schaduw, omgevingslicht, wolken,
   mist en spiegelend water.
2. `tools/c64omzet.py` (`schilder_omzetten`) zet het resultaat om zoals een C64-tekenaar werkt:
   - elk gebied krijgt een *ladder* van verwante C64-kleuren van donker naar licht (per materiaal uit de
     renderer, of gekozen op tint); de helderheid bepaalt de plek op die ladder;
   - die plek wordt randbewarend gladgestreken binnen hetzelfde gebied (`zacht`, `sigma`), zodat er vlakke
     kleurbanden ontstaan in plaats van ruis; water kan alleen horizontaal (`zacht_per`, `ry=0`): strepen;
   - alleen in een smalle zone tussen twee treden komt een raster (`meng`): dambord, of om de lijn
     (`patroon_per`, voor water en avondluchten);
   - losse spikkels gaan weg; sterren (`vast`, uit `sterpunten`) en lampjes/ramen (`punten`) worden er
     daarna bewust weer op gezet;
   - voorgrondvormen krijgen een zwarte rand waar ze voor iets verders staan (`silhouet`, uit de
     dieptekaart van de renderer), het logo een rand er buiten om (`omlijn`);
   - per vakje van 4×8 blijven zwart + de drie meest nodige kleuren over. In het kleur-RAM komt de kleur
     die het minst opvalt zolang de snijlijn door het vakje loopt (dan worden die beeldpunten wit of de
     naaste andere kleur van het vakje, wat het dichtst bij ligt): weinig beeldpunten, en wit of een
     buurkleur vlakbij.
   De lucht loopt in rechte banden over het scherm (`vlak()` in `render3d.py`: geen kromming door het
   brede beeldveld). Gras op een rots of berg krijgt een eigen materiaal (`splits_groen`) en zo een eigen
   ladder.
3. `tools/maakkunst.py` comprimeert (eigen LZ) en schrijft `data/lumen/titel.lz` en `l1.prg`..`l8.prg`
   (laadadres `$5000`), plus voorbeelden in `build/lumen/` (`bronNN.png` = render, `beeldNN.png` = C64).

## Bestanden

| Bestand | Wat |
|---|---|
| `lumen.asm` | opstart, raster-IRQ, spelverloop (titel, level, dood, level gehaald, game over) |
| `src/kaart.asm` | geheugenkaart, constanten, zeropage |
| `src/veld.asm` | cellen lezen en tekenen, rand, vloedvulling, percentage |
| `src/speler.asm` | invoer, bewegen, snijden, lont |
| `src/vijand.asm` | kern en vonken, botsingen, sprites |
| `src/jager.asm` | de jager over de rand: lopen, raken, springen na een vulling of een leven kwijt |
| `src/prisma.asm` | het prisma: komen en gaan, pakken na een vulling, bevriezen, de melding in de HUD |
| `src/scherm.asm` | LZ-decoder, beelden uitpakken (drie stromen), kleur-RAM, HUD |
| `src/schijf.asm` | een levelbeeld van de diskette laden: snellader (C64- en 1541-kant) met terugval op de KERNAL; de laadmelding; de topscore lezen en bewaren (`LUMEN HI`) |
| `src/geluid.asm` | SID-effecten en drie eigen melodietjes |
| `src/data.asm` | teksten |
| `tools/beelden.py` | de negen scènes (vormen, materialen, licht, hemel) en per scène welke kleurladders |
| `tools/render3d.py` | kleine raymarcher in numpy: afstandsvelden, schaduw, AO, wolken, water, mist |
| `tools/c64omzet.py` | RGB → multicolor-bitmap: kleurladders, gladstrijken, banden met raster op de overgang, randen |
| `tools/maakkunst.py` | rendert en zet alle beelden om, comprimeert ze, maakt de 12 sprites en het font → `data/lumen/` |
| `tools/lettertype.py` | het eigen font (64 tekens) en een voorbeeldplaatje met de kleurverlopen |
| `tools/speeltest.py` | start een kopie van de diskette in VICE, speelt via de testbyte `testinv` en maakt screenshots |
| `tools/c64run.py` | VICE starten zonder venster, met de monitor op afstand; `speeltest.py` bouwt erop |
| `tools/readmebeelden.py` | de titel en de acht levelbeelden voor de README (`docs/beelden/`), uit dezelfde bestanden als het spel |
| `src/diag.asm` | alleen met `-define DIAG`: wat het laden van een level deed, in de HUD |
| `c64beeld.py` | C64-palet en kleurafstanden (Lab) voor de beeldgereedschappen |
| `build.sh` | syntax-check (als de checker er is) en Kick Assembler → `build/lumen.prg` + `build/lumen.d64` |
| `.github/workflows/build.yml` | bouwt de diskette op GitHub; bij een tag `v*` ook de release |
| `docs/releases/` | de tekst bij elke release (`<tag>.md`) |

## Bouwen en testen

```bash
python3 tools/maakkunst.py                        # alle beelden (± 1 minuut); of alleen: ... kust molen
python3 tools/maakkunst.py sprites                # alleen de sprites en het font
./build.sh lumen.asm                              # build/lumen.prg + build/lumen.d64
python3 tools/speeltest.py                        # titel, twee vakken, lont (precieze stappen, vijanden stil)
python3 tools/speeltest.py --scenario overgang    # level gehaald, level 2 van schijf, game over, titel
python3 tools/speeltest.py --scenario groot       # meet een grote vulling
ECHTEDRIVE=1 python3 tools/speeltest.py           # met echte 1541-emulatie in plaats van de snelle drive
ECHTEDRIVE=1 python3 tools/speeltest.py --scenario laden   # laadtijd level 1, laadbuffer byte voor byte
ECHTEDRIVE=1 python3 tools/speeltest.py --scenario alle    # alle acht levels laden en vergelijken (melding om en om overgeslagen)
ECHTEDRIVE=1 python3 tools/speeltest.py --scenario terugval   # verkeerde plek in de tabel, 1541 twee keer gereset
python3 tools/speeltest.py --scenario spoor --level 3         # de lijn naast licht: elk beeldpunt nalezen
python3 tools/speeltest.py --scenario jager       # de jager: elke stap nagelopen, raken, springen
python3 tools/speeltest.py --scenario prisma      # het prisma: verschijnen, weg, lont, bevriezen, leven, punten
python3 tools/speeltest.py --scenario topscore    # topscore bewaren en teruglezen, kapot bestand, beveiligde schijf
ECHTEDRIVE=1 python3 tools/speeltest.py --scenario topscore   # met de snellader: lezen als bestand 9, ter plekke bewaren
./build.sh lumen.asm -define METING               # met tijdstempels in de snellader (zie `alle`)
./build.sh lumen.asm -define KLEINESTAPEL         # stapel van de vulling 4 groot: test vl_herstel
./build.sh lumen.asm -define DIAG                 # na het laden van een level in de HUD: wat het laden deed (src/diag.asm)
./build.sh lumen.asm -define DIAG -define KAPOTTESOM   # de drive stuurt een foute controlebyte: test de terugval
python3 tools/readmebeelden.py                    # docs/beelden/titel.png en levels.png voor de README
```

**De testversie `DIAG`** zet na het laden van een level 14 tekens op de plek van `GOAL 75%`:
`E<laadfout> S<geensnel> B<drive_bekend>`, dan `T`, `L` en `K` met `+` (klopt) of `-` (klopt niet) voor de
titeldata in het geheugen, de laadbuffer tegen het bestand `L<n>`, en het uitgepakte beeld op `$a000`
(bij een laadfout tegen het titelbeeld), en als laatste het aantal sectoren dat kapot overkwam. De
verwachte sommen rekent de assembler uit de bestanden in `data/lumen/`. In VICE: `E0S1B0 T+L+K+0`
(snelle drive), `E0S0B1 T+L+K+0` (echte 1541), `E1S1B0 T+L-K+0` (geen diskette), met `KAPOTTESOM`
`E0S1B0 T+L+K+9`.

**Op Windows** (zonder zsh): Kick Assembler direct, met dezelfde opties als `build.sh`:

```bash
java -jar KickAss.jar -vicesymbols -showmem -o build/lumen.prg lumen.asm
```

`tools/c64run.py` start en stopt VICE ook op Windows (`taskkill` in plaats van procesgroepen) en kiest zelf
de optie voor de snelle drive: `-trapdevice8` in VICE 3.10, `-virtualdev8` in 3.9. Zet `VICE` op het pad
van `x64sc.exe`; `c1541.exe` moet in dezelfde map staan.

Spelen: start `build/lumen.d64` (niet de losse `.prg`: die vindt zijn levelbeelden niet).
De testdriver werkt steeds op een kopie van de diskette (het spel schrijft er de topscore op), zodat
`build/lumen.d64` blijft zoals de build hem maakte; `topscore` start VICE vier keer met een eigen kopie.
`build/lumen/overzicht.png` toont alle beelden zoals de C64 ze laat zien.

### Build en release op GitHub

`.github/workflows/build.yml` draait bij elke push naar `main`, bij een pull request en met de hand
(Actions → build → Run workflow). Hij haalt Kick Assembler 5.25 van theweb.dk, controleert de SHA-256 van
`KickAss.jar` (dezelfde jar als op de ontwikkel-mac), bouwt met `./build.sh lumen.asm` en zet
`build/lumen.d64` als artefact `lumen-d64` bij de run. De beelden in `data/lumen/` staan in de repo; de
build rendert ze niet opnieuw.

Een release maken: zet de tekst in `docs/releases/<tag>.md`, commit, en push een tag:

```bash
git tag v0.2.0 && git push origin v0.2.0
```

Dezelfde workflow maakt dan de release `LUMEN v0.2.0` met de diskette als `lumen-v0.2.0.d64`. Zonder
tekstbestand schrijft GitHub zelf een lijstje van de commits. Kick Assembler 5.14 (de skill) en 5.25 maken
byte voor byte dezelfde `lumen.prg` en `lumen.d64` (nagegaan op 8 dec 2026).

## Getest (VICE 3.10, en sinds 9 dec 2026 VICE 3.9 op Windows)

De C64 Ultimate: snellader met controlebyte, en de split zonder knipperen (9 dec 2026, VICE 3.9):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten; het programma loopt tot `$4c89`, de
  drivecode tot `$06f7`.
- Op een echte C64 Ultimate liet de testversie `DIAG` zien dat level 1 met de snellader kapot binnenkwam
  (`E0S0B1 T+L-K-`). In VICE niet na te doen, ook niet in NTSC. Nu: de C64 leest 28 cycli na elke
  ATN-wissel (was 20) en elke sector heeft een controlebyte. Met `-define KAPOTTESOM` (de drive stuurt
  met opzet een foute) laadt de KERNAL het level opnieuw, met het goede beeld (`E0S1B0 T+L+K+9`).
- Met de echte 1541-emulatie `alle` 8/8 (L1–L8 byte voor byte gelijk, 1,3–2,6 s per level), `terugval`
  5/5, `laden` en `overgang`; `topscore` 13/13. Met de snelle drive `laden`, `overgang`, `topscore` 11/11.
- Split: over 30 beelden lijn 234 en 235 altijd schoon, letterrij 1 van de HUD in 29 beelden helemaal (zie
  "De omschakeling" bij Het font). De oude versie had in 2 van de 6 beelden rommel op lijn 235 en
  letterrij 1 begon elke keer op een andere plek.
- Daarna de hele ronde met de laatste build: `standaard` 5/5, `overgang` helemaal door, `groot`
  (`vultijd` 19), `jager` 5/5, `prisma` 8/8, `spoor` (level 5) 8/8, `laden`; met de echte 1541 `alle`
  8/8 en `terugval` 5/5; `topscore` 11/11 (snelle drive) en 13/13 (echte 1541).
- Op Windows: `tools/c64run.py` en `speeltest.py` werken met VICE 3.9 (`-virtualdev8`, `taskkill`).

Topscore via de snellader (8 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten; het programma loopt tot `$4c4e`, de
  drivecode tot `$06fd` (grens `$0700`).
- Scenario `topscore` met de echte 1541-emulatie 13 van 13: nieuwe diskette → plek 9 leeg, niets te lezen,
  topscore 0. Eerste game over (12340) → weggooien + `SAVE`, daarna de tabel opnieuw (plek 9 = spoor 17,
  sector 0). Tweede (23450) → ter plekke, `00`. Plek 9 met opzet naar de eerste sector van L1 gezet →
  `U1` leest die, de kop klopt niet, dus weggooien + `SAVE` (34560) en plek 9 weer goed; L1 laadt daarna
  nog byte voor byte goed. Het bestand op de diskette (`c1541`) klopt. Opnieuw opgestart → 34560 met de
  snellader gelezen. Kapot bestand → 0. Beveiligde diskette → ter plekke geprobeerd, `26`, het spel gaat
  door, het bestand blijft hetzelfde.
- Met de virtuele drive (geen snellader) 11 van 11, dezelfde stappen langs de KERNAL-weg.
- Gemeten (monitor-stopwatch): bewaren ter plekke 0,92 s (2,2 s zonder de motor vooraf aan te zetten;
  was 6,4 s), de eerste keer 4,4 s; opstarten met topscore 2,09 s schijfwerk, zonder 1,76 s (was 2,6 en
  2,2 s).
- Alle andere scenario's goed: `standaard` 5/5, `spoor` 8/8, `jager` 5/5, `prisma` 8/8, `groot`
  (`vultijd` 19), `laden`, `overgang`, en met de echte 1541 `alle` 8/8 (de tabel is nu 18 bytes) en
  `terugval` 5/5. `build/lumen.d64` bleef onveranderd.

Topscore op de schijf (7 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten; het programma loopt tot `$4a7b`.
- Scenario `topscore`, met de snelle virtuele drive én met de echte 1541-emulatie elk 8 van 8: nieuwe
  diskette → topscore 0 (de 1541 meldt `62`); game over met 12340 → `SAVING HI-SCORE`, `00`, het bestand
  op de diskette (met `c1541` gelezen) is precies `4c 48 40 23 01 38`; daarna laadt level 1 gewoon (echte
  1541: de snellader opnieuw in de drive, `drive_bekend` weer 1, laadbuffer klopt). Opnieuw opgestart →
  topscore 12340 op de titel. Een bestand met een foute controlebyte → 0. Beveiligde diskette (alleen
  lezen): `26`, niets bewaard, het spel gaat door naar de titel, het bestand blijft hetzelfde.
- Eerst ging het lezen mis: `lees_status` telde met dezelfde teller als het lezen, en de 13 tekens van
  `00, OK,00,00` maakten het record ongeldig. En met de echte 1541 kwam er op een beveiligde schijf `63`
  terug: het weggooien mislukte (26), daarna vond `SAVE` het oude bestand. Nu leest het spel het
  foutkanaal meteen na het weggooien en bewaart het dan niet.
- In de grote testronde faalde `topscore` met de echte 1541 één keer op 2 van 8 controles: de test las
  het resultaat al voor het bewaren (hij wachtte 12 s op de klok, en VICE liep die keer trager). Nu zet
  het spel `hinieuw` na het bewaren op 2 en wacht de test daarop; daarna met beide drives weer 8 van 8.
- Alle andere scenario's ongewijzigd goed: `standaard` 5/5, `spoor` 8/8, `jager` 5/5, `prisma` 8/8,
  `groot` (`vultijd` 19), `laden`, `overgang` (game over met 320 → bewaard, titel met `HI 000320`), en met
  de echte 1541 `alle` 8/8 en `terugval` 5/5. `build/lumen.d64` bleef na alle tests onveranderd.

Sneller claimen (7 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten (ook met `-define KLEINESTAPEL`); het
  programma loopt tot `$48bc`.
- Eerst gemeten waar de tijd zat (monitor-stopwatch per routine in `sluit_spoor`): bij een klein vak
  35,4 beelden in de breedte-eerst-vulling (215 cycli per cel), bij een groot vak 28,2 in `claim_scan`
  (± 280 cycli per nieuwe cel: elke cel apart gemaskeerd getekend plus een BCD-optelling).
- Nu: klein vak 45,4 → 16,6 beelden, groot vak 49,6 → 18,3; `groot` meldt `vultijd` 19 (was 55).
- De regelvulling eerst in Python nagebootst op 1500 willekeurige velden (lijnen en losse blokjes) en
  vergeleken met een gewone vulling: 0 verschillen, ook met een stapel van 4 of 1 (dan werkt
  `vl_herstel`). `punten_bij` voor elk aantal 0–3432 en vier beginscores nagerekend: 0 fouten.
- Met `-define KLEINESTAPEL` (stapel van 4, dus steeds vol): `standaard` 5 van 5, `spoor` 8 van 8 (elk
  beeldpunt nagelezen), `groot` klopt.
- Gewone build: `standaard` 5 van 5 (nu met de controle dat de stapel na de vulling leeg is en de score
  klopt), `spoor` 8 van 8, `jager` 5 van 5, `prisma` 8 van 8, `overgang` helemaal door. Echte
  1541-emulatie, `alle`: L1–L8 byte voor byte gelijk, met de snellader.

Het prisma (7 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten; het programma loopt tot `$4789`. De eerste
  10 spriteblokken zijn byte voor byte gelijk gebleven, de twee vormen van het prisma kwamen erbij.
- Nieuw scenario `prisma` (level 1, kern stil, vonken en jager uit), 8 van 8 controles goed:
  1. Zes keer laten verschijnen: elke keer op een open cel, binnen kolom 2–77 en rij 2–43, minstens 12
     cellen van de speler; sprite 7 aan, op de goede plek, met een van de twee vormen en de goede kleur.
  2. Bijna om: de kleur wisselt tussen lichtblauw en zwart, daarna is het weg en komt het volgende na
     400–655 beelden.
  3. De lijn over het prisma, dan stilstaan: tijdens de lont heeft sprite 7 de vorm en de kleur van de
     lont; na het leven kwijt staat het prisma er weer, de cel is weer donker.
  4. Vak 1 om een blauw prisma: `FROZEN!`, kern en jager (snelheid 8) staan 40 beelden stil en zijn
     ijsblauw; na 5 s beweegt de kern weer, is hij weer paars en staat er weer `GOAL 75%`.
  5. Vak 2 om een groen prisma: levens 2 → 3, `EXTRA LIFE!`.
  6. Een smal vak langs de rechterrand, het gele prisma op de lijn zelf: 120 + 5000 punten,
     `BONUS 5000!`; na 3 s weer `GOAL 75%`.
- Daarbij gezien: een vulling die bijna het hele veld doorloopt, duurt langer dan 30 beelden. De test
  wacht daarom tot het prisma gepakt is in plaats van een vast aantal beelden.
- De oude scenario's zetten het prisma uit (`prisma_uit`): `standaard` 5 van 5, `groot` 2244 cellen in
  55 beelden (gelijk), `spoor` (level 1) 8 van 8, `jager` 5 van 5, `overgang` helemaal door.
- Echte 1541-emulatie, `alle`: het programma is ~750 bytes groter; L1–L8 byte voor byte gelijk, met de
  snellader.

De hoek rechtsonder, en `standaard` op precieze stappen (6 dec 2026):

- `is_rand` keek bij cel (79, 45) schuin rechtsonder naar `$9000`, toen het begin van de ringbuffer van
  de vulling. Was die byte 0, dan telde die hoek als rand terwijl hij dat niet was. De ringbuffer begint
  nu op `$9100` (1920 in plaats van 2048 celadressen) en `veld_init` zet `$9000` op `BEZET`, net als
  `$80ff` voor (0, 0). Checker 0 fouten, assembler 0 fouten; het programma loopt tot `$4499`.
- `standaard` stuurt niet meer op kloktijd maar met `stappen()`, met de kern stil en de vonken en de
  jager uit; 5 van 5 controles goed. Twee vakken (204 en 266 cellen, samen 470), de lont kost een leven
  en de speler staat daarna weer op (77, 45). De eerste vulling loopt 3228 cellen door de ringbuffer, dus
  één keer rond: de schrijfwijzer eindigt op `$9b38`, precies waar hij hoort, en `$9000` is nog `BEZET`.
- `groot` 2244 cellen in 55 beelden (gelijk), `spoor` (level 1) 8 van 8, `jager` 5 van 5
  (`jager_na_claim` 13.639 cycli, `jager_zoek` 17,6 beelden), `overgang` helemaal door.
- Echte 1541-emulatie, `alle`: L1–L8 byte voor byte gelijk, met de snellader.

De jager over de rand, en de vreemde sprite bij het snijden (6 dec 2026):

- Checker 0 fouten, assembler 0 fouten; het programma loopt nu tot `$4496`.
- Nieuw scenario `jager` (level 1, kern stil, vonken uit), 5 van 5 controles goed. De monitor stopt de C64
  vlak voor elke stap (`jager_naar`); Python leest het veld en rekent elke plek na.
  1. Hij jaagt op de speler die stilstaat: 121 stappen, elke stap op een randcel en naast de vorige, tot
     hij hem heeft. Levens 3 → 2, de speler blijft staan, de jager springt naar (0, 0): de verste randcel.
  2. Een vak linksonder slokt zijn stuk rand op: hij springt van (0, 20) naar (10, 20), de randcel van de
     lijn die het dichtst bij hem ligt.
  3. De speler loopt zelf tegen de stilstaande jager aan: een leven kwijt.
  4. 100 stappen zo snel als de speler over de nieuwe rand, met een bocht: geen fouten.
  5. Bij 57 % licht vindt `jager_zoek` de verste randcel, (79, 0).
- De vreemde sprite die je zag zodra je het donker in sneed: tijdens het snijden wees de spritepointer van
  de speler om de 4 beelden naar blok 0, het scherm-RAM op `$c000`. `sprites_zetten` testte `anim` in A
  en schreef die 0 daarna als pointer weg. Dat zat er al in sinds de eerste versie; nu gaat het via Y. In
  VICE nagelezen: de pointer wisselt tussen `$10` en `$17`, de twee vormen van de speler.
- `spoor` (level 1) 8 van 8, `groot` 2244 cellen in 55 beelden, `overgang` helemaal door (level gehaald,
  level 2 van de schijf, lont, game over, terug op de titel).
- `standaard` loopt scheef: na elke uitlezing loopt de speler nog 5–19 stappen door met de oude invoer (dit
  scenario stuurt op kloktijd), zodat het eerste vak niet dichtgaat. De vastgelegde versie doet in dezelfde
  test hetzelfde, dus dat komt niet door deze ronde.
- Echte 1541-emulatie, `alle`: het programma is ~1 KB groter, dus de levels liggen op andere sectoren. L1–L8
  byte voor byte gelijk, met de snellader (kloktijd 1,4–3,0 s; die schommelt, zie boven).

Geen witte beeldpunten meer naast de snijlijn (6 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten (ook met `-define METING`).
- Nieuw scenario `spoor`: leest na elke stap het hele scherm uit het geheugen (bitmap, scherm-RAM,
  kleur-RAM, beeld, kleurkopie, veld) en controleert elk beeldpunt: licht = het beeld, donker = zwart,
  lijn = wit, en onder de lijn precies de gekozen vervanger. Een lijn langs de onder- en linkerrand die
  de lont wist, een geclaimd vak, een lijn die op de rand sluit, de linkerhelft claimen en een lijn pal
  naast dat stuk beeld. Op alle acht levels 8 van 8 controles goed; onder de lijnen samen 134 beeldpunten
  die vroeger wit werden: 94 met de naaste kleur van hun vakje, 40 bewust wit gelaten.
  De stappen gaan precies: de monitor stopt de C64 op `verplaats` (`until`), zo schiet de speler niet door.
- `tools/maakkunst.py` maakt de beelden byte voor byte opnieuw (eerst nagegaan); na de nieuwe keus in de
  omzetter is elk beeld beeldpunt voor beeldpunt gelijk aan het vorige, alleen andere plekken voor de
  kleuren. Over alle negen beelden: wat de lijn kan verkleuren (beeldpunten × afstand) daalt van 347.900
  naar 207.215, 40 % minder. Met alleen de keus in het spel was dat 25 %; alleen de naaste kleur (zonder
  wit) was zelfs 2 % slechter, omdat de omzetter toen juist lichte kleuren in het kleur-RAM zette.
- `standaard`, `overgang` en `groot` werken (vulling: zie de meting hierboven).
- Echte 1541-emulatie, `alle`: L1–L8 byte voor byte gelijk. TOD-stempels gelijk aan de vorige versie in
  dezelfde run (L2–L8 1,5–2,6 s, eerste sector 0,1 s); L1 is een sector groter.

De 1541-motor alvast aan bij "level gehaald" (6 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten (ook met `-define METING`).
- Na een lading laat de 1541 de motor nog ~190 beelden (3,8 s) draaien (gemeten aan `$1c00` bit 2).
- Echte 1541-emulatie, scenario `alle`: L1–L8 byte voor byte gelijk, L2–L8 in 1,4–2,4 s (TOD: 1,5–2,7
  s), eerste sector na 0,1–0,3 s (twee runs), zowel als de melding met vuur wordt overgeslagen als bij helemaal
  uitzitten. De stappen van `schijf_vooruit` lopen van lijn ~254 tot uiterlijk lijn 184, dus geen
  enkele IRQ via de KERNAL. In één blok (eerste opzet) duurde het 2,3 beelden en kwamen er 3 IRQ's te
  laat (op lijn 2–4 in plaats van 234); daarom de drie stappen.
- Scenario `terugval`: verkeerde plek → de 1541 zoekt zelf (3,2 s). 1541 gereset tijdens de melding →
  hele code opnieuw (3,9 s). 1541 gereset voor de melding → `schijf_vooruit` vindt het merkteken niet en
  zet `drive_bekend` op 0, en het laden stuurt de hele code (3,9 s). Daarna weer de korte weg (1,8 s).
  5 van 5 goed.
- Virtuele drive: `overgang` (vuur laadt meteen level 2) en `laden` (KERNAL, laadbuffer klopt);
  `overgang` ook met echte 1541-emulatie; standaardscenario ongewijzigd.

Snellader zonder directory en zonder opnieuw uploaden (6 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten (ook met `-define METING`).
- Echte 1541-emulatie, scenario `alle`: L1–L8 elk byte voor byte gelijk aan het bestand, 2,3–3,5 s per
  level (gemeten met de TOD-stempels: 2,5–3,6 s), `drive_bekend` 1 na het opstarten. Het opstarten zelf
  duurt 1,5 s langer.
- Scenario `terugval`: L2 met een verkeerde plek in de tabel (18/0) → de 1541 zoekt zelf, het level klopt
  (3,9 s); 1541 gereset vóór L3 → het merkteken is weg, de hele code gaat opnieuw, de schijf-ID wordt
  hersteld, het level klopt (3,8 s); L4 daarna weer via de korte weg (2,5 s).
- Virtuele drive: `geensnel` 1 al bij het opstarten, level 1 met de KERNAL, laadbuffer klopt.
  Standaardscenario verder ongewijzigd.

Snellader, eigen font, pijltjestoetsen (5 dec 2026):

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten.
- Echte 1541-emulatie, scenario `alle`: L1–L8 elk byte voor byte gelijk aan het bestand, 4,0–5,7 s per
  level, `geensnel` 0 (dus de snellader). Scenario `laden` drie keer achter elkaar zonder fouten.
- Virtuele drive (geen drivecode): terugval op de KERNAL, `geensnel` 1, laadbuffer klopt.
- Standaard-, overgangs- en vulscenario: HUD in het nieuwe font met goud- en ijsverloop, berichten
  (`LEVEL CLEAR!`, `GAME OVER`) en de titelregels; `LOADING LEVEL 1` groot met goudverloop.
- Toetsenbord: `lees_invoer` in een kleine 6502-interpreter met een nagebootste toetsenmatrix: cursor
  omlaag/rechts, met linker- of rechter-SHIFT omhoog/links, samen met SPATIE, en W A S D: alles goed.
  VICE zet de pc-pijltjes om in rechter-SHIFT + CRSR (`gtk3_sym.vkm`).

Beelden opnieuw geschilderd (schilder_omzetten) en laadmelding:

- Checker 0 fouten en 0 waarschuwingen, assembler 0 fouten.
- Alle negen beelden opnieuw gemaakt; de M van LUMEN leest nu als M.
- Laden met echte 1541-emulatie: het titelbeeld blijft staan met `LOADING LEVEL 1`, na ongeveer
  15 seconden start level 1 (`laadfout` 0). Daarna standaard- en overgangsscenario met de snelle drive:
  snijlijn wit, claimen, level gehaald met het nieuwe beeld, level 2 van schijf, game over → titel.

Nieuwe beelden en diskette:

- Checker 0 fouten (2 waarschuwingen: `kleur_adres` gaf Y bewust terug), assembler 0 fouten.
- Titelbeeld in VICE; level 1 en level 2 van de diskette geladen (snelle drive én echte 1541-emulatie,
  status `$40` = klaar); de snijlijn blijft wit en geclaimd gebied toont het beeld in zijn eigen kleuren;
  level gehaald onthult het hele beeld; game over → titel met topscore.

Eerder:

- Checker 0 fouten, assembler 0 fouten.
- Titel met logo, muziek (WAV-opname: geluid aanwezig) en wisselende uitleg.
- Snijden, claimen, punten, percentage, een leven kwijt door een vonk op de lijn, de lont.
- Level gehaald: het beeld wordt onthuld, daarna level 2 met een eigen beeld. Game over, nieuwe
  topscore, terug naar de titel.

## Nog niet gedaan

- Het toetsenbord is in een nagebootste matrix getest, niet met echte toetsaanslagen in VICE (de
  testdriver stuurt alleen de testbyte). Pijltje omhoog + rechts tegelijk leest als omhoog + links: de
  C64 heeft maar één SHIFT voor beide cursortoetsen.
- Op een C64 Ultimate kwam level 1 met de snellader kapot binnen. Nu laadt de C64 later en is er een
  controlebyte per sector met terugval op de KERNAL, maar of de snellader daar nu goed werkt, of het
  spel daar terugvalt, is nog niet nagekeken (testversie: `-define DIAG`). Waarom het misging is niet
  bekend. Niet op een echte C64 met 1541, op een 1571/SD2IEC (die vallen terug op de KERNAL, mits ze zich
  niet als bezig melden) of op een echte NTSC-machine getest (VICE NTSC: goed).
- Elke actieve sprite op lijn 236 kost de omschakeling naar de HUD een paar cycli; met veel sprites
  tegelijk daar begint letterrij 1 van de bovenste HUD-regel soms een paar tekens later.
- Level 1 vanaf de titel heeft nog de aanloop van de motor (~0,7 s): op het titelbeeld is niet te
  voorspellen wanneer je vuur drukt. De stappen van `schijf_vooruit` zijn in VICE ~3 ms voor de volgende
  raster-IRQ klaar; op een echte 1541 niet nagemeten.
- Waar de snijlijn door een vakje loopt, tonen al onthulde beeldpunten met code `%11` in dat vakje even
  de naaste andere kleur (of wit, als dat dichter bij ligt), tot de lijn gesloten of gewist is. Dat
  valt 40 % minder op dan de witte punten van eerst, maar weg is het niet: een vakje heeft maar vier
  kleuren.
- De jager en het prisma zijn alleen door de testdriver bespeeld. Of de snelheden van de jager (en een
  vonk minder), hoe vaak er een prisma komt en hoe lang bevriezen duurt goed voelen, moet blijken als
  iemand het echt speelt.
- Claimen kan nog sneller: `vloed` zonder de vlaggen in het geheugen (vier versies van de lus), en in
  `claim_scan` bij een hele strook nieuwe cellen de bitmapwijzer doorschuiven in plaats van per paar
  opnieuw uitrekenen. Samen naar schatting 3–5 beelden minder.
- De drivecode heeft nog 9 bytes over (tot `$0700`); de variabelen staan al in buffer 1.
- Na bewaren ter plekke stuurt `laad_schijf` bij het volgende level de hele drivecode opnieuw (de DOS
  gebruikte zijn buffers): level 1 duurt dan iets langer (489 bytes met `M-W`; niet apart gemeten).
- Er is één topscore, zonder naam; geen lijst met de beste vijf.
