// src/data.asm — teksten voor de HUD, titel en berichten (schermcodes, hoofdletters)

// een regel van precies 40 tekens, tekst in het midden
.macro Midden(s) {
        .var links = floor([40 - s.size()] / 2)
        .if (links > 0) {
        .fill links, $20
        }
        .text s
        .if (40 - links - s.size() > 0) {
        .fill 40 - links - s.size(), $20
        }
}

//                 0123456789012345678901234567890123456789
hudsjabloon:
        .text      " SCORE 000000    HI 000000    LEVEL 01  "
        .text      " LIVES 3     AREA   0%    GOAL 75%      "
titelrij:
        .text      "  PRESS FIRE TO START      HI 000000    "

.errorif titelrij - hudsjabloon != 80, "HUD-sjabloon moet 80 tekens zijn"

ber0:   Midden("GET READY!")
ber1:   Midden("LEVEL CLEAR!")
ber2:   Midden("LEVEL CLEAR!   EXTRA LIFE!")
ber3:   Midden("GAME OVER")
ber4:   Midden("PAUSED - PRESS P")
berichtlo: .byte <ber0, <ber1, <ber2, <ber3, <ber4
berichthi: .byte >ber0, >ber1, >ber2, >ber3, >ber4

tekst0: Midden("JOYSTICK 2, ARROW KEYS OR WASD + SPACE")
tekst1: Midden("HOLD FIRE AND STEER TO CUT THE DARK")
tekst2: Midden("CLOSE YOUR LINE TO CLAIM THE LIGHT")
tekst3: Midden("CLAIM 75 PERCENT TO CLEAR A LEVEL")
tekst4: Midden("NEVER LET THE CORE TOUCH YOUR LINE")
tekst5: Midden("DON'T STOP CUTTING: THE FUSE BURNS")
tekst6: Midden("A SPARK HUNTS YOU ALONG THE EDGE")
tekst7: Midden("CLAIM A PRISM: FREEZE, BONUS OR A LIFE")
tekst8: Midden("P = PAUSE      RUN/STOP = QUIT")
tekstlo: .byte <tekst0, <tekst1, <tekst2, <tekst3, <tekst4, <tekst5, <tekst6, <tekst7, <tekst8
teksthi: .byte >tekst0, >tekst1, >tekst2, >tekst3, >tekst4, >tekst5, >tekst6, >tekst7, >tekst8
.errorif tekstlo - tekst0 != AANTAL_TEKSTEN * 40, "AANTAL_TEKSTEN klopt niet"
