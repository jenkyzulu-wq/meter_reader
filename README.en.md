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