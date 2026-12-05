import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import 'models.dart';

class Db {
  Db._();
  static final Db instance = Db._();

  Database? _db;

  Future<Database> get db async => _db ??= await _open();

  Future<Database> _open() async {
    final dir = await getDatabasesPath();
    return openDatabase(
      p.join(dir, 'meter_reader.db'),
      version: 7,
      onCreate: (d, v) async {
        await d.execute('''
          CREATE TABLE meters(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            type TEXT NOT NULL,
            display TEXT NOT NULL DEFAULT 'drum',
            register TEXT,
            unit TEXT NOT NULL,
            barcode TEXT,
            int_digits INTEGER NOT NULL,
            dec_digits INTEGER NOT NULL,
            serial_number TEXT,
            location TEXT,
            provider TEXT,
            installed_at INTEGER,
            calibration_due INTEGER,
            notes TEXT,
            unit_price REAL,
            monthly_flat REAL,
            billing_date INTEGER,
            period_months INTEGER NOT NULL DEFAULT 12,
            billing_start_value REAL,
            p1_host TEXT,
            p1_path TEXT NOT NULL DEFAULT '/api/v1/data',
            p1_field TEXT NOT NULL DEFAULT 'total_power_import_kwh',
            p1_auto INTEGER NOT NULL DEFAULT 0,
            phases INTEGER NOT NULL DEFAULT 3,
            max_current_a REAL NOT NULL DEFAULT 16
          )''');
        await d.execute('''
          CREATE TABLE meter_refs(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            meter_id INTEGER NOT NULL,
            hash TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            path TEXT
          )''');
        await d.execute('''
          CREATE TABLE readings(
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            meter_id INTEGER,
            image_path TEXT NOT NULL,
            taken_at INTEGER NOT NULL,
            local_value REAL,
            local_raw TEXT,
            ai_value REAL,
            ai_raw TEXT,
            ai_status TEXT NOT NULL,
            ai_error TEXT,
            ai_attempts INTEGER NOT NULL DEFAULT 0,
            confirmed INTEGER NOT NULL DEFAULT 0,
            value REAL,
            barcode TEXT,
            match_method TEXT,
            match_score REAL,
            img_hash TEXT,
            note TEXT,
            crop_path TEXT,
            ocr_text TEXT
          )''');
        await d.execute('CREATE INDEX idx_readings_meter ON readings(meter_id, taken_at)');
      },
      onUpgrade: (d, oldV, newV) async {
        // v1 -> v2: óra adatlap mezők + látható referencia fotók
        if (oldV < 2) {
          for (final c in [
            'serial_number TEXT',
            'location TEXT',
            'provider TEXT',
            'installed_at INTEGER',
            'calibration_due INTEGER',
            'notes TEXT',
          ]) {
            await d.execute('ALTER TABLE meters ADD COLUMN $c');
          }
          await d.execute('ALTER TABLE meter_refs ADD COLUMN path TEXT');
        }
        // v2 -> v3: kivágott számsor és OCR szöveg a leolvasásokhoz
        if (oldV < 3) {
          await d.execute('ALTER TABLE readings ADD COLUMN crop_path TEXT');
          await d.execute('ALTER TABLE readings ADD COLUMN ocr_text TEXT');
        }
        // v3 -> v4: elszámolási időszak, egységár, havi átalány
        if (oldV < 4) {
          for (final c in [
            'unit_price REAL',
            'monthly_flat REAL',
            'billing_date INTEGER',
            'period_months INTEGER NOT NULL DEFAULT 12',
            'billing_start_value REAL',
          ]) {
            await d.execute('ALTER TABLE meters ADD COLUMN $c');
          }
        }
        // v4 -> v5: kijelző típusa (gördülő / LCD) és a leolvasandó regiszter
        if (oldV < 5) {
          await d.execute("ALTER TABLE meters ADD COLUMN display TEXT NOT NULL DEFAULT 'drum'");
          await d.execute('ALTER TABLE meters ADD COLUMN register TEXT');
        }
        // v5 -> v6: P1 mérő (helyi hálózati leolvasás)
        if (oldV < 6) {
          await d.execute('ALTER TABLE meters ADD COLUMN p1_host TEXT');
          await d.execute("ALTER TABLE meters ADD COLUMN p1_path TEXT NOT NULL DEFAULT '/api/v1/data'");
          await d.execute("ALTER TABLE meters ADD COLUMN p1_field TEXT NOT NULL DEFAULT 'total_power_import_kwh'");
          await d.execute('ALTER TABLE meters ADD COLUMN p1_auto INTEGER NOT NULL DEFAULT 0');
        }
        // v6 -> v7: fázisok száma és névleges áram
        if (oldV < 7) {
          await d.execute('ALTER TABLE meters ADD COLUMN phases INTEGER NOT NULL DEFAULT 3');
          await d.execute('ALTER TABLE meters ADD COLUMN max_current_a REAL NOT NULL DEFAULT 16');
        }
      },
    );
  }

  // ---- Órák ----
  Future<List<Meter>> meters() async {
    final d = await db;
    final rows = await d.query('meters', orderBy: 'name COLLATE NOCASE');
    return rows.map(Meter.fromMap).toList();
  }

  Future<int> insertMeter(Meter m) async {
    final d = await db;
    final map = m.toMap()..remove('id');
    return d.insert('meters', map);
  }

  Future<void> updateMeter(Meter m) async {
    final d = await db;
    await d.update('meters', m.toMap(), where: 'id = ?', whereArgs: [m.id]);
  }

  Future<void> deleteMeter(int id) async {
    final d = await db;
    await d.delete('readings', where: 'meter_id = ?', whereArgs: [id]);
    await d.delete('meter_refs', where: 'meter_id = ?', whereArgs: [id]);
    await d.delete('meters', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Referenciák (képi azonosításhoz) ----
  Future<List<MeterRef>> refs() async {
    final d = await db;
    final rows = await d.query('meter_refs', orderBy: 'id ASC');
    return rows
        .map((r) => MeterRef(
              id: r['id'] as int,
              meterId: r['meter_id'] as int,
              hash: r['hash'] as String,
              path: r['path'] as String?,
            ))
        .toList();
  }

  /// `path` megadásával felhasználói referencia fotó, nélküle automatikusan tanult.
  /// Az automatikusan tanultakból csak a legutóbbi `keep` marad meg; a
  /// felhasználói referenciákat soha nem törli magától.
  Future<void> addRef(int meterId, String hash, {String? path, int keep = 12}) async {
    final d = await db;
    await d.insert('meter_refs', {
      'meter_id': meterId,
      'hash': hash,
      'created_at': DateTime.now().millisecondsSinceEpoch,
      'path': path,
    });
    await d.execute('''
      DELETE FROM meter_refs WHERE meter_id = ? AND path IS NULL AND id NOT IN (
        SELECT id FROM meter_refs WHERE meter_id = ? AND path IS NULL ORDER BY id DESC LIMIT ?
      )''', [meterId, meterId, keep]);
  }

  Future<void> deleteRef(int id) async {
    final d = await db;
    await d.delete('meter_refs', where: 'id = ?', whereArgs: [id]);
  }

  // ---- Leolvasások ----
  Future<List<Reading>> readings() async {
    final d = await db;
    final rows = await d.query('readings', orderBy: 'taken_at DESC');
    return rows.map(Reading.fromMap).toList();
  }

  Future<int> insertReading(Reading r) async {
    final d = await db;
    final map = r.toMap()..remove('id');
    return d.insert('readings', map);
  }

  Future<void> updateReading(Reading r) async {
    final d = await db;
    await d.update('readings', r.toMap(), where: 'id = ?', whereArgs: [r.id]);
  }

  Future<void> deleteReading(int id) async {
    final d = await db;
    await d.delete('readings', where: 'id = ?', whereArgs: [id]);
  }
}
