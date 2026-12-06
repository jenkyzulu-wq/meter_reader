import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class UpdateException implements Exception {
  final String message;
  const UpdateException(this.message);
  @override
  String toString() => message;
}

/// A GitHubon közzétett legfrissebb kiadás adatai.
class UpdateInfo {
  final String tag;
  final String name;
  final String notes;
  final String pageUrl;
  final String? apkUrl;
  final int? apkBytes;
  final DateTime? published;
  const UpdateInfo({
    required this.tag,
    required this.name,
    required this.notes,
    required this.pageUrl,
    this.apkUrl,
    this.apkBytes,
    this.published,
  });
}

class UpdateService {
  /// Elfogadja a `tulajdonos/repo` alakot és a teljes github.com címet is; hibás bemenetre null.
  static String? normalizeRepo(String input) {
    var t = input.trim();
    t = t.replaceFirst(RegExp(r'^https?://(www\.)?github\.com/'), '');
    t = t.replaceAll(RegExp(r'\.git$'), '').replaceAll(RegExp(r'/+$'), '');
    final parts = t.split('/');
    if (parts.length < 2) return null;
    final repo = '${parts[0]}/${parts[1]}';
    return RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$').hasMatch(repo) ? repo : null;
  }

  static Future<UpdateInfo> latest(String repo) async {
    final uri = Uri.https('api.github.com', '/repos/$repo/releases/latest');
    http.Response res;
    try {
      res = await http.get(uri, headers: {
        'Accept': 'application/vnd.github+json',
        'X-GitHub-Api-Version': '2022-11-28',
      }).timeout(const Duration(seconds: 10));
    } on TimeoutException {
      throw const UpdateException('A GitHub nem válaszolt időben.');
    } catch (_) {
      throw const UpdateException('Nincs internetkapcsolat, vagy a GitHub nem érhető el.');
    }
    if (res.statusCode == 404) {
      throw const UpdateException(
          'Nem találtam kiadást. Ellenőrizd a repó nevét, és hogy van-e közzétett (Release) kiadás; '
          'privát repót ez a funkció nem ér el.');
    }
    if (res.statusCode == 403 || res.statusCode == 429) {
      throw const UpdateException('A GitHub átmenetileg korlátozza a lekérdezést, próbáld később.');
    }
    if (res.statusCode != 200) {
      throw UpdateException('GitHub hiba (${res.statusCode}).');
    }
    final j = jsonDecode(utf8.decode(res.bodyBytes));
    if (j is! Map<String, dynamic>) throw const UpdateException('Váratlan GitHub válasz.');
    String? apk;
    int? bytes;
    for (final a in (j['assets'] as List? ?? const [])) {
      if (a is Map && (a['name'] as String? ?? '').toLowerCase().endsWith('.apk')) {
        final u = a['browser_download_url'] as String?;
        if (u == null) continue;
        final name = (a['name'] as String).toLowerCase();
        // az univerzális APK-t részesítjük előnyben, ha több van
        if (apk == null || name.contains('release') || name.contains('universal')) {
          apk = u;
          bytes = (a['size'] as num?)?.toInt();
        }
      }
    }
    return UpdateInfo(
      tag: (j['tag_name'] as String?) ?? '',
      name: (j['name'] as String?)?.trim().isNotEmpty == true ? j['name'] as String : (j['tag_name'] as String? ?? ''),
      notes: (j['body'] as String?) ?? '',
      pageUrl: (j['html_url'] as String?) ?? 'https://github.com/$repo/releases',
      apkUrl: apk,
      apkBytes: bytes,
      published: DateTime.tryParse((j['published_at'] as String?) ?? '')?.toLocal(),
    );
  }

  static List<int> _parts(String v) {
    final m = RegExp(r'\d+').allMatches(v.split('+').first.split('-').first);
    return [for (final x in m) int.parse(x.group(0)!)];
  }

  /// Igaz, ha a [tag] (pl. `v0.2.0`) magasabb verzió, mint az [current] (pl. `0.1.0`).
  static bool isNewer(String tag, String current) {
    final a = _parts(tag), b = _parts(current);
    for (var i = 0; i < 4; i++) {
      final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
      if (x != y) return x > y;
    }
    return false;
  }
}
