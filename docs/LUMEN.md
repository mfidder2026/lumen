# LUMEN — ontwerp en stand van zaken

**Wat:** een eigen snij-en-claimspel (Qix-genre) voor de Commodore 64, in 6502-assembly met Kick
Assembler 5.x, PAL. Geen omzetting van een bestaand spel: naam, beelden, sprites, levels, muziek en
regels zijn voor dit project gemaakt. De pijplijn uit fase 0 (`build.sh`, checker, `tools/c64run.py`)
wordt hergebruikt; van de oude engine (`volfied.asm`) is niets overgenomen behalve de opzet met een
gesplitst scherm.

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
- 8 levels met elk een eigen beeld; daarna opnieuw, sneller. Per level meer en snellere vonken.
- Besturing: joystick poort 2, of W A S D + SPATIE. P = pauze, RUN/STOP = terug naar de titel.

## Scherm

| Deel | Hoe |
|---|---|
| Speelveld | multicolor bitmap, tekenrij 0–22 (184 lijnen), VIC-bank 3, bitmap `$e000` |
| Kleuren per vakje van 4×8 | `%00` = zwart (het donker), `%01`/`%10` = twee kleuren uit het scherm-RAM, `%11` = kleur-RAM (een derde eigen kleur per vakje) |
| Snijlijn | code `%11`; zolang de lijn door een vakje loopt is het kleur-RAM daar wit, daarna komt de beeldkleur terug uit `KLEURKOPIE` |
| HUD | twee tekstregels (rij 23–24), tekenset `$c800` (kopie van de ROM) |
| Split | raster-IRQ op lijn 234 → tekstmodus (`$d018 = $02`), op lijn 251 → bitmap (`$d018 = $08`) |
| Sprites | 0 = speler, 1 = de kern (multicolor, 2×2 vergroot), 2–6 = vonken, 7 = de lont |

De oude engine liet `$d018` in beide helften gelijk; met de bitmapbit aan las de tekstmodus de tekens
dan uit `$e800` (midden in de bitmap) en werd de HUD rommel. Hier krijgt elke helft zijn eigen waarde.

## Het veld als cellen

80 × 46 cellen van 4×4 beeldpunten (een halve multicolorbyte breed, vier lijnen hoog), één byte per cel
op `$8150`, met een rij `BEZET` erboven en eronder zodat buren nooit buiten de tabel vallen.

| Toestand | Betekenis | Tekenen |
|---|---|---|
| `OPEN` (0) | donker | nibble `%00 %00` |
| `BEZET` (1) | licht | nibble uit het levelbeeld op `$a000` |
| `SPOOR` (2) | de lijn die je nu snijdt | nibble `%11 %11`, kleur-RAM van dat vakje wit |
| `BEZOCHT` ($80) | alleen tijdens de vloedvulling | — |

- **Rand:** een bezette cel met een open buur (ook schuin). Alleen daarover mag je lopen.
- **Claimen:** lijn → `BEZET`; breedte-eerst-vulling vanuit de cel onder de kern over open cellen
  (ringbuffer van 4 KB op `$9000`); elke open cel die niet bereikt is wordt licht.
- **Meting:** een vulling van 2244 cellen (65 %) duurt 51 beelden, ongeveer 1 seconde
  (`vultijd` in de zeropage).

## Geheugen

| Adres | Inhoud |
|---|---|
| `$0801–$35f8` | programma + gecomprimeerd titelbeeld + sprites (grens: `$5000`) |
| `$5000–$79ff` | laadbuffer: het levelbeeld zoals het van de schijf komt |
| `$7a00–$7d97` | kleur-RAM van het beeld (`KLEURKOPIE`), om onder de snijlijn terug te zetten |
| `$7e00–$7fff` | de lijn: kolommen en rijen (max. 250 cellen) |
| `$8100–$8fff` | het veld |
| `$9000–$9fff` | ringbuffer van de vulling |
| `$a000–$bcbf` | het beeld van het huidige level (onder de BASIC-ROM) |
| `$c000–$cfff` | scherm, spritepointers, spritevormen, tekenset |
| `$e000–$ff3f` | bitmap (onder de KERNAL-ROM) |

BASIC en KERNAL staan uit (`$01 = $35`); de IRQ loopt via `$fffe`, het toetsenbord wordt zelf via de
CIA-matrix gelezen.

## Diskette en laden

De negen beelden samen zijn ongeveer 43 KB gecomprimeerd; dat past niet naast het spel in het geheugen.
Daarom staat alleen het titelbeeld in het programma en laadt het spel bij elk level het bestand `L1`..`L8`
van de diskette (`build/lumen.d64`, gemaakt door de `.disk`-regel in `lumen.asm`).

- `laad_schijf` (`src/schijf.asm`): muziek stil, raster-IRQ en sprites uit, `$01 = $36` (KERNAL aan, BASIC
  blijft uit zodat `$a000` RAM blijft), `SETLFS`/`SETNAM`/`LOAD` van het apparaat waar het spel vandaan kwam
  (`$ba`, anders 8), daarna alles terug. Lukt het niet (`laadfout` = 1), dan speel je dat level op het
  titelbeeld.
- Tijdens het laden blijft het vorige beeld staan (titel of het net gehaalde level) met onderin
  `LOADING LEVEL n`. Een raster-split kan dan niet: de KERNAL houdt interrupts tijdens elke byte tegen,
  soms een hele sector lang. Daarom is het hele scherm even multicolor-bitmap en staat de melding als
  letters uit de tekenset in bitmaprij 23 (`melding_aan`); de HUD-regels in het scherm-RAM gaan zolang
  opzij en komen daarna terug (`melding_uit`).
- Een beeldbestand = drie LZ-stromen achter elkaar: bitmap → `$a000`, schermkleuren → `$c000` (rij 0–22),
  kleur-RAM → `KLEURKOPIE`. `kleur_init` zet die kopie in het kleur-RAM.
- Met echte 1541-emulatie in VICE duurt level 1 laden ongeveer 15 seconden (3–5 KB met de gewone
  KERNAL-routines); op echte hardware is dat niet gemeten.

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
     die het minst opvalt als hij even wit wordt (zie de snijlijn): weinig beeldpunten en liefst al licht.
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
| `src/scherm.asm` | LZ-decoder, beelden uitpakken (drie stromen), kleur-RAM, HUD |
| `src/schijf.asm` | een levelbeeld van de diskette laden met de KERNAL |
| `src/geluid.asm` | SID-effecten en drie eigen melodietjes |
| `src/data.asm` | teksten |
| `tools/beelden.py` | de negen scènes (vormen, materialen, licht, hemel) en per scène welke kleurladders |
| `tools/render3d.py` | kleine raymarcher in numpy: afstandsvelden, schaduw, AO, wolken, water, mist |
| `tools/c64omzet.py` | RGB → multicolor-bitmap: kleurladders, gladstrijken, banden met raster op de overgang, randen |
| `tools/maakkunst.py` | rendert en zet alle beelden om, comprimeert ze, maakt de 8 sprites → `data/lumen/` |
| `tools/speeltest.py` | start de diskette in VICE, speelt via de testbyte `testinv` en maakt screenshots |

## Bouwen en testen

```bash
python3 tools/maakkunst.py                        # alle beelden (± 1 minuut); of alleen: ... kust molen
./build.sh lumen.asm                              # build/lumen.prg + build/lumen.d64
python3 tools/speeltest.py                        # titel, snijden, claimen, lont
python3 tools/speeltest.py --scenario overgang    # level gehaald, level 2 van schijf, game over, titel
python3 tools/speeltest.py --scenario groot       # meet een grote vulling
ECHTEDRIVE=1 python3 tools/speeltest.py           # met echte 1541-emulatie in plaats van de snelle drive
ECHTEDRIVE=1 python3 tools/speeltest.py --scenario laden   # foto tijdens het laden van level 1
```

Spelen: start `build/lumen.d64` (niet de losse `.prg`: die vindt zijn levelbeelden niet).
`build/lumen/overzicht.png` toont alle beelden zoals de C64 ze laat zien.

## Getest (5 dec 2026, VICE 3.10)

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

- Toetsenbordbediening (W A S D, P, RUN/STOP) is volgens de matrix geschreven, maar niet in VICE
  getest: de testdriver stuurt alleen de testbyte.
- Niet op echte hardware of NTSC getest.
- Laden gaat met de gewone KERNAL-routines: op een echte 1541 traag (in VICE ongeveer 15 seconden per
  level). Een eigen snellader zou dat oplossen.
- Waar de snijlijn door een vakje loopt, worden al onthulde beeldpunten met code `%11` in dat vakje even
  wit, tot de lijn gesloten of gewist is. De omzetter kiest het kleur-RAM nu zo dat dit minder opvalt
  (gemeten over de acht levels 1–18 % minder), maar weg is het niet.
- Ideeën: power-ups, een vonk die over de rand jaagt, sneller claimen (twee cellen per byte),
  highscore op disk.
