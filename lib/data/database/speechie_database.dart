import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart' as sqflite;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Manages the local on-device SQLite (+ FTS5/FTS4/fallback) database across
/// Android, Windows, macOS, and Linux.
class SpeechieDatabase {
  SpeechieDatabase._(this.db);

  final Database db;

  static bool _ffiInitialized = false;

  static DatabaseFactory _resolveFactory() {
    if (Platform.isLinux || Platform.isWindows || Platform.isMacOS) {
      if (!_ffiInitialized) {
        sqfliteFfiInit();
        _ffiInitialized = true;
      }
      return databaseFactoryFfi;
    }
    // On Android & iOS, use the native sqflite plugin factory directly instead
    // of relying on sqflite_common_ffi's uninitialized global databaseFactory.
    return sqflite.databaseFactorySqflitePlugin;
  }

  static Future<SpeechieDatabase> open({String? overridePath}) async {
    final factory = _resolveFactory();

    final String dbPath;
    if (overridePath != null) {
      dbPath = overridePath;
    } else if (Platform.isAndroid || Platform.isIOS) {
      final dbDir = await factory.getDatabasesPath();
      await Directory(dbDir).create(recursive: true);
      dbPath = p.join(dbDir, 'speechie.db');
    } else {
      final dir = await getApplicationSupportDirectory();
      await dir.create(recursive: true);
      dbPath = p.join(dir.path, 'speechie.db');
    }

    final db = await factory.openDatabase(
      dbPath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
      ),
    );
    return SpeechieDatabase._(db);
  }

  static Future<SpeechieDatabase> openInMemory() async {
    sqfliteFfiInit();
    final db = await databaseFactoryFfiNoIsolate.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 1,
        onConfigure: (database) async {
          await database.execute('PRAGMA foreign_keys = ON');
        },
        onCreate: _onCreate,
      ),
    );
    return SpeechieDatabase._(db);
  }

  static Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE folders (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE recordings (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
        audio_path TEXT,
        audio_deleted INTEGER NOT NULL DEFAULT 0,
        duration_ms INTEGER NOT NULL DEFAULT 0,
        language_code TEXT NOT NULL DEFAULT 'nl',
        source_type TEXT NOT NULL DEFAULT 'microphone',
        status TEXT NOT NULL DEFAULT 'ready',
        diarization_enabled INTEGER NOT NULL DEFAULT 1,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE tags (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL UNIQUE
      )
    ''');

    await db.execute('''
      CREATE TABLE recording_tags (
        recording_id TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
        tag_id TEXT NOT NULL REFERENCES tags(id) ON DELETE CASCADE,
        PRIMARY KEY (recording_id, tag_id)
      )
    ''');

    await db.execute('''
      CREATE TABLE speakers (
        id TEXT PRIMARY KEY,
        recording_id TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
        speaker_index INTEGER NOT NULL,
        default_label TEXT NOT NULL,
        custom_name TEXT,
        color_index INTEGER NOT NULL DEFAULT 0
      )
    ''');

    await db.execute('''
      CREATE TABLE transcript_segments (
        id TEXT PRIMARY KEY,
        recording_id TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
        speaker_id TEXT REFERENCES speakers(id) ON DELETE SET NULL,
        start_ms INTEGER NOT NULL,
        end_ms INTEGER NOT NULL,
        text TEXT NOT NULL,
        is_edited INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE summaries (
        id TEXT PRIMARY KEY,
        recording_id TEXT NOT NULL REFERENCES recordings(id) ON DELETE CASCADE,
        style_key TEXT NOT NULL,
        style_title TEXT NOT NULL,
        custom_prompt TEXT,
        target_language TEXT NOT NULL DEFAULT 'auto',
        content_markdown TEXT NOT NULL,
        model_name TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE action_items (
        id TEXT PRIMARY KEY,
        summary_id TEXT NOT NULL REFERENCES summaries(id) ON DELETE CASCADE,
        text TEXT NOT NULL,
        assignee TEXT,
        deadline TEXT,
        is_completed INTEGER NOT NULL DEFAULT 0,
        sort_order INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE custom_styles (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        prompt TEXT NOT NULL,
        created_at INTEGER NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE installed_models (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        kind TEXT NOT NULL,
        local_path TEXT NOT NULL,
        size_bytes INTEGER NOT NULL,
        sha256 TEXT,
        installed_at INTEGER NOT NULL
      )
    ''');

    // Full-text search index over transcript segments and summaries.
    // Android's system SQLite often omits FTS5, so fall back cleanly to FTS4
    // or a standard indexed table without ever failing database creation.
    await _createSearchIndexTable(db);

    await db.execute(
      'CREATE INDEX idx_segments_recording ON transcript_segments(recording_id, sort_order)',
    );
    await db.execute(
      'CREATE INDEX idx_summaries_recording ON summaries(recording_id, created_at DESC)',
    );
    await db.execute(
      'CREATE INDEX idx_speakers_recording ON speakers(recording_id, speaker_index)',
    );
  }

  static Future<void> _createSearchIndexTable(Database db) async {
    try {
      await db.execute('''
        CREATE VIRTUAL TABLE search_index USING fts5(
          recording_id UNINDEXED,
          source_kind UNINDEXED,
          content
        )
      ''');
      return;
    } catch (_) {
      // FTS5 module not compiled in (common on Android system SQLite).
    }

    try {
      await db.execute('''
        CREATE VIRTUAL TABLE search_index USING fts4(
          recording_id,
          source_kind,
          content,
          notindexed=recording_id,
          notindexed=source_kind
        )
      ''');
      return;
    } catch (_) {
      // FTS4 unavailable; fall back to a regular table queried via LIKE.
    }

    await db.execute('''
      CREATE TABLE search_index (
        recording_id TEXT NOT NULL,
        source_kind TEXT NOT NULL,
        content TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX idx_search_recording ON search_index(recording_id)',
    );
  }

  Future<void> close() => db.close();
}
