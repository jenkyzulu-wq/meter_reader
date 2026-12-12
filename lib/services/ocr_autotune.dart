import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../models.dart';
import 'local_ocr.dart';
import 'ocr_tuning.dart';
import 'pipeline.dart';
import 'tesseract_service.dart';

class AutoTuneResult {
  final OcrTuning best;
  final double score;
  final bool exact;
  final String summary;

  /// A teljes, részletes napló (JSON-ba írható).
  final Map<String, dynamic> log;
  const AutoTuneResult(this.best, this.score, this.exact, this.summary, this.log);
}

/// Automatikus hangolás: a mintaképet többféle lánccal feldolgozza, felismerteti, és
/// az eredményt a beírt helyes értékkel veti össze számjegyenként. A legjobb kiinduló
/// láncot kis lépésekkel (kontraszt, fényerő, gamma, küszöb, méret, keret, inverz...)
/// finomítja, amíg javul. Minden próbát naplóz.
class OcrAutoTune {
  static int _lev(String a, String b) {
    if (a == b) return 0;
    if (a.isEmpty) return b.length;
    if (b.isEmpty) return a.length;
    var prev = List<int>.generate(b.length + 1, (i) => i);
    for (var i = 1; i <= a.length; i++) {
      final cur = List<int>.filled(b.length + 1, 0);
      cur[0] = i;
      for (var j = 1; j <= b.length; j++) {
        final cost = a[i - 1] == b[j - 1] ? 0 : 1;
        cur[j] = min(min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
      }
      prev = cur;
    }
    return prev[b.length];
  }

  /// 1 = pontosan a várt számjegysor, 0 = semmi sem egyezik.
  static double score(String got, String want) {
    if (want.isEmpty) return 0;
    final m = max(got.length, want.length);
    return 1 - _lev(got, want) / m;
  }

  /// A beírt érték számjegyei az óra számjegyszámával (pl. 12345,678 -> 12345678).
  static ({String all, String ip, String dp}) targetDigits(Meter m, double v) {
    final s = v.toStringAsFixed(m.decDigits);
    final parts = s.split('.');
    final ip = parts[0].padLeft(m.intDigits, '0');
    final dp = parts.length > 1 ? parts[1] : '';
    return (all: ip + dp, ip: ip, dp: dp);
  }

  static String _key(List<OcrStep> s) => s.map((e) => '${e.type}:${e.a.toStringAsFixed(2)}:${e.s}').join('|');

  static List<List<OcrStep>> _seeds() {
    final out = <List<OcrStep>>[];
    for (final ch in ['lum', 'red', 'green']) {
      for (final inv in [false, true]) {
        out.add([
          OcrStep('gray', s: ch),
          OcrStep.fresh('stretch'),
          if (inv) OcrStep.fresh('invert'),
          OcrStep.fresh('scale'),
          OcrStep.fresh('pad'),
        ]);
      }
    }
    return out;
  }

  static double _clampStep(String type, double v) {
    final m = OcrStep.meta[type]!;
    return v.clamp(m.min ?? v, m.max ?? v).toDouble();
  }

  static List<List<OcrStep>> _neighbors(List<OcrStep> cur) {
    final out = <List<OcrStep>>[];
    const delta = {
      'stretch': 1.0,
      'contrast': 0.2,
      'brightness': 15.0,
      'gamma': 0.15,
      'threshold': 20.0,
      'blur': 1.0,
      'scale': 16.0,
      'pad': 8.0,
    };
    for (var i = 0; i < cur.length; i++) {
      final s = cur[i];
      final d = delta[s.type];
      if (d != null) {
        for (final sign in [1, -1]) {
          final nv = _clampStep(s.type, s.a + sign * d);
          if (nv == s.a) continue;
          final n = [...cur];
          n[i] = s.copyWith(a: nv);
          out.add(n);
        }
      }
      if (s.type == 'gray') {
        for (final ch in ['lum', 'red', 'green', 'blue']) {
          if (ch == s.s) continue;
          final n = [...cur];
          n[i] = s.copyWith(s: ch);
          out.add(n);
        }
      }
    }
    int at(String type) => cur.indexWhere((e) => e.type == type);
    int beforeScale() {
      final i = at('scale');
      return i < 0 ? cur.length : i;
    }

    // be / ki kapcsolható lépések
    void toggle(String type, OcrStep Function() make, int Function() pos) {
      final i = at(type);
      final n = [...cur];
      if (i >= 0) {
        n.removeAt(i);
      } else {
        n.insert(pos(), make());
      }
      out.add(n);
    }

    toggle('invert', () => OcrStep.fresh('invert'), beforeScale);
    toggle('contrast', () => OcrStep.fresh('contrast'), beforeScale);
    toggle('otsu', () => const OcrStep('otsu'), beforeScale);
    toggle('gamma', () => const OcrStep('gamma', a: 1.4), beforeScale);
    toggle('blur', () => OcrStep.fresh('blur'), () => max(1, at('gray') + 1));
    return out;
  }

  static Future<AutoTuneResult> run({
    required Uint8List sample,
    required Meter meter,
    required double target,
    required OcrTuning start,
    required bool Function() cancelled,
    required void Function(int trials, String message) onProgress,
    int maxPerRegionEngine = 22,
  }) async {
    final want = targetDigits(meter, target);
    final trials = <Map<String, dynamic>>[];
    final temps = <String>[];
    final notes = <String>[];
    var n = 0;

    final hasTess = await TesseractService.hasLang(start.tessLang);
    final langs = <String, bool>{for (final l in TesseractService.langs) l.id: await TesseractService.hasLang(l.id)};
    if (!hasTess) notes.add('A(z) ${start.tessLang} Tesseract nyelvi adat nincs az appban, a Tesseract nem próbálható.');

    // a fekete / piros határ
    final sr = await compute(detectSplitSync, SplitArgs(sample, meter.intDigits, meter.decDigits));
    final splitLog = {
      'frac': sr.frac,
      'source': sr.source,
      'strength': sr.strength,
      'startMode': start.splitMode,
    };
    var f = start.splitMode == 'manual' ? start.splitFrac : sr.frac;
    final canSplit = meter.decDigits > 0 && meter.intDigits > 0;

    Future<({double score, String digits})> eval(
        String stage, String region, List<OcrStep> steps, String engine) async {
      n++;
      final (x0, x1, w) = switch (region) {
        'int' => (0.0, f, want.ip),
        'dec' => (f, 1.0, want.dp),
        _ => (0.0, 1.0, want.all),
      };
      final sw = Stopwatch()..start();
      final png = await compute(runPipelineSync, PipeArgs(sample, steps, x0: x0, x1: x1));
      final prepMs = sw.elapsedMilliseconds;
      var digits = '';
      var raw = '';
      String? err;
      var ocrMs = 0;
      if (png.isEmpty) {
        err = 'a kép feldolgozása nem sikerült';
      } else {
        final tmp = await getTemporaryDirectory();
        final file = File(p.join(tmp.path, 'tune_${DateTime.now().microsecondsSinceEpoch}.png'));
        await file.writeAsBytes(png);
        temps.add(file.path);
        final runs = await LocalOcr.ocrPath(file.path, start.copyWith(engine: engine));
        if (runs.isNotEmpty) {
          raw = runs.first.text.text;
          digits = LocalOcr.digitsOnly(runs.first.text);
          err = runs.first.error;
          ocrMs = runs.first.ms;
        }
      }
      final sc = score(digits, w);
      trials.add({
        'n': n,
        'stage': stage,
        'region': region,
        'engine': engine,
        'steps': [for (final s in steps) s.toJson()],
        'raw': raw,
        'digits': digits,
        'want': w,
        'score': double.parse(sc.toStringAsFixed(3)),
        'prepMs': prepMs,
        'ocrMs': ocrMs,
        if (err != null) 'error': err,
      });
      onProgress(n, '$region · $engine · ${(sc * 100).round()}%');
      return (score: sc, digits: digits);
    }

    // egy tartomány hangolása egy motorral: kiinduló láncok, majd kis lépéses finomítás
    Future<({List<OcrStep> steps, double score})> tuneRegion(String region, String engine) async {
      var best = _seeds().first;
      var bestScore = -1.0;
      final seen = <String>{};
      for (final seed in _seeds()) {
        if (cancelled()) break;
        seen.add(_key(seed));
        final r = await eval('seed', region, seed, engine);
        if (r.score > bestScore) {
          bestScore = r.score;
          best = seed;
        }
        if (bestScore >= 1.0) break;
      }
      var used = 0;
      var improved = true;
      while (improved && bestScore < 1.0 && used < maxPerRegionEngine && !cancelled()) {
        improved = false;
        for (final nb in _neighbors(best)) {
          if (cancelled() || used >= maxPerRegionEngine) break;
          if (!seen.add(_key(nb))) continue;
          used++;
          final r = await eval('refine', region, nb, engine);
          if (r.score > bestScore || (r.score == bestScore && nb.length < best.length)) {
            best = nb;
            bestScore = r.score;
            improved = true;
            break;
          }
        }
      }
      return (steps: best, score: bestScore);
    }

    final engines = <String>['mlkit', if (hasTess) 'tesseract'];
    OcrTuning? bestTuning;
    var bestTotal = -1.0;
    final total = want.all.length;
    final perEngine = <Map<String, dynamic>>[];

    try {
      for (final engine in engines) {
        if (cancelled()) break;
        if (bestTotal >= 1.0) {
          notes.add('A(z) $engine nem került sorra: az előző motor már tökéletes eredményt adott.');
          break;
        }
        final whole = await tuneRegion('all', engine);
        var cand = start.copyWith(
            engine: engine, steps: whole.steps, decSteps: const [], splitMode: 'off', useOriginal: false);
        var candScore = whole.score;
        Map<String, dynamic> splitInfo = {'used': false};
        if (canSplit && !cancelled() && (start.splitOn || sr.source == 'color' || whole.score < 1.0)) {
          final ip = await tuneRegion('int', engine);
          final dp = await tuneRegion('dec', engine);
          final sScore = (ip.score * want.ip.length + dp.score * want.dp.length) / total;
          splitInfo = {'used': true, 'intScore': ip.score, 'decScore': dp.score, 'combined': sScore};
          if (sScore > whole.score) {
            cand = start.copyWith(
              engine: engine,
              steps: ip.steps,
              decSteps: dp.steps,
              splitMode: start.splitMode == 'manual' ? 'manual' : 'auto',
              splitFrac: f,
              useOriginal: false,
            );
            candScore = sScore;
          }
        }
        perEngine.add({'engine': engine, 'wholeScore': whole.score, 'split': splitInfo, 'chosenScore': candScore});
        if (candScore > bestTotal) {
          bestTotal = candScore;
          bestTuning = cand;
        }
      }

      final best = bestTuning ?? start;
      // végpróba: a teljes olvasási úton, ahogy az élő olvasás is használja
      Map<String, dynamic> finalCheck = {};
      if (bestTuning != null) {
        final tmp = await getTemporaryDirectory();
        final file = File(p.join(tmp.path, 'tune_final_${DateTime.now().microsecondsSinceEpoch}.jpg'));
        await file.writeAsBytes(sample);
        temps.add(file.path);
        final r = await LocalOcr.read(file.path, meter, enhance: true, tuning: best);
        finalCheck = {
          'value': r.value,
          'raw': r.raw,
          'expected': target,
          'match': r.value != null && (r.value! - target).abs() < 0.5 / pow(10, meter.decDigits),
          'splitUsed': r.split,
        };
      }
      final exact = bestTotal >= 1.0;
      final summary = bestTuning == null
          ? 'A keresés megszakadt, nincs eredmény.'
          : 'Legjobb pontosság: ${(bestTotal * 100).round()}% (${best.engine}'
              '${best.splitOn ? ', szétválasztva' : ''}), $n próba. '
              '${finalCheck['match'] == true ? 'A végpróba is a helyes értéket adta.' : 'A végpróba nem adta vissza pontosan a helyes értéket, lásd a naplót.'}';
      final log = <String, dynamic>{
        'app': 'Óraleolvasó',
        'type': 'ocr-autotune-log',
        'created': DateTime.now().toIso8601String(),
        'meter': {
          'name': meter.name,
          'type': meter.type,
          'intDigits': meter.intDigits,
          'decDigits': meter.decDigits,
          'lcd': meter.isLcd,
        },
        'target': {'value': target, 'digits': want.all, 'int': want.ip, 'dec': want.dp},
        'sampleBytes': sample.length,
        'startTuning': start.toJson(),
        'tessdata': langs,
        'splitDetect': splitLog,
        'engines': perEngine,
        'trialCount': n,
        'trials': trials,
        'best': best.toJson(),
        'bestScore': bestTotal,
        'finalCheck': finalCheck,
        'notes': notes,
        'summary': summary,
        'cancelled': cancelled(),
      };
      return AutoTuneResult(best, bestTotal, exact, summary, log);
    } finally {
      for (final t in temps) {
        try {
          File(t).deleteSync();
        } catch (_) {}
      }
    }
  }
}
