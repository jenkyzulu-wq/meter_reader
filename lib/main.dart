import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:provider/provider.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:sqflite/sqflite.dart';

import 'app_state.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Desktop (Windows/Linux/macOS) FFI inicializálás sqflite-hez
  if (defaultTargetPlatform != TargetPlatform.android &&
      defaultTargetPlatform != TargetPlatform.iOS) {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  }
  final state = AppState();
  await state.init();
  runApp(ChangeNotifierProvider.value(value: state, child: const MeterApp()));
}

class MeterApp extends StatelessWidget {
  const MeterApp({super.key});

  @override
  Widget build(BuildContext context) {
    // Csak a megjelenés beállításainak változására építjük újra a MaterialApp-ot.
    context.select<AppState, String>((a) {
      final s = a.settings;
      return '${s.themeMode}|${s.paletteIndex}|${s.amoled}';
    });
    final s = context.read<AppState>().settings;

    return MaterialApp(
      title: 'Óraleolvasó',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(s, Brightness.light),
      darkTheme: buildTheme(s, Brightness.dark),
      themeMode: switch (s.themeMode) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      },
      home: const HomeScreen(),
    );
  }
}
