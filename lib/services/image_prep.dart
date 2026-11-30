import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// A kép egy téglalapja a kép méretéhez viszonyított törtekkel (0..1).
class CropFraction {
  final double x;
  final double y;
  final double w;
  final double h;
  const CropFraction(this.x, this.y, this.w, this.h);
}

class PrepareArgs {
  final Uint8List bytes;
  final CropFraction? crop;
  final int maxSide;
  const PrepareArgs(this.bytes, this.crop, this.maxSide);
}

class PreparedImages {
  final Uint8List full;
  final Uint8List? crop;
  const PreparedImages(this.full, this.crop);
}

/// Top-level függvény, hogy `compute` isolate-ban futhasson: kiegyenesíti az
/// EXIF-elforgatást, szükség esetén kicsinyíti a képet, és kivágja a keretet.
PreparedImages? prepareImagesSync(PrepareArgs a) {
  final decoded = img.decodeImage(a.bytes);
  if (decoded == null) return null;
  var im = img.bakeOrientation(decoded);
  final longest = max(im.width, im.height);
  if (longest > a.maxSide) {
    im = im.width >= im.height
        ? img.copyResize(im, width: a.maxSide)
        : img.copyResize(im, height: a.maxSide);
  }
  final full = Uint8List.fromList(img.encodeJpg(im, quality: 90));

  Uint8List? cropBytes;
  final c = a.crop;
  if (c != null) {
    final x = (c.x * im.width).round().clamp(0, im.width - 1).toInt();
    final y = (c.y * im.height).round().clamp(0, im.height - 1).toInt();
    final w = (c.w * im.width).round().clamp(1, im.width - x).toInt();
    final h = (c.h * im.height).round().clamp(1, im.height - y).toInt();
    final cropped = img.copyCrop(im, x: x, y: y, width: w, height: h);
    cropBytes = Uint8List.fromList(img.encodeJpg(cropped, quality: 92));
  }
  return PreparedImages(full, cropBytes);
}

class ImagePrep {
  static Future<PreparedImages?> prepare(String path, {CropFraction? crop}) async {
    final bytes = await File(path).readAsBytes();
    return compute(prepareImagesSync, PrepareArgs(bytes, crop, 2048));
  }
}
