import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';

import 'models.dart';

/// Chat history, stored locally in sqflite.
///
/// Only real user/assistant messages are stored. System notes (errors,
/// connection status) are shown in the chat but never persisted.
class Storage {
  static Database? _db;

  static const String _table = 'message';

  static Future<void> init() async {
    if (_db != null) return;
    final databasesPath = await getDatabasesPath();
    final path = join(databasesPath, 'xiaozhi.db');
    _db = await openDatabase(
      path,
      version: 1,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE $_table(
            id TEXT PRIMARY KEY,
            data TEXT,
            send_by_me INTEGER,
            created_at INTEGER
          )
        ''');
      },
    );
  }

  static Future<void> saveMessage(ChatMessage message) async {
    if (message.isSystem) return;
    final db = _db;
    if (db == null) return;
    await db.insert(
      _table,
      message.toJson(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  static Future<List<ChatMessage>> getMessages({int limit = 50}) async {
    final db = _db;
    if (db == null) return [];
    final rows = await db.query(
      _table,
      orderBy: 'created_at DESC',
      limit: limit,
    );
    return rows.map(ChatMessage.fromJson).toList().reversed.toList();
  }

  static Future<void> clearMessages() async {
    final db = _db;
    if (db == null) return;
    await db.delete(_table);
  }
}
