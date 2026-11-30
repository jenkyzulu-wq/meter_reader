# Óraleolvasó (Flutter)

Gáz- és vízóra leolvasó: fénykép → óra azonosítása (vonalkód / képi hasonlóság) →
gyors telefonos felismerés (offline) → AI felismerés egy szabadon beállítható végponton →
jóváhagyás → helyi SQLite adatbázis, grafikonok, statisztika.

## Gyors indítás Windowson

Dupla kattintás a `setup_and_build.bat` fájlra: telepíti a Git-et, a JDK 17-et, a Flutter SDK-t (`C:\Claude\tools`) és az Android SDK-t, legenerálja az `android/` mappát, beállítja a manifestet, majd lefordítja a `meter_reader.apk` fájlt. Újrafuttatható; a napló a `setup_build.log` fájlba kerül.

Utána a gyors fordításhoz: `build.bat` (release APK), `build.bat debug`, `build.bat release clean`, `build.bat release install` (USB-s telefonra telepít), `build.bat analyze` (csak elemzés). A napló a `build.log` fájlba kerül.

## Kézi indítás

A projekt `lib/` és `pubspec.yaml` része kész, az Android mappát a Flutter generálja:

```bash
flutter create --org hu.example --project-name meter_reader meter_reader_tmp
cp -r meter_reader_tmp/android meter_reader_tmp/ios  ./     # az android/ (és ha kell ios/) mappa
rm -rf meter_reader_tmp
flutter pub get
```

(Vagy: `flutter create .` ebben a mappában – a meglévő `lib/` és `pubspec.yaml` felülíródhat,
ilyenkor a zip-ből állítsd vissza.)

### Android beállítások

`android/app/build.gradle(.kts)`: `minSdk = 24`

`android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
<application
    android:usesCleartextTraffic="true"   <!-- http://192.168.x.x Ollama szerverhez -->
    ... >
```

(A `usesCleartextTraffic` csak helyi, titkosítatlan http végponthoz kell; külső szolgáltatóhoz https-t használj.)

Ha a pub verziók ütköznek, futtasd: `flutter pub upgrade --major-versions`.

## Működés

1. **Fotó** (`image_picker`, max 1600 px) → a kép az app saját mappájába kerül.
2. **Azonosítás** (`services/meter_matcher.dart`):
   - vonalkód (ML Kit, offline) → egyezés az órához mentett vonalkóddal,
   - ha nincs, 256 bites dHash képi ujjlenyomat összehasonlítása az órához mentett
     referenciákkal. Minden jóváhagyott mérés fotója új referencia lesz (óránként max 12), így
     az azonosítás használat közben javul. Bizonytalan esetben az óra kézzel választható.
3. **Helyi felismerés** (`services/local_ocr.dart`): ML Kit szövegfelismerés, offline.
   Gördülő számjegyeknél pontatlan lehet, ez csak előzetes javaslat.
4. **AI felismerés** (`services/ai_service.dart`): OpenAI-kompatibilis
   `POST {baseUrl}/chat/completions`, képpel (base64). Működik Ollamával
   (`http://szerver:11434/v1`), LM Studióval, vLLM-mel, OpenAI-jal, Gemini OpenAI-kompat.
   végpontjával, OpenRouterrel. Több végpont menthető, egy az aktív.
   Offline állapotban a kép `pending` marad, és percenként, illetve az app előtérbe kerülésekor
   újrapróbálja. Hálózati hibánál nem ismétli értelmetlenül (legfeljebb 5 próba / kép).
5. **Jóváhagyás**: a felhasználó látja a helyi és az AI értéket, javíthat, ellenőrzi
   (kisebb az előzőnél → figyelmeztetés), majd menti. A grafikon és a statisztika csak jóváhagyott
   értékekből számol.

## Kamera, számsor-keret és gyári szám

- **Saját kameranézet** fektetett téglalap kerettel (főképernyő → „Leolvasás”). A keretet húzással mozgathatod,
  a csúszkával átméretezheted; az utolsó helyzetét megjegyzi. A fotó után a keret tartalmát vágja ki az app:
  a mérőállást **csak a kivágott részből** olvassa (telefonos OCR és AI is), így sokkal kevesebb a téves számjegy.
  A teljes kép is megmarad, a kivágás mellett látszik a leolvasás képernyőn. Galériából választott képnél nincs kivágás.
- **Gyári szám**: a teljes kép OCR szövegéből az app javaslatot tesz a gyári számra (leolvasás képernyő és az
  óra adatlapja: dokumentum-szkenner ikon). Ha az órának meg van adva a gyári száma, a leolvasáskor ez alapján is
  azonosítja (1-2 felismerési hibát elnéz). Az azonosítás sorrendje: vonalkód → gyári szám → képi hasonlóság.
- **Megjelenés**: Beállítások → Megjelenés: rendszer/világos/sötét mód, 8 színvilág, valódi fekete (AMOLED) sötét mód.
- **Egyedi vezérlők**: mechanikus számláló stílusú kijelző (fekete egész, piros tizedes számjegyek) és ugyanilyen
  szerkeszthető „dobok”: a számjegyek fel-le húzással vagy a nyilakkal léptethetők.

## Órák nyilvántartása

Főképernyő → óra ikon (tachométer): minden órához adatlap (név, típus, mértékegység, gyári szám,
elhelyezés, szolgáltató, számjegyek száma, vonalkód, üzembe helyezés, hitelesítés lejárata, megjegyzés)
és tetszőleges számú **referencia fotó** (fényképezés vagy galéria). A referencia fotók alapján ismeri fel
az app a vonalkód nélküli órákat; a jóváhagyott mérések fotói automatikusan további referenciát adnak.
A kártyák jelzik, ha egy órának nincs vonalkódja és referencia képe, vagy közeleg / lejárt a hitelesítése.
Az „Azonosítás kipróbálása” gomb (nagyító ikon) egy teszt fotóról megmutatja, melyik órát ismerné fel és
milyen hasonlósággal, mentés nélkül. Az adatbázis a frissítéskor magától átáll (v1 -> v4), a meglévő adatok megmaradnak.

## Óratípusok: gáz, víz, villany, LCD kijelző

- Az óra típusa **Gáz, Víz vagy Villany**, ettől függetlenül a számlap lehet **gördülő számjegyes** vagy **LCD (hétszegmenses)**. Így LCD-s villanyóra és digitális vízóra is felvehető. Új villanyóránál az alapérték LCD, 6 egész + 2 tizedes számjegy és kWh, ezeket az óra szerkesztésekor át lehet írni.
- LCD-nél megadható a **leolvasandó regiszter** (pl. `1.8.0`), ha az óra több értéket vált egymás után. A regiszter kódját, a mértékegységet és a tarifajelzést az offline felismerő kiszűri, nem keveri a mérőállásba.
- Az offline értelmező a tizedespontot is felhasználja. A hétszegmenses számjegyeket az ML Kit gyengébben olvassa, mint a nyomtatott szöveget, ezért LCD-nél gyakrabban kell az AI gomb vagy a kézi javítás.
- Az LCD-hez külön, szerkeszthető AI prompt tartozik (Beállítások → Prompt), a `{{register}}` helyettesítővel.
- Az adatbázis v5-re frissül (`display`, `register`), a meglévő órák gördülő számjegyesek maradnak.

## Elszámolási időszak, egységár, havi átalány

Minden óra adatlapján megadható: **egységár** (Ft / mértékegység), **havi átalány** (Ft / hó), **fordulónap**
(az elszámolási időszak kezdete), az **időszak hossza** (1, 2, 3, 4, 6 vagy 12 hónap) és opcionálisan a
**mérőállás a fordulónapon**. Az óra részletes nézetében (és röviden a főképernyő kártyáján) az app mindig mutatja:
- a fordulónap óta mért fogyasztást és annak értékét az egységáron,
- a befizetett átalányt eddig (a hónapok hosszával arányosan),
- az **egyenleget** (túlfizetés / hátralék, színen kívül ikonnal és szöveggel is jelölve),
- a várható időszak végi fogyasztást és egyenleget. Ha van az előző időszakra is elég mérés, a becslés
  **szezonális** (az előző időszak azonos szakaszának görbéje alapján, ez gáznál sokkal pontosabb), különben lineáris.
- grafikont: tényleges fogyasztás, szaggatott előrejelzés és a halmozott átalány, Ft vagy mennyiség nézetben, a „ma” jelzéssel.
Az egyenleg az utolsó jóváhagyott mérés napjáig számol, ezért érdemes rendszeresen leolvasni.

## Leolvasás képernyő és az AI gomb

A leolvasás képernyő egy képernyőre kifér, görgetés nélkül (a kép tölti ki a maradék helyet). Az AI **nem fut magától**:
a mért (telefonos, offline) érték mellett egy AI gomb van. Rányomva az AI ellenőrzi az aktuális értéket:
- **pipa** (zöld): az AI ugyanazt olvasta, megerősítette,
- **felkiáltójel** (piros): eltér, ilyenkor egy sor mutatja az AI értékét a „Használ” gombbal,
- **kérdőjel / újra** ikon: az AI nem tudta kiolvasni, vagy hiba történt (egy próbálkozás, nem ismétli magától).
Az automatikus ellenőrzés a Beállításokban kapcsolható be (alapból ki van kapcsolva).

## Prompt és modell

A Beállítások képernyőn szerkeszthető a system és a felhasználói prompt. Helyettesítők:
`{{meter_name}}`, `{{meter_type}}`, `{{unit}}`, `{{int_digits}}`, `{{dec_digits}}`, `{{last_value}}`.
A modellnek JSON-t kell visszaadnia:
`{"integer_digits":"01234","decimal_digits":"567","confidence":0.9,"note":""}`
(`?` jelöli az olvashatatlan számjegyet).

Javasolt modellek Ollamához: `qwen2.5vl:7b`, `gemma3`, `llama3.2-vision`, `minicpm-v`.
Próbáld ki mindet 10–20 saját fotón, és a pontosabbat állítsd be.

Ollama elérése a hálózaton: `OLLAMA_HOST=0.0.0.0 ollama serve`; kintről VPN-nel (pl. Tailscale).

## Finomhangolás

Beállítások → „Adathalmaz exportálása”: `dataset.jsonl` + a hozzá tartozó fotók. Soronként:
`image`, `integer_digits`, `decimal_digits`, `value`, `meter_type` stb.
Ebből látó modellre (pl. Qwen2.5-VL LoRA) lehet betanítást végezni, majd a kapott modellt
az Ollamán/szerveren futtatva csak a végpontnál kell megadni.

## Ismert korlátok / következő lépések

- A kód még nem volt lefordítva és eszközön kipróbálva; az első `flutter analyze` után
  apróbb javítások várhatók (csomagverziók, elavult API-k).
- Az API kulcs jelenleg `shared_preferences`-ben van; érzékeny kulcshoz `flutter_secure_storage` ajánlott.
- A képi azonosítás az egész kép ujjlenyomatán alapul: ugyanabból a szögből, hasonló
  fényben készült fotókon működik jól. Ha nem, a vonalkód a megbízható út.
- Később: saját TFLite számjegy-osztályozó a telefonra (az exportált adathalmazból tanítva) az offline pontosság javítására.

---

# Meter Reader (Flutter)

Gas and water meter reader: photo → meter identification (barcode / visual similarity) → fast on-device OCR (offline) → AI recognition via configurable endpoint → user confirmation → local SQLite database, charts, statistics.

## Quick Start on Windows

Double-click `setup_and_build.bat`: installs Git, JDK 17, Flutter SDK (`C:\Claude\tools`) and Android SDK, generates the `android/` folder, configures the manifest, then builds `meter_reader.apk`. Re-runnable; logs go to `setup_build.log`.

After that, quick builds: `build.bat` (release APK), `build.bat debug`, `build.bat release clean`, `build.bat release install` (install to USB-connected phone), `build.bat analyze` (analysis only). Logs go to `build.log`.

## Manual Setup

The project's `lib/` and `pubspec.yaml` are ready; Flutter generates the Android folder:

```bash
flutter create --org hu.example --project-name meter_reader meter_reader_tmp
cp -r meter_reader_tmp/android meter_reader_tmp/ios  ./     # android/ (and ios/ if needed)
rm -rf meter_reader_tmp
flutter pub get
```

(Or: `flutter create .` in this folder – existing `lib/` and `pubspec.yaml` may be overwritten, restore from zip if so.)

### Android Settings

`android/app/build.gradle(.kts)`: `minSdk = 24`

`android/app/src/main/AndroidManifest.xml`:

```xml
<uses-permission android:name="android.permission.INTERNET"/>
<application
    android:usesCleartextTraffic="true"   <!-- for http://192.168.x.x Ollama server -->
    ... >
```

(`usesCleartextTraffic` only needed for local unencrypted HTTP endpoints; use HTTPS for external providers.)

If pub versions conflict, run: `flutter pub upgrade --major-versions`.

## How It Works

1. **Photo** (`image_picker`, max 1600 px) → saved to app's private folder.
2. **Identification** (`services/meter_matcher.dart`):
   - Barcode (ML Kit, offline) → match against stored barcode for the meter,
   - If none, 256-bit dHash visual fingerprint comparison against stored references. Every confirmed reading photo becomes a new reference (max 12 per meter), so identification improves with use. Uncertain cases allow manual meter selection.
3. **On-device OCR** (`services/local_ocr.dart`): ML Kit text recognition, offline. Rolling digits may be inaccurate; this is only a preliminary suggestion.
4. **AI Recognition** (`services/ai_service.dart`): OpenAI-compatible `POST {baseUrl}/chat/completions` with image (base64). Works with Ollama (`http://server:11434/v1`), LM Studio, vLLM, OpenAI, Gemini OpenAI-compatible endpoint, OpenRouter. Multiple endpoints can be saved, one active. Offline images stay `pending` and retry every minute and on app foreground. Network errors don't retry endlessly (max 5 attempts per image).
5. **Confirmation**: user sees both on-device and AI values, can edit, verify (warning if lower than previous), then save. Charts and stats use only confirmed values.

## Camera, Digit Frame & Serial Number

- **Custom camera view** with landscape rectangle frame (Home → "Read"). Frame draggable, resizable via slider; last position remembered. After photo, app crops to frame content: meter reading is read **only from the cropped region** (both on-device OCR and AI), drastically reducing misreads. Full photo also kept, shown next to crop on review screen. Gallery images have no crop.
- **Serial number**: app suggests serial from full-image OCR (read screen & meter detail: document scanner icon). If meter has a serial stored, it's also used for identification (tolerates 1-2 OCR errors). Identification order: barcode → serial → visual similarity.
- **Appearance**: Settings → Appearance: system/light/dark mode, 8 color themes, true black (AMOLED) dark mode.
- **Custom controls**: mechanical counter style display (black integers, red decimals) and editable "dials": digits adjustable by drag or arrows.

## Meter Registry

Home → meter icon (tachometer): each meter has a detail card (name, type, unit, serial, location, provider, digit count, barcode, installation date, calibration expiry, notes) and unlimited **reference photos** (camera or gallery). Reference photos enable recognition of meters without barcodes; confirmed reading photos automatically add new references. Cards warn if a meter lacks both barcode and reference photo, or if calibration is near/expired. "Test Identification" button (magnifier) shows which meter would be recognized from a test photo and with what similarity, without saving. Database auto-migrates on update (v1 → v4), existing data preserved.

## Meter Types: Gas, Water, Electricity, LCD Display

- Meter **type** is **Gas, Water, or Electricity**, independently the display can be **rolling digits** or **LCD (7-segment)**. So LCD electricity meter and digital water meter are both supported. New electricity meter defaults to LCD, 6 integer + 2 decimal digits, kWh; editable on meter edit.
- For LCD, a **readable register** can be specified (e.g. `1.8.0`) if meter cycles multiple values. Register code, unit, and tariff indicator are filtered by offline recognizer, not mixed into reading.
- Offline parser uses decimal point too. 7-segment digits are read less reliably by ML Kit than printed text, so LCD needs AI button or manual correction more often.
- LCD has separate editable AI prompt (Settings → Prompt), with `{{register}}` placeholder.
- Database upgrades to v5 (`display`, `register`); existing meters stay rolling-digit.

## Billing Period, Unit Price, Monthly Advance

Each meter detail can have: **unit price** (HUF / unit), **monthly advance** (HUF / month), **start date** (billing period start), **period length** (1, 2, 3, 4, 6, or 12 months) and optionally **reading at period start**. Meter detail view (and briefly on home card) always shows:
- Consumption since start date and its value at unit price,
- Advances paid so far (pro-rated by month length),
- **Balance** (overpayment / shortfall, indicated by color, icon, and text),
- Expected end-of-period consumption and balance. If previous period has enough readings, estimate is **seasonal** (based on same period last year, much more accurate for gas), otherwise linear.
- Chart: actual consumption, dotted forecast, cumulative advance, in HUF or quantity view, with "today" marker.
Balance calculates up to last confirmed reading date, so regular reads are worthwhile.

## Read Screen & AI Button

Read screen fits on one screen, no scrolling (image fills remaining space). AI **does not run automatically**: next to the on-device (offline) value is an AI button. On press, AI verifies current value:
- **Checkmark** (green): AI read same value, confirmed,
- **Exclamation** (red): differs, shows AI value with "Use" button,
- **Question mark / refresh** icon: AI couldn't read or error (single attempt, no auto-retry).
Auto-verification toggle in Settings (off by default).

## Prompt & Model

System and user prompts editable in Settings. Placeholders:
`{{meter_name}}`, `{{meter_type}}`, `{{unit}}`, `{{int_digits}}`, `{{dec_digits}}`, `{{last_value}}`.
Model must return JSON:
`{"integer_digits":"01234","decimal_digits":"567","confidence":0.9,"note":""}`
(`?` marks unreadable digit).

Recommended models for Ollama: `qwen2.5vl:7b`, `gemma3`, `llama3.2-vision`, `minicpm-v`.
Test each on 10–20 own photos, pick the most accurate.

Ollama network access: `OLLAMA_HOST=0.0.0.0 ollama serve`; external via VPN (e.g. Tailscale).

## Fine-tuning

Settings → "Export Dataset": `dataset.jsonl` + associated photos. Per line:
`image`, `integer_digits`, `decimal_digits`, `value`, `meter_type`, etc.
From this, a vision model (e.g. Qwen2.5-VL LoRA) can be trained, then served on Ollama/server – only endpoint needs updating.

## Known Limitations / Next Steps

- Code not yet built and tested on device; minor fixes expected after first `flutter analyze` (package versions, deprecated APIs).
- API key currently in `shared_preferences`; `flutter_secure_storage` recommended for sensitive keys.
- Visual identification uses whole-image fingerprint: works well for photos from same angle/lighting. If not, barcode is the reliable path.
- Later: custom TFLite digit classifier for phone (trained from exported dataset) to improve offline accuracy.
