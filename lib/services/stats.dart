import '../models.dart';

class MonthStat {
  final DateTime month;
  final double consumption;
  final bool partial;
  MonthStat(this.month, this.consumption, this.partial);
}

/// Statisztika a jóváhagyott mérésekből (időrendben, legalább 1 elem).
class MeterStats {
  final List<Reading> pts; // csak confirmed, value != null, növekvő idő

  MeterStats(List<Reading> confirmed)
      : pts = (confirmed.where((r) => r.confirmed && r.value != null).toList()
          ..sort((a, b) => a.takenAt.compareTo(b.takenAt)));

  bool get hasData => pts.length >= 2;
  Reading? get first => pts.isEmpty ? null : pts.first;
  Reading? get last => pts.isEmpty ? null : pts.last;

  double? get total => hasData ? last!.value! - first!.value! : null;

  double? get spanDays =>
      hasData ? last!.takenAt.difference(first!.takenAt).inSeconds / 86400.0 : null;

  double? get avgPerDay {
    final s = spanDays;
    if (s == null || s <= 0) return null;
    return total! / s;
  }

  double? get avgLast30Days {
    if (!hasData) return null;
    final s = spanDays!;
    if (s < 30) return null;
    final end = last!.takenAt;
    final start = end.subtract(const Duration(days: 30));
    return (valueAt(end) - valueAt(start)) / 30.0;
  }

  double? get yearlyEstimate => avgPerDay == null ? null : avgPerDay! * 365;

  /// Lineáris interpoláció a mérések között.
  double valueAt(DateTime t) {
    if (pts.isEmpty) return 0;
    if (!t.isAfter(pts.first.takenAt)) return pts.first.value!;
    if (!t.isBefore(pts.last.takenAt)) return pts.last.value!;
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1];
      final b = pts[i];
      if (!t.isAfter(b.takenAt)) {
        final span = b.takenAt.difference(a.takenAt).inSeconds;
        if (span <= 0) return b.value!;
        final f = t.difference(a.takenAt).inSeconds / span;
        return a.value! + (b.value! - a.value!) * f;
      }
    }
    return pts.last.value!;
  }

  /// Havi fogyasztás az első és az utolsó mérés közötti hónapokra.
  List<MonthStat> months() {
    if (!hasData) return [];
    final out = <MonthStat>[];
    var m = DateTime(first!.takenAt.year, first!.takenAt.month);
    final lastT = last!.takenAt;
    while (!m.isAfter(lastT)) {
      final next = DateTime(m.year, m.month + 1);
      final s = m.isBefore(first!.takenAt) ? first!.takenAt : m;
      final e = next.isAfter(lastT) ? lastT : next;
      final cons = valueAt(e) - valueAt(s);
      final partial = s != m || e != next;
      out.add(MonthStat(m, cons, partial));
      m = next;
    }
    return out;
  }
}
