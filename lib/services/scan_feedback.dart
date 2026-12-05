import 'dart:math';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:vibration/vibration.dart';

import '../settings.dart';

/// Visszajelzés sikeres beolvasáskor: rezgés és/vagy rövid, két hangos pityegés.
/// A hang futásidőben generált WAV, nincs hozzá külön hangfájl.
class ScanFeedback {
  static final AudioPlayer _player = AudioPlayer();
  static Uint8List? _wav;

  static Future<void> success(Settings s) async {
    if (s.feedbackVibrate) await _vibrate();
    if (s.feedbackBeep) await _beep();
  }

  static Future<void> _vibrate() async {
    try {
      final has = await Vibration.hasVibrator();
      if (has == true) {
        await Vibration.vibrate(pattern: [0, 90, 70, 140]);
        return;
      }
    } catch (_) {}
    await HapticFeedback.heavyImpact();
  }

  static Future<void> _beep() async {
    try {
      _wav ??= _makeWav();
      await _player.stop();
      await _player.play(BytesSource(_wav!, mimeType: 'audio/wav'));
    } catch (_) {
      // a hang nem kritikus, a beolvasást nem akadályozza
    }
  }

  /// Két emelkedő hang (880 és 1320 Hz), egyenként 110 ms, 16 bites mono WAV.
  static Uint8List _makeWav() {
    const rate = 22050;
    final samples = <int>[];
    for (final f in [880.0, 1320.0]) {
      final n = (rate * 0.11).round();
      for (var i = 0; i < n; i++) {
        // rövid fel- és lecsengés, hogy ne pattogjon
        final env = min(1.0, min(i, n - i) / (rate * 0.008));
        samples.add((sin(2 * pi * f * i / rate) * 0.6 * env * 32767).round());
      }
    }
    final data = ByteData(44 + samples.length * 2);
    void str(int o, String t) {
      for (var i = 0; i < t.length; i++) {
        data.setUint8(o + i, t.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    data.setUint32(4, 36 + samples.length * 2, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little); // PCM
    data.setUint16(22, 1, Endian.little); // mono
    data.setUint32(24, rate, Endian.little);
    data.setUint32(28, rate * 2, Endian.little);
    data.setUint16(32, 2, Endian.little);
    data.setUint16(34, 16, Endian.little);
    str(36, 'data');
    data.setUint32(40, samples.length * 2, Endian.little);
    for (var i = 0; i < samples.length; i++) {
      data.setInt16(44 + i * 2, samples[i], Endian.little);
    }
    return data.buffer.asUint8List();
  }
}
