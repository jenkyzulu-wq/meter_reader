import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../app_state.dart';
import '../services/image_prep.dart';

/// A kameranézet eredménye: a teljes fotó és (ha keretből készült) a számsor helye.
class CaptureResult {
  final String path;
  final CropFraction? crop;
  const CaptureResult(this.path, this.crop);
}

/// Saját kameranézet fektetett téglalap kerettel. A keret húzható és
/// méretezhető; a fotó után a keret tartalmát vágjuk ki a mérőállás olvasásához.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key});

  @override
  State<CameraScreen> createState() => _CameraScreenState();
}

class _CameraScreenState extends State<CameraScreen>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  CameraController? _controller;
  String? _error;
  bool _busy = false;
  bool _torch = false;
  Size _previewSize = Size.zero;

  // A keret közepe és szélessége a kameranézethez viszonyított törtként.
  late double _cx;
  late double _cy;
  late double _fw;

  late final AnimationController _scan;

  /// A keret magassága / szélessége (fektetett téglalap).
  static const double _aspect = 0.30;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
    final s = context.read<AppState>().settings;
    _cx = s.frameCx;
    _cy = s.frameCy;
    _fw = s.frameW;
    _scan = AnimationController(vsync: this, duration: const Duration(milliseconds: 2200));
    _initCamera();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Csökkentett mozgás: a pásztázó vonal áll.
    if (MediaQuery.of(context).disableAnimations) {
      _scan.stop();
    } else if (!_scan.isAnimating) {
      _scan.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _scan.dispose();
    _controller?.dispose();
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final c = _controller;
    if (state == AppLifecycleState.inactive) {
      if (c != null) {
        setState(() => _controller = null);
        c.dispose();
      }
    } else if (state == AppLifecycleState.resumed && _controller == null && _error == null) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) {
        if (mounted) setState(() => _error = 'Nem található kamera.');
        return;
      }
      final back = cams.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cams.first,
      );
      final c = CameraController(
        back,
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      try {
        await c.setFocusMode(FocusMode.auto);
      } catch (_) {}
      setState(() {
        _controller = c;
        _torch = false;
      });
    } on CameraException catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.code == 'CameraAccessDenied'
            ? 'A kamera használata nincs engedélyezve. Engedélyezd az app beállításaiban, '
                'vagy válassz képet a galériából.'
            : 'Kamera hiba: ${e.description ?? e.code}';
      });
    } catch (e) {
      if (mounted) setState(() => _error = 'Kamera hiba: $e');
    }
  }

  Rect _frameRect(Size s) {
    final w = _fw * s.width;
    final h = w * _aspect;
    final cx = (_cx * s.width).clamp(w / 2, s.width - w / 2).toDouble();
    final cy = (_cy * s.height).clamp(h / 2, s.height - h / 2).toDouble();
    return Rect.fromCenter(center: Offset(cx, cy), width: w, height: h);
  }

  void _pan(DragUpdateDetails d, Size s) {
    setState(() {
      _cx += d.delta.dx / s.width;
      _cy += d.delta.dy / s.height;
      final r = _frameRect(s);
      _cx = r.center.dx / s.width;
      _cy = r.center.dy / s.height;
    });
  }

  Future<void> _toggleTorch() async {
    final c = _controller;
    if (c == null) return;
    try {
      await c.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      if (mounted) setState(() => _torch = !_torch);
    } catch (_) {}
  }

  Future<void> _shoot() async {
    final c = _controller;
    final size = _previewSize;
    if (c == null || _busy || size.isEmpty) return;
    setState(() => _busy = true);
    try {
      HapticFeedback.mediumImpact();
      final file = await c.takePicture();
      final r = _frameRect(size);
      double clamp01(double v) => v.clamp(0.0, 1.0).toDouble();
      final crop = CropFraction(
        clamp01(r.left / size.width),
        clamp01(r.top / size.height),
        clamp01(r.width / size.width),
        clamp01(r.height / size.height),
      );
      if (!mounted) return;
      final s = context.read<AppState>().settings;
      s.frameCx = _cx;
      s.frameCy = _cy;
      s.frameW = _fw;
      unawaited(s.save());
      Navigator.pop(context, CaptureResult(file.path, crop));
    } catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Nem sikerült a fénykép: $e')));
      }
    }
  }

  Future<void> _gallery() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x != null && mounted) Navigator.pop(context, CaptureResult(x.path, null));
  }

  Widget _preview(CameraController c) {
    return AspectRatio(
      aspectRatio: 1 / c.value.aspectRatio,
      child: LayoutBuilder(
        builder: (ctx, cons) {
          final size = Size(cons.maxWidth, cons.maxHeight);
          _previewSize = size;
          final rect = _frameRect(size);
          return Stack(
            fit: StackFit.expand,
            children: [
              CameraPreview(c),
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onPanUpdate: (d) => _pan(d, size),
                child: CustomPaint(
                  painter: FramePainter(
                    rect: rect,
                    color: Theme.of(ctx).colorScheme.primary,
                    anim: _scan,
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: (rect.bottom + 10).clamp(0.0, size.height - 24).toDouble(),
                child: const Text(
                  'Illeszd a számsort a keretbe',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    shadows: [Shadow(blurRadius: 6, color: Colors.black)],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _errorView() {
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.no_photography, color: Colors.white70, size: 48),
          const SizedBox(height: 12),
          Text(_error!, textAlign: TextAlign.center, style: const TextStyle(color: Colors.white)),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _gallery,
            icon: const Icon(Icons.photo_library),
            label: const Text('Kép a galériából'),
          ),
        ],
      ),
    );
  }

  Widget _shutter() {
    return Semantics(
      button: true,
      label: 'Fénykép készítése',
      child: GestureDetector(
        onTap: _shoot,
        child: Container(
          width: 76,
          height: 76,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 4),
          ),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: _busy ? Colors.white54 : Colors.white,
            ),
            child: _busy
                ? const Padding(
                    padding: EdgeInsets.all(18),
                    child: CircularProgressIndicator(strokeWidth: 3),
                  )
                : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = _controller;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Row(
                children: [
                  IconButton(
                    tooltip: 'Vissza',
                    color: Colors.white,
                    icon: const Icon(Icons.close),
                    onPressed: () => Navigator.pop(context),
                  ),
                  const Expanded(
                    child: Text(
                      'Számsor beolvasása',
                      style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w600),
                    ),
                  ),
                  IconButton(
                    tooltip: _torch ? 'Zseblámpa ki' : 'Zseblámpa be',
                    color: Colors.white,
                    icon: Icon(_torch ? Icons.flash_on : Icons.flash_off),
                    onPressed: c == null ? null : _toggleTorch,
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: c != null && c.value.isInitialized
                    ? _preview(c)
                    : (_error != null
                        ? _errorView()
                        : const CircularProgressIndicator(color: Colors.white)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
              child: Row(
                children: [
                  const Icon(Icons.crop_landscape, color: Colors.white70, size: 20),
                  Expanded(
                    child: Slider(
                      value: _fw.clamp(0.5, 0.96).toDouble(),
                      min: 0.5,
                      max: 0.96,
                      onChanged: (v) => setState(() => _fw = v),
                    ),
                  ),
                  const Icon(Icons.crop_free, color: Colors.white70, size: 20),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  IconButton.filledTonal(
                    tooltip: 'Kép a galériából',
                    iconSize: 28,
                    icon: const Icon(Icons.photo_library),
                    onPressed: _gallery,
                  ),
                  _shutter(),
                  const SizedBox(width: 56),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// A sötétített háttér, a fektetett keret sarokjelekkel és a pásztázó vonal.
class FramePainter extends CustomPainter {
  final Rect rect;
  final Color color;
  final Animation<double> anim;

  FramePainter({required this.rect, required this.color, required this.anim})
      : super(repaint: anim);

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(14));

    final dim = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(rrect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(dim, Paint()..color = Colors.black.withValues(alpha: 0.55));

    // vékony keret
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: 0.7),
    );

    // sarokjelek
    final corner = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4.5
      ..strokeCap = StrokeCap.round
      ..color = color;
    const len = 26.0;
    void c(Offset o, double dx, double dy) {
      canvas.drawLine(o, o.translate(dx * len, 0), corner);
      canvas.drawLine(o, o.translate(0, dy * len), corner);
    }

    c(rect.topLeft, 1, 1);
    c(rect.topRight, -1, 1);
    c(rect.bottomLeft, 1, -1);
    c(rect.bottomRight, -1, -1);

    // pásztázó vonal
    final y = rect.top + 6 + (rect.height - 12) * Curves.easeInOut.transform(anim.value);
    canvas.drawLine(
      Offset(rect.left + 10, y),
      Offset(rect.right - 10, y),
      Paint()
        ..strokeWidth = 2
        ..color = color.withValues(alpha: 0.85),
    );
  }

  @override
  bool shouldRepaint(FramePainter old) => old.rect != rect || old.color != color;
}
