import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:logging/logging.dart';
import 'package:orlin_tasks/core/result/result.dart';
import 'package:path_provider/path_provider.dart';

final appLogStoreProvider = Provider<AppLogStore>((ref) {
  final store = AppLogStore();
  ref.onDispose(store.dispose);
  return store;
});

final appLoggingInitializerProvider = FutureProvider<void>((ref) async {
  final store = ref.watch(appLogStoreProvider);
  await store.initialize();
  configureAppLogging(store);
});

Logger appLogger(String name) => Logger(name);

void configureAppLogging(AppLogStore store) {
  hierarchicalLoggingEnabled = true;
  Logger.root.level = kDebugMode ? Level.ALL : Level.INFO;
  if (store.isListening) {
    return;
  }
  store.attach(Logger.root.onRecord.listen(store.addRecord));
}

class AppLogStore {
  AppLogStore({this.maxEntries = 300, this.printToConsole = true});

  final int maxEntries;
  final bool printToConsole;
  final Queue<AppLogEntry> _entries = Queue<AppLogEntry>();
  final StreamController<List<AppLogEntry>> _controller =
      StreamController<List<AppLogEntry>>.broadcast();
  StreamSubscription<LogRecord>? _subscription;
  File? _logFile;

  /// Appends run one after another. Started together they interleave inside
  /// the file and cut lines in half.
  Future<void> _fileWrites = Future<void>.value();

  bool get isListening => _subscription != null;

  List<AppLogEntry> get entries => List.unmodifiable(_entries);

  Stream<List<AppLogEntry>> get stream => _controller.stream;

  Future<void> initialize() async {
    try {
      final supportDirectory = await getApplicationSupportDirectory();
      final logsDirectory = Directory('${supportDirectory.path}/logs');
      if (!logsDirectory.existsSync()) {
        logsDirectory.createSync(recursive: true);
      }
      _logFile = File('${logsDirectory.path}/orlin.log');
      if (!_logFile!.existsSync()) {
        _logFile!.createSync(recursive: true);
      }
    } on Object {
      _logFile = null;
    }
  }

  void attach(StreamSubscription<LogRecord> subscription) {
    _subscription = subscription;
  }

  void addRecord(LogRecord record) {
    final entry = AppLogEntry.fromRecord(record);
    _entries.add(entry);
    while (_entries.length > maxEntries) {
      _entries.removeFirst();
    }
    _controller.add(entries);
    if (printToConsole) {
      debugPrint(entry.format());
    }
    unawaited(_appendToFile(entry));
  }

  Future<Result<String>> exportText() async {
    return Success(entries.map((entry) => entry.format()).join('\n'));
  }

  Future<void> clear() async {
    _entries.clear();
    _controller.add(entries);
    final logFile = _logFile;
    await _fileWrites;
    if (logFile != null && logFile.existsSync()) {
      await logFile.writeAsString('');
    }
  }

  Future<void> _appendToFile(AppLogEntry entry) {
    final logFile = _logFile;
    if (logFile == null) {
      return Future<void>.value();
    }
    final line = '${entry.format()}\n';
    return _fileWrites = _fileWrites.then((_) async {
      try {
        await logFile.writeAsString(line, mode: FileMode.append);
      } on Object {
        // Logging must never break app behavior.
      }
    });
  }

  void dispose() {
    unawaited(_subscription?.cancel());
    unawaited(_controller.close());
  }
}

class AppLogEntry {
  const AppLogEntry({
    required this.time,
    required this.level,
    required this.loggerName,
    required this.message,
    this.error,
  });

  factory AppLogEntry.fromRecord(LogRecord record) {
    return AppLogEntry(
      time: record.time,
      level: record.level.name,
      loggerName: redactLogText(record.loggerName),
      message: redactLogText(record.message),
      // Exception messages may contain raw URLs, SQL or calendar fragments.
      error: record.error?.runtimeType.toString(),
    );
  }

  final DateTime time;
  final String level;
  final String loggerName;
  final String message;
  final String? error;

  String format() {
    final timestamp = time.toIso8601String();
    final errorText = error == null ? '' : ' error=$error';
    return '$timestamp [$level] $loggerName: $message$errorText';
  }
}

// Log only operations, counts, codes and timing at source. As a backstop,
// drop a suspect field in full. Splitting values on commas or equals signs
// can leave parts of credentials, folded calendar properties or XML behind.
final _sensitiveLogText = RegExp(
  r'[\x00-\x1F\x7F<>/\\]|'
  r'(?:authorization|cookie|password|token|secret|username|account|name|'
  r'uid|localId|collection|etag|href|response|body|notes?|description|'
  r'summary|title|attach|begin|end|dtstart|due|rrule)\b["\x27]?\s*[:=;]',
  caseSensitive: false,
);

String redactLogText(String text) =>
    _sensitiveLogText.hasMatch(text) ? '<redacted>' : text;
