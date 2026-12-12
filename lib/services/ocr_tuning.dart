/// A felismerés előtti képjavítás beállításai (lásd Beállítások > Kép- és OCR-hangolás).
///
/// Az alapértékekkel a korábbi viselkedés marad: automatikus kontrasztnyújtás, és
/// az eredeti mellett négy képváltozat (szürke, zöld, fordított zöld, piros) szavaztatása.
class OcrTuning {
  /// 'multi' = mind a négy változat; 'lum' | 'green' | 'greenInv' | 'red' = csak az adott csatorna.
  final String channel;

  /// -100..100, a kontrasztnyújtás után hozzáadva.
  final int brightness;

  /// 0.5..3.0, a középszürke (128) körül.
  final double contrast;

  /// 0.5..2.5 (1 = változatlan); 1 felett világosabb középtónusok.
  final double gamma;

  /// 0 = ki, 1..254 = fekete-fehér küszöb.
  final int threshold;

  /// 2-98%-os automatikus kontrasztnyújtás.
  final bool autoStretch;

  /// Fordított kép (sötét alapon világos számjegyek).
  final bool invert;

  /// Felismerő motor: 'mlkit' | 'tesseract' | 'both' (mindkettő szavaz).
  final String engine;

  /// Tesseract nyelvi adat: 'eng' | 'ssd' | 'letsgodigital'.
  final String tessLang;

  /// Az eredeti (javítatlan) kivágás is részt vesz a szavazásban.
  final bool useOriginal;

  const OcrTuning({
    this.channel = 'multi',
    this.brightness = 0,
    this.contrast = 1.0,
    this.gamma = 1.0,
    this.threshold = 0,
    this.autoStretch = true,
    this.invert = false,
    this.engine = 'mlkit',
    this.tessLang = 'eng',
    this.useOriginal = true,
  });

  static const channels = ['multi', 'lum', 'green', 'greenInv', 'red'];

  static String channelLabel(String c) => switch (c) {
        'lum' => 'Szürke',
        'green' => 'Zöld csatorna',
        'greenInv' => 'Zöld, fordított',
        'red' => 'Piros csatorna',
        _ => 'Mind (szavazás)',
      };

  bool get isDefault =>
      channel == 'multi' &&
      brightness == 0 &&
      contrast == 1.0 &&
      gamma == 1.0 &&
      threshold == 0 &&
      autoStretch &&
      !invert &&
      engine == 'mlkit' &&
      tessLang == 'eng' &&
      useOriginal;

  OcrTuning copyWith({
    String? channel,
    int? brightness,
    double? contrast,
    double? gamma,
    int? threshold,
    bool? autoStretch,
    bool? invert,
    String? engine,
    String? tessLang,
    bool? useOriginal,
  }) =>
      OcrTuning(
        channel: channel ?? this.channel,
        brightness: brightness ?? this.brightness,
        contrast: contrast ?? this.contrast,
        gamma: gamma ?? this.gamma,
        threshold: threshold ?? this.threshold,
        autoStretch: autoStretch ?? this.autoStretch,
        invert: invert ?? this.invert,
        engine: engine ?? this.engine,
        tessLang: tessLang ?? this.tessLang,
        useOriginal: useOriginal ?? this.useOriginal,
      );

  Map<String, dynamic> toJson() => {
        'channel': channel,
        'brightness': brightness,
        'contrast': contrast,
        'gamma': gamma,
        'threshold': threshold,
        'autoStretch': autoStretch,
        'invert': invert,
        'engine': engine,
        'tessLang': tessLang,
        'useOriginal': useOriginal,
      };

  factory OcrTuning.fromJson(Object? j) {
    if (j is! Map) return const OcrTuning();
    final ch = j['channel'] as String?;
    return OcrTuning(
      channel: channels.contains(ch) ? ch! : 'multi',
      brightness: ((j['brightness'] as num?)?.toInt() ?? 0).clamp(-100, 100).toInt(),
      contrast: ((j['contrast'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 3.0).toDouble(),
      gamma: ((j['gamma'] as num?)?.toDouble() ?? 1.0).clamp(0.5, 2.5).toDouble(),
      threshold: ((j['threshold'] as num?)?.toInt() ?? 0).clamp(0, 254).toInt(),
      autoStretch: (j['autoStretch'] as bool?) ?? true,
      invert: (j['invert'] as bool?) ?? false,
      engine: const ['mlkit', 'tesseract', 'both'].contains(j['engine']) ? j['engine'] as String : 'mlkit',
      tessLang: const ['eng', 'ssd', 'letsgodigital'].contains(j['tessLang']) ? j['tessLang'] as String : 'eng',
      useOriginal: (j['useOriginal'] as bool?) ?? true,
    );
  }
}
