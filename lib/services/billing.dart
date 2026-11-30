import 'dart:math';

import '../models.dart';
import 'stats.dart';

/// `d` + `n` hónap, a hónap végére igazítva (pl. jan. 31. + 1 hónap = feb. 28.).
DateTime addMonths(DateTime d, int n) {
  final total = d.year * 12 + (d.month - 1) + n;
  final y = total ~/ 12;
  final m = total % 12 + 1;
  final daysInMonth = DateTime(y, m + 1, 0).day;
  return DateTime(y, m, min(d.day, daysInMonth));
}

/// Hónapok száma `start` és `t` között, tört résszel (a hónapok hosszát figyelembe véve).
double monthsElapsed(DateTime start, DateTime t) {
  if (!t.isAfter(start)) return 0;
  var m = 0;
  while (!addMonths(start, m + 1).isAfter(t)) {
    m++;
  }
  final a = addMonths(start, m);
  final b = addMonths(start, m + 1);
  final frac = t.difference(a).inSeconds / max(1, b.difference(a).inSeconds);
  return m + frac;
}

class BillingPoint {
  final double x; // napok az időszak kezdete óta
  final double y;
  const BillingPoint(this.x, this.y);
}

/// Egy óra aktuális elszámolási időszakának állása: fogyasztás a fordulónap óta,
/// az átalányhoz viszonyított egyenleg és az időszak végére várható érték.
class BillingStats {
  final Meter meter;
  final DateTime periodStart;
  final DateTime periodEnd;
  final DateTime asOf; // az utolsó mérés napja (eddig tart a tényleges adat)
  final DateTime now;
  final double totalDays;
  final double nowDays; // a mai nap helye az időszakon (napokban)
  final double elapsedFraction; // 0..1
  final int daysLeft;

  final double baseline; // mérőállás az időszak elején
  final bool baselineEstimated; // nincs mérés a fordulónap körül, a becslés pontatlan lehet
  final double consumed; // fogyasztás az időszak eleje óta az utolsó mérésig

  final double? projected; // várható fogyasztás az időszak végén
  final String projectionMethod; // 'szezonális' | 'lineáris' | ''

  final double? cost;
  final double? projectedCost;
  final double? advancePaid;
  final double? advanceTotal;
  final double? balance; // + túlfizetés, - hátralék
  final double? projectedBalance;

  final List<BillingPoint> actual; // fogyasztás (mennyiség)
  final List<BillingPoint> projection; // várható fogyasztás (mennyiség)
  final List<BillingPoint> advance; // befizetett átalány halmozva (Ft)

  const BillingStats._({
    required this.meter,
    required this.periodStart,
    required this.periodEnd,
    required this.asOf,
    required this.now,
    required this.totalDays,
    required this.nowDays,
    required this.elapsedFraction,
    required this.daysLeft,
    required this.baseline,
    required this.baselineEstimated,
    required this.consumed,
    required this.projected,
    required this.projectionMethod,
    required this.cost,
    required this.projectedCost,
    required this.advancePaid,
    required this.advanceTotal,
    required this.balance,
    required this.projectedBalance,
    required this.actual,
    required this.projection,
    required this.advance,
  });

  bool get hasPrice => meter.unitPrice != null && meter.unitPrice! > 0;
  bool get hasFlat => meter.monthlyFlat != null && meter.monthlyFlat! > 0;

  /// Null, ha nincs fordulónap megadva vagy még nincs használható mérés.
  static BillingStats? compute(Meter m, List<Reading> confirmed, DateTime now) {
    final anchorRaw = m.billingDate;
    if (anchorRaw == null) return null;
    final months = max(1, m.periodMonths);
    final anchor = DateTime(anchorRaw.year, anchorRaw.month, anchorRaw.day);

    // Az a periódus, amelyikbe a mai nap esik.
    var k = 0;
    while (!addMonths(anchor, (k + 1) * months).isAfter(now)) {
      k++;
    }
    while (addMonths(anchor, k * months).isAfter(now)) {
      k--;
    }
    final start = addMonths(anchor, k * months);
    final end = addMonths(anchor, (k + 1) * months);
    final totalDays = end.difference(start).inHours / 24.0;

    // Mérési pontok + a fordulónapi induló állás (ha meg van adva).
    final pts = <Reading>[...confirmed];
    if (m.billingStartValue != null) {
      pts.add(Reading(
        imagePath: '',
        takenAt: anchor,
        value: m.billingStartValue,
        confirmed: true,
      ));
    }
    final st = MeterStats(pts);
    if (st.pts.isEmpty) return null;

    final firstAt = st.pts.first.takenAt;
    final lastAt = st.pts.last.takenAt;
    final estimated = firstAt.isAfter(start.add(const Duration(days: 3)));
    final baseline = st.valueAt(start);
    final asOf = lastAt.isBefore(start) ? start : lastAt;
    final consumed = max(0.0, st.valueAt(asOf) - baseline);
    final elapsedDays = asOf.difference(start).inHours / 24.0;
    final remainingDays = totalDays - elapsedDays;

    final actual = <BillingPoint>[const BillingPoint(0, 0)];
    for (final p in st.pts) {
      if (p.takenAt.isAfter(start) && !p.takenAt.isAfter(asOf)) {
        actual.add(BillingPoint(
          p.takenAt.difference(start).inHours / 24.0,
          max(0.0, p.value! - baseline),
        ));
      }
    }

    // Előrejelzés az időszak végére.
    double? projected;
    var method = '';
    final projection = <BillingPoint>[];
    if (remainingDays > 0.5 && elapsedDays >= 1) {
      final prevStart = addMonths(anchor, (k - 1) * months);
      final prevAsOf = prevStart.add(asOf.difference(start));
      final havePrev = !firstAt.isAfter(prevStart.add(const Duration(days: 3))) &&
          !lastAt.isBefore(start);
      double? remPrev;
      if (havePrev) {
        remPrev = st.valueAt(start) - st.valueAt(prevAsOf);
        if (remPrev < 0) remPrev = null;
      }
      if (remPrev != null) {
        // Szezonális: az előző időszak azonos szakaszának fogyasztási görbéje alapján.
        method = 'szezonális';
        projected = consumed + remPrev;
        projection.add(BillingPoint(elapsedDays, consumed));
        final prevBase = st.valueAt(prevAsOf);
        for (final p in st.pts) {
          if (p.takenAt.isAfter(prevAsOf) && p.takenAt.isBefore(start)) {
            projection.add(BillingPoint(
              p.takenAt.difference(prevStart).inHours / 24.0,
              consumed + (p.value! - prevBase),
            ));
          }
        }
        projection.add(BillingPoint(totalDays, projected));
      } else {
        method = 'lineáris';
        final rate = consumed / elapsedDays;
        projected = consumed + rate * remainingDays;
        projection
          ..add(BillingPoint(elapsedDays, consumed))
          ..add(BillingPoint(totalDays, projected));
      }
    }

    // Pénzügyi rész.
    final price = (m.unitPrice != null && m.unitPrice! > 0) ? m.unitPrice : null;
    final flat = (m.monthlyFlat != null && m.monthlyFlat! > 0) ? m.monthlyFlat : null;
    final cost = price == null ? null : consumed * price;
    final projectedCost = (price == null || projected == null) ? null : projected * price;
    final advancePaid = flat == null ? null : flat * monthsElapsed(start, asOf);
    final advanceTotal = flat == null ? null : flat * months;
    final balance = (cost == null || advancePaid == null) ? null : advancePaid - cost;
    final projectedBalance =
        (projectedCost == null || advanceTotal == null) ? null : advanceTotal - projectedCost;

    final advance = <BillingPoint>[];
    if (flat != null) {
      for (var i = 0; i <= months; i++) {
        advance.add(BillingPoint(
          addMonths(start, i).difference(start).inHours / 24.0,
          flat * i,
        ));
      }
    }

    final nowDays = max(0.0, now.difference(start).inHours / 24.0);
    return BillingStats._(
      meter: m,
      periodStart: start,
      periodEnd: end,
      asOf: asOf,
      now: now,
      totalDays: totalDays,
      nowDays: min(nowDays, totalDays),
      elapsedFraction: (nowDays / totalDays).clamp(0.0, 1.0).toDouble(),
      daysLeft: max(0, end.difference(now).inDays),
      baseline: baseline,
      baselineEstimated: estimated,
      consumed: consumed,
      projected: projected,
      projectionMethod: method,
      cost: cost,
      projectedCost: projectedCost,
      advancePaid: advancePaid,
      advanceTotal: advanceTotal,
      balance: balance,
      projectedBalance: projectedBalance,
      actual: actual,
      projection: projection,
      advance: advance,
    );
  }
}
