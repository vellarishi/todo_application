
import 'package:flutter/foundation.dart';

import '../database/database_helper.dart';

enum TaskStatus {
  loading,
  success,
  error,
}

class TaskProvider extends ChangeNotifier {
  final DatabaseHelper _db = DatabaseHelper.instance;

  List<Map<String, dynamic>> _tasks = [];

  TaskStatus _status = TaskStatus.loading;

  String? _errorMessage;

  List<Map<String, dynamic>> get tasks => _tasks;

  TaskStatus get status => _status;

  String? get errorMessage => _errorMessage;

  Future<void> loadTasks(String userId) async {
    _status = TaskStatus.loading;
    _errorMessage = null;
    notifyListeners();

    try {
      final data = await _db.getTasks(userId);

      _tasks = data.map((task) {
        return {
          ...task,
          'is_completed':
              task['is_completed'] == 1 ||
              task['is_completed'] == true,
        };
      }).toList();

      _status = TaskStatus.success;
    } catch (error) {
      _status = TaskStatus.error;
      _errorMessage = error.toString();
    }

    notifyListeners();
  }
}
