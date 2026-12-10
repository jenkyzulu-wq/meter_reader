import 'stats.dart';

/// Két, egymással összevetett időszak (idei és tavalyi azonos időszak).
class PeriodCmp {
  final String group; // 'Havi' | 'Éves'
  final String title;
  final DateTime curStart, curEnd, prevStart, prevEnd;
  final double cur;
  final double prev;
  double? curHdd;
  double? prevHdd;

  PeriodCmp({
    required this.group,
    required this.title,
    required this.curStart,
    required this.curEnd,
    required this.prevStart,
    required this.prevEnd,
    required this.cur,
    required this.prev,
  });

  double get delta => cur - prev;
  double? get deltaPercent => prev.abs() < 1e-9 ? null : (cur / prev - 1) * 100;

  /// A napfokra vetített fogyasztás (fogyasztás / fűtési napfok) változása százalékban.
  /// Nyáron (kevés napfok) nem értelmezhető, ezért null.
  double? get adjustedPercent {
    final a = curHdd, b = prevHdd;
    if (a == null || b == null || a < 30 || b < 30 || prev.abs() < 1e-9) return null;
    final pc = cur / a, pp = prev / b;
    return pp.abs() < 1e-12 ? null : (pc / pp - 1) * 100;
  }
}

DateTime _sameDayInYear(DateTime d, int year) {
  final dim = DateTime(year, d.month + 1, 0).day;
  return DateTime(year, d.month, d.day > dim ? dim : d.day, d.hour, d.minute);
}

/// A mérésekből összeállítja a havi és éves összehasonlításokat. Csak az az időszak kerül be,
/// amelyiknek mindkét fele az első mérés utánra esik (különben nincs rá adat).
List<PeriodCmp> buildComparisons(MeterStats stats) {
  if (!stats.hasData) return const [];
  final first = stats.first!.takenAt;
  final end = stats.last!.takenAt;
  final out = <PeriodCmp>[];

  void add(String group, String title, DateTime cs, DateTime ce, DateTime ps, DateTime pe) {
    if (!ce.isAfter(cs) || !pe.isAfter(ps)) return;
    if (ps.isBefore(first)) return;
    out.add(PeriodCmp(
      group: group,
      title: title,
      curStart: cs,
      curEnd: ce,
      prevStart: ps,
      prevEnd: pe,
      cur: stats.valueAt(ce) - stats.valueAt(cs),
      prev: stats.valueAt(pe) - stats.valueAt(ps),
    ));
  }

  // ez a hónap eddig vs. tavaly ugyanez az időszak
  final mStart = DateTime(end.year, end.month, 1);
  add('Havi', 'Ez a hónap eddig', mStart, end, DateTime(end.year - 1, end.month, 1),
      _sameDayInYear(end, end.year - 1));

  // előző hónap vs. tavaly ugyanaz a hónap
  final pmStart = DateTime(end.year, end.month - 1, 1);
  add('Havi', 'Előző hónap', pmStart, mStart, DateTime(pmStart.year - 1, pmStart.month, 1),
      DateTime(pmStart.year - 1, pmStart.month + 1, 1));

  // idei év eddig vs. tavaly ugyanez az időszak
  add('Éves', 'Idei év eddig', DateTime(end.year, 1, 1), end, DateTime(end.year - 1, 1, 1),
      _sameDayInYear(end, end.year - 1));

  // elmúlt 12 hónap vs. az azt megelőző 12 hónap
  final y1 = _sameDayInYear(end, end.year - 1);
  final y2 = _sameDayInYear(end, end.year - 2);
  add('Éves', 'Elmúlt 12 hónap', y1, end, y2, y1);

  return out;
}
