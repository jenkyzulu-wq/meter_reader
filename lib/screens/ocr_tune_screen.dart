import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../models.dart';
import '../services/image_prep.dart';
import '../services/local_ocr.dart';
import '../services/ocr_tuning.dart';
import '../services/tesseract_service.dart';
import 'camera_screen.dart';

/// Kép- és OCR-hangolás: egy mintaképen kézzel vagy automatikusan beállítható a
/// kontraszt, fényerő, gamma, színcsatorna és küszöb, hogy a felismerés a beírt
/// (helyes) értéket adja.
class OcrTuneScreen extends StatefulWidget {
  const OcrTuneScreen({super.key});

  @override
  State<OcrTuneScreen> createState() => _OcrTuneScreenState();
}

class _OcrTuneScreenState extends State<OcrTuneScreen> {
  late OcrTuning _t;
  int? _meterId;
  Uint8List? _sample; // a kivágott számsor (JPEG)
  String? _samplePath;
  Uint8List? _preview;
  int _previewGen = 0;
  Timer? _debounce;
  final _target = TextEditingController();

  bool _busy = false;
  bool _cancel = false;
  double _progress = 0;
  String? _result;
  bool? _ok;
  String? _autoInfo;
  bool? _hasLang;
  String? _dlInfo;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    _t = app.settings.ocrTuning;
    if (app.meters.isNotEmpty) _meterId = app.meters.first.id;
    unawaited(_checkLang());
  }

  Future<void> _checkLang() async {
    final has = await TesseractService.hasLang(_t.tessLang);
    if (mounted) setState(() => _hasLang = has);
  }

  Future<void> _download() async {
    setState(() {
      _busy = true;
      _dlInfo = 'Letöltés…';
    });
    try {
      await TesseractService.download(_t.tessLang);
      _dlInfo = 'A nyelvi adat letöltve.';
    } catch (e) {
      _dlInfo = '$e';
    }
    if (mounted) {
      setState(() => _busy = false);
      await _checkLang();
    }
  }

  @override
  void dispose() {
    _cancel = true;
    _debounce?.cancel();
    _target.dispose();
    final sp = _samplePath;
    if (sp != null) {
      try {
        File(sp).deleteSync();
      } catch (_) {}
    }
    super.dispose();
  }

  Meter? get _meter => context.read<AppState>().meterById(_meterId);

  double? get _targetValue {
    final s = _target.text.trim().replaceAll(',', '.').replaceAll(' ', '');
    return double.tryParse(s);
  }

  Future<void> _setSample(String path, CropFraction? crop) async {
    final prep = await ImagePrep.prepare(path, crop: crop, cropOnly: crop != null);
    final bytes = crop != null ? prep?.crop : prep?.full;
    if (bytes == null) return;
    final tmp = await getTemporaryDirectory();
    final f = File(p.join(tmp.path, 'tune_sample.jpg'));
    await f.writeAsBytes(bytes);
    if (!mounted) return;
    setState(() {
      _sample = bytes;
      _samplePath = f.path;
      _result = null;
      _ok = null;
      _autoInfo = null;
    });
    _schedulePreview();
  }

  Future<void> _fromCamera() async {
    final res = await Navigator.of(context)
        .push<CaptureResult>(MaterialPageRoute(builder: (_) => const CameraScreen()));
    if (res == null || !mounted) return;
    if (res.meterId != null) setState(() => _meterId = res.meterId);
    await _setSample(res.path, res.crop);
  }

  Future<void> _fromGallery() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x == null || !mounted) return;
    await _setSample(x.path, null);
  }

  void _change(OcrTuning t) {
    setState(() {
      _t = t;
      _ok = null;
      _result = null;
    });
    _schedulePreview();
  }

  void _schedulePreview() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () async {
      final s = _sample;
      if (s == null) return;
      final gen = ++_previewGen;
      final out = await ImagePrep.tunedPreview(s, _t);
      if (!mounted || gen != _previewGen) return;
      setState(() => _preview = out);
    });
  }

  bool _matches(double? v, Meter m, double target) {
    if (v == null) return false;
    final tol = 0.5 / _pow10(m.decDigits);
    return (v - target).abs() < tol;
  }

  static double _pow10(int n) {
    var r = 1.0;
    for (var i = 0; i < n; i++) {
      r *= 10;
    }
    return r;
  }

  Future<void> _try() async {
    final m = _meter, path = _samplePath;
    if (m == null || path == null) return;
    setState(() {
      _busy = true;
      _result = null;
      _ok = null;
    });
    try {
      final r = await LocalOcr.read(path, m, enhance: true, tuning: _t);
      if (!mounted) return;
      final target = _targetValue;
      setState(() {
        _result = r.value == null ? 'Nem sikerült számot olvasni.' : '${m.format(r.value!)} ${m.unit}';
        _ok = target == null ? null : _matches(r.value, m, target);
      });
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Automatikus keresés: rácsot jár be (csatorna x kontraszt x fényerő x gamma), minden
  /// beállítással lefuttatja a felismerést, és azt választja, amelyik a beírt értéket adja
  /// és a szomszédos beállításokkal együtt is stabilan működik.
  Future<void> _auto() async {
    final m = _meter, path = _samplePath, target = _targetValue;
    if (m == null || path == null) return;
    if (target == null) {
      setState(() => _autoInfo = 'Írd be a helyes mérőállást az automatikus kereséshez.');
      return;
    }
    const chans = ['lum', 'green', 'greenInv', 'red'];
    const contrasts = [1.0, 1.6, 2.4];
    const brights = [-40, 0, 40];
    const gammas = [0.8, 1.0, 1.5];
    final total = chans.length * contrasts.length * brights.length * gammas.length;
    setState(() {
      _busy = true;
      _cancel = false;
      _progress = 0;
      _autoInfo = null;
      _result = null;
      _ok = null;
    });
    final ok = <String, bool>{};
    String key(int a, int b, int c, int d) => '$a/$b/$c/$d';
    var done = 0;
    outer:
    for (var a = 0; a < chans.length; a++) {
      for (var b = 0; b < contrasts.length; b++) {
        for (var c = 0; c < brights.length; c++) {
          for (var d = 0; d < gammas.length; d++) {
            if (_cancel || !mounted) break outer;
            final t = _t.copyWith(
              channel: chans[a],
              contrast: contrasts[b],
              brightness: brights[c],
              gamma: gammas[d],
              useOriginal: false,
            );
            bool good;
            try {
              final r = await LocalOcr.read(path, m, enhance: true, tuning: t);
              good = _matches(r.value, m, target);
            } catch (_) {
              good = false;
            }
            ok[key(a, b, c, d)] = good;
            done++;
            if (mounted) setState(() => _progress = done / total);
          }
        }
      }
    }
    if (!mounted) return;
    if (_cancel) {
      setState(() {
        _busy = false;
        _autoInfo = 'A keresés megszakítva.';
      });
      return;
    }
    final successes = ok.entries.where((e) => e.value).length;
    if (successes == 0) {
      setState(() {
        _busy = false;
        _autoInfo = 'Egyik beállítás sem adta a beírt értéket. Próbálj élesebb, jobban '
            'megvilágított mintaképet, kapcsold át az Inverz kapcsolót (fekete alapú óránál), '
            'vagy ellenőrizd a beírt értéket.';
      });
      return;
    }
    // pontozás: saját siker + a szomszédos (egy paraméterben egy lépésre lévő) sikerek,
    // döntetlennél a semlegeshez közelebbi beállítás
    int bestScore = -1, bestDist = 1 << 30;
    var best = const [0, 0, 0, 0];
    final dims = [chans.length, contrasts.length, brights.length, gammas.length];
    for (var a = 0; a < dims[0]; a++) {
      for (var b = 0; b < dims[1]; b++) {
        for (var c = 0; c < dims[2]; c++) {
          for (var d = 0; d < dims[3]; d++) {
            if (ok[key(a, b, c, d)] != true) continue;
            var score = 10;
            for (final (da, db, dc, dd) in [
              (-1, 0, 0, 0), (1, 0, 0, 0), (0, -1, 0, 0), (0, 1, 0, 0),
              (0, 0, -1, 0), (0, 0, 1, 0), (0, 0, 0, -1), (0, 0, 0, 1),
            ]) {
              if (ok[key(a + da, b + db, c + dc, d + dd)] == true) score++;
            }
            final dist = (b - 0).abs() + (c - 1).abs() + (d - 1).abs();
            if (score > bestScore || (score == bestScore && dist < bestDist)) {
              bestScore = score;
              bestDist = dist;
              best = [a, b, c, d];
            }
          }
        }
      }
    }
    final pct = (100 * successes / total).round();
    final tuned = _t.copyWith(
      channel: chans[best[0]],
      contrast: contrasts[best[1]],
      brightness: brights[best[2]],
      gamma: gammas[best[3]],
      // kevés sikeres változatnál az eredeti kép szavazata is maradjon
      useOriginal: successes < 6,
    );
    setState(() {
      _busy = false;
      _t = tuned;
      _autoInfo = '$successes / $total beállítás adta a helyes értéket ($pct%). '
          'Legjobb: ${OcrTuning.channelLabel(tuned.channel)}, kontraszt ${tuned.contrast}, '
          'fényerő ${tuned.brightness}, gamma ${tuned.gamma}. '
          '${successes < 6 ? 'Kevés találat: több mintaképpel érdemes ellenőrizni, az eredeti kép szavazata bent maradt. ' : 'A gyorsabb olvasásért csak ez az egy képváltozat készül. '}'
          'Az Alkalmaz gombbal mented.';
    });
    _schedulePreview();
    await _try();
  }

  Future<void> _apply() async {
    final app = context.read<AppState>();
    app.settings.ocrTuning = _t;
    await app.saveSettings();
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(const SnackBar(content: Text('A hangolás mentve, az élő olvasás ezt használja.')));
  }

  @override
  Widget build(BuildContext context) {
    final app = context.watch<AppState>();
    final theme = Theme.of(context);
    final canRun = _sample != null && _meter != null && !_busy;

    return Scaffold(
      appBar: AppBar(title: const Text('Kép- és OCR-hangolás')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text(
              'Készíts egy mintaképet az órádról, írd be a helyes mérőállást, majd állítsd be '
              'kézzel a képjavítást, vagy hagyd, hogy az app megkeresse a legjobb beállítást.'),
          const SizedBox(height: 12),
          if (app.meters.isEmpty)
            const Text('Előbb vegyél fel egy órát az Órák nyilvántartásában.')
          else ...[
            DropdownButtonFormField<int>(
              value: _meterId,
              decoration: const InputDecoration(labelText: 'Óra'),
              items: [
                for (final m in app.meters) DropdownMenuItem(value: m.id, child: Text(m.name)),
              ],
              onChanged: _busy ? null : (v) => setState(() => _meterId = v),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _busy ? null : _fromCamera,
                    icon: const Icon(Icons.photo_camera),
                    label: const Text('Mintakép'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: _busy ? null : _fromGallery,
                    icon: const Icon(Icons.photo_library_outlined),
                    label: const Text('Galéria'),
                  ),
                ),
              ],
            ),
          ],
          if (_sample != null) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _pic('Eredeti', _sample)),
                const SizedBox(width: 8),
                Expanded(child: _pic('Javított', _preview ?? _sample)),
              ],
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _target,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Helyes mérőállás a képen',
                helperText: 'Ezt keresi az automatikus mód, és ezzel veti össze a felismerést.',
                helperMaxLines: 2,
              ),
              onChanged: (_) => setState(() {
                _ok = null;
              }),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: canRun ? _try : null,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Kipróbálás'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: canRun ? _auto : null,
                    icon: const Icon(Icons.auto_fix_high),
                    label: const Text('Automatikus'),
                  ),
                ),
              ],
            ),
            if (_busy) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(value: _progress > 0 ? _progress : null),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                    onPressed: () => setState(() => _cancel = true),
                    child: const Text('Megszakítás')),
              ),
            ],
            if (_result != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Row(
                  children: [
                    Icon(
                      _ok == null
                          ? Icons.help_outline
                          : _ok!
                              ? Icons.check_circle
                              : Icons.cancel,
                      color: _ok == null
                          ? null
                          : _ok!
                              ? Colors.green
                              : theme.colorScheme.error,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Felismerve: $_result${_ok == null ? '' : _ok! ? ' (egyezik)' : ' (nem egyezik)'}',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                  ],
                ),
              ),
            if (_autoInfo != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_autoInfo!)),
            const Divider(height: 32),
            Text('Felismerő motor', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'mlkit', label: Text('ML Kit')),
                ButtonSegment(value: 'tesseract', label: Text('Tesseract')),
                ButtonSegment(value: 'both', label: Text('Mindkettő')),
              ],
              selected: {_t.engine},
              onSelectionChanged: _busy ? null : (v) => _change(_t.copyWith(engine: v.first)),
            ),
            if (_t.engine != 'mlkit') ...[
              const SizedBox(height: 8),
              DropdownButtonFormField<String>(
                value: _t.tessLang,
                decoration: const InputDecoration(labelText: 'Tesseract nyelvi adat'),
                items: [
                  for (final l in TesseractService.langs)
                    DropdownMenuItem(value: l.id, child: Text(l.label)),
                ],
                onChanged: _busy
                    ? null
                    : (v) {
                        if (v == null) return;
                        _change(_t.copyWith(tessLang: v));
                        unawaited(_checkLang());
                      },
              ),
              const SizedBox(height: 4),
              Row(
                children: [
                  Icon(_hasLang == true ? Icons.check_circle : Icons.cloud_download_outlined,
                      size: 18, color: _hasLang == true ? Colors.green : null),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(_hasLang == true
                        ? 'A nyelvi adat a telefonon van.'
                        : 'Az első használathoz le kell tölteni (néhány MB, utána offline működik). '
                            'Addig az ML Kit olvas.'),
                  ),
                ],
              ),
              if (_hasLang != true)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: _busy ? null : _download,
                    icon: const Icon(Icons.download),
                    label: const Text('Nyelvi adat letöltése'),
                  ),
                ),
              if (_dlInfo != null) Text(_dlInfo!, style: theme.textTheme.bodySmall),
              const Text('A Tesseract lassabb az ML Kitnél; "Mindkettő" esetén mindkét motor szavaz.'),
            ],
            const Divider(height: 32),
            Text('Kézi beállítás', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 4,
              children: [
                for (final c in OcrTuning.channels)
                  ChoiceChip(
                    label: Text(OcrTuning.channelLabel(c)),
                    selected: _t.channel == c,
                    onSelected: _busy ? null : (_) => _change(_t.copyWith(channel: c)),
                  ),
              ],
            ),
            _slider('Fényerő', _t.brightness.toDouble(), -100, 100, 40, (v) => _change(_t.copyWith(brightness: v.round())),
                '${_t.brightness}'),
            _slider('Kontraszt', _t.contrast, 0.5, 3.0, 25, (v) => _change(_t.copyWith(contrast: _r1(v))),
                _t.contrast.toStringAsFixed(1)),
            _slider('Gamma (középtónusok)', _t.gamma, 0.5, 2.5, 20, (v) => _change(_t.copyWith(gamma: _r1(v))),
                _t.gamma.toStringAsFixed(1)),
            _slider('Fekete-fehér küszöb (0 = ki)', _t.threshold.toDouble(), 0, 254, 127,
                (v) => _change(_t.copyWith(threshold: v.round())), _t.threshold == 0 ? 'ki' : '${_t.threshold}'),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Automatikus kontrasztnyújtás'),
              value: _t.autoStretch,
              onChanged: _busy ? null : (v) => _change(_t.copyWith(autoStretch: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Inverz (fekete alapon fehér számok)'),
              subtitle: const Text('Megfordítja a javított kép világos és sötét részeit.'),
              value: _t.invert,
              onChanged: _busy ? null : (v) => _change(_t.copyWith(invert: v)),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Az eredeti kép is szavaz'),
              subtitle: const Text('Kikapcsolva csak a javított változat készül: gyorsabb olvasás.'),
              value: _t.useOriginal,
              onChanged: _busy ? null : (v) => _change(_t.copyWith(useOriginal: v)),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _busy ? null : () => _change(const OcrTuning()),
                    child: const Text('Alaphelyzet'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: _busy ? null : _apply,
                    child: const Text('Alkalmaz'),
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  static double _r1(double v) => (v * 10).round() / 10;

  Widget _pic(String label, Uint8List? bytes) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: Theme.of(context).textTheme.labelMedium),
        const SizedBox(height: 4),
        if (bytes != null)
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.memory(bytes, fit: BoxFit.contain, gaplessPlayback: true),
          ),
      ],
    );
  }

  Widget _slider(String label, double value, double min, double max, int divisions,
      ValueChanged<double> onChanged, String shown) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Text('$label: $shown'),
        Slider(
          min: min,
          max: max,
          divisions: divisions,
          value: value.clamp(min, max).toDouble(),
          onChanged: _busy ? null : onChanged,
        ),
      ],
    );
  }
}
