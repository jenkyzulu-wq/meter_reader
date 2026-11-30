import 'dart:ui' show FontFeature;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'lcd.dart';

const _darkDrum = [Color(0xFF2E2E31), Color(0xFF18181A), Color(0xFF2E2E31)];
const _redDrum = [Color(0xFF8E1B14), Color(0xFFB3261E), Color(0xFF8E1B14)];

/// Egyetlen "gördülő" számjegy: sötét (egész) vagy piros (tizedes) dob, animált váltással.
class OdometerDrum extends StatelessWidget {
  final String text;
  final double height;
  final bool red;

  const OdometerDrum({super.key, required this.text, required this.height, this.red = false});

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.of(context).disableAnimations;
    return Container(
      width: height * 0.68,
      height: height,
      margin: const EdgeInsets.symmetric(horizontal: 1.5),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: red ? _redDrum : _darkDrum,
          stops: const [0, 0.5, 1],
        ),
        borderRadius: BorderRadius.circular(height * 0.14),
        border: Border.all(color: Colors.black54, width: 0.8),
      ),
      child: AnimatedSwitcher(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
        transitionBuilder: (child, anim) => SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 0.6), end: Offset.zero).animate(anim),
          child: FadeTransition(opacity: anim, child: child),
        ),
        child: Text(
          text,
          key: ValueKey(text),
          style: TextStyle(
            color: Colors.white,
            fontSize: height * 0.6,
            fontWeight: FontWeight.w700,
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ),
    );
  }
}

/// Mérőállás megjelenítése mechanikus számláló stílusban (fekete egész + piros tizedes).
class OdometerView extends StatelessWidget {
  final double? value;
  final int intDigits;
  final int decDigits;
  final double size;

  /// LCD / hétszegmenses kijelző a gördülő dobok helyett.
  final bool lcd;

  const OdometerView({
    super.key,
    required this.value,
    required this.intDigits,
    required this.decDigits,
    this.size = 32,
    this.lcd = false,
  });

  @override
  Widget build(BuildContext context) {
    if (lcd) {
      return LcdView(value: value, intDigits: intDigits, decDigits: decDigits, size: size);
    }
    List<String> ints;
    List<String> decs;
    if (value == null) {
      ints = List.filled(intDigits, '–');
      decs = List.filled(decDigits, '–');
    } else {
      final parts = value!.toStringAsFixed(decDigits).split('.');
      ints = parts[0].padLeft(intDigits, '0').split('');
      decs = parts.length > 1 ? parts[1].split('') : <String>[];
    }
    final spoken =
        value == null ? 'nincs adat' : value!.toStringAsFixed(decDigits).replaceAll('.', ',');
    return Semantics(
      label: 'Mérőállás',
      value: spoken,
      child: ExcludeSemantics(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final d in ints) OdometerDrum(text: d, height: size),
            if (decs.isNotEmpty) SizedBox(width: size * 0.12),
            for (final d in decs) OdometerDrum(text: d, height: size, red: true),
          ],
        ),
      ),
    );
  }
}

/// Szerkeszthető számláló: minden számjegy külön "dob", amit fel-le húzással vagy
/// a nyilakkal lehet léptetni. A képernyőolvasó növelés/csökkentés gesztussal is léptet.
class OdometerInput extends StatefulWidget {
  /// Az összes számjegy egyben (egész + tizedes).
  final String digits;
  final int decDigits;
  final ValueChanged<String> onChanged;

  const OdometerInput({
    super.key,
    required this.digits,
    required this.decDigits,
    required this.onChanged,
  });

  @override
  State<OdometerInput> createState() => _OdometerInputState();
}

class _OdometerInputState extends State<OdometerInput> {
  double _acc = 0;
  static const double _dragStep = 18;

  void _step(int index, int delta) {
    final chars = widget.digits.split('');
    final d = (int.parse(chars[index]) + delta) % 10;
    chars[index] = '$d';
    HapticFeedback.selectionClick();
    widget.onChanged(chars.join());
  }

  Widget _column(int i, double w, double h, bool red) {
    final digit = widget.digits[i];
    final color = Theme.of(context).colorScheme.onSurfaceVariant;
    return Semantics(
      label: 'Számjegy ${i + 1}',
      value: digit,
      increasedValue: '${(int.parse(digit) + 1) % 10}',
      decreasedValue: '${(int.parse(digit) + 9) % 10}',
      onIncrease: () => _step(i, 1),
      onDecrease: () => _step(i, -1),
      child: ExcludeSemantics(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkResponse(
              onTap: () => _step(i, 1),
              radius: w / 2,
              child: SizedBox(
                width: w,
                height: 22,
                child: Icon(Icons.keyboard_arrow_up, size: 22, color: color),
              ),
            ),
            GestureDetector(
              onVerticalDragStart: (_) => _acc = 0,
              onVerticalDragUpdate: (d) {
                _acc += d.delta.dy;
                while (_acc <= -_dragStep) {
                  _step(i, 1);
                  _acc += _dragStep;
                }
                while (_acc >= _dragStep) {
                  _step(i, -1);
                  _acc -= _dragStep;
                }
              },
              child: OdometerDrum(text: digit, height: h, red: red),
            ),
            InkResponse(
              onTap: () => _step(i, -1),
              radius: w / 2,
              child: SizedBox(
                width: w,
                height: 22,
                child: Icon(Icons.keyboard_arrow_down, size: 22, color: color),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, cons) {
        final n = widget.digits.length;
        final intCount = n - widget.decDigits;
        final gap = widget.decDigits > 0 ? 10.0 : 0.0;
        final w = ((cons.maxWidth - gap) / n).clamp(26.0, 44.0).toDouble();
        final h = w * 1.3;
        return Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (var i = 0; i < n; i++) ...[
              if (i == intCount && widget.decDigits > 0) SizedBox(width: gap),
              _column(i, w, h, i >= intCount),
            ],
          ],
        );
      },
    );
  }
}
