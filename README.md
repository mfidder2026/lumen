# LUMEN

Een eigen snij-en-claimspel (Qix-genre) voor de Commodore 64, in 6502-assembly met Kick Assembler, PAL.

Het veld is donker. Snij een lijn het donker in en kom terug op het licht: het stuk zonder de kern wordt
licht en daar verschijnt een geschilderd beeld. Bij 75 % licht is het level gehaald. Onderweg: de kern,
vonken, een jager over de rand, de lont als je stilstaat, en af en toe een prisma als power-up.
Acht levels, elk met een eigen beeld; de topscore blijft op de diskette staan.

## Spelen

Haal `lumen-<versie>.d64` bij de [laatste release](../../releases/latest) en start hem in VICE of op een
C64 met 1541:

```bash
x64sc -autostart lumen-v0.1.0.d64
```

Start de diskette, niet een losse `.prg`: het spel laadt zijn levelbeelden van de schijf en schrijft er de
topscore op.

Besturing: joystick in poort 2, de cursortoetsen of W A S D, met SPATIE als vuur. Vuur + richting snijdt
het donker in. P = pauze, RUN/STOP = terug naar de titel.

## Bouwen

Nodig: Java 8 of nieuwer, Kick Assembler 5.25 (`KickAss.jar`, van [theweb.dk](https://theweb.dk/KickAssembler/))
en zsh (op macOS standaard).

```bash
KICKASS_JAR=/pad/naar/KickAss.jar ./build.sh lumen.asm
```

Dat maakt `build/lumen.prg` en `build/lumen.d64`. Zonder `KICKASS_JAR` zoekt `build.sh` de jar op een paar
bekende plekken; `./build.sh --help` toont de opties.

De beelden in `data/lumen/` zijn gemaakt met `tools/maakkunst.py` (Python 3 met numpy en Pillow) en staan in
de repo, zodat de build ze niet opnieuw hoeft te renderen.

## Testen

`tools/speeltest.py` start een kopie van de diskette in VICE 3.10 en speelt het spel via een testbyte, met
scenario's voor snijden, laden, de snellader, de jager, het prisma en de topscore. Zie
[docs/LUMEN.md](docs/LUMEN.md#bouwen-en-testen).

## Build en release

GitHub Actions bouwt de diskette bij elke push naar `main` (artefact `lumen-d64` bij de run). Een tag `v*`
maakt een release met de diskette erbij; de tekst komt uit `docs/releases/<tag>.md`:

```bash
git tag v0.2.0 && git push origin v0.2.0
```

## Meer

Ontwerp, geheugenkaart, snellader, testresultaten en wat nog niet af is: [docs/LUMEN.md](docs/LUMEN.md).
