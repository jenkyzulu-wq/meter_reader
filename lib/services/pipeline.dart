import 'dart:math';
import 'dart:typed_data';

import 'package:image/image.dart' as img;

import 'ocr_tuning.dart';

/// Egy képfeldolgozási lánc lefuttatásának bemenete (isolate-ban fut).
class PipeArgs {
  final Uint8List bytes;
  final List<OcrStep> steps;

  /// A kivágás szélességének [x0, x1] arányú sávja (0..1); a teljes képhez 0 és 1.
  final double x0;
  final double x1;
  const PipeArgs(this.bytes, this.steps, {this.x0 = 0, this.x1 = 1});
}

class _Buf {
  int w;
  int h;
  Uint8List rgb;
  _Buf(this.w, this.h, this.rgb);

  static _Buf fromImage(img.Image im) {
    final b = Uint8List(im.width * im.height * 3);
    var i = 0;
    for (var y = 0; y < im.height; y++) {
      for (var x = 0; x < im.width; x++) {
        final p = im.getPixel(x, y);
        b[i++] = p.r.toInt();
        b[i++] = p.g.toInt();
        b[i++] = p.b.toInt();
      }
    }
    return _Buf(im.width, im.height, b);
  }

  img.Image toImage() {
    final im = img.Image(width: w, height: h);
    var i = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        im.setPixelRgb(x, y, rgb[i], rgb[i + 1], rgb[i + 2]);
        i += 3;
      }
    }
    return im;
  }
}

List<int> _histogram(_Buf b) {
  final hist = List<int>.filled(256, 0);
  for (var i = 0; i < b.rgb.length; i += 3) {
    final v = (0.299 * b.rgb[i] + 0.587 * b.rgb[i + 1] + 0.114 * b.rgb[i + 2]).round();
    hist[v.clamp(0, 255).toInt()]++;
  }
  return hist;
}

void _applyLut(_Buf b, Uint8List lut) {
  for (var i = 0; i < b.rgb.length; i++) {
    b.rgb[i] = lut[b.rgb[i]];
  }
}

int _otsu(List<int> hist, int total) {
  var sum = 0.0;
  for (var i = 0; i < 256; i++) {
    sum += i * hist[i];
  }
  var sumB = 0.0, wB = 0, best = 0;
  var maxVar = -1.0;
  for (var t = 0; t < 256; t++) {
    wB += hist[t];
    if (wB == 0) continue;
    final wF = total - wB;
    if (wF == 0) break;
    sumB += t * hist[t];
    final mB = sumB / wB;
    final mF = (sum - sumB) / wF;
    final v = wB * wF * (mB - mF) * (mB - mF);
    if (v > maxVar) {
      maxVar = v;
      best = t;
    }
  }
  return best;
}

_Buf _step(_Buf b, OcrStep s) {
  switch (s.type) {
    case 'gray':
      for (var i = 0; i < b.rgb.length; i += 3) {
        final r = b.rgb[i], g = b.rgb[i + 1], bl = b.rgb[i + 2];
        final v = switch (s.s) {
          'red' => r,
          'green' => g,
          'blue' => bl,
          _ => (0.299 * r + 0.587 * g + 0.114 * bl).round().clamp(0, 255).toInt(),
        };
        b.rgb[i] = v;
        b.rgb[i + 1] = v;
        b.rgb[i + 2] = v;
      }
      return b;
    case 'stretch':
      final hist = _histogram(b);
      final total = b.w * b.h;
      final cut = total * (s.a <= 0 ? 2 : s.a) / 100.0;
      var lo = 0, acc = 0;
      while (lo < 255 && acc + hist[lo] < cut) {
        acc += hist[lo];
        lo++;
      }
      var hi = 255;
      acc = 0;
      while (hi > 0 && acc + hist[hi] < cut) {
        acc += hist[hi];
        hi--;
      }
      if (hi - lo < 20) return b;
      final scale = 255.0 / (hi - lo);
      final lut = Uint8List(256);
      for (var v = 0; v < 256; v++) {
        lut[v] = ((v - lo) * scale).round().clamp(0, 255).toInt();
      }
      _applyLut(b, lut);
      return b;
    case 'contrast':
      final lut = Uint8List(256);
      for (var v = 0; v < 256; v++) {
        lut[v] = ((v - 128) * s.a + 128).round().clamp(0, 255).toInt();
      }
      _applyLut(b, lut);
      return b;
    case 'brightness':
      final lut = Uint8List(256);
      for (var v = 0; v < 256; v++) {
        lut[v] = (v + s.a * 2.55).round().clamp(0, 255).toInt();
      }
      _applyLut(b, lut);
      return b;
    case 'gamma':
      final lut = Uint8List(256);
      final g = s.a <= 0 ? 1.0 : s.a;
      for (var v = 0; v < 256; v++) {
        lut[v] = (255.0 * pow(v / 255.0, 1.0 / g)).round().clamp(0, 255).toInt();
      }
      _applyLut(b, lut);
      return b;
    case 'invert':
      final lut = Uint8List(256);
      for (var v = 0; v < 256; v++) {
        lut[v] = 255 - v;
      }
      _applyLut(b, lut);
      return b;
    case 'threshold':
    case 'otsu':
      final t = s.type == 'otsu' ? _otsu(_histogram(b), b.w * b.h) : s.a.round();
      final lut = Uint8List(256);
      for (var v = 0; v < 256; v++) {
        lut[v] = v > t ? 255 : 0;
      }
      _applyLut(b, lut);
      return b;
    case 'blur':
      final im = img.gaussianBlur(b.toImage(), radius: max(1, s.a.round()));
      return _Buf.fromImage(im);
    case 'scale':
      final h = max(8, s.a.round());
      if (b.h == h) return b;
      final im = img.copyResize(b.toImage(), height: h, interpolation: img.Interpolation.cubic);
      return _Buf.fromImage(im);
    case 'pad':
      final px = s.a.round();
      if (px <= 0) return b;
      // a háttér színe: a szélső képpontok átlaga (auto), vagy fehér / fekete
      int bg;
      if (s.s == 'white') {
        bg = 255;
      } else if (s.s == 'black') {
        bg = 0;
      } else {
        var sum = 0, n = 0;
        void take(int x, int y) {
          final i = (y * b.w + x) * 3;
          sum += b.rgb[i];
          n++;
        }
        for (var x = 0; x < b.w; x++) {
          take(x, 0);
          take(x, b.h - 1);
        }
        for (var y = 0; y < b.h; y++) {
          take(0, y);
          take(b.w - 1, y);
        }
        bg = n == 0 ? 255 : (sum / n).round();
      }
      final nw = b.w + 2 * px, nh = b.h + 2 * px;
      final out = Uint8List(nw * nh * 3);
      out.fillRange(0, out.length, bg);
      for (var y = 0; y < b.h; y++) {
        final src = y * b.w * 3;
        final dst = ((y + px) * nw + px) * 3;
        out.setRange(dst, dst + b.w * 3, b.rgb, src);
      }
      return _Buf(nw, nh, out);
  }
  return b;
}

/// A lánc lefuttatása; a kimenet PNG (veszteségmentes, a küszöbölt képhez is jó).
/// Hibás képnél üres listát ad.
Uint8List runPipelineSync(PipeArgs a) {
  var im = img.decodeImage(a.bytes);
  if (im == null) return Uint8List(0);
  if (a.x0 > 0 || a.x1 < 1) {
    final x = (a.x0 * im.width).round().clamp(0, im.width - 2).toInt();
    final w = ((a.x1 - a.x0) * im.width).round().clamp(1, im.width - x).toInt();
    im = img.copyCrop(im, x: x, y: 0, width: w, height: im.height);
  }
  var b = _Buf.fromImage(im);
  for (final s in a.steps) {
    b = _step(b, s);
  }
  return Uint8List.fromList(img.encodePng(b.toImage()));
}

/// A fekete és a piros számjegyek közti határ keresése.
class SplitResult {
  /// A határ helye a szélesség arányában.
  final double frac;

  /// 'color' = a piros zóna kezdete alapján, 'prior' = a számjegyek számából becsült arány.
  final String source;

  /// A legjobb jelölt "piros-különbsége" (0..1), a megbízhatóság jele.
  final double strength;
  const SplitResult(this.frac, this.source, this.strength);
}

class SplitArgs {
  final Uint8List bytes;
  final int intDigits;
  final int decDigits;
  const SplitArgs(this.bytes, this.intDigits, this.decDigits);
}

/// Megkeresi, hol kezdődik a piros tizedes számjegyek zónája: oszloponként méri a piros
/// képpontok arányát, és azt a helyet választja, ahol a jobb oldal átlagosan a legpirosabb
/// a bal oldalhoz képest. Ha nincs érdemi piros zóna, a számjegyek számából becsült arányt adja.
SplitResult detectSplitSync(SplitArgs a) {
  final total = max(1, a.intDigits + a.decDigits);
  final prior = (a.intDigits / total).clamp(0.05, 0.95).toDouble();
  var im = img.decodeImage(a.bytes);
  if (im == null || a.decDigits <= 0) return SplitResult(prior, 'prior', 0);
  if (im.width > 600) im = img.copyResize(im, width: 600, interpolation: img.Interpolation.average);
  final w = im.width, h = im.height;
  final red = List<double>.filled(w, 0);
  for (var x = 0; x < w; x++) {
    var n = 0;
    for (var y = 0; y < h; y++) {
      final p = im.getPixel(x, y);
      final r = p.r.toInt(), g = p.g.toInt(), b = p.b.toInt();
      if (r > 90 && r - max(g, b) > 45) n++;
    }
    red[x] = n / h;
  }
  final pre = List<double>.filled(w + 1, 0);
  for (var x = 0; x < w; x++) {
    pre[x + 1] = pre[x] + red[x];
  }
  final lo = max(2, ((prior - 0.2) * w).round());
  final hi = min(w - 2, ((prior + 0.2) * w).round());
  var bestX = -1;
  var bestScore = 0.0;
  for (var x = lo; x <= hi; x++) {
    final left = pre[x] / x;
    final right = (pre[w] - pre[x]) / (w - x);
    final score = right - left;
    if (score > bestScore) {
      bestScore = score;
      bestX = x;
    }
  }
  if (bestX < 0 || bestScore < 0.06) return SplitResult(prior, 'prior', bestScore);
  return SplitResult(bestX / w, 'color', bestScore);
}

/// Előnézethez: a képet legfeljebb [maxWidth] képpont szélesre kicsinyíti (JPEG).
Uint8List downscaleSync(Uint8List bytes) {
  final im = img.decodeImage(bytes);
  if (im == null) return bytes;
  if (im.width <= 1400) return bytes;
  return Uint8List.fromList(
      img.encodeJpg(img.copyResize(im, width: 1400, interpolation: img.Interpolation.average), quality: 92));
}
