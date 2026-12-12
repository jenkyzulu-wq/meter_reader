import 'dart:io';

import 'package:tesseract_ocr/tesseract_ocr.dart';
import 'package:tesseract_ocr/ocr_engine_config.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;

import 'local_ocr.dart';

/// Tesseract (LSTM) felismerő. A nyelvi adatot (.traineddata) az app tölti le egyszer a
/// telefonra, utána offline működik.
class TesseractLang {
  final String id;
  final String label;
  final String url;
  const TesseractLang(this.id, this.label, this.url);
}

class TesseractService {
  static const langs = <TesseractLang>[
    TesseractLang('eng', 'Általános számok és betűk (eng)',
        'https://raw.githubusercontent.com/tesseract-ocr/tessdata_fast/main/eng.traineddata'),
    TesseractLang('ssd', 'Hétszegmenses kijelző (ssd)',
        'https://raw.githubusercontent.com/Shreeshrii/tessdata_ssd/master/ssd.traineddata'),
    TesseractLang('letsgodigital', 'LCD digitális számok (letsgodigital)',
        'https://raw.githubusercontent.com/Shreeshrii/tessdata_shreetest/master/letsgodigital.traineddata'),
  ];

  static TesseractLang byId(String id) => langs.firstWhere((l) => l.id == id, orElse: () => langs.first);

  static Future<String> _tessdataDir() async {
    final dir = await getApplicationDocumentsDirectory();
    final tessdataDir = p.join(dir.path, 'tessdata');
    await Directory(tessdataDir).create(recursive: true);
    return tessdataDir;
  }

  static Future<File> _file(String lang) async {
    final dir = await _tessdataDir();
    return File(p.join(dir, '$lang.traineddata'));
  }

  static Future<bool> hasLang(String lang) async {
    try {
      final f = await _file(lang);
      return await f.exists() && await f.length() > 100000;
    } catch (_) {
      return false;
    }
  }

  /// Letölti a nyelvi adatot. Hiba esetén kivételt dob (magyar üzenettel).
  static Future<void> download(String lang) async {
    final info = byId(lang);
    final http.Response r;
    try {
      r = await http.get(Uri.parse(info.url)).timeout(const Duration(minutes: 3));
    } catch (e) {
      throw Exception('A letöltés nem sikerült (internetkapcsolat?): $e');
    }
    if (r.statusCode != 200 || r.bodyBytes.length < 100000) {
      throw Exception('A letöltés nem sikerült (HTTP ${r.statusCode}).');
    }
    final f = await _file(lang);
    await f.writeAsBytes(r.bodyBytes);
  }

  /// Egysoros, csak számjegyekre szűkített felismerés.
  static Future<OcrText> recognize(String path, String lang) async {
    try {
      final config = OCRConfig(
        engine: OCREngine.tesseract,
        language: lang,
        options: {
          'psm': '7',
          'tessedit_char_whitelist': '0123456789.,',
          'preserve_interword_spaces': '1',
        },
      );
      final text = await TesseractOcr.extractText(path, config: config);
      final t = text.trim();
      return t.isEmpty ? OcrText.empty : OcrText(t, [OcrLine(t, 0, 0)]);
    } catch (_) {
      return OcrText.empty;
    }
  }
}