import 'dart:math';

import '../models.dart';

/// Gyári szám kezelése az OCR szövegből: javaslatok és az óra azonosítása.
class SerialFinder {
  /// Összehasonlításhoz egységesített alak: csak betű/szám, nagybetű, és a
  /// gyakran összetévesztett O/0 és I/L/1 azonos jelre cserélve.
  static String normalize(String s) => s
      .toUpperCase()
      .replaceAll(RegExp(r'[^A-Z0-9]'), '')
      .replaceAll('O', '0')
      .replaceAll('I', '1')
      .replaceAll('L', '1');

  /// A `pattern` legkisebb szerkesztési távolsága a `text` bármely részletétől
  /// (Sellers-algoritmus): 0 = pontosan benne van.
  static int approxDistance(String text, String pattern) {
    final m = pattern.length;
    if (m == 0) return 0;
    final col = List<int>.generate(m + 1, (i) => i);
    var best = m;
    for (var j = 0; j < text.length; j++) {
      var diag = col[0];
      col[0] = 0;
      for (var i = 1; i <= m; i++) {
        final old = col[i];
        final cost = pattern[i - 1] == text[j] ? 0 : 1;
        col[i] = min(min(col[i] + 1, col[i - 1] + 1), diag + cost);
        diag = old;
      }
      if (col[m] < best) best = col[m];
    }
    return best;
  }

  /// Megkeresi, hogy a szövegben melyik óra gyári száma szerepel. Hosszabb
  /// gyári számnál 1–2 felismerési hibát elnéz. Ha két óra egyformán jó
  /// találat, nem dönt (null).
  static ({Meter meter, int distance})? match(String ocrText, List<Meter> meters) {
    final lines = ocrText
        .split(RegExp(r'[\r\n]+'))
        .map(normalize)
        .where((l) => l.isNotEmpty)
        .toList();
    final haystacks = [...lines, lines.join()];

    ({Meter meter, int distance})? best;
    var tie = false;
    for (final m in meters) {
      final serial = m.serialNumber == null ? '' : normalize(m.serialNumber!);
      if (serial.length < 4) continue;
      final allowed = serial.length >= 12 ? 2 : (serial.length >= 8 ? 1 : 0);
      var d = 99;
      for (final h in haystacks) {
        if (h.length + allowed < serial.length) continue;
        d = min(d, approxDistance(h, serial));
      }
      if (d > allowed) continue;
      if (best == null || d < best.distance) {
        best = (meter: m, distance: d);
        tie = false;
      } else if (d == best.distance) {
        tie = true;
      }
    }
    return tie ? null : best;
  }

  static final RegExp _label =
      RegExp(r'(S/?N|SER|GY[ÁA]RI|NO\.?|NR\.?|NUMBER|SZ[ÁA]M)', caseSensitive: false);

  /// Gyári szám jelöltek a szövegből: legalább 5 karakteres, legalább 4 számjegyet
  /// tartalmazó tokenek; a "No", "S/N", "Gyári szám" felirat utáni token előrébb kerül.
  static List<String> candidates(String ocrText, {Iterable<String> exclude = const []}) {
    final excluded = exclude.map(normalize).where((e) => e.isNotEmpty).toSet();
    final tokens = ocrText.split(RegExp(r'[\s:]+')).where((t) => t.isNotEmpty).toList();
    final scored = <String, int>{};
    for (var i = 0; i < tokens.length; i++) {
      final token = tokens[i].replaceAll(RegExp(r'^[^A-Za-z0-9]+|[^A-Za-z0-9]+$'), '');
      final n = normalize(token);
      if (n.length < 5 || n.length > 16) continue;
      final digits = RegExp(r'\d').allMatches(token).length;
      if (digits < 4) continue;
      if (excluded.contains(n)) continue;
      var score = n.length;
      if (RegExp(r'[A-Za-z]').hasMatch(token)) score += 2;
      if (i > 0 && _label.hasMatch(tokens[i - 1])) score += 8;
      final prev = scored[token];
      if (prev == null || score > prev) scored[token] = score;
    }
    final out = scored.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    return out.map((e) => e.key).take(6).toList();
  }
}
