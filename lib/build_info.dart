/// A fordítás időpontja. A build scriptek adják át: --dart-define=BUILD_TIME=éééé.hh.nn_óó:pp
const String _buildRaw = String.fromEnvironment('BUILD_TIME');

/// A forráskód (ez a csomag) összeállításának időpontja, a csomagoláskor kerül ide.
const String kSourceStamp = '2026.12.06 07:55';

/// Az alkalmazás verziója (a pubspec.yaml version mezőjével egyezik).
const String kAppVersion = '0.1.0';

/// A fordítás dátuma és ideje szövegként.
String get buildTimeText =>
    _buildRaw.isEmpty ? 'ismeretlen (nem a build scripttel készült)' : _buildRaw.replaceAll('_', ' ');
