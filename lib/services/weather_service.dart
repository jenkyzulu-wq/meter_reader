import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../db.dart';

class WeatherException implements Exception {
  final String message;
  const WeatherException(this.message);
  @override
  String toString() => message;
}

class Place {
  final String name;
  final double lat;
  final double lon;
  const Place(this.name, this.lat, this.lon);
}

/// Napi középhőmérséklet az Open-Meteo ingyenes szolgáltatásból (kulcs nélkül), helyben
/// gyorsítótárazva, hogy az összehasonlítás offline is működjön.
class WeatherService {
  static String dayKey(DateTime d) =>
      '${d.year.toString().padLeft(4, '0')}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Helységkeresés név alapján.
  static Future<List<Place>> search(String name) async {
    final q = name.trim();
    if (q.length < 2) return const [];
    final uri = Uri.https('geocoding-api.open-meteo.com', '/v1/search',
        {'name': q, 'count': '8', 'language': 'hu', 'format': 'json'});
    final j = await _getJson(uri);
    final res = j['results'];
    if (res is! List) return const [];
    return [
      for (final r in res)
        if (r is Map && r['latitude'] is num && r['longitude'] is num)
          Place(
            [r['name'], r['admin1'], r['country']].where((x) => x is String && x.isNotEmpty).join(', '),
            (r['latitude'] as num).toDouble(),
            (r['longitude'] as num).toDouble(),
          ),
    ];
  }

  /// Gondoskodik róla, hogy a [start]..[end] napokra (a mai nap kivételével) legyen
  /// hőmérséklet a gyorsítótárban; a hiányzókat letölti.
  static Future<void> ensure(double lat, double lon, DateTime start, DateTime end) async {
    final today = DateTime.now();
    final todayKey = dayKey(today);
    final s = DateTime(start.year, start.month, start.day);
    var e = DateTime(end.year, end.month, end.day);
    final yesterday = DateTime(today.year, today.month, today.day).subtract(const Duration(days: 1));
    if (e.isAfter(yesterday)) e = yesterday;
    if (e.isBefore(s)) return;

    final have = await Db.instance.tempsBetween(s, e);
    final missing = <DateTime>[];
    for (var d = s; !d.isAfter(e); d = DateTime(d.year, d.month, d.day + 1)) {
      if (!have.containsKey(dayKey(d)) && dayKey(d) != todayKey) missing.add(d);
    }
    if (missing.isEmpty) return;

    final out = <String, double>{};
    final first = missing.first, last = missing.last;
    final archiveLimit = DateTime(today.year, today.month, today.day).subtract(const Duration(days: 7));
    // régebbi napok: archívum
    if (first.isBefore(archiveLimit)) {
      final aEnd = last.isBefore(archiveLimit) ? last : archiveLimit;
      final uri = Uri.https('archive-api.open-meteo.com', '/v1/archive', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lon.toStringAsFixed(4),
        'start_date': dayKey(first),
        'end_date': dayKey(aEnd),
        'daily': 'temperature_2m_mean',
        'timezone': 'auto',
      });
      out.addAll(_parseDaily(await _getJson(uri)));
    }
    // az utolsó napok: előrejelző API múltbeli napjai
    if (last.isAfter(archiveLimit) || last.isAtSameMomentAs(archiveLimit)) {
      final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
        'latitude': lat.toStringAsFixed(4),
        'longitude': lon.toStringAsFixed(4),
        'daily': 'temperature_2m_mean',
        'past_days': '14',
        'forecast_days': '1',
        'timezone': 'auto',
      });
      out.addAll(_parseDaily(await _getJson(uri)));
    }
    out.remove(todayKey); // a mai nap még nem teljes
    if (out.isNotEmpty) await Db.instance.upsertTemps(out);
  }

  static Map<String, double> _parseDaily(Map<String, dynamic> j) {
    final daily = j['daily'];
    if (daily is! Map) return const {};
    final times = daily['time'];
    final temps = daily['temperature_2m_mean'];
    if (times is! List || temps is! List) return const {};
    final out = <String, double>{};
    for (var i = 0; i < times.length && i < temps.length; i++) {
      final t = temps[i];
      if (times[i] is String && t is num) out[times[i] as String] = t.toDouble();
    }
    return out;
  }

  static Future<Map<String, dynamic>> _getJson(Uri uri) async {
    http.Response res;
    try {
      res = await http.get(uri).timeout(const Duration(seconds: 20));
    } on TimeoutException {
      throw const WeatherException('Az időjárási szolgáltatás nem válaszolt időben.');
    } catch (_) {
      throw const WeatherException('Nincs internetkapcsolat, az időjárási adatok nem tölthetők le.');
    }
    if (res.statusCode == 429) {
      throw const WeatherException('Az időjárási szolgáltatás átmenetileg korlátozza a lekérdezést, próbáld később.');
    }
    if (res.statusCode != 200) {
      throw WeatherException('Időjárási szolgáltatás hiba (${res.statusCode}).');
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    if (j is! Map<String, dynamic>) throw const WeatherException('Váratlan válasz az időjárási szolgáltatástól.');
    return j;
  }

  /// Fűtési napfok (20/12): ha a napi középhőmérséklet legfeljebb 12 °C, akkor 20 °C és a
  /// középhőmérséklet különbsége, különben 0.
  static double hddOfDay(double t) => t <= 12 ? 20 - t : 0;

  /// Az időszak fűtési napfoka (a naptári napok szerint); null, ha a napok kevesebb mint
  /// 90%-ára van hőmérséklet.
  static double? hdd(Map<String, double> temps, DateTime start, DateTime end) {
    final s = DateTime(start.year, start.month, start.day);
    final e = DateTime(end.year, end.month, end.day);
    var n = 0, have = 0;
    var sum = 0.0;
    for (var d = s; !d.isAfter(e); d = DateTime(d.year, d.month, d.day + 1)) {
      n++;
      final t = temps[dayKey(d)];
      if (t != null) {
        have++;
        sum += hddOfDay(t);
      }
    }
    if (n == 0 || have < n * 0.9) return null;
    return sum;
  }
}
