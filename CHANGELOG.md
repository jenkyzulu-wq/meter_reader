# Valtozasok

## v0.3.0 (2026-12-10)

- Új: mentés és visszaállítás (Beállítások > Mentés és visszaállítás): egyetlen JSON fájl az órákkal, mérésekkel, tanult javításokkal és (választhatóan) a képekkel; ellenőrző összeggel, egyből megosztható e-mailben vagy felhőbe. Visszaállítás előtt megmutatja a tartalmát és megerősítést kér; a csere mindent vagy semmit alapon történik. A beállítások és az AI kulcsa nem kerülnek a mentésbe.
- Új: az óra adatlapján egy gombbal ("P1 állás mentése most") elmenthető a P1 mérő aktuális állása részeredményként; a mérések táblázatában és a statisztikában külön ponttá válik.
- Változás: a P1 beállítás, az automatikus leolvasás és a "P1 állás mentése most" gomb csak villany- és gázóránál érhető el; vízóránál nem jelenik meg.
- Új: élesség-ellenőrzés az élő beolvasásnál: az életlen mintát eldobja és újra élességet állít (a határ a Beállításokban állítható). Zseblámpa-vezérlés a kamerán: ki / automatikus (sötétben bekapcsol, vakító fénynél kikapcsol) / be, a választás megmarad.
- Új: havi és éves összehasonlítás a tavalyi azonos időszakkal (ez a hónap eddig, előző hónap, idei év eddig, elmúlt 12 hónap). Gázóránál a hely megadása után a fogyasztás az időjáráshoz is igazítva látszik: fűtési napfok (20/12) és napfokra vetített változás (Open-Meteo időjárási adatok, helyben tárolva).

