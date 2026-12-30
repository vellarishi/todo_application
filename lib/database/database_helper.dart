
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart';

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._init();

  static Database? _database;

  DatabaseHelper._init();

  Future<Database> get database async {
    if (_database != null) return _database!;

    _database = await _initDB('todo_offline.db');
    return _database!;
  }

  Future<Database> _initDB(String fileName) async {
    final dbPath = await getDatabasesPath();
    final path = join(dbPath, fileName);

    return openDatabase(
      path,
      version: 2,
      onCreate: _createDB,
      onUpgrade: _onUpgrade,
    );
  }

  Future<void> _createDB(Database db, int version) async {
    await db.execute('''
      CREATE TABLE tasks (
        id TEXT PRIMARY KEY,
        user_id TEXT NOT NULL,
        title TEXT NOT NULL,
        description TEXT,
        is_completed INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL,
        reminder_at TEXT,
        sync_status TEXT NOT NULL DEFAULT 'PENDING_CREATE',
        sync_action TEXT
      )
    ''');

    await db.execute('''
      CREATE INDEX idx_tasks_user_id
      ON tasks(user_id)
    ''');

    await db.execute('''
      CREATE INDEX idx_tasks_sync_status
      ON tasks(sync_status)
    ''');
  }

  Future<void> _onUpgrade(
    Database db,
    int oldVersion,
    int newVersion,
  ) async {
    if (oldVersion < 2) {
      await db.execute(
        "ALTER TABLE tasks ADD COLUMN sync_action TEXT",
      );

      await db.execute('''
        UPDATE tasks
        SET sync_action = CASE
          WHEN sync_status = 'PENDING_CREATE' THEN 'CREATE'
          WHEN sync_status = 'PENDING_UPDATE' THEN 'UPDATE'
          WHEN sync_status = 'PENDING_DELETE' THEN 'DELETE'
          ELSE NULL
        END
      ''');
    }
  }

  // INSERT TASK
  Future<void> insertTask(Map<String, dynamic> task) async {
    final db = await database;

    await db.insert(
      'tasks',
      {
        ...task,
        'sync_status': 'PENDING_CREATE',
        'sync_action': 'CREATE',
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // READ TASKS
  Future<List<Map<String, dynamic>>> getTasks(String userId) async {
    final db = await database;

    return db.query(
      'tasks',
      where: 'user_id = ? AND sync_status != ?',
      whereArgs: [userId, 'PENDING_DELETE'],
      orderBy: 'created_at DESC',
    );
  }

  // GET TASK BY ID
  Future<Map<String, dynamic>?> getTaskById(String taskId) async {
    final db = await database;

    final result = await db.query(
      'tasks',
      where: 'id = ?',
      whereArgs: [taskId],
      limit: 1,
    );

    return result.isEmpty ? null : result.first;
  }

  // UPDATE TASK
  Future<void> updateTask(
    String taskId,
    Map<String, dynamic> taskData,
  ) async {
    final db = await database;

    await db.transaction((txn) async {
      final result = await txn.query(
        'tasks',
        columns: ['sync_status', 'sync_action'],
        where: 'id = ?',
        whereArgs: [taskId],
        limit: 1,
      );

      if (result.isEmpty) return;

      final current = result.first;
      final action = current['sync_action'] == 'CREATE'
          ? 'CREATE'
          : 'UPDATE';

      await txn.update(
        'tasks',
        {
          ...taskData,
          'sync_status': action == 'CREATE'
              ? 'PENDING_CREATE'
              : 'PENDING_UPDATE',
          'sync_action': action,
        },
        where: 'id = ?',
        whereArgs: [taskId],
      );
    });
  }

  // COMPLETE / UNCOMPLETE TASK
  Future<void> updateTaskCompletion(
    String taskId,
    bool isCompleted,
  ) async {
    await updateTask(taskId, {
      'is_completed': isCompleted ? 1 : 0,
      'updated_at': DateTime.now().toUtc().toIso8601String(),
    });
  }

  // DELETE TASK
  Future<void> deleteTask(String taskId) async {
    final db = await database;

    await db.transaction((txn) async {
      final result = await txn.query(
        'tasks',
        columns: ['sync_action'],
        where: 'id = ?',
        whereArgs: [taskId],
        limit: 1,
      );

      if (result.isEmpty) return;

      if (result.first['sync_action'] == 'CREATE') {
        await txn.delete(
          'tasks',
          where: 'id = ?',
          whereArgs: [taskId],
        );
      } else {
        await txn.update(
          'tasks',
          {
            'sync_status': 'PENDING_DELETE',
            'sync_action': 'DELETE',
            'updated_at': DateTime.now().toUtc().toIso8601String(),
          },
          where: 'id = ?',
          whereArgs: [taskId],
        );
      }
    });
  }

  // GET PENDING SYNCHRONIZATION TASKS
  Future<List<Map<String, dynamic>>> getPendingTasks(
    String userId,
  ) async {
    final db = await database;

    return db.query(
      'tasks',
      where: 'user_id = ? AND sync_status != ?',
      whereArgs: [userId, 'SYNCED'],
      orderBy: 'created_at ASC',
    );
  }

  // UPDATE SYNCHRONIZATION STATUS
  Future<void> updateSyncStatus(
    String taskId,
    String status,
  ) async {
    final db = await database;

    final values = <String, dynamic>{
      'sync_status': status,
    };

    if (status == 'SYNCED') {
      values['sync_action'] = null;
    }

    await db.update(
      'tasks',
      values,
      where: 'id = ?',
      whereArgs: [taskId],
    );
  }

  // DELETE LOCAL RECORD AFTER SUCCESSFUL SYNC
  Future<void> deleteLocalTask(String taskId) async {
    final db = await database;

    await db.delete(
      'tasks',
      where: 'id = ?',
      whereArgs: [taskId],
    );
  }

  // INSERT OR REPLACE A TASK RECEIVED FROM SUPABASE
  Future<void> upsertSyncedTask(Map<String, dynamic> task) async {
    final db = await database;

    await db.insert(
      'tasks',
      {
        ...task,
        'is_completed': task['is_completed'] == true ? 1 : 0,
        'sync_status': 'SYNCED',
        'sync_action': null,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // CLOSE DATABASE
  Future<void> close() async {
    if (_database == null) return;

    await _database!.close();
    _database = null;
  }
}
