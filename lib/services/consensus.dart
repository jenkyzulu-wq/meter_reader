/// Az élő leolvasás döntési logikája (tiszta Dart, könnyen tesztelhető).
///
/// Az értékeket egész számként kezeljük a legkisebb helyiértékben (pl. 12345,678 m³ ->
/// 12345678), így nincs lebegőpontos összehasonlítási gond.
///
/// Szabályok (sorrendben, az első teljesülő nyer):
/// 1. [need] db teljesen azonos olvasat.
/// 2. (tűrő mód) az utolsó számjegy közben átfordulhat: az `x` és az `x + 1` egység
///    (pl. 0,001) együtt számít egy olvasatnak.
/// 3. (tűrő mód) [need] olvasat az utolsó számjegy kivételével azonos: ezt elfogadjuk,
///    az utolsó számjegy a leggyakoribb lesz.
/// A kiválasztott érték mindig a csoport leggyakoribb értéke; döntetlennél a későbbi.
class ConsensusOutcome {
  /// Az elfogadott érték egységekben.
  final int units;

  /// A szavazatok indexei, amelyek pontosan ezt az értéket adták (a legutolsó a legfrissebb).
  final List<int> indices;

  /// Melyik szabály döntött: 'exact' | 'adjacent' | 'prefix'.
  final String rule;
  const ConsensusOutcome(this.units, this.indices, this.rule);
}

ConsensusOutcome? evaluateVotes(
  List<int> votes, {
  required int need,
  required int decDigits,
  required bool tolerant,
}) {
  if (votes.length < need || need < 1) return null;

  ConsensusOutcome? pick(List<int> setIdx, String rule) {
    // leggyakoribb érték a csoportban, döntetlennél a későbbi szavazat értéke
    final counts = <int, int>{};
    final lastAt = <int, int>{};
    for (final i in setIdx) {
      counts[votes[i]] = (counts[votes[i]] ?? 0) + 1;
      lastAt[votes[i]] = i;
    }
    int? best;
    for (final u in counts.keys) {
      if (best == null ||
          counts[u]! > counts[best]! ||
          (counts[u] == counts[best] && lastAt[u]! > lastAt[best]!)) {
        best = u;
      }
    }
    if (best == null) return null;
    return ConsensusOutcome(
        best, [for (final i in setIdx) if (votes[i] == best) i], rule);
  }

  /// A legnagyobb, [need]-nél nem kisebb csoport; egyenlő méretnél amelyik a legfrissebb szavazatot tartalmazza.
  ConsensusOutcome? bestGroup(Map<int, List<int>> groups, String rule) {
    List<int>? best;
    for (final g in groups.values) {
      if (g.length < need) continue;
      if (best == null ||
          g.length > best.length ||
          (g.length == best.length && g.last > best.last)) {
        best = g;
      }
    }
    return best == null ? null : pick(best, rule);
  }

  // 1) teljesen azonos
  final exact = <int, List<int>>{};
  for (var i = 0; i < votes.length; i++) {
    exact.putIfAbsent(votes[i], () => []).add(i);
  }
  final a = bestGroup(exact, 'exact');
  if (a != null) return a;
  if (!tolerant) return null;

  // 2) szomszédos utolsó számjegy: {x, x+1}
  final adj = <int, List<int>>{};
  for (final t in exact.keys) {
    final g = <int>[
      ...?exact[t],
      ...?exact[t + 1],
    ]..sort();
    adj[t] = g;
  }
  final b = bestGroup(adj, 'adjacent');
  if (b != null) return b;

  // 3) az utolsó számjegy kivételével azonos
  if (decDigits >= 1) {
    final pre = <int, List<int>>{};
    for (var i = 0; i < votes.length; i++) {
      pre.putIfAbsent(votes[i] ~/ 10, () => []).add(i);
    }
    return bestGroup(pre, 'prefix');
  }
  return null;
}
