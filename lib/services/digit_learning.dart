import '../models.dart';

/// Egy tanult javítás: az [pos]. (0-tól számolt) számjegyet [from] helyett [to]-nak vettük.
class DigitFix {
  final int pos;
  final String from;
  final String to;
  const DigitFix(this.pos, this.from, this.to);
}

/// Tanulás a kézi javításokból. Minden jóváhagyott leolvasásnál megjegyezzük, hogy a
/// helyi felismerés melyik számjegyet minek olvasta, és mi lett a végleges számjegy.
/// Ha egy számjegyet az óra esetében rendszeresen ugyanarra javítottál (pl. a piros
/// 6-ost 8-asnak olvassa), a következő felismerésnél az app ezt magától kijavítja.
class DigitLearning {
  /// Legalább ennyi egyező javítás kell egy számjegy átírásához.
  static const int minCorrections = 2;

  /// Az adott számjegy olvasásainak legalább ekkora hányadát kellett ugyanarra javítani.
  static const double minRate = 0.5;

  /// Ennyi eltérő számjegynél felesleges tanulni: ez nem összekeverés, hanem elrontott olvasás.
  static const int maxDiffsToLearn = 2;

  static String? digitsOf(Meter m, double? v) {
    if (v == null) return null;
    final d = m.splitDigits(v);
    final s = d.integer + d.decimal;
    return s.length == m.intDigits + m.decDigits ? s : null;
  }

  static double valueOfDigits(Meter m, String digits) =>
      m.fromDigits(digits.substring(0, m.intDigits), digits.substring(m.intDigits));

  /// A tanult statisztika alapján kijavítja az olvasott értéket.
  static ({double? value, List<DigitFix> fixes}) apply(Meter m, double? value, Map<String, int> stats) {
    final digits = digitsOf(m, value);
    if (digits == null || stats.isEmpty) return (value: value, fixes: const []);
    final out = digits.split('');
    final fixes = <DigitFix>[];
    for (var i = 0; i < out.length; i++) {
      final d = out[i];
      var total = 0;
      String? best;
      var bestN = 0;
      for (final e in stats.entries) {
        final parts = e.key.split('>');
        if (parts.length != 2 || parts[0] != d) continue;
        total += e.value;
        if (parts[1] != d && e.value > bestN) {
          bestN = e.value;
          best = parts[1];
        }
      }
      if (best != null && bestN >= minCorrections && total > 0 && bestN / total >= minRate) {
        fixes.add(DigitFix(i, d, best));
        out[i] = best;
      }
    }
    if (fixes.isEmpty) return (value: value, fixes: const []);
    return (value: valueOfDigits(m, out.join()), fixes: fixes);
  }

  /// A javítások tárolt (géppel olvasható) alakja: `3:8>6,5:1>7`.
  static String? encode(List<DigitFix> fixes) =>
      fixes.isEmpty ? null : fixes.map((f) => '${f.pos}:${f.from}>${f.to}').join(',');

  static List<DigitFix> decode(String? s) {
    if (s == null || s.isEmpty) return const [];
    final out = <DigitFix>[];
    for (final part in s.split(',')) {
      final m = RegExp(r'^(\d+):(\d)>(\d)$').firstMatch(part);
      if (m != null) out.add(DigitFix(int.parse(m.group(1)!), m.group(2)!, m.group(3)!));
    }
    return out;
  }

  /// Emberi leírás a felületre.
  static String describe(String? stored) => decode(stored)
      .map((f) => '${f.pos + 1}. számjegy: ${f.from} → ${f.to}')
      .join(', ');

  /// A (tanulás által módosított) helyi érték visszaállítása az eredeti olvasatra.
  static String? originalDigits(Meter m, double? localValue, String? storedFix) {
    final d = digitsOf(m, localValue);
    if (d == null) return null;
    final chars = d.split('');
    for (final f in decode(storedFix)) {
      if (f.pos < chars.length) chars[f.pos] = f.from;
    }
    return chars.join();
  }

  /// Az (olvasott, végleges) számjegypárok a statisztikába; null, ha nem érdemes tanulni.
  static List<(String, String)>? pairs(String? read, String? fin) {
    if (read == null || fin == null || read.length != fin.length) return null;
    var diffs = 0;
    for (var i = 0; i < read.length; i++) {
      if (read[i] != fin[i]) diffs++;
    }
    if (diffs > maxDiffsToLearn) return null;
    return [for (var i = 0; i < read.length; i++) (read[i], fin[i])];
  }
}
