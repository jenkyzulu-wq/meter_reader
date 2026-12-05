import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'db.dart';
import 'models.dart';
import 'services/p1_service.dart';
import 'services/ai_service.dart';
import 'services/image_prep.dart';
import 'services/local_ocr.dart';
import 'services/meter_matcher.dart';
import 'settings.dart';

/// Egy élő mintavétel eredménye (az azonosított óra és az olvasott érték).
class LiveSample {
  final int? meterId;
  final double? value;
  final String raw;
  const LiveSample(this.meterId, this.value, this.raw);
}

class AppState extends ChangeNotifier with WidgetsBindingObserver {
  Settings settings = Settings.defaults();
  List<Meter> meters = [];
  List<Reading> readings = []; // taken_at szerint csökkenő
  List<MeterRef> refs = [];
  bool processing = false;
  Timer? _timer;

  static const int maxAiAttempts = 5;

  Future<void> init() async {
    settings = await Settings.load();
    await reload();
    WidgetsBinding.instance.addObserver(this);
    // Offline → online átmenet: percenként újrapróbáljuk a várakozó képeket.
    _timer = Timer.periodic(const Duration(seconds: 60), (_) {
      unawaited(processPending());
      unawaited(autoP1());
    });
    unawaited(processPending());
    unawaited(autoP1());
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(processPending());
      unawaited(autoP1());
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> reload() async {
    meters = await Db.instance.meters();
    readings = await Db.instance.readings();
    refs = await Db.instance.refs();
    notifyListeners();
  }

  Future<Directory> _imageDir() async {
    final docs = await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(docs.path, 'images'));
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  // ---- Lekérdezések ----
  Meter? meterById(int? id) {
    if (id == null) return null;
    for (final m in meters) {
      if (m.id == id) return m;
    }
    return null;
  }

  Reading? readingById(int id) {
    for (final r in readings) {
      if (r.id == id) return r;
    }
    return null;
  }

  List<Reading> confirmedFor(int meterId) =>
      readings.where((r) => r.meterId == meterId && r.confirmed && r.value != null).toList();

  List<Reading> readingsFor(int meterId) =>
      readings.where((r) => r.meterId == meterId).toList();

  List<Reading> get unconfirmed => readings.where((r) => !r.confirmed).toList();

  int get pendingAiCount => readings.where((r) => r.aiStatus == 'pending').length;

  Reading? lastConfirmed(int? meterId, {DateTime? before, int? excludeId}) {
    if (meterId == null) return null;
    Reading? best;
    for (final r in readings) {
      if (r.meterId != meterId || !r.confirmed || r.value == null) continue;
      if (r.id == excludeId) continue;
      if (before != null && !r.takenAt.isBefore(before)) continue;
      if (best == null || r.takenAt.isAfter(best.takenAt)) best = r;
    }
    return best;
  }

  // ---- Beállítások ----
  Future<void> saveSettings() async {
    await settings.save();
    notifyListeners();
    unawaited(processPending());
  }

  // ---- Órák ----
  Future<int> saveMeter(Meter m) async {
    int id;
    if (m.id == null) {
      id = await Db.instance.insertMeter(m);
    } else {
      await Db.instance.updateMeter(m);
      id = m.id!;
    }
    await reload();
    return id;
  }

  Future<void> deleteMeter(int id) async {
    for (final r in readingsFor(id)) {
      _deleteFile(r.imagePath);
      _deleteFile(r.cropPath);
    }
    for (final r in manualRefsFor(id)) {
      _deleteFile(r.path);
    }
    await Db.instance.deleteMeter(id);
    await reload();
  }

  Future<void> assignBarcodeToMeter(Meter m, String barcode) async {
    m.barcode = barcode;
    await Db.instance.updateMeter(m);
    await reload();
  }

  Future<void> assignSerialToMeter(Meter m, String serial) async {
    m.serialNumber = serial;
    await Db.instance.updateMeter(m);
    await reload();
  }

  /// Felhasználói referencia fotó: az app saját mappájába másoljuk, és a
  /// hash-ével együtt mentjük, hogy az óra képi azonosításához használható legyen.
  Future<void> addReferencePhoto(int meterId, String srcPath) async {
    final dir = await _imageDir();
    final dest = p.join(dir.path, 'ref_${meterId}_${DateTime.now().millisecondsSinceEpoch}.jpg');
    await File(srcPath).copy(dest);
    final h = await MeterMatcher.hashOf(dest);
    if (h == null) {
      _deleteFile(dest);
      return;
    }
    await Db.instance.addRef(meterId, h, path: dest);
    await reload();
  }

  Future<void> deleteReference(MeterRef r) async {
    _deleteFile(r.path);
    await Db.instance.deleteRef(r.id);
    await reload();
  }

  List<MeterRef> manualRefsFor(int meterId) =>
      refs.where((r) => r.meterId == meterId && r.path != null).toList();

  int learnedRefCount(int meterId) =>
      refs.where((r) => r.meterId == meterId && r.path == null).length;

  /// Az óra bélyegképe: a legutóbbi felhasználói referencia fotó, ennek
  /// hiányában a legutóbbi leolvasás képe.
  String? thumbnailFor(int meterId) {
    final manual = manualRefsFor(meterId);
    if (manual.isNotEmpty && File(manual.last.path!).existsSync()) return manual.last.path;
    for (final r in readings) {
      if (r.meterId == meterId && File(r.imagePath).existsSync()) return r.imagePath;
    }
    return null;
  }

  // ---- Új fénykép feldolgozása ----

  /// `crop`: a kameranézet keretének helyzete a képen. Ha meg van adva, a
  /// mérőállást csak a kivágott részből olvassuk, a teljes kép OCR szövegét
  /// pedig a gyári szám alapú azonosításra és javaslatra használjuk.
  Future<Reading> addPhoto(String srcPath, {CropFraction? crop}) async {
    final dir = await _imageDir();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final dest = p.join(dir.path, 'm_$stamp.jpg');
    String? cropPath;

    final prep = await ImagePrep.prepare(srcPath, crop: crop);
    if (prep == null) {
      await File(srcPath).copy(dest);
    } else {
      await File(dest).writeAsBytes(prep.full);
      if (prep.crop != null) {
        cropPath = p.join(dir.path, 'm_${stamp}_crop.jpg');
        await File(cropPath).writeAsBytes(prep.crop!);
      }
    }

    final fullText = await LocalOcr.recognize(dest);
    final match = await MeterMatcher.identify(
      dest,
      meters,
      refs,
      settings.matchThreshold,
      ocrText: fullText.text,
    );
    final meter = meterById(match.meterId);
    final local = cropPath != null
        ? await LocalOcr.read(cropPath, meter, enhance: settings.enhanceOcr)
        : LocalOcr.digitsFrom(fullText, meter);

    final r = Reading(
      meterId: match.meterId,
      imagePath: dest,
      cropPath: cropPath,
      ocrText: fullText.text,
      takenAt: DateTime.now(),
      localValue: local.value,
      localRaw: local.raw,
      aiStatus: (settings.autoProcess && settings.active != null) ? 'pending' : 'none',
      barcode: match.barcode,
      matchMethod: match.method,
      matchScore: match.method == null ? null : match.score,
      imgHash: match.hash,
    );
    r.id = await Db.instance.insertReading(r);
    await reload();
    unawaited(processPending());
    return r;
  }

  // ---- P1 mérő (helyi hálózat) ----
  bool _p1Busy = false;
  final Map<int, DateTime> _p1RetryAfter = {};

  /// A P1 mérőtől kapott érték mentése jóváhagyott mérésként (kép nélkül).
  Future<Reading> saveP1Reading(Meter m, double value, {String? note}) async {
    final r = Reading(
      meterId: m.id,
      imagePath: '',
      takenAt: DateTime.now(),
      localValue: value,
      localRaw: 'p1',
      confirmed: true,
      value: value,
      matchMethod: 'p1',
      note: note ?? 'P1: ${m.p1Field}',
    );
    r.id = await Db.instance.insertReading(r);
    await reload();
    return r;
  }

  /// Naponta egyszer, csendben lekéri az automatikus P1-es órák értékét. A
  /// lekérés az app megnyitásakor és előtérbe kerülésekor, illetve nyitott appnál
  /// percenként ellenőrizve fut (háttérszolgáltatás nélkül), sikertelenség esetén
  /// fél óra múlva próbálja újra.
  Future<void> autoP1() async {
    if (_p1Busy) return;
    _p1Busy = true;
    try {
      final now = DateTime.now();
      for (final m in List<Meter>.of(meters)) {
        if (!m.p1Auto || !m.hasP1 || m.id == null) continue;
        final wait = _p1RetryAfter[m.id!];
        if (wait != null && now.isBefore(wait)) continue;
        final today = readings.any((r) =>
            r.meterId == m.id &&
            r.matchMethod == 'p1' &&
            r.takenAt.year == now.year &&
            r.takenAt.month == now.month &&
            r.takenAt.day == now.day);
        if (today) continue;
        try {
          final (_, v) = await P1Service.readValue(m);
          await saveP1Reading(m, v, note: 'P1 (automatikus): ${m.p1Field}');
          _p1RetryAfter.remove(m.id!);
        } catch (_) {
          _p1RetryAfter[m.id!] = now.add(const Duration(minutes: 30));
        }
      }
    } finally {
      _p1Busy = false;
    }
  }

  /// Egy élő mintavétel: a keret tartalmából olvas számot. Amíg nincs rögzített óra,
  /// a teljes képről azonosítja (vonalkód, gyári szám, kép); ha csak egy óra van, azt használja.
  Future<LiveSample> sampleFrame(String srcPath, CropFraction crop, {int? lockedMeterId}) async {
    final locked = meterById(lockedMeterId) ?? (meters.length == 1 ? meters.first : null);
    final prep = await ImagePrep.prepare(srcPath, crop: crop, cropOnly: locked != null);
    if (prep == null || prep.crop == null) return const LiveSample(null, null, '');
    final tmp = await getTemporaryDirectory();
    final cropFile = File(p.join(tmp.path, 'live_crop.jpg'));
    await cropFile.writeAsBytes(prep.crop!);

    var meter = locked;
    if (meter == null) {
      final fullFile = File(p.join(tmp.path, 'live_full.jpg'));
      await fullFile.writeAsBytes(prep.full);
      final text = await LocalOcr.recognize(fullFile.path);
      final match = await MeterMatcher.identify(
        fullFile.path,
        meters,
        refs,
        settings.matchThreshold,
        ocrText: text.text,
      );
      meter = meterById(match.meterId);
    }
    if (meter == null) return const LiveSample(null, null, '');
    final local = await LocalOcr.read(cropFile.path, meter, enhance: settings.enhanceOcr);
    return LiveSample(meter.id, local.value, local.raw);
  }

  Future<void> assignMeter(Reading r, int? meterId) async {
    r.meterId = meterId;
    r.matchMethod = meterId == null ? null : 'manual';
    r.matchScore = null;
    final meter = meterById(meterId);
    if (meter != null) {
      final local = await LocalOcr.read(r.cropPath ?? r.imagePath, meter,
          enhance: settings.enhanceOcr && r.cropPath != null);
      r.localValue = local.value;
      r.localRaw = local.raw;
      if (r.aiStatus == 'none' && settings.autoProcess && settings.active != null) {
        r.aiStatus = 'pending';
      }
    }
    await Db.instance.updateReading(r);
    notifyListeners();
    unawaited(processPending());
  }

  /// Kézi AI ellenőrzés: egyetlen próbálkozás, hibánál "error" lesz (nem ismétli
  /// magától, a felhasználó nyomhatja újra).
  Future<void> requestAi(Reading r) async {
    r.aiStatus = 'pending';
    r.aiAttempts = maxAiAttempts - 1;
    r.aiError = null;
    await Db.instance.updateReading(r);
    notifyListeners();
    unawaited(processPending());
  }

  Future<void> confirm(Reading r, double value) async {
    r.value = value;
    r.confirmed = true;
    await Db.instance.updateReading(r);
    if (r.meterId != null && r.imgHash != null) {
      await Db.instance.addRef(r.meterId!, r.imgHash!);
    }
    await reload();
  }

  Future<void> unconfirm(Reading r) async {
    r.confirmed = false;
    await Db.instance.updateReading(r);
    notifyListeners();
  }

  Future<void> deleteReading(Reading r) async {
    _deleteFile(r.imagePath);
    _deleteFile(r.cropPath);
    await Db.instance.deleteReading(r.id!);
    await reload();
  }

  void _deleteFile(String? path) {
    if (path == null) return;
    try {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    } catch (_) {}
  }

  // ---- AI feldolgozási sor ----
  Future<void> processPending() async {
    if (processing) return;
    final profile = settings.active;
    if (profile == null) return;
    final todo = readings
        .where((r) => r.aiStatus == 'pending' && r.meterId != null)
        .toList();
    if (todo.isEmpty) return;

    processing = true;
    notifyListeners();
    try {
      for (final r in todo) {
        final meter = meterById(r.meterId);
        final last = lastConfirmed(r.meterId, before: r.takenAt, excludeId: r.id)?.value;
        final imagePath =
            (settings.aiUseCrop && r.cropPath != null) ? r.cropPath! : r.imagePath;
        try {
          final res = await AiService.read(
            profile: profile,
            settings: settings,
            image: File(imagePath),
            meter: meter,
            lastValue: last,
          );
          r.aiValue = res.value;
          r.aiRaw = res.raw;
          r.aiError = res.note;
          r.aiStatus = 'done';
        } catch (e) {
          r.aiAttempts += 1;
          r.aiError = '$e';
          if (r.aiAttempts >= maxAiAttempts) r.aiStatus = 'error';
          await Db.instance.updateReading(r);
          notifyListeners();
          // Hálózati hiba → a többit nem erőltetjük, majd a következő körben.
          if (e is SocketException || e is TimeoutException || e is http.ClientException) {
            break;
          }
          continue;
        }
        await Db.instance.updateReading(r);
        notifyListeners();
      }
    } finally {
      processing = false;
      notifyListeners();
    }
  }

  // ---- Betanító adathalmaz exportja (finomhangoláshoz) ----
  Future<void> exportDataset() async {
    final rows = readings
        .where((r) => r.confirmed && r.value != null && r.meterId != null)
        .toList()
        .reversed
        .toList();
    if (rows.isEmpty) return;
    final lines = <String>[];
    final files = <XFile>[];
    for (final r in rows) {
      final m = meterById(r.meterId);
      // a kivágott számsor a betanításhoz a legjobb példa
      final path = (r.cropPath != null && File(r.cropPath!).existsSync()) ? r.cropPath! : r.imagePath;
      if (m == null || !File(path).existsSync()) continue;
      final d = m.splitDigits(r.value!);
      lines.add(jsonEncode({
        'image': p.basename(path),
        'cropped': path == r.cropPath,
        'meter_type': m.type,
        'display': m.display,
        'unit': m.unit,
        'int_digits': m.intDigits,
        'dec_digits': m.decDigits,
        'integer_digits': d.integer,
        'decimal_digits': d.decimal,
        'value': r.value,
        'taken_at': r.takenAt.toIso8601String(),
      }));
      files.add(XFile(path));
    }
    final tmp = await getTemporaryDirectory();
    final f = File(p.join(tmp.path, 'dataset.jsonl'));
    await f.writeAsString(lines.join('\n'));
    await Share.shareXFiles([XFile(f.path), ...files], text: 'Óraleolvasó adathalmaz');
  }
}
