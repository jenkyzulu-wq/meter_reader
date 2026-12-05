import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models.dart';

/// Hiba a P1 mérő lekérésekor, a szöveg a felhasználónak szól.
class P1Exception implements Exception {
  final String message;
  const P1Exception(this.message);
  @override
  String toString() => message;
}

/// A P1 mérő egy megjeleníthető értéke (mint a valódi óra képernyőinek egyike).
class P1Page {
  final String code; // OBIS kód, pl. 1.8.0
  final String label;
  final String unit;
  final String field;
  final int decimals;
  final String? tariff;
  const P1Page(this.code, this.label, this.unit, this.field, this.decimals, {this.tariff});
}

/// Egy fázis pillanatnyi értékei. Ha a mérő nem ad áramot, a teljesítményből és a
/// feszültségből becsüljük ([currentDerived]).
class PhaseReading {
  final int n;
  final double? watts;
  final double? volts;
  final double? amps;
  final bool currentDerived;
  const PhaseReading(this.n, this.watts, this.volts, this.amps, this.currentDerived);

  /// Fázisteljesítmény P = U x I, ha a feszültség és az áram is megvan; különben a mért érték.
  /// Az előjelet (betáplálás) a mért teljesítményből vesszük át.
  double? get calcWatts {
    final a = amps, v = volts;
    if (a == null || v == null) return watts;
    final p = a.abs() * v;
    return (watts != null && watts! < 0) ? -p : p;
  }
}

class P1Data {
  final Map<String, dynamic> json;
  final DateTime at;
  const P1Data(this.json, this.at);

  /// Pontozott útvonal (pl. `a.b.c`) szerinti szám a JSON-ban, ha van.
  double? number(String path) {
    dynamic v = json;
    for (final part in path.split('.')) {
      if (part.isEmpty) continue;
      if (v is Map && v.containsKey(part)) {
        v = v[part];
      } else if (v is List && int.tryParse(part) != null && int.parse(part) < v.length) {
        v = v[int.parse(part)];
      } else {
        return null;
      }
    }
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v.replaceAll(',', '.'));
    return null;
  }

  /// Az összes számértékű legfelső szintű mező (a beállításnál segít kiválasztani).
  Map<String, double> get numericFields {
    final out = <String, double>{};
    json.forEach((k, v) {
      if (v is num) out[k] = v.toDouble();
    });
    return out;
  }

  double? _first(List<String> keys) {
    for (final k in keys) {
      final v = number(k);
      if (v != null) return v;
    }
    return null;
  }

  /// A fázisok értékei (egyfázisú mérőnél csak az 1. fázis).
  List<PhaseReading> phaseReadings(int count) {
    final out = <PhaseReading>[];
    for (var n = 1; n <= count; n++) {
      final w = _first(['active_power_l${n}_w', if (count == 1) 'active_power_w']);
      final v = _first(['active_voltage_l${n}_v', if (n == 1) 'active_voltage_v']);
      var a = _first(['active_current_l${n}_a', if (n == 1) 'active_current_a']);
      var derived = false;
      if (a == null && w != null) {
        a = w.abs() / (v ?? 230.0);
        derived = true;
      }
      out.add(PhaseReading(n, w, v, a, derived));
    }
    return out;
  }

  /// A valódi LCD órák képernyőit utánzó oldalak: csak azok, amiket a mérő ad.
  List<P1Page> pages(Meter meter) {
    const known = <P1Page>[
      P1Page('1.8.0', 'Összes fogyasztás', 'kWh', 'total_power_import_kwh', 3),
      P1Page('1.8.1', 'Fogyasztás, 1. tarifa', 'kWh', 'total_power_import_t1_kwh', 3, tariff: 'T1'),
      P1Page('1.8.2', 'Fogyasztás, 2. tarifa', 'kWh', 'total_power_import_t2_kwh', 3, tariff: 'T2'),
      P1Page('2.8.0', 'Betáplált energia', 'kWh', 'total_power_export_kwh', 3),
      P1Page('16.7.0', 'Pillanatnyi teljesítmény', 'W', 'active_power_w', 0),
      P1Page('', 'Gázfogyasztás', 'm³', 'total_gas_m3', 3),
    ];
    final out = [for (final p in known) if (number(p.field) != null) p];
    // a beállított mező, ha nem szerepel a fentiek között, saját oldalként
    if (!out.any((p) => p.field == meter.p1Field) && number(meter.p1Field) != null) {
      out.insert(0, P1Page('', meter.p1Field, meter.unit, meter.p1Field, 3));
    }
    return out;
  }
}

/// Helyi hálózati P1 mérő lekérdezése. Alapértelmezés: HomeWizard P1 helyi API v1
/// (`GET http://IP/api/v1/data`, egyszerű JSON). Más eszköz is használható, ha JSON-t ad:
/// az útvonal és a mező megadható.
class P1Service {
  static Uri uriFor(String host, String path) {
    var h = host.trim();
    h = h.replaceFirst(RegExp(r'^https?://'), '');
    h = h.replaceAll(RegExp(r'/+$'), '');
    var p = path.trim();
    if (p.isEmpty) p = '/';
    if (!p.startsWith('/')) p = '/$p';
    return Uri.parse('http://$h$p');
  }

  static Future<P1Data> fetchJson(String host, String path,
      {Duration timeout = const Duration(seconds: 6)}) async {
    if (host.trim().isEmpty) throw const P1Exception('Nincs megadva a P1 mérő címe.');
    late Uri uri;
    try {
      uri = uriFor(host, path);
    } catch (_) {
      throw const P1Exception('Érvénytelen cím.');
    }
    http.Response res;
    try {
      res = await http.get(uri).timeout(timeout);
    } on TimeoutException {
      throw const P1Exception(
          'A P1 mérő nem válaszol. Ugyanazon a Wi-Fi hálózaton vagy, és jó a cím?');
    } catch (_) {
      throw const P1Exception(
          'Nem érhető el a P1 mérő. Ugyanazon a Wi-Fi hálózaton vagy, és jó a cím?');
    }
    if (res.statusCode == 401 || res.statusCode == 403) {
      throw const P1Exception(
          'A mérő hozzáférést kér (token). Ez a program a jelszó nélküli helyi API v1-et használja.');
    }
    if (res.statusCode != 200) {
      throw P1Exception('A mérő hibakódot adott: ${res.statusCode}. Jó az útvonal és be van kapcsolva a helyi API?');
    }
    try {
      final j = jsonDecode(utf8.decode(res.bodyBytes));
      if (j is! Map<String, dynamic>) throw const FormatException();
      return P1Data(j, DateTime.now());
    } catch (_) {
      throw const P1Exception('A válasz nem értelmezhető JSON.');
    }
  }

  /// Az óra beállított mezőjének aktuális értéke.
  static Future<(P1Data, double)> readValue(Meter m) async {
    final data = await fetchJson(m.p1Host ?? '', m.p1Path);
    final v = data.number(m.p1Field);
    if (v == null) {
      throw P1Exception('A válaszban nincs "${m.p1Field}" számmező.');
    }
    return (data, v);
  }
}
