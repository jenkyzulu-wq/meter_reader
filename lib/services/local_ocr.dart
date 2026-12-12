import 'dart:io';

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import 'image_prep.dart';
import 'ocr_tuning.dart';
import 'tesseract_service.dart';

class OcrLine {
  final String text;
  final double left;
  final double top;
  const OcrLine(this.text, this.left, this.top);
}

class OcrText {
  final String text;
  final List<OcrLine> lines;
  const OcrText(this.text, this.lines);
  static const empty = OcrText('', []);
}

class LocalOcrResult {
  final double? value;
  final String raw;
  LocalOcrResult(this.value, this.raw);
}

/// Gyors, offline felismerés a telefonon (ML Kit). A teljes képről a gyári szám
/// és az óra azonosítása, a kivágott számsorról a mérőállás olvasható ki.
class LocalOcr {
  static Future<OcrText> recognize(String path) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    try {
      final t = await recognizer.processImage(InputImage.fromFilePath(path));
      final lines = <OcrLine>[];
      for (final b in t.blocks) {
        for (final l in b.lines) {
          lines.add(OcrLine(l.text, l.boundingBox.left, l.boundingBox.top));
        }
      }
      return OcrText(t.text, lines);
    } catch (_) {
      return OcrText.empty;
    } finally {
      await recognizer.close();
    }
  }

  /// A felismert szövegből a mérőállás. A számjegyek sorrendje balról jobbra,
  /// felülről lefelé számít.
  static LocalOcrResult digitsFrom(OcrText o, Meter? meter) {
    if (meter != null && meter.isLcd) return _lcdFrom(o, meter);
    final lines = [...o.lines]..sort((a, b) {
        if ((a.top - b.top).abs() < 20) return a.left.compareTo(b.left);
        return a.top.compareTo(b.top);
      });
    final cands = <String>[];
    for (final l in lines) {
      final digits = l.text.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.isNotEmpty) cands.add(digits);
    }
    if (cands.isEmpty) return LocalOcrResult(null, '');
    final all = cands.join();
    if (meter == null) return LocalOcrResult(null, cands.join(' | '));

    final total = meter.intDigits + meter.decDigits;
    String? pick;
    for (final c in cands) {
      if (c.length == total) {
        pick = c;
        break;
      }
    }
    // a számjegyek külön "sorokban" jöttek: összefűzve pont a várt hosszúságú
    if (pick == null && all.length == total) pick = all;
    if (pick == null) {
      for (final c in cands) {
        if (c.length == meter.intDigits) {
          pick = c;
          break;
        }
      }
    }
    if (pick == null) return LocalOcrResult(null, cands.join(' | '));

    final intPart = pick.substring(0, meter.intDigits);
    final decPart = pick.length > meter.intDigits ? pick.substring(meter.intDigits) : '';
    return LocalOcrResult(meter.fromDigits(intPart, decPart), pick);
  }

  /// LCD / hétszegmenses kijelző: a számban tizedespont van, mellette pedig
  /// gyakran regiszterkód (OBIS, pl. 1.8.0), mértékegység (kWh) és tarifa jelzés
  /// is látszik, ezeket nem szabad a mérőállásba keverni.
  static LocalOcrResult _lcdFrom(OcrText o, Meter meter) {
    final lines = [...o.lines]..sort((a, b) {
        if ((a.top - b.top).abs() < 20) return a.left.compareTo(b.left);
        return a.top.compareTo(b.top);
      });
    final cleaned = <String>[];
    for (final l in lines) {
      var t = l.text.toUpperCase();
      t = t.replaceAll(RegExp(r'\b\d{1,2}\.\d{1,2}\.\d{1,2}(\.\d{1,2})?\b'), ' '); // OBIS
      t = t.replaceAll(RegExp(r'K\s*W\s*H|M\s*[3³]|KVARH|KW\b'), ' '); // mértékegység
      t = t.replaceAll('O', '0').replaceAll(RegExp(r'[^0-9.,\s]'), ' ');
      if (t.trim().isNotEmpty) cleaned.add(t);
    }
    if (cleaned.isEmpty) return LocalOcrResult(null, '');
    final total = meter.intDigits + meter.decDigits;

    // 1) tizedesponttal olvasott szám, a várt tizedesszámmal
    String? best;
    for (final t in cleaned) {
      for (final m in RegExp(r'(\d+)\s?[.,]\s?(\d+)').allMatches(t)) {
        final i = m.group(1)!;
        final d = m.group(2)!;
        if (d.length == meter.decDigits && i.length <= meter.intDigits) {
          if (best == null || i.length > best.split('.')[0].length) best = '$i.$d';
        }
      }
    }
    if (best != null) {
      final parts = best.split('.');
      return LocalOcrResult(meter.fromDigits(parts[0], parts[1]), best);
    }

    // 2) a tizedespontot nem látta: pont annyi számjegy, amennyi a kijelzőn van
    for (final t in cleaned) {
      // a tizedesponttal vagy vesszővel tagolt szám itt nem jó: ott a pont helye már ismert
      for (final m in RegExp(r'\d[\d ]*').allMatches(t)) {
        final g = m.group(0)!.replaceAll(' ', '');
        if (g.length == total) {
          return LocalOcrResult(
              meter.fromDigits(g.substring(0, meter.intDigits), g.substring(meter.intDigits)), g);
        }
      }
    }
    return LocalOcrResult(null, cleaned.join(' | '));
  }

  /// Több képet ugyanazzal a felismerővel dolgoz fel (gyorsabb, mint képenként újat nyitni).
  static Future<List<OcrText>> recognizeMany(List<String> paths) async {
    final recognizer = TextRecognizer(script: TextRecognitionScript.latin);
    final out = <OcrText>[];
    try {
      for (final path in paths) {
        try {
          final t = await recognizer.processImage(InputImage.fromFilePath(path));
          final lines = <OcrLine>[];
          for (final b in t.blocks) {
            for (final l in b.lines) {
              lines.add(OcrLine(l.text, l.boundingBox.left, l.boundingBox.top));
            }
          }
          out.add(OcrText(t.text, lines));
        } catch (_) {
          out.add(OcrText.empty);
        }
      }
    } finally {
      await recognizer.close();
    }
    return out;
  }

  /// A kivágott számsor olvasása. [enhance] esetén az eredeti mellett képjavított
  /// változatokat (kontrasztnyújtás, zöld / piros csatorna, invertált) is felismer,
  /// és a találatokat számjegyenként szavaztatja. A piros tizedes számjegyek így
  /// sokkal megbízhatóbban jönnek ki, mint egyetlen szürkeárnyalatos képről.
  static Future<LocalOcrResult> read(String path, Meter? meter,
      {bool enhance = false, OcrTuning tuning = const OcrTuning()}) async {
    if (!enhance || meter == null) return digitsFrom(await recognize(path), meter);

    final tmp = await getTemporaryDirectory();
    final stamp = DateTime.now().microsecondsSinceEpoch;
    final paths = <String>[if (tuning.useOriginal) path];
    final temps = <String>[];
    try {
      final variants = await ImagePrep.enhancedVariants(path, tuning);
      for (var i = 0; i < variants.length; i++) {
        final f = File(p.join(tmp.path, 'ocr_var_${stamp}_$i.jpg'));
        await f.writeAsBytes(variants[i]);
        paths.add(f.path);
        temps.add(f.path);
      }
      var texts = <OcrText>[];
      var engine = tuning.engine;
      if (engine != 'mlkit' && !await TesseractService.hasLang(tuning.tessLang)) {
        engine = 'mlkit'; // nincs letöltött nyelvi adat: ML Kit
      }
      if (engine != 'tesseract') texts = await recognizeMany(paths);
      if (engine != 'mlkit') {
        for (final pth in paths) {
          texts.add(await TesseractService.recognize(pth, tuning.tessLang));
        }
      }
      return consensus([for (final t in texts) digitsFrom(t, meter)], meter);
    } finally {
      for (final f in temps) {
        try {
          File(f).deleteSync();
        } catch (_) {}
      }
    }
  }

  /// Több felismerési eredményből egy: gördülő számjegyeknél számjegyenkénti szavazás
  /// a teljes hosszúságú olvasatok között, LCD-nél a leggyakoribb érték. Döntetlennél a
  /// korábbi (az eredeti képről származó) olvasat nyer.
  static LocalOcrResult consensus(List<LocalOcrResult> results, Meter meter) {
    if (meter.isLcd) {
      final counts = <String, int>{};
      final first = <String, LocalOcrResult>{};
      for (final r in results) {
        if (r.value == null) continue;
        final k = r.value!.toStringAsFixed(meter.decDigits);
        counts[k] = (counts[k] ?? 0) + 1;
        first.putIfAbsent(k, () => r);
      }
      if (counts.isEmpty) return results.isEmpty ? LocalOcrResult(null, '') : results.first;
      var bestK = counts.keys.first;
      for (final k in counts.keys) {
        if (counts[k]! > counts[bestK]!) bestK = k;
      }
      return first[bestK]!;
    }

    final total = meter.intDigits + meter.decDigits;
    final full = [
      for (final r in results)
        if (r.value != null && r.raw.length == total) r.raw,
    ];
    if (full.isEmpty) {
      for (final r in results) {
        if (r.value != null) return r;
      }
      return results.isEmpty ? LocalOcrResult(null, '') : results.first;
    }
    final buf = StringBuffer();
    for (var pos = 0; pos < total; pos++) {
      final counts = List<int>.filled(10, 0);
      for (final s in full) {
        final d = int.tryParse(s[pos]);
        if (d != null) counts[d]++;
      }
      var best = int.parse(full.first[pos]);
      for (var d = 0; d < 10; d++) {
        if (counts[d] > counts[best]) best = d;
      }
      buf.write(best);
    }
    final voted = buf.toString();
    return LocalOcrResult(
      meter.fromDigits(voted.substring(0, meter.intDigits), voted.substring(meter.intDigits)),
      voted,
    );
  }
}
