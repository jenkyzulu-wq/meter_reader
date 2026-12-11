import 'package:flutter/material.dart';

import 'control_style.dart';
import 'settings.dart';

/// Választható színvilágok (a Material 3 színsémát ebből a színből generáljuk).
const List<({String name, Color color})> kPalettes = [
  (name: 'Türkiz', color: Color(0xFF00897B)),
  (name: 'Kék', color: Color(0xFF1E88E5)),
  (name: 'Indigó', color: Color(0xFF5C6BC0)),
  (name: 'Lila', color: Color(0xFF8E24AA)),
  (name: 'Rózsa', color: Color(0xFFD81B60)),
  (name: 'Narancs', color: Color(0xFFF4511E)),
  (name: 'Borostyán', color: Color(0xFFFFA000)),
  (name: 'Zöld', color: Color(0xFF43A047)),
];

ThemeData buildTheme(Settings s, Brightness brightness) {
  final index = s.paletteIndex.clamp(0, kPalettes.length - 1).toInt();
  var scheme = ColorScheme.fromSeed(seedColor: kPalettes[index].color, brightness: brightness);
  if (brightness == Brightness.dark && s.amoled) {
    scheme = scheme.copyWith(
      surface: Colors.black,
      surfaceContainerLowest: Colors.black,
      surfaceContainerLow: const Color(0xFF0C0C0C),
      surfaceContainer: const Color(0xFF131313),
      surfaceContainerHigh: const Color(0xFF191919),
      surfaceContainerHighest: const Color(0xFF212121),
    );
  }

  final cs = ControlStyle.parse(s.controlStyle);
  final steam = cs == ControlStyle.steampunk;
  if (steam) {
    final dark = brightness == Brightness.dark;
    scheme = scheme.copyWith(
      primary: dark ? const Color(0xFFD9A441) : kCopper,
      onPrimary: dark ? kLeather : Colors.white,
      primaryContainer: dark ? const Color(0xFF5A3E14) : const Color(0xFFE6C98A),
      onPrimaryContainer: dark ? kParchment : kLeather,
      secondary: kBrass,
      surface: dark ? const Color(0xFF241A11) : const Color(0xFFF4E9CC),
      onSurface: dark ? kParchment : kLeather,
      surfaceContainerLow: dark ? kLeather : kParchment,
      surfaceContainer: dark ? const Color(0xFF4A3320) : const Color(0xFFE8D6A8),
      surfaceContainerHigh: dark ? const Color(0xFF55391F) : const Color(0xFFE0CC9A),
      surfaceContainerHighest: dark ? const Color(0xFF63442A) : const Color(0xFFD8C18C),
      outline: kBrass,
      outlineVariant: dark ? const Color(0xFF7A5A28) : const Color(0xFFB59A5E),
    );
  }
  final fieldRadius = BorderRadius.circular(cs.fieldRadius);
  final btnShape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(cs.buttonRadius));
  final fancy = cs == ControlStyle.raised || cs == ControlStyle.glossy || steam;
  final outlinedFields = cs == ControlStyle.simple || cs == ControlStyle.retro || steam;
  final fieldBorderColor = cs == ControlStyle.retro ? scheme.onSurface : scheme.outline;
  OutlineInputBorder fb(Color c, double w) => OutlineInputBorder(
      borderRadius: fieldRadius, borderSide: BorderSide(color: c, width: w));
  // Gomb háttere a stílus szerint (színátmenet / fény / árnyék).
  Widget Function(BuildContext, Set<WidgetState>, Widget?)? filledBg;
  if (cs == ControlStyle.raised || cs == ControlStyle.glossy || cs == ControlStyle.inset || steam) {
    filledBg = (context, states, child) {
      if (states.contains(WidgetState.disabled)) return child ?? const SizedBox.shrink();
      final p = scheme.primary;
      final pressed = states.contains(WidgetState.pressed);
      final List<Color> colors;
      List<double>? stops;
      switch (cs) {
        case ControlStyle.glossy:
          colors = [
            Color.lerp(p, Colors.white, 0.55)!,
            Color.lerp(p, Colors.white, 0.12)!,
            p,
            Color.lerp(p, Colors.black, 0.15)!,
          ];
          stops = const [0.0, 0.48, 0.5, 1.0];
        case ControlStyle.steampunk:
          colors = pressed
              ? [const Color(0xFF8A5A1E), const Color(0xFFD9A441)]
              : [const Color(0xFFE9C26A), kBrass, const Color(0xFF8A5A1E)];
        case ControlStyle.inset:
          colors = [Color.lerp(p, Colors.black, 0.3)!, p];
          stops = const [0.0, 0.5];
        default:
          colors = pressed
              ? [Color.lerp(p, Colors.black, 0.15)!, Color.lerp(p, Colors.white, 0.1)!]
              : [Color.lerp(p, Colors.white, 0.25)!, Color.lerp(p, Colors.black, 0.18)!];
      }
      return DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(cs.buttonRadius),
          gradient: LinearGradient(
              begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: colors, stops: stops),
          border: steam ? Border.all(color: kLeather, width: 2) : null,
          boxShadow: (cs == ControlStyle.raised || steam) && !pressed
              ? const [BoxShadow(color: Color(0x55000000), blurRadius: 6, offset: Offset(2, 4))]
              : null,
        ),
        child: child,
      );
    };
  }
  return ThemeData(
    useMaterial3: true,
    extensions: [ControlStyleExt(cs)],
    colorScheme: scheme,
    fontFamily: steam ? 'serif' : null,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(
      centerTitle: false,
      backgroundColor: scheme.surface,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      titleTextStyle: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
        color: scheme.onSurface,
      ),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      margin: const EdgeInsets.symmetric(vertical: 5),
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(cs.cardRadius),
        side: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.5)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
      border: outlinedFields ? fb(fieldBorderColor, 1.2) : OutlineInputBorder(borderRadius: fieldRadius, borderSide: BorderSide.none),
      enabledBorder: outlinedFields
          ? fb(fieldBorderColor, cs == ControlStyle.retro ? 2 : 1.2)
          : cs == ControlStyle.inset
              ? fb(scheme.outline.withValues(alpha: 0.6), 1.5)
              : OutlineInputBorder(borderRadius: fieldRadius, borderSide: BorderSide.none),
      focusedBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: scheme.primary, width: 2),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: scheme.error, width: 1.5),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(64, 52),
        shape: btnShape,
        elevation: fancy ? 0 : null,
        foregroundColor: steam ? kLeather : null,
        backgroundBuilder: filledBg,
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(64, 48),
        shape: btnShape,
        side: cs == ControlStyle.retro
            ? BorderSide(color: scheme.onSurface, width: 2.5)
            : steam
                ? const BorderSide(color: kBrass, width: 2.5)
                : null,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cs.cardRadius)),
    ),
    chipTheme: ChipThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cs.buttonRadius.clamp(2, 12).toDouble())),
      side: BorderSide(color: scheme.outlineVariant),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    ),
    dialogTheme: DialogThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cs.cardRadius + 6)),
    ),
    listTileTheme: ListTileThemeData(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(cs.fieldRadius)),
    ),
  );
}

/// Kör alakú színminta-választó: a kiválasztottat pipa is jelzi (nem csak a szín).
class PaletteSwatch extends StatelessWidget {
  final Color color;
  final String name;
  final bool selected;
  final VoidCallback onTap;

  const PaletteSwatch({
    super.key,
    required this.color,
    required this.name,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final onSurface = Theme.of(context).colorScheme.onSurface;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: Tooltip(
        message: name,
        child: InkResponse(
          onTap: onTap,
          radius: 30,
          child: AnimatedContainer(
            duration: MediaQuery.of(context).disableAnimations
                ? Duration.zero
                : const Duration(milliseconds: 180),
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: selected ? Border.all(color: onSurface, width: 3) : null,
            ),
            child: selected ? const Icon(Icons.check, color: Colors.white) : null,
          ),
        ),
      ),
    );
  }
}
