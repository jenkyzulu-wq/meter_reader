import 'package:flutter/material.dart';

/// Hétszegmenses LCD kijelző a mérőállás megjelenítésére (villanyóra, digitális vízóra).
/// Szegmensek: a=fent, b=jobb felső, c=jobb alsó, d=lent, e=bal alsó, f=bal felső, g=közép.
class LcdView extends StatelessWidget {
  final double? value;
  final int intDigits;
  final int decDigits;
  final double size; // egy számjegy magassága

  const LcdView({
    super.key,
    required this.value,
    required this.intDigits,
    required this.decDigits,
    this.size = 32,
  });

  static const _map = <String, String>{
    '0': 'abcdef',
    '1': 'bc',
    '2': 'abdeg',
    '3': 'abcdg',
    '4': 'bcfg',
    '5': 'acdfg',
    '6': 'acdefg',
    '7': 'abc',
    '8': 'abcdefg',
    '9': 'abcdfg',
    '–': 'g',
  };

  @override
  Widget build(BuildContext context) {
    String ints;
    String decs;
    if (value == null) {
      ints = '–' * intDigits;
      decs = '–' * decDigits;
    } else {
      final parts = value!.toStringAsFixed(decDigits).split('.');
      ints = parts[0].padLeft(intDigits, '0');
      decs = parts.length > 1 ? parts[1] : '';
    }
    final spoken =
        value == null ? 'nincs adat' : value!.toStringAsFixed(decDigits).replaceAll('.', ',');
    final dark = Theme.of(context).brightness == Brightness.dark;
    final bg = dark ? const Color(0xFF3A4A3C) : const Color(0xFFC5D1BD);
    final on = dark ? const Color(0xFFD8F5D0) : const Color(0xFF1B2A1B);
    final off = on.withOpacity(0.07);
    final w = size * 0.58;

    Widget digit(String ch) => SizedBox(
          width: w,
          height: size,
          child: CustomPaint(painter: _SegPainter(_map[ch] ?? 'g', on, off)),
        );

    return Semantics(
      label: 'Mérőállás',
      value: spoken,
      child: ExcludeSemantics(
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: size * 0.25, vertical: size * 0.18),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(size * 0.18),
            border: Border.all(color: Colors.black54, width: 1),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final c in ints.split('')) ...[digit(c), SizedBox(width: size * 0.1)],
              if (decs.isNotEmpty)
                Container(
                  width: size * 0.12,
                  height: size * 0.12,
                  margin: EdgeInsets.only(right: size * 0.12),
                  decoration: BoxDecoration(color: on, shape: BoxShape.circle),
                ),
              for (final c in decs.split('')) ...[digit(c), SizedBox(width: size * 0.1)],
            ],
          ),
        ),
      ),
    );
  }
}

class _SegPainter extends CustomPainter {
  final String segs;
  final Color on;
  final Color off;
  _SegPainter(this.segs, this.on, this.off);

  @override
  void paint(Canvas canvas, Size s) {
    final t = s.height * 0.11; // szegmens vastagság
    final w = s.width;
    final h = s.height;
    final m = t * 0.75; // margó a sarkokban
    final lines = <String, (Offset, Offset)>{
      'a': (Offset(m + t / 2, t / 2), Offset(w - m - t / 2, t / 2)),
      'b': (Offset(w - t / 2, m + t / 2), Offset(w - t / 2, h / 2 - m)),
      'c': (Offset(w - t / 2, h / 2 + m), Offset(w - t / 2, h - m - t / 2)),
      'd': (Offset(m + t / 2, h - t / 2), Offset(w - m - t / 2, h - t / 2)),
      'e': (Offset(t / 2, h / 2 + m), Offset(t / 2, h - m - t / 2)),
      'f': (Offset(t / 2, m + t / 2), Offset(t / 2, h / 2 - m)),
      'g': (Offset(m + t / 2, h / 2), Offset(w - m - t / 2, h / 2)),
    };
    final paint = Paint()
      ..strokeWidth = t
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;
    lines.forEach((k, l) {
      paint.color = segs.contains(k) ? on : off;
      canvas.drawLine(l.$1, l.$2, paint);
    });
  }

  @override
  bool shouldRepaint(_SegPainter o) => o.segs != segs || o.on != on || o.off != off;
}
