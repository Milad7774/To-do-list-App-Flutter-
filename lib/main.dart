import 'package:flutter/material.dart';
import 'dart:math';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz;
import 'dart:convert';
import 'dart:async';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  tz.initializeTimeZones();
  runApp(const MyApp());
}

class Task {
  final String text;
  final DateTime deadline;

  Task(this.text, this.deadline);

  Map<String, dynamic> toJson() => {
    'text': text,
    'deadline': deadline.toIso8601String(),
  };

  factory Task.fromJson(Map<String, dynamic> json) => Task(
    json['text'],
    DateTime.parse(json['deadline']),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return const MaterialApp(
      title: 'To Do List App',
      home: MyHomePage(),
    );
  }
}

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key});

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> with SingleTickerProviderStateMixin {
  final FlutterLocalNotificationsPlugin flutterLocalNotificationsPlugin =
      FlutterLocalNotificationsPlugin();
  Timer? _periodicTimer;
  final Set<int> _notifiedTasks = {}; // Track tasks that have received notifications

  @override
  void initState() {
    super.initState();
    _initializeNotifications();
    _tabController = TabController(length: 3, vsync: this);
    _loadTasks();
    _startPeriodicChecking();
  }

  Future<void> _initializeNotifications() async {
    const AndroidInitializationSettings initializationSettingsAndroid =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    
    const InitializationSettings initializationSettings =
        InitializationSettings(
      android: initializationSettingsAndroid,
    );

    await flutterLocalNotificationsPlugin.initialize(initializationSettings);

    // Request notification permissions for Android 13+
    await flutterLocalNotificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.requestNotificationsPermission();

    // Create a notification channel for Android 8.0+
    const AndroidNotificationChannel channel = AndroidNotificationChannel(
      'task_deadline_channel',
      'Task Deadlines',
      importance: Importance.high,
    );

    await flutterLocalNotificationsPlugin
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(channel);
  }

  Future<void> _scheduleNotification(Task task, int id) async {
    final location = tz.local;
    
    // Create a TZDateTime for the deadline day at 12:05 PM (1 minute before 12:06 PM deadline)
    final deadlineDate = tz.TZDateTime(
      location,
      task.deadline.year,
      task.deadline.month,
      task.deadline.day,
      12,  // 12 PM
      52,   // 5 minutes
    );

    if (deadlineDate.isAfter(tz.TZDateTime.now(location))) {
      await flutterLocalNotificationsPlugin.zonedSchedule(
        id,
        'Task Deadline Today!',
        task.text,
        deadlineDate,
        const NotificationDetails(
          android: AndroidNotificationDetails(
            'task_deadline_channel',
            'Task Deadlines',
            importance: Importance.high,
            priority: Priority.high,
            // Removed sound reference since file doesn't exist
          ),
        ),
        androidScheduleMode: AndroidScheduleMode.exactAllowWhileIdle,
      );
    }
  }

  void _startPeriodicChecking() {
    // Cancel any existing timer
    _periodicTimer?.cancel();
    
    // Check tasks every 1 minute for more responsive behavior
    _periodicTimer = Timer.periodic(const Duration(minutes: 1), (timer) {
      _checkTaskDeadlines();
    });
    
    // Also check immediately when app starts
    _checkTaskDeadlines();
  }

  Future<void> _checkTaskDeadlines() async {
    final now = DateTime.now();
    bool needsUpdate = false;

    // Check for tasks that passed deadline (comparing full datetime)
    for (int i = tasks.length - 1; i >= 0; i--) {
      // Consider a task failed if deadline has passed (including time)
      if (tasks[i].deadline.isBefore(now)) {
        setState(() {
          failedTasks.add(tasks[i]);
          _notifiedTasks.remove(tasks[i].hashCode); // Remove from notified set
          tasks.removeAt(i);
          needsUpdate = true;
        });
      }
    }

    // Check for tasks with deadline today (for notifications)
    // Only show notification if task hasn't been moved to failed yet
    for (final task in tasks) {
      final deadlineDate = DateTime(task.deadline.year, task.deadline.month, task.deadline.day);
      final today = DateTime(now.year, now.month, now.day);
      
      if (deadlineDate.isAtSameMomentAs(today)) {
        // Show notification for tasks due today if task hasn't been notified yet
        if (!_notifiedTasks.contains(task.hashCode)) {
          await _showDeadlineNotification(task);
          _notifiedTasks.add(task.hashCode); // Mark as notified
        }
      }
    }

    if (needsUpdate) {
      await _saveTasks();
    }
  }

  Future<void> _showDeadlineNotification(Task task) async {
    await flutterLocalNotificationsPlugin.show(
      task.hashCode,
      'Task Deadline Today!',
      task.text,
      const NotificationDetails(
        android: AndroidNotificationDetails(
          'task_deadline_channel',
          'Task Deadlines',
          importance: Importance.high,
          priority: Priority.high,
        ),
      ),
    );
  }

  Future<void> _loadTasks() async {
    final prefs = await SharedPreferences.getInstance();
    
    setState(() {
      tasks = (prefs.getStringList('Storedtasks') ?? [])
          .map((json) => Task.fromJson(jsonDecode(json)))
          .toList();
          
      finishedTasks = (prefs.getStringList('StoredfinishedTasks') ?? [])
          .map((json) => Task.fromJson(jsonDecode(json)))
          .toList();
          
      failedTasks = (prefs.getStringList('StoredfailedTasks') ?? [])
          .map((json) => Task.fromJson(jsonDecode(json)))
          .toList();
          
      _isDarkMode = prefs.getBool('isDarkMode') ?? false;
    });

    // Schedule notifications for loaded tasks
    for (final task in tasks) {
      if (task.deadline.isAfter(DateTime.now())) {
        _scheduleNotification(task, task.hashCode);
      }
    }
  }

  Future<void> _saveTasks() async {
    final prefs = await SharedPreferences.getInstance();
    
    await prefs.setStringList(
      'Storedtasks',
      tasks.map((task) => jsonEncode(task.toJson())).toList(),
    );
    
    await prefs.setStringList(
      'StoredfinishedTasks',
      finishedTasks.map((task) => jsonEncode(task.toJson())).toList(),
    );
    
    await prefs.setStringList(
      'StoredfailedTasks',
      failedTasks.map((task) => jsonEncode(task.toJson())).toList(),
    );
    
    await prefs.setBool('isDarkMode', _isDarkMode);
  }

  List<Task> tasks = [];
  List<Task> finishedTasks = [];
  List<Task> failedTasks = [];
  bool _isDarkMode = false;
  int? _selectedTaskIndex;
  static const Duration _themeChangeDuration = Duration(milliseconds: 200);
  late TabController _tabController;
  final random = Random();
  final quotes = [
    "Small progress is still progress - great job!",
    "The secret to getting ahead is getting started!",
    "Every checked box is a step toward your goals!",
    "Done is better than perfect!",
    "You're capable of amazing things"
  ];

  void _toggleTheme(bool isDarkMode) {
    setState(() {
      _isDarkMode = !_isDarkMode;
      _saveTasks();
    });
  }
  
  void _moveToFailed(int index) {
    setState(() {
      failedTasks.add(tasks[index]);
      _notifiedTasks.remove(tasks[index].hashCode); // Remove from notified set
      tasks.removeAt(index);
      _selectedTaskIndex = null;
      _saveTasks();
    });
  }
  
  void _moveToFinished(int index) {
    setState(() {
      finishedTasks.add(tasks[index]);
      _notifiedTasks.remove(tasks[index].hashCode); // Remove from notified set
      tasks.removeAt(index);
      _selectedTaskIndex = null;
      _saveTasks();
    });
  }
  
  void _deleteFailedTask(int index) {
    setState(() {
      failedTasks.removeAt(index);
      _saveTasks();
    });
  }
  
  void _deleteFinishedTask(int index) {
    setState(() {
      finishedTasks.removeAt(index);
      _saveTasks();
    });
  }

  void _moveTaskUp() {
    if (_selectedTaskIndex == null || _selectedTaskIndex! <= 0) return;
    
    setState(() {
      final index = _selectedTaskIndex!;
      final task = tasks[index];
      tasks.removeAt(index);
      tasks.insert(index - 1, task);
      _selectedTaskIndex = index - 1;
      _saveTasks();
    });
  }

  void _moveTaskDown() {
    if (_selectedTaskIndex == null || _selectedTaskIndex! >= tasks.length - 1) return;
    
    setState(() {
      final index = _selectedTaskIndex!;
      final task = tasks[index];
      tasks.removeAt(index);
      tasks.insert(index + 1, task);
      _selectedTaskIndex = index + 1;
      _saveTasks();
    });
  }

  Future<Task?> _showAddTaskDialog() async {
    final textController = TextEditingController();
    DateTime selectedDate = DateTime.now().add(const Duration(days: 1));
    TimeOfDay selectedTime = const TimeOfDay(hour: 00, minute: 00); // Default to 00:00AM
    Task? result;
    await showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) {
          return AlertDialog(
            title: const Text("Add New Task"),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: textController,
                  autofocus: true,
                  decoration: const InputDecoration(
                    hintText: "What needs to be done?",
                  ),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    const Text("Deadline: "),
                    TextButton(
                      onPressed: () async {
                        final pickedDate = await showDatePicker(
                          context: context,
                          initialDate: selectedDate,
                          firstDate: DateTime.now(),
                          lastDate: DateTime(2100),
                        );
                        if (pickedDate != null) {
                          setState(() {
                            selectedDate = pickedDate;
                          });
                        }
                      },
                      child: Text(
                        "${selectedDate.day}/${selectedDate.month}/${selectedDate.year}",
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    const Text("Time: "),
                    TextButton(
                      onPressed: () async {
                        final pickedTime = await showTimePicker(
                          context: context,
                          initialTime: selectedTime,
                        );
                        if (pickedTime != null) {
                          setState(() {
                            selectedTime = pickedTime;
                          });
                        }
                      },
                      child: Text(
                        "${selectedTime.hour.toString().padLeft(2, '0')}:${selectedTime.minute.toString().padLeft(2, '0')}",
                        style: const TextStyle(fontSize: 16),
                      ),
                    ),
                  ],
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text("Cancel"),
              ),
              TextButton(
                onPressed: () {
                  if (textController.text.trim().isNotEmpty) {
                    // Combine date and time
                    final deadline = DateTime(
                      selectedDate.year,
                      selectedDate.month,
                      selectedDate.day,
                      selectedTime.hour,
                      selectedTime.minute,
                    );
                    result = Task(textController.text.trim(), deadline);
                    Navigator.pop(context);
                  }
                },
                child: const Text("Add"),
              ),
            ],
          );
        },
      ),
    );
    return result;
  }

  @override
  void dispose() {
    _periodicTimer?.cancel();
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final x = random.nextInt(quotes.length);
    
    return MaterialApp(
      theme: _isDarkMode ? ThemeData.dark() : ThemeData.light(),
      home: AnimatedTheme(
        duration: _themeChangeDuration,
        curve: Curves.easeInOut,
        data: _isDarkMode ? ThemeData.dark() : ThemeData.light(),
        child: Builder(
          builder: (context) => Scaffold(
            backgroundColor: _isDarkMode ? Colors.grey[900] : Colors.grey[200],
            appBar: AppBar(
              title: Text(quotes[x], style: const TextStyle(fontSize: 13)),
              backgroundColor: _isDarkMode ? Colors.black : Colors.blue,
              foregroundColor: Colors.white,
              centerTitle: true,
              actions: [
                if (_selectedTaskIndex != null && _tabController.index == 0) ...[
                  IconButton(
                    icon: const Icon(Icons.arrow_upward),
                    onPressed: _moveTaskUp,
                    tooltip: 'Move task up',
                  ),
                  IconButton(
                    icon: const Icon(Icons.arrow_downward),
                    onPressed: _moveTaskDown,
                    tooltip: 'Move task down',
                  ),
                  IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _selectedTaskIndex = null),
                    tooltip: 'Cancel selection',
                  ),
                ],
                IconButton(
                  icon: Icon(_isDarkMode ? Icons.light_mode : Icons.dark_mode),
                  onPressed: () => _toggleTheme(_isDarkMode),
                ),
              ],
              bottom: TabBar(
                controller: _tabController,
                tabs: const [
                  Tab(text: 'Tasks'),
                  Tab(text: 'Finished Tasks'),
                  Tab(text: 'Failed Tasks'),
                ],
                indicatorColor: Colors.white,
                labelColor: Colors.white,
                unselectedLabelColor: Colors.grey,
                labelStyle: const TextStyle(fontSize: 13),
              ),
            ),
            body: AnimatedContainer(
              duration: _themeChangeDuration,
              color: _isDarkMode ? Colors.grey[900] : Colors.grey[200],
              child: TabBarView(
                controller: _tabController,
                children: [
                  // Active Tasks Tab
                  tasks.isEmpty
                      ? const Center(
                          child: Text(
                            'No tasks yet!',
                            style: TextStyle(color: Colors.grey),
                          ),
                        )
                      : ListView.builder(
                          itemCount: tasks.length,
                          itemBuilder: (context, index) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            onLongPress: () {
                              setState(() {
                                _selectedTaskIndex = index;
                              });
                            },
                            title: Container(
                              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                              color: _selectedTaskIndex == index 
                                  ? (_isDarkMode ? Colors.blueGrey[800] : Colors.blueGrey[200])
                                  : (_isDarkMode ? Colors.grey[800] : Colors.grey[300]),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          "Task (${index + 1}): ${tasks[index].text}",
                                          style: TextStyle(
                                            color: _isDarkMode ? Colors.white : Colors.black,
                                            fontWeight: _selectedTaskIndex == index 
                                                ? FontWeight.bold 
                                                : FontWeight.normal,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.check, color: Colors.green),
                                        onPressed: () => _moveToFinished(index),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.close, color: Colors.red),
                                        onPressed: () => _moveToFailed(index),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    "Deadline: ${tasks[index].deadline.day}/${tasks[index].deadline.month}/${tasks[index].deadline.year}",
                                    style: TextStyle(
                                      color: _isDarkMode ? Colors.white70 : Colors.black54,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    "Time: ${tasks[index].deadline.hour.toString().padLeft(2, '0')}:${tasks[index].deadline.minute.toString().padLeft(2, '0')}",
                                    style: TextStyle(
                                      color: _isDarkMode ? Colors.white70 : Colors.black54,
                                      fontSize: 12,
                                    ),
                                  ),
                                  if (tasks[index].deadline.difference(DateTime.now()).inDays <= 3)
                                    Text(
                                      tasks[index].deadline.isBefore(DateTime.now())
                                          ? "OVERDUE!"
                                          : "Due in ${tasks[index].deadline.difference(DateTime.now()).inDays} days",
                                      style: TextStyle(
                                        color: tasks[index].deadline.isBefore(DateTime.now())
                                            ? Colors.red
                                            : Colors.orange,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                
                  // Finished Tasks Tab
                  finishedTasks.isEmpty
                      ? const Center(
                          child: Text(
                            'No finished tasks yet!',
                            style: TextStyle(color: Colors.grey),
                          ),
                        )
                      : ListView.builder(
                          itemCount: finishedTasks.length,
                          itemBuilder: (context, index) => ListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Container(
                              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                              color: _isDarkMode ? Colors.green : Colors.lightGreen[600],
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          "Task (${index + 1}): ${finishedTasks[index].text}",
                                          style: const TextStyle(color: Colors.white),
                                        ),
                                      ),
                                      IconButton(
                                        icon: const Icon(Icons.delete, color: Colors.red),
                                        onPressed: () => _deleteFinishedTask(index),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    "Completed on: ${DateTime.now().day}/${DateTime.now().month}/${DateTime.now().year}",
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                    ),
                                  ),
                                  Text(
                                    "Time: ${DateTime.now().hour.toString().padLeft(2, '0')}:${DateTime.now().minute.toString().padLeft(2, '0')}",
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 12,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                
                  // Failed Tasks Tab
                  failedTasks.isEmpty
                      ? const Center(
                          child: Text(
                            'No failed tasks yet!',
                            style: TextStyle(color: Colors.grey),
                          ),
                        )
                      : ListView.builder(
                          itemCount: failedTasks.length,
                          itemBuilder: (context, index) => FadeTransition(
                            opacity: Tween<double>(begin: 0, end: 40).animate(
                              CurvedAnimation(
                                parent: ModalRoute.of(context)!.animation!, 
                                curve: Interval(0.1 * index, 0.3 + 0.1 * index, curve: Curves.easeIn)
                              )
                            ),
                            child: ListTile(
                              contentPadding: EdgeInsets.zero,
                              title: Container(
                                padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 16),
                                color: _isDarkMode ? Colors.red : Colors.red[400],
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            "Task (${index + 1}): ${failedTasks[index].text}",
                                            style: const TextStyle(color: Colors.white),
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.delete, color: Colors.white),
                                          onPressed: () => _deleteFailedTask(index),
                                        ),
                                      ],
                                    ),
                                    Text(
                                      "Missed deadline: ${failedTasks[index].deadline.day}/${failedTasks[index].deadline.month}/${failedTasks[index].deadline.year}",
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                      ),
                                    ),
                                    Text(
                                      "Time: ${failedTasks[index].deadline.hour.toString().padLeft(2, '0')}:${failedTasks[index].deadline.minute.toString().padLeft(2, '0')}",
                                      style: const TextStyle(
                                        color: Colors.white70,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                ],
              ),
            ),
            floatingActionButton: FloatingActionButton(
              backgroundColor: const Color.fromARGB(255, 255, 255, 255),
              foregroundColor: const Color.fromARGB(255, 0, 0, 0),
              onPressed: () async {
                final newTask = await _showAddTaskDialog();
                if (newTask != null) {
                  setState(() {
                    tasks.add(newTask);
                  });
                  // Schedule notification for the new task
                  await _scheduleNotification(newTask, newTask.hashCode);
                  await _saveTasks();
                  // Check deadlines immediately after adding new task
                  _checkTaskDeadlines();
                }
              },
              child: const Text('+', style: TextStyle(fontSize: 40)),
            ),
          ),
        ),
      ),
    );
  }
}