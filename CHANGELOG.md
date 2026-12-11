# Valtozasok

## v0.4.0 (2026-12-11)

- Új: a kamera felbontása állítható (alapból 4K a korábbi 1080p helyett), a felismerés a kivágott számsort az eredeti felbontásban kapja. Az adatbázisba lekicsinyített kép kerül (állítható méret, alapból 1200 képpont).
- Kezelőelemek kinézete: a színvilág mellett választható a kontrollok stílusa is (Modern, Egyszerű, Domború 3D, Süllyesztett, Csillogó, Retro, Steampunk) élő előnézettel a Beállítások > Megjelenés alatt
- Steampunk kezelőelem-stílus: sárgaréz-réz színek, szegecses kártyák, fémes gombok, talpas betűtípus (a színvilág választást felülírja)

## v0.3.0 (2026-12-10)

- Új: mentés és visszaállítás (Beállítások > Mentés és visszaállítás): egyetlen JSON fájl az órákkal, mérésekkel, tanult javításokkal és (választhatóan) a képekkel; ellenőrző összeggel, egyből megosztható e-mailben vagy felhőbe. Visszaállítás előtt megmutatja a tartalmát és megerősítést kér; a csere mindent vagy semmit alapon történik. A beállítások és az AI kulcsa nem kerülnek a mentésbe.
- Új: az óra adatlapján egy gombbal ("P1 állás mentése most") elmenthető a P1 mérő aktuális állása részeredményként; a mérések táblázatában és a statisztikában külön ponttá válik.
- Változás: a P1 beállítás, az automatikus leolvasás és a "P1 állás mentése most" gomb csak villany- és gázóránál érhető el; vízóránál nem jelenik meg.
- Új: élesség-ellenőrzés az élő beolvasásnál: az életlen mintát eldobja és újra élességet állít (a határ a Beállításokban állítható). Zseblámpa-vezérlés a kamerán: ki / automatikus (sötétben bekapcsol, vakító fénynél kikapcsol) / be, a választás megmarad.
- Új: havi és éves összehasonlítás a tavalyi azonos időszakkal (ez a hónap eddig, előző hónap, idei év eddig, elmúlt 12 hónap). Gázóránál a hely megadása után a fogyasztás az időjáráshoz is igazítva látszik: fűtési napfok (20/12) és napfokra vetített változás (Open-Meteo időjárási adatok, helyben tárolva).

