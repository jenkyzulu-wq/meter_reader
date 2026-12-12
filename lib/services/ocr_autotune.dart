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

const double _eps = 1e-9;

/// Egy lefuttatott próba az élő naplóhoz.
class TuneLine {
  final int n;
  final String region;
  final String phase;
  final String change;
  final String mlText;
  final double mlScore;
  final String? tessText;
  final double? tessScore;
  final String? tessError;
  final int ms;
  final bool newBest;
  const TuneLine(this.n, this.region, this.phase, this.change, this.mlText, this.mlScore, this.tessText,
      this.tessScore, this.tessError, this.ms, this.newBest);

  Map<String, dynamic> toJson() => {
        'n': n,
        'region': region,
        'phase': phase,
        'change': change,
        'mlkit': {'digits': mlText, 'score': double.parse(mlScore.toStringAsFixed(3))},
        if (tessScore != null)
          'tesseract': {
            'digits': tessText,
            'score': double.parse(tessScore!.toStringAsFixed(3)),
            if (tessError != null) 'error': tessError,
          },
        'ms': ms,
        'newBest': newBest,
      };
}

class _Num {
  final double min, max, coarse, fine, init;

  /// Ennél az értéknél a lépés kikapcsolt (nem csinál semmit); null = nincs ilyen érték.
  final double? offValue;

  /// Igaz: a kiinduló érték eleve "semmit nem csináló" (kontraszt 1.0 stb.).
  final bool identity;
  const _Num(this.min, this.max, this.coarse, this.fine, this.init, {this.offValue, this.identity = false});
}

const _nums = <String, _Num>{
  'scale': _Num(32, 160, 16, 4, 80),
  'pad': _Num(0, 48, 8, 2, 24, offValue: 0),
  'blur': _Num(0, 3, 1, 1, 1, offValue: 0),
  'stretch': _Num(0, 10, 2, 1, 2, offValue: 0),
  'contrast': _Num(0.5, 3.0, 0.25, 0.05, 1.0, identity: true),
  'brightness': _Num(-60, 60, 20, 5, 0, identity: true),
  'gamma': _Num(0.5, 2.0, 0.25, 0.05, 1.0, identity: true),
  'threshold': _Num(20, 235, 30, 5, 128),
};

const _numOrder = ['scale', 'pad', 'blur', 'stretch', 'contrast', 'brightness', 'gamma', 'threshold'];
const _psms = [7, 8, 13, 6];
const _whitelists = ['0123456789.,', '0123456789', ''];

/// Egy tartomány (teljes / egész / tizedes) beállításai a kereséshez.
class _Cfg {
  final Map<String, double> v;
  final Set<String> off;
  String channel;
  bool invert;
  int binMode; // 0 ki, 1 Otsu, 2 fix küszöb
  String tessLang;
  int psm;
  int wl; // fehérlista indexe

  /// A legutóbbi kiértékelés pontszámai ehhez a beállításhoz.
  double score = -1, ml = 0, tess = 0;

  _Cfg(this.v, this.off, this.channel, this.invert, this.binMode, this.tessLang, this.psm, this.wl);

  factory _Cfg.initial(String lang, int psm) => _Cfg(
        {for (final e in _nums.entries) e.key: e.value.init},
        <String>{},
        'lum',
        false,
        0,
        lang,
        psm,
        0,
      );

  _Cfg copy() {
    final c = _Cfg({...v}, {...off}, channel, invert, binMode, tessLang, psm, wl);
    c.score = score;
    c.ml = ml;
    c.tess = tess;
    return c;
  }

  List<OcrStep> steps() {
    bool on(String id) => !off.contains(id);
    return [
      OcrStep('gray', s: channel),
      if (on('blur') && v['blur']! >= 1) OcrStep('blur', a: v['blur']!),
      if (on('stretch') && v['stretch']! > 0) OcrStep('stretch', a: v['stretch']!),
      if (on('contrast')) OcrStep('contrast', a: v['contrast']!),
      if (on('brightness')) OcrStep('brightness', a: v['brightness']!),
      if (on('gamma')) OcrStep('gamma', a: v['gamma']!),
      if (invert) const OcrStep('invert'),
      if (binMode == 1) const OcrStep('otsu'),
      if (binMode == 2 && on('threshold')) OcrStep('threshold', a: v['threshold']!),
      if (on('scale')) OcrStep('scale', a: v['scale']!),
      if (on('pad') && v['pad']! > 0) OcrStep('pad', a: v['pad']!, s: 'auto'),
    ];
  }

  int get stepCount => steps().length;

  String get whitelist => _whitelists[wl];
}

/// Az automatikus hangolás menete. Élő naplót vezet, bármikor leállítható, és a leállításig
/// talált legjobb beállítást adja vissza ([best]).
///
/// Módszer: minden beállítást mindkét offline motorral (ML Kit, Tesseract) kiértékel, a
/// pontosság a kettő jobbika. Kezdéskor a lehető legtöbb lépés bent van. Paraméterenként
/// vonalkeresés: ha az érték növelésével romlik az eredmény, a legjobb tartomány közepét
/// keresi meg, és a paramétert befagyasztja. Ha még nem 100%, a lépésköz csökkentésével
/// finomít. 100%-nál a paraméterek 100%-os tartományának közepére áll be. Az
/// [optimize] lépésenként elhagyja azokat a lépéseket, amelyek nélkül nem romlik az eredmény.
class AutoTuneSession extends ChangeNotifier {
  final Uint8List sample;
  final Meter meter;
  final double target;
  final OcrTuning start;

  AutoTuneSession({required this.sample, required this.meter, required this.target, required this.start}) {
    best = start;
    _want = targetDigits(meter, target);
  }

  late final ({String all, String ip, String dp}) _want;

  final List<TuneLine> lines = [];
  final List<String> notes = [];
  final Map<String, Map<String, Map<String, dynamic>>> impacts = {};
  late OcrTuning best;
  String phase = 'Indul…';
  String region = '';
  int trials = 0;
  double bestScore = 0;
  String bestEngine = '';
  bool running = false;
  bool finished = false;
  bool _stop = false;
  Future<void>? _task;
  Future<void> get done => _task ?? Future.value();

  final Map<String, _Cfg> _regionBest = {};
  final _temps = <String>[];
  bool _hasTess = false;
  String _baseLang = 'eng';
  List<String> _langs = [];
  Map<String, bool> _langAvail = {};
  double _split = 0.7;
  Map<String, dynamic> _splitLog = {};
  bool _canSplit = false;
  int _lastImproveTrial = 0;

  /// A legutóbb kipróbált feldolgozott kép (a felugró ablak tetején látszik).
  Uint8List? lastPng;
  String lastLabel = '';

  /// Célszám a bővített kereséshez: ennyi különböző 100%-os beállításig keres tovább.
  static const wantPerfect = 10;
  final Map<String, Map<String, _Cfg>> _perfect = {};
  final Set<String> _seen = {};
  final Random _rnd = Random();
  Map<String, dynamic> tessAssets = {};

  /// Hány különböző 100%-os beállítás van a tartományonként.
  Map<String, int> get perfectCounts => {for (final e in _perfect.entries) e.key: e.value.length};
  /// A felugró ablak számlálója: a 100%-os beállítások száma (felosztott keresésnél a gyengébbik rész).
  int get perfectMin {
    if (_regionBest.containsKey('int') || _regionBest.containsKey('dec')) {
      return min(_perfect['int']?.length ?? 0, _perfect['dec']?.length ?? 0);
    }
    return _perfect['all']?.length ?? 0;
  }

  String _key(_Cfg c) =>
      '${c.steps().map((e) => '${e.type}:${e.a}:${e.s}').join('|')}#${c.tessLang}#${c.psm}#${c.wl}';

  void stop() => _stop = true;

  Future<void> startRun() => _task = _run();
  Future<void> startOptimize() => _task = _optimize();

  // --------------------------------------------------------------- segédek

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
    return 1 - _lev(got, want) / max(got.length, want.length);
  }

  static ({String all, String ip, String dp}) targetDigits(Meter m, double v) {
    final s = v.toStringAsFixed(m.decDigits);
    final parts = s.split('.');
    final ip = parts[0].padLeft(m.intDigits, '0');
    final dp = parts.length > 1 ? parts[1] : '';
    return (all: ip + dp, ip: ip, dp: dp);
  }

  static double _snap(double x, double step) => (x / step).round() * step;

  static String _fmt(double x) => x == x.roundToDouble() ? x.toStringAsFixed(0) : x.toStringAsFixed(2);

  static String _regName(String r) => switch (r) {
        'int' => 'egész rész',
        'dec' => 'tizedes rész',
        _ => 'teljes sor',
      };

  String _want_(String r) => switch (r) {
        'int' => _want.ip,
        'dec' => _want.dp,
        _ => _want.all,
      };

  // ----------------------------------------------------------- kiértékelés

  Future<({double s, double ml, double tess})> _eval(String reg, _Cfg cfg, String change) async {
    trials++;
    region = reg;
    final sw = Stopwatch()..start();
    final want = _want_(reg);
    final (x0, x1) = switch (reg) {
      'int' => (0.0, _split),
      'dec' => (_split, 1.0),
      _ => (0.0, 1.0),
    };
    final steps = cfg.steps();
    final png = await compute(runPipelineSync, PipeArgs(sample, steps, x0: x0, x1: x1));
    if (png.isNotEmpty) {
      lastPng = png;
      lastLabel = '${_regName(reg)} · $change';
    }
    var mlDigits = '';
    String? tessDigits;
    String? tessErr;
    if (png.isNotEmpty) {
      final tmp = await getTemporaryDirectory();
      final file = File(p.join(tmp.path, 'tune_${DateTime.now().microsecondsSinceEpoch}.png'));
      await file.writeAsBytes(png);
      _temps.add(file.path);
      final t = start.copyWith(
          engine: _hasTess ? 'both' : 'mlkit', tessLang: cfg.tessLang, psm: cfg.psm, whitelist: cfg.whitelist);
      final runs = await LocalOcr.ocrPath(file.path, t);
      for (final r in runs) {
        if (r.engine == 'mlkit') mlDigits = LocalOcr.digitsOnly(r.text);
        if (r.engine == 'tesseract') {
          tessDigits = LocalOcr.digitsOnly(r.text);
          tessErr = r.error;
        }
      }
      try {
        File(file.path).deleteSync();
        _temps.remove(file.path);
      } catch (_) {}
    }
    final ml = score(mlDigits, want);
    final ts = tessDigits == null ? null : score(tessDigits, want);
    final s = max(ml, ts ?? 0);
    cfg
      ..score = s
      ..ml = ml
      ..tess = ts ?? 0;

    final k = _key(cfg);
    _seen.add(k);
    if (s >= 1 - _eps) _perfect.putIfAbsent(reg, () => {}).putIfAbsent(k, () => cfg.copy());

    // legjobb-e eddig ebben a tartományban? (döntetlennél a kevesebb lépés)
    final rb = _regionBest[reg];
    var isBest = false;
    if (rb == null || s > rb.score + _eps || ((s - rb.score).abs() <= _eps && cfg.stepCount < rb.stepCount)) {
      _regionBest[reg] = cfg.copy();
      isBest = true;
      _lastImproveTrial = trials;
      _refreshBest();
    }
    lines.add(TuneLine(trials, reg, phase, change, mlDigits, ml, tessDigits, ts, tessErr, sw.elapsedMilliseconds, isBest));
    notifyListeners();
    return (s: s, ml: ml, tess: ts ?? 0);
  }

  OcrTuning _build(_Cfg? all, _Cfg? ip, _Cfg? dp) {
    if (ip != null && dp != null) {
      final total = max(1, _want.all.length);
      final ml = (ip.ml * _want.ip.length + dp.ml * _want.dp.length) / total;
      final ts = (ip.tess * _want.ip.length + dp.tess * _want.dp.length) / total;
      return start.copyWith(
        engine: _hasTess && ts > ml + _eps ? 'tesseract' : 'mlkit',
        steps: ip.steps(),
        decSteps: dp.steps(),
        splitMode: start.splitMode == 'manual' ? 'manual' : 'auto',
        splitFrac: _split,
        tessLang: ts > ml + _eps ? ip.tessLang : start.tessLang,
        psm: ip.psm,
        whitelist: ip.whitelist,
        useOriginal: false,
      );
    }
    final c = all!;
    return start.copyWith(
      engine: _hasTess && c.tess > c.ml + _eps ? 'tesseract' : 'mlkit',
      steps: c.steps(),
      decSteps: const [],
      splitMode: 'off',
      tessLang: c.tessLang,
      psm: c.psm,
      whitelist: c.whitelist,
      useOriginal: false,
    );
  }

  ({double score, double ml, double tess})? _splitScore() {
    final ip = _regionBest['int'], dp = _regionBest['dec'];
    if (ip == null || dp == null) return null;
    final total = max(1, _want.all.length);
    double w(double a, double b) => (a * _want.ip.length + b * _want.dp.length) / total;
    final ml = w(ip.ml, dp.ml), ts = w(ip.tess, dp.tess);
    return (score: max(ml, ts), ml: ml, tess: ts);
  }

  void _refreshBest() {
    final all = _regionBest['all'];
    final sp = _splitScore();
    final allScore = all?.score ?? -1;
    if (sp != null && sp.score >= allScore) {
      best = _build(null, _regionBest['int'], _regionBest['dec']);
      bestScore = sp.score;
      bestEngine = _hasTess && sp.tess > sp.ml + _eps ? 'Tesseract' : 'ML Kit';
    } else if (all != null) {
      best = _build(all, null, null);
      bestScore = all.score;
      bestEngine = _hasTess && all.tess > all.ml + _eps ? 'Tesseract' : 'ML Kit';
    }
  }

  // --------------------------------------------------------------- keresés

  bool get _cancelled => _stop;

  /// Kategorikus paraméter: minden értéket kipróbál, a legjobbat (döntetlennél a jelenlegit) tartja meg.
  Future<void> _cat<T>(String reg, _Cfg cfg, String id, List<T> values, T Function() get, void Function(T) set,
      String Function(T) label) async {
    final base = cfg.score;
    final orig = get();
    var bestV = orig;
    var bestS = base;
    final seen = <String, double>{label(orig): base};
    for (final v in values) {
      if (_cancelled) break;
      if (v == orig) continue;
      set(v);
      final e = await _eval(reg, cfg, '$id = ${label(v)}');
      seen[label(v)] = e.s;
      if (e.s > bestS + _eps) {
        bestS = e.s;
        bestV = v;
      }
    }
    set(bestV);
    cfg.score = bestS;
    _noteImpact(reg, id, seen.values, base, bestS, false);
    notifyListeners();
  }

  void _noteImpact(String reg, String id, Iterable<double> scores, double base, double chosen, bool removed) {
    final all = scores.toList();
    final spread = all.isEmpty ? 0.0 : all.reduce(max) - all.reduce(min);
    impacts.putIfAbsent(reg, () => {})[id] = {
      'gain': double.parse((chosen - base).toStringAsFixed(3)),
      'spread': double.parse(spread.toStringAsFixed(3)),
      'removed': removed,
    };
  }

  /// Egy számérték vonalkeresése: mindkét irányban lépked, amíg nem romlik; a legjobb
  /// pontszámú értékek tartományának közepére áll be.
  Future<void> _line(String reg, _Cfg cfg, String id, bool fine) async {
    final d = _nums[id]!;
    if (cfg.off.contains(id)) return;
    if (id == 'threshold' && cfg.binMode != 2) return;
    final step = fine ? d.fine : d.coarse;
    final base = cfg.score;
    final cur = cfg.v[id]!;
    final seen = <double, double>{cur: base};

    Future<double> at(double x) async {
      final old = cfg.v[id]!;
      cfg.v[id] = x;
      final e = await _eval(reg, cfg, '$id = ${_fmt(x)}');
      cfg.v[id] = old;
      return e.s;
    }

    for (final dir in [1, -1]) {
      var x = cur;
      var prev = base;
      for (var i = 0; i < 6; i++) {
        if (_cancelled || cfg.score >= 1 - _eps && base >= 1 - _eps) break;
        x = _snap(x + dir * step, min(step, d.fine));
        if (x < d.min - _eps || x > d.max + _eps) break;
        if (seen.containsKey(x)) {
          prev = seen[x]!;
          continue;
        }
        final s = await at(x);
        seen[x] = s;
        if (s < prev - _eps) break; // romlik: ebbe az irányba nem megyünk tovább
        prev = s;
        if (s >= 1 - _eps) break;
      }
    }

    var maxS = seen.values.reduce(max);
    final ok = seen.entries.where((e) => e.value >= maxS - _eps).map((e) => e.key).toList()..sort();
    var chosen = ok.first;
    if (ok.length > 1) {
      final mid = _snap((ok.first + ok.last) / 2, d.fine);
      if (seen.containsKey(mid)) {
        if (seen[mid]! >= maxS - _eps) chosen = mid;
      } else if (!_cancelled) {
        final s = await at(mid);
        seen[mid] = s;
        if (s >= maxS - _eps) {
          chosen = mid;
          if (s > maxS) maxS = s;
        }
      }
      if (chosen != mid) {
        chosen = ok.reduce((a, b) => (a - mid).abs() <= (b - mid).abs() ? a : b);
      }
    }
    cfg.v[id] = chosen;
    cfg.score = seen[chosen] ?? maxS;

    // kikapcsolható lépés: ha nélküle nem rosszabb, kivesszük
    var removed = false;
    if (!fine && !_cancelled) {
      if (d.identity) {
        if ((chosen - d.init).abs() <= _eps) {
          cfg.off.add(id); // a semleges érték nem csinál semmit
          removed = true;
        }
      } else if (d.offValue != null && cur != d.offValue) {
        cfg.off.add(id);
        final e = await _eval(reg, cfg, '$id kikapcsolva');
        if (e.s >= cfg.score - _eps) {
          cfg.score = max(cfg.score, e.s);
          removed = true;
        } else {
          cfg.off.remove(id);
        }
      }
    }
    _noteImpact(reg, id, seen.values, base, cfg.score, removed);
  }

  /// Lépcsőzetes keresés a határig, majd felezéssel pontosítva: a 100%-os tartomány széle.
  Future<double> _extent(String reg, _Cfg cfg, String id, int dir) async {
    final d = _nums[id]!;
    final cur = cfg.v[id]!;
    var lastOk = cur;
    double? firstBad;
    var x = cur;
    for (var i = 0; i < 8; i++) {
      if (_cancelled) return lastOk;
      x = x + dir * d.coarse;
      if (x < d.min - _eps || x > d.max + _eps) break;
      final old = cfg.v[id]!;
      cfg.v[id] = x;
      final e = await _eval(reg, cfg, '$id = ${_fmt(x)} (tartomány)');
      cfg.v[id] = old;
      if (e.s >= 1 - _eps) {
        lastOk = x;
      } else {
        firstBad = x;
        break;
      }
    }
    if (firstBad != null) {
      var a = lastOk, b = firstBad;
      for (var i = 0; i < 3; i++) {
        if (_cancelled) break;
        final mid = _snap((a + b) / 2, d.fine);
        if (mid == a || mid == b) break;
        final old = cfg.v[id]!;
        cfg.v[id] = mid;
        final e = await _eval(reg, cfg, '$id = ${_fmt(mid)} (tartomány)');
        cfg.v[id] = old;
        if (e.s >= 1 - _eps) {
          a = mid;
        } else {
          b = mid;
        }
      }
      lastOk = a;
    }
    return lastOk;
  }

  Future<void> _center(String reg, _Cfg cfg) async {
    phase = '100% elérve: a paraméterek tartományának közepe';
    for (final id in _numOrder) {
      if (_cancelled) return;
      if (cfg.off.contains(id)) continue;
      if (id == 'threshold' && cfg.binMode != 2) continue;
      final d = _nums[id]!;
      final lo = await _extent(reg, cfg, id, -1);
      final hi = await _extent(reg, cfg, id, 1);
      final mid = _snap((lo + hi) / 2, d.fine);
      final old = cfg.v[id]!;
      if ((mid - old).abs() > _eps) {
        cfg.v[id] = mid;
        final e = await _eval(reg, cfg, '$id = ${_fmt(mid)} (közép: ${_fmt(lo)}–${_fmt(hi)})');
        if (e.s >= 1 - _eps) {
          cfg.score = e.s;
        } else {
          cfg.v[id] = old;
          cfg.score = 1;
        }
      }
      final m = impacts.putIfAbsent(reg, () => {}).putIfAbsent(id, () => {});
      m['plateau'] = [double.parse(lo.toStringAsFixed(2)), double.parse(hi.toStringAsFixed(2))];
      m['center'] = double.parse(cfg.v[id]!.toStringAsFixed(2));
      notifyListeners();
    }
    if (_cancelled) return;
    // a középre állított beállítás végső ellenőrzése; ha még 100%-os, ez lesz a legjobb
    final e = await _eval(reg, cfg, 'végső ellenőrzés (középre állítva)');
    if (e.s >= 1 - _eps) {
      _regionBest[reg] = cfg.copy();
      _refreshBest();
      notifyListeners();
    }
  }

  /// Bővített keresés: véletlenszerű, 1-3 (néha több) paraméteres változtatások a legjobb és a
  /// már 100%-os beállításokból, amíg [wantPerfect] különböző 100%-os találat nincs, vagy le
  /// nem állítják. [limit]: legfeljebb ennyi próba (null = korlátlan).
  Future<void> _explore(String reg, {int? limit}) async {
    var n = 0;
    var misses = 0;
    while (!_cancelled && (_perfect[reg]?.length ?? 0) < wantPerfect && (limit == null || n < limit)) {
      final pool = _perfect[reg]?.values.toList() ?? const <_Cfg>[];
      final rb = _regionBest[reg];
      if (rb == null) return;
      final _Cfg cfg;
      if (pool.isNotEmpty && _rnd.nextDouble() < 0.7) {
        cfg = pool[_rnd.nextInt(pool.length)].copy();
      } else {
        cfg = rb.copy();
      }
      final k = _rnd.nextDouble() < 0.12 ? 4 + _rnd.nextInt(3) : 1 + _rnd.nextInt(3);
      final what = <String>[];
      for (var i = 0; i < k; i++) {
        what.add(_mutate(cfg));
      }
      final key = _key(cfg);
      if (_seen.contains(key)) {
        if (++misses > 60) {
          // beragadtunk: nagyobb ugrás
          for (var i = 0; i < 5; i++) {
            what.add(_mutate(cfg));
          }
          misses = 0;
        }
        continue;
      }
      misses = 0;
      n++;
      final got = _perfect[reg]?.length ?? 0;
      phase = 'Bővített keresés: $got/$wantPerfect db 100%-os beállítás (${_regName(reg)})';
      await _eval(reg, cfg, what.join(', '));
    }
  }

  /// Egy véletlen paraméter módosítása; a változtatás szövegét adja vissza.
  String _mutate(_Cfg c) {
    final r = _rnd.nextInt(10);
    if (r == 0) {
      c.channel = const ['lum', 'red', 'green', 'blue'][_rnd.nextInt(4)];
      return 'csatorna = ${OcrStep.channelLabels[c.channel] ?? c.channel}';
    }
    if (r == 1) {
      c.invert = !c.invert;
      return 'inverz = ${c.invert ? 'be' : 'ki'}';
    }
    if (r == 2) {
      c.binMode = _rnd.nextInt(3);
      return 'binarizálás = ${const ['ki', 'Otsu', 'fix küszöb'][c.binMode]}';
    }
    if (_hasTess && r == 3) {
      c.psm = _psms[_rnd.nextInt(_psms.length)];
      return 'PSM = ${c.psm}';
    }
    if (_hasTess && r == 4) {
      c.wl = _rnd.nextInt(_whitelists.length);
      return 'fehérlista = ${c.wl}';
    }
    if (_hasTess && r == 5) {
      final ok = _langs.where((l) => _langAvail[l] == true).toList();
      if (ok.isNotEmpty) {
        c.tessLang = ok[_rnd.nextInt(ok.length)];
        return 'nyelv = ${c.tessLang}';
      }
    }
    final id = _numOrder[_rnd.nextInt(_numOrder.length)];
    final d = _nums[id]!;
    final canOff = d.offValue != null || d.identity;
    if (c.off.contains(id)) {
      c.off.remove(id);
      final x = d.min + _rnd.nextDouble() * (d.max - d.min);
      c.v[id] = _snap(x, d.fine).clamp(d.min, d.max).toDouble();
      return '$id be: ${_fmt(c.v[id]!)}';
    }
    if (canOff && _rnd.nextDouble() < 0.15) {
      c.off.add(id);
      return '$id ki';
    }
    final steps = (1 + _rnd.nextInt(3)) * (_rnd.nextBool() ? 1 : -1);
    final x = (c.v[id]! + steps * d.coarse * (_rnd.nextBool() ? 1 : 0.5)).clamp(d.min, d.max).toDouble();
    c.v[id] = _snap(x, d.fine).clamp(d.min, d.max).toDouble();
    return '$id = ${_fmt(c.v[id]!)}';
  }

  Future<void> _searchRegion(String reg, {bool lastRegion = true}) async {
    final cfg = _Cfg.initial(_baseLang, start.psm);
    phase = 'Kiinduló beállítás (az összes lépéssel)';
    await _eval(reg, cfg, 'kiinduló: összes lépés');
    if (_cancelled) return;

    phase = 'Durva keresés';
    await _cat<String>(reg, cfg, 'csatorna', const ['lum', 'red', 'green', 'blue'], () => cfg.channel,
        (v) => cfg.channel = v, (v) => OcrStep.channelLabels[v] ?? v);
    if (_cancelled) return;
    await _cat<bool>(reg, cfg, 'inverz', const [false, true], () => cfg.invert, (v) => cfg.invert = v,
        (v) => v ? 'be' : 'ki');
    if (_cancelled) return;
    await _cat<int>(reg, cfg, 'binarizálás', const [0, 1, 2], () => cfg.binMode, (v) => cfg.binMode = v,
        (v) => const ['ki', 'Otsu', 'fix küszöb'][v]);
    if (_hasTess) {
      final langs = _langs.where((l) => _langAvail[l] == true).toList();
      if (langs.length > 1) {
        await _cat<String>(reg, cfg, 'Tesseract nyelv', langs, () => cfg.tessLang, (v) => cfg.tessLang = v, (v) => v);
      }
      await _cat<int>(reg, cfg, 'Tesseract PSM', _psms, () => cfg.psm, (v) => cfg.psm = v, (v) => '$v');
      await _cat<int>(reg, cfg, 'fehérlista', const [0, 1, 2], () => cfg.wl, (v) => cfg.wl = v,
          (v) => _whitelists[v].isEmpty ? 'nincs' : _whitelists[v]);
    }
    for (final id in _numOrder) {
      if (_cancelled) return;
      await _line(reg, cfg, id, false);
    }
    if (_cancelled) return;

    // ha még nem 100%: sokkal kisebb lépésekkel finomítunk
    var round = 0;
    while (cfg.score < 1 - _eps && round < 2 && !_cancelled) {
      round++;
      phase = 'Finomhangolás (kisebb lépések, $round. kör)';
      final before = cfg.score;
      for (final id in _numOrder) {
        if (_cancelled) return;
        await _line(reg, cfg, id, true);
      }
      if (cfg.score <= before + _eps) break;
    }
    if (_cancelled) return;

    final rb = _regionBest[reg];
    if (rb != null && rb.score >= 1 - _eps) {
      await _center(reg, rb.copy());
    }
    if (_cancelled) return;
    // legalább 10 különböző 100%-os beállításig tovább keresünk (ha van értelme: az 'all'
    // tartományban csak korlátozottan, ha utána még jön a külön egész/tizedes keresés)
    final anyPerfect = (_perfect[reg]?.isNotEmpty ?? false);
    await _explore(reg, limit: lastRegion || anyPerfect ? null : 80);
  }

  Future<void> _init() async {
    _langs = [for (final l in TesseractService.langs) l.id];
    _langAvail = {for (final l in _langs) l: await TesseractService.hasLang(l)};
    tessAssets = await TesseractService.assetInfo();
    _hasTess = _langAvail.values.any((v) => v);
    _baseLang = _langAvail[start.tessLang] == true ? start.tessLang : _langs.firstWhere((l) => _langAvail[l] == true, orElse: () => start.tessLang);
    if (!_hasTess) {
      notes.add('Nincs Tesseract nyelvi adat az appban (assets/tessdata), ezért csak az ML Kit próbálható.');
    }
    final sr = await compute(detectSplitSync, SplitArgs(sample, meter.intDigits, meter.decDigits));
    _split = start.splitMode == 'manual' ? start.splitFrac : sr.frac;
    _canSplit = meter.decDigits > 0 && meter.intDigits > 0;
    _splitLog = {'frac': sr.frac, 'source': sr.source, 'strength': sr.strength, 'startMode': start.splitMode};
  }

  Future<void> _run() async {
    running = true;
    finished = false;
    _stop = false;
    notifyListeners();
    try {
      await _init();
      final regions = <String>[];
      if (start.splitOn && _canSplit) {
        regions.addAll(['int', 'dec']);
      } else {
        regions.add('all');
      }
      for (final r in regions) {
        if (_cancelled) break;
        await _searchRegion(r, lastRegion: !(regions.length == 1 && _canSplit));
      }
      // ha a teljes sor nem lett 100%-os, és van értelme, külön keressük az egész és a tizedes részt
      if (!_cancelled && regions.length == 1 && _canSplit && (_regionBest['all']?.score ?? 0) < 1 - _eps) {
        notes.add('A teljes sor nem lett 100%-os: külön keresés a fekete egész és a piros tizedes részre.');
        for (final r in ['int', 'dec']) {
          if (_cancelled) break;
          await _searchRegion(r);
        }
      }
      phase = _cancelled ? 'Leállítva' : 'Kész';
    } catch (e) {
      notes.add('Hiba a keresés közben: $e');
      phase = 'Hiba';
    } finally {
      _cleanup();
      running = false;
      finished = true;
      notifyListeners();
    }
  }

  /// Optimalizálás: lépésenként kivesz egy lépést, és ha nem romlik az eredmény, véglegesen
  /// elhagyja. A legkisebb hatású lépéssel kezdi.
  Future<void> _optimize() async {
    running = true;
    _stop = false;
    notifyListeners();
    try {
      if (_langs.isEmpty) await _init();
      phase = 'Optimalizálás: felesleges lépések elhagyása';
      for (final reg in _regionBest.keys.toList()) {
        final cfg = _regionBest[reg]!.copy();
        final order = <String>[
          for (final id in _numOrder)
            if (!cfg.off.contains(id) && !(id == 'threshold' && cfg.binMode != 2)) id,
        ]..sort((a, b) {
            final sa = (impacts[reg]?[a]?['spread'] as double?) ?? 0;
            final sb = (impacts[reg]?[b]?['spread'] as double?) ?? 0;
            return sa.compareTo(sb);
          });
        // a kötelező szürke lépésen kívül mindent megpróbálunk kivenni
        for (final id in order) {
          if (_cancelled) break;
          cfg.off.add(id);
          final e = await _eval(reg, cfg, '$id elhagyva');
          if (e.s >= _regionBest[reg]!.score - _eps) {
            _noteImpact(reg, id, [e.s], e.s, e.s, true);
          } else {
            cfg.off.remove(id);
            cfg.score = _regionBest[reg]!.score;
          }
        }
        if (cfg.binMode != 0 && !_cancelled) {
          final old = cfg.binMode;
          cfg.binMode = 0;
          final e = await _eval(reg, cfg, 'binarizálás elhagyva');
          if (e.s < _regionBest[reg]!.score - _eps) cfg.binMode = old;
        }
        if (cfg.invert && !_cancelled) {
          cfg.invert = false;
          final e = await _eval(reg, cfg, 'inverz elhagyva');
          if (e.s < _regionBest[reg]!.score - _eps) cfg.invert = true;
        }
      }
      _refreshBest();
      phase = _cancelled ? 'Optimalizálás leállítva' : 'Optimalizálás kész';
    } catch (e) {
      notes.add('Hiba az optimalizálás közben: $e');
    } finally {
      _cleanup();
      running = false;
      finished = true;
      notifyListeners();
    }
  }

  void _cleanup() {
    for (final t in _temps) {
      try {
        File(t).deleteSync();
      } catch (_) {}
    }
    _temps.clear();
  }

  /// A teljes napló (JSON-ba írható): minden próba, paraméterek hatása, legjobb beállítás.
  Map<String, dynamic> buildLog() => {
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
        'target': {'value': target, 'digits': _want.all, 'int': _want.ip, 'dec': _want.dp},
        'sampleBytes': sample.length,
        'startTuning': start.toJson(),
        'tessdata': _langAvail,
        'tessdataAssets': tessAssets,
        'perfectCounts': perfectCounts,
        'perfectConfigs': {
          for (final e in _perfect.entries)
            e.key: [
              for (final c in e.value.values)
                {
                  'steps': [for (final st in c.steps()) st.toJson()],
                  'tessLang': c.tessLang,
                  'psm': c.psm,
                  'whitelist': c.whitelist,
                  'mlkit': double.parse(c.ml.toStringAsFixed(3)),
                  'tesseract': double.parse(c.tess.toStringAsFixed(3)),
                },
            ],
        },
        'splitDetect': _splitLog,
        'trialCount': trials,
        'lastImprovementAtTrial': _lastImproveTrial,
        'paramImpact': impacts,
        'trials': [for (final l in lines) l.toJson()],
        'best': best.toJson(),
        'bestScore': bestScore,
        'bestEngine': bestEngine,
        'notes': notes,
        'phase': phase,
      };
}
