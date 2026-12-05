/// Terhelési szint a szemaforhoz.
enum Level { unknown, ok, warn, over }

/// A hálózati névleges feszültség (V).
const double kNominalVoltage = 230;

/// Áram: zöld a névleges 90%-a alatt, sárga 90-100% között, piros fölötte (a biztosíték
/// rövid ideig tűrheti, de a jelző ilyenkor már pirosan világít).
Level currentLevel(double? amps, double maxA) {
  if (amps == null || maxA <= 0) return Level.unknown;
  final a = amps.abs();
  if (a > maxA) return Level.over;
  if (a >= maxA * 0.9) return Level.warn;
  return Level.ok;
}

/// Teljesítmény: ugyanazok a küszöbök a névleges áramból és a névleges feszültségből
/// számolt maximumhoz képest ([phases] fázisra összesítve, egy fázisnál 1).
Level powerLevel(double? watts, double maxA, {int phases = 1}) {
  if (watts == null || maxA <= 0) return Level.unknown;
  final maxW = maxA * kNominalVoltage * phases;
  final w = watts.abs();
  if (w > maxW) return Level.over;
  if (w >= maxW * 0.9) return Level.warn;
  return Level.ok;
}

/// Feszültség: zöld a névleges +-5%-án belül (218-242 V), sárga +-10%-án belül
/// (207-253 V, a szabvány szerinti sáv), piros azon kívül.
Level voltageLevel(double? volts) {
  if (volts == null) return Level.unknown;
  final dev = (volts - kNominalVoltage).abs() / kNominalVoltage;
  if (dev <= 0.05) return Level.ok;
  if (dev <= 0.10) return Level.warn;
  return Level.over;
}
