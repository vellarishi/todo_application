import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../database/database_helper.dart';
import '../providers/task_provider.dart';
import '../service/connectivity_service.dart';
import '../service/notification_service.dart';
import '../providers/riverpod_demo_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final supabase = Supabase.instance.client;
  final db = DatabaseHelper.instance;
  final uuid = const Uuid();
  final connectivityService = ConnectivityService();

  StreamSubscription<bool>? connectivitySubscription;

  bool isOnline = false;
  bool isSyncing = false;

  String selectedFilter = 'All';

  @override
  void initState() {
    super.initState();

    // Wait until the first frame is built before loading tasks.
    // loadTasks() calls notifyListeners(), which is not allowed
    // while Flutter is still building widgets.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) initializeOfflineFirst();
    });
  }

  Future<void> initializeOfflineFirst() async {
    await loadTasks();

    connectivitySubscription =
        connectivityService.connectionStatus.listen(
      (connected) {
        if (!mounted) return;

        setState(() {
          isOnline = connected;
        });

        if (connected) {
          syncTasks();
        }
      },
      onError: (error) {
        debugPrint('CONNECTIVITY ERROR: $error');
      },
    );
  }

  @override
  void dispose() {
    connectivitySubscription?.cancel();
    super.dispose();
  }

  int notificationIdFor(String taskId) {
    var hash = 0x811c9dc5;

    for (final codeUnit in taskId.codeUnits) {
      hash ^= codeUnit;
      hash = (hash * 0x01000193) & 0x7fffffff;
    }

    return hash == 0 ? 1 : hash;
  }

  DateTime parseUpdatedAt(dynamic value) {
    if (value == null) {
      return DateTime.fromMillisecondsSinceEpoch(0);
    }

    return DateTime.parse(value.toString()).toUtc();
  }

  Future<void> loadTasks() async {
    final user = supabase.auth.currentUser;

    if (user == null) return;

    await context.read<TaskProvider>().loadTasks(user.id);

    if (!mounted) return;

    final taskProvider = context.read<TaskProvider>();

    if (taskProvider.status == TaskStatus.error) {
      showMessage(
        'Unable to load local tasks: ${taskProvider.errorMessage}',
      );
    }
  }

  // SYNCHRONIZE LOCAL TASKS WITH SUPABASE
  Future<void> syncTasks() async {
    if (isSyncing) return;

    final user = supabase.auth.currentUser;
    if (user == null) return;

    isSyncing = true;

    if (mounted) {
      setState(() {});
    }

    try {
      final pendingTasks = await db.getPendingTasks(user.id);

      for (final localTask in pendingTasks) {
        final taskId = localTask['id'].toString();

        try {
          final action = localTask['sync_action']?.toString() ??
              _actionFromStatus(
                localTask['sync_status'].toString(),
              );

          if (action == 'DELETE') {
            await supabase
                .from('tasks')
                .delete()
                .eq('id', taskId)
                .eq('user_id', user.id);

            await db.deleteLocalTask(taskId);
            continue;
          }

          final remoteTask = await supabase
              .from('tasks')
              .select()
              .eq('id', taskId)
              .eq('user_id', user.id)
              .maybeSingle();

          final localTime =
              parseUpdatedAt(localTask['updated_at']);

          if (remoteTask == null) {
            await supabase.from('tasks').insert(
              _toSupabaseTask(localTask),
            );
          } else {
            final remoteTime =
                parseUpdatedAt(remoteTask['updated_at']);

            if (remoteTime.isAfter(localTime)) {
              await db.upsertSyncedTask(remoteTask);
              continue;
            }

            await supabase
                .from('tasks')
                .update(_toSupabaseTask(localTask))
                .eq('id', taskId)
                .eq('user_id', user.id);
          }

          await db.updateSyncStatus(taskId, 'SYNCED');
        } catch (error) {
          debugPrint('TASK SYNC ERROR ($taskId): $error');

          await db.updateSyncStatus(
            taskId,
            'SYNC_FAILED',
          );
        }
      }

      final remoteTasks = await supabase
          .from('tasks')
          .select()
          .eq('user_id', user.id)
          .order('created_at', ascending: false);

      for (final remoteTask in remoteTasks) {
        final taskId = remoteTask['id'].toString();

        final localTask = await db.getTaskById(taskId);

        if (localTask == null) {
          await db.upsertSyncedTask(remoteTask);
          continue;
        }

        final status = localTask['sync_status']?.toString();

        if (status != 'SYNCED') continue;

        final localTime =
            parseUpdatedAt(localTask['updated_at']);
        final remoteTime =
            parseUpdatedAt(remoteTask['updated_at']);

        if (remoteTime.isAfter(localTime)) {
          await db.upsertSyncedTask(remoteTask);
        }
      }

      if (mounted) {
        await loadTasks();
      }
    } catch (error) {
      debugPrint('SYNC ERROR: $error');
    } finally {
      isSyncing = false;

      if (mounted) {
        setState(() {});
      }
    }
  }

  String _actionFromStatus(String status) {
    switch (status) {
      case 'PENDING_CREATE':
        return 'CREATE';
      case 'PENDING_UPDATE':
        return 'UPDATE';
      case 'PENDING_DELETE':
        return 'DELETE';
      default:
        return 'UPDATE';
    }
  }

  Map<String, dynamic> _toSupabaseTask(
    Map<String, dynamic> task,
  ) {
    return {
      'id': task['id'],
      'user_id': task['user_id'],
      'title': task['title'],
      'description': task['description'],
      'is_completed': task['is_completed'] == true ||
          task['is_completed'] == 1,
      'created_at': task['created_at'],
      'updated_at': task['updated_at'],
      'reminder_at': task['reminder_at'],
    };
  }

  Future<void> openNotificationSettings() async {
    showDialog(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Notification Settings'),
        content: const Text(
          'Tap below to request notification permission.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(
              dialogContext,
              rootNavigator: true,
            ).pop(),
            child: const Text('Close'),
          ),
          ElevatedButton(
            onPressed: () async {
              Navigator.of(
                dialogContext,
                rootNavigator: true,
              ).pop();

              try {
                final granted =
                    await NotificationService.requestPermission();

                if (!mounted) return;

                showMessage(
                  granted
                      ? 'Notifications enabled!'
                      : 'Permission not granted. Please enable notifications in Android Settings.',
                );
              } catch (error) {
                debugPrint('PERMISSION ERROR: $error');

                if (mounted) {
                  showMessage('Permission error: $error');
                }
              }
            },
            child: const Text('Enable Notifications'),
          ),
        ],
      ),
    );
  }

  Future<void> saveTask(
    String title,
    String description, {
    String? taskId,
    DateTime? reminderAt,
  }) async {
    final user = supabase.auth.currentUser;

    if (user == null) {
      showMessage('Please login again');
      return;
    }

    if (title.trim().isEmpty) {
      showMessage('Please enter task title');
      return;
    }

    try {
      if (reminderAt != null &&
          !reminderAt.isAfter(DateTime.now())) {
        showMessage('Please select a future reminder time');
        return;
      }

      final now = DateTime.now().toUtc().toIso8601String();

      final id = taskId ?? uuid.v4();

      final existingTask = taskId == null
          ? null
          : await db.getTaskById(id);

      final taskData = {
        'id': id,
        'user_id': user.id,
        'title': title.trim(),
        'description': description.trim(),
        'is_completed':
            existingTask?['is_completed'] ?? 0,
        'created_at':
            existingTask?['created_at'] ?? now,
        'updated_at': now,
        'reminder_at':
            reminderAt?.toUtc().toIso8601String(),
      };

      if (taskId == null) {
        await db.insertTask(taskData);
      } else {
        await db.updateTask(id, taskData);
      }

      await loadTasks();

      String successMessage = taskId == null
          ? 'Task added locally!'
          : 'Task updated locally!';

      try {
        final notificationId = notificationIdFor(id);

        await NotificationService.cancelReminder(
          notificationId,
        );

        if (reminderAt != null) {
          final permissionGranted =
              await NotificationService.requestPermission();

          if (permissionGranted) {
            await NotificationService.scheduleReminder(
              id: notificationId,
              title: 'Task Reminder: ${title.trim()}',
              body: description.trim().isEmpty
                  ? 'It is time to complete your task!'
                  : description.trim(),
              reminderTime: reminderAt,
            );

            successMessage += ' Reminder scheduled!';
          } else {
            successMessage +=
                ' Notification permission is disabled.';
          }
        }
      } catch (error) {
        debugPrint('NOTIFICATION ERROR: $error');
        successMessage +=
            ' But notification could not be scheduled.';
      }

      if (isOnline) {
        await syncTasks();
      } else {
        successMessage += ' Will sync when online.';
      }

      if (mounted) {
        showMessage(successMessage);
      }
    } catch (error) {
      debugPrint('SAVE TASK ERROR: $error');

      if (mounted) {
        showMessage('Error saving task locally: $error');
      }
    }
  }

  Future<void> toggleTask(
    Map<String, dynamic> task,
  ) async {
    try {
      final taskId = task['id'].toString();

      final currentValue =
          task['is_completed'] == true ||
          task['is_completed'] == 1;

      await db.updateTaskCompletion(
        taskId,
        !currentValue,
      );

      await loadTasks();

      if (isOnline) {
        await syncTasks();
      }
    } catch (error) {
      debugPrint('UPDATE TASK ERROR: $error');

      if (mounted) {
        showMessage('Unable to update task: $error');
      }
    }
  }

  Future<void> deleteTask(String taskId) async {
    try {
      final notificationId = notificationIdFor(taskId);

      await NotificationService.cancelReminder(
        notificationId,
      );

      await db.deleteTask(taskId);

      await loadTasks();

      if (isOnline) {
        await syncTasks();
      }

      if (mounted) {
        showMessage(
          isOnline
              ? 'Task deleted!'
              : 'Task deleted locally. Will sync when online.',
        );
      }
    } catch (error) {
      debugPrint('DELETE TASK ERROR: $error');

      if (mounted) {
        showMessage('Unable to delete task: $error');
      }
    }
  }

  void showMessage(String message) {
    if (!mounted) return;

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  Future<void> showTaskDialog({
    Map<String, dynamic>? task,
  }) async {
    final result = await showDialog<Map<String, dynamic>>(
      context: context,
      useRootNavigator: true,
      builder: (_) => TaskDialog(task: task),
    );

    if (result == null || !mounted) return;

    final title = result['title'] as String;
    final description = result['description'] as String;
    final reminderAt = result['reminderAt'] as DateTime?;

    await saveTask(
      title,
      description,
      taskId: task?['id']?.toString(),
      reminderAt: reminderAt,
    );
  }

  List<Map<String, dynamic>> filteredTasks(
    List<Map<String, dynamic>> tasks,
  ) {
    if (selectedFilter == 'Pending') {
      return tasks
          .where((task) => task['is_completed'] == false)
          .toList();
    }

    if (selectedFilter == 'Completed') {
      return tasks
          .where((task) => task['is_completed'] == true)
          .toList();
    }

    return tasks;
  }

  @override
  Widget build(BuildContext context) {
    final user = supabase.auth.currentUser;

    final taskProvider = context.watch<TaskProvider>();

    final visibleTasks = filteredTasks(taskProvider.tasks);

    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'My Todo List',
          style: TextStyle(fontWeight: FontWeight.bold),
        ),
        actions: [
          // Open Riverpod Demo Screen
          IconButton(
            icon: const Icon(Icons.exposure_plus_1),
            tooltip: 'Riverpod Demo',
            onPressed: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) =>
                      const RiverpodDemoScreen(),
                ),
              );
            },
          ),
          IconButton(
            icon: const Icon(Icons.sync),
            tooltip: 'Sync Tasks',
            onPressed: isOnline ? syncTasks : null,
          ),
          IconButton(
            icon: const Icon(Icons.settings),
            tooltip: 'Notification Settings',
            onPressed: openNotificationSettings,
          ),
          IconButton(
            icon: const Icon(Icons.logout),
            tooltip: 'Logout',
            onPressed: () async {
              await supabase.auth.signOut();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (!isOnline)
            Container(
              width: double.infinity,
              color: Colors.orange.shade100,
              padding: const EdgeInsets.all(10),
              child: const Text(
                "You're offline. Changes will sync when you're back online.",
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.black87,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          if (isSyncing)
            const LinearProgressIndicator(),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Welcome, ${user?.email ?? 'User'}!',
                    style: const TextStyle(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    children: ['All', 'Pending', 'Completed']
                        .map((filter) {
                      return Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 4,
                          ),
                          child: ChoiceChip(
                            label: Text(filter),
                            selected: selectedFilter == filter,
                            onSelected: (_) {
                              setState(() {
                                selectedFilter = filter;
                              });
                            },
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 20),
                  const Text(
                    'Your Tasks',
                    style: TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: taskProvider.status == TaskStatus.loading
                        ? const Center(
                            child: CircularProgressIndicator(),
                          )
                        : taskProvider.status == TaskStatus.error
                            ? Center(
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.error_outline,
                                      size: 48,
                                      color: Colors.red,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      'Unable to load tasks.\n${taskProvider.errorMessage ?? ''}',
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: 16),
                                    ElevatedButton.icon(
                                      onPressed: loadTasks,
                                      icon: const Icon(Icons.refresh),
                                      label: const Text('Retry'),
                                    ),
                                  ],
                                ),
                              )
                            : visibleTasks.isEmpty
                                ? const Center(
                                    child: Text(
                                      'No tasks found.\nAdd your first task!',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(fontSize: 16),
                                    ),
                                  )
                                : RefreshIndicator(
                                    onRefresh: () async {
                                      await loadTasks();

                                      if (isOnline) {
                                        await syncTasks();
                                      }
                                    },
                                    child: ListView.builder(
                                      itemCount: visibleTasks.length,
                                      itemBuilder: (context, index) {
                                        final task = visibleTasks[index];

                                        final completed =
                                            task['is_completed'] == true;

                                        final reminder =
                                            task['reminder_at'];

                                        return Card(
                                          margin: const EdgeInsets.only(
                                            bottom: 12,
                                          ),
                                          child: ListTile(
                                            leading: Checkbox(
                                              value: completed,
                                              onChanged: (_) =>
                                                  toggleTask(task),
                                            ),
                                            title: Text(
                                              task['title']?.toString() ?? '',
                                              style: TextStyle(
                                                fontWeight: FontWeight.bold,
                                                decoration: completed
                                                    ? TextDecoration.lineThrough
                                                    : TextDecoration.none,
                                              ),
                                            ),
                                            subtitle: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text(
                                                  task['description']
                                                          ?.toString() ??
                                                      '',
                                                ),
                                                if (reminder != null) ...[
                                                  const SizedBox(height: 5),
                                                  Row(
                                                    children: [
                                                      const Icon(
                                                        Icons.notifications_active,
                                                        size: 15,
                                                      ),
                                                      const SizedBox(width: 5),
                                                      Expanded(
                                                        child: Text(
                                                          'Reminder: ${DateTime.parse(reminder.toString()).toLocal()}',
                                                          style: const TextStyle(
                                                            fontSize: 12,
                                                          ),
                                                          overflow:
                                                              TextOverflow.ellipsis,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                                if (task['sync_status'] !=
                                                    'SYNCED')
                                                  const Text(
                                                    'Pending sync',
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      color: Colors.orange,
                                                    ),
                                                  ),
                                              ],
                                            ),
                                            trailing:
                                                PopupMenuButton<String>(
                                              onSelected: (value) {
                                                if (value == 'edit') {
                                                  showTaskDialog(task: task);
                                                } else if (value == 'delete') {
                                                  deleteTask(
                                                    task['id'].toString(),
                                                  );
                                                }
                                              },
                                              itemBuilder: (_) => [
                                                const PopupMenuItem(
                                                  value: 'edit',
                                                  child: Text('Edit'),
                                                ),
                                                const PopupMenuItem(
                                                  value: 'delete',
                                                  child: Text('Delete'),
                                                ),
                                              ],
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                  ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton(
        onPressed: () => showTaskDialog(),
        child: const Icon(Icons.add),
      ),
    );
  }
}

class TaskDialog extends StatefulWidget {
  final Map<String, dynamic>? task;

  const TaskDialog({super.key, this.task});

  @override
  State<TaskDialog> createState() => _TaskDialogState();
}

class _TaskDialogState extends State<TaskDialog> {
  late final TextEditingController titleController;
  late final TextEditingController descriptionController;

  late final FocusNode titleFocusNode;
  late final FocusNode descriptionFocusNode;

  DateTime? reminderDateTime;

  @override
  void initState() {
    super.initState();

    titleController = TextEditingController(
      text: widget.task?['title']?.toString() ?? '',
    );

    descriptionController = TextEditingController(
      text: widget.task?['description']?.toString() ?? '',
    );

    titleFocusNode = FocusNode();
    descriptionFocusNode = FocusNode();

    final existingReminder = widget.task?['reminder_at'];

    if (existingReminder != null) {
      reminderDateTime =
          DateTime.parse(existingReminder.toString()).toLocal();
    }
  }

  @override
  void dispose() {
    titleController.dispose();
    descriptionController.dispose();
    titleFocusNode.dispose();
    descriptionFocusNode.dispose();
    super.dispose();
  }

  String get formattedReminder {
    if (reminderDateTime == null) {
      return 'No reminder selected';
    }

    final date = reminderDateTime!;
    final hour = date.hour % 12 == 0 ? 12 : date.hour % 12;
    final minute = date.minute.toString().padLeft(2, '0');
    final period = date.hour >= 12 ? 'PM' : 'AM';

    return '${date.day}/${date.month}/${date.year} $hour:$minute $period';
  }

  Future<void> selectReminder() async {
    final now = DateTime.now();

    final selectedDate = await showDatePicker(
      context: context,
      initialDate: reminderDateTime ?? now,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: DateTime(now.year + 5),
    );

    if (selectedDate == null || !mounted) return;

    final selectedTime = await showTimePicker(
      context: context,
      initialTime: reminderDateTime != null
          ? TimeOfDay.fromDateTime(reminderDateTime!)
          : const TimeOfDay(hour: 9, minute: 0),
    );

    if (selectedTime == null || !mounted) return;

    setState(() {
      reminderDateTime = DateTime(
        selectedDate.year,
        selectedDate.month,
        selectedDate.day,
        selectedTime.hour,
        selectedTime.minute,
      );
    });
  }

  void save() {
    final title = titleController.text.trim();

    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter task title'),
        ),
      );
      titleFocusNode.requestFocus();
      return;
    }

    if (reminderDateTime != null &&
        !reminderDateTime!.isAfter(DateTime.now())) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select a future reminder time'),
        ),
      );
      return;
    }

    final result = <String, dynamic>{
      'title': title,
      'description': descriptionController.text.trim(),
      'reminderAt': reminderDateTime,
    };

    Navigator.of(
      context,
      rootNavigator: true,
    ).pop<Map<String, dynamic>>(result);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(
        widget.task == null ? 'Add New Task' : 'Edit Task',
      ),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleController,
              focusNode: titleFocusNode,
              autofocus: true,
              enabled: true,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.next,
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) {
                descriptionFocusNode.requestFocus();
              },
              decoration: const InputDecoration(
                labelText: 'Task Title',
                hintText: 'Enter task title',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 15),
            TextField(
              controller: descriptionController,
              focusNode: descriptionFocusNode,
              enabled: true,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.done,
              autocorrect: false,
              enableSuggestions: false,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Description',
                hintText: 'Enter task description',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 20),
            const Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Task Reminder',
                style: TextStyle(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: selectReminder,
              icon: const Icon(Icons.notifications_active),
              label: const Text('Set Reminder'),
            ),
            const SizedBox(height: 5),
            Text(
              formattedReminder,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13),
            ),
            if (reminderDateTime != null)
              TextButton(
                onPressed: () {
                  setState(() {
                    reminderDateTime = null;
                  });
                },
                child: const Text('Remove Reminder'),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            Navigator.of(
              context,
              rootNavigator: true,
            ).pop();
          },
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          onPressed: save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}
