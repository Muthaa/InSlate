import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import 'import_logger.dart';

/// Diagnostic timings, independent of SMS-declared transaction/receipt dates.
/// Starts at the Dart telephony callback, not at the modem or network.
class SmsLatencyTrace {
  final String id, sourceId, channel;
  final DateTime eventAt;
  final Stopwatch? watch;
  DateTime? savedAt;
  int? saveMicros;
  bool claimed = false;
  SmsLatencyTrace(
    this.id,
    this.sourceId,
    this.channel,
    this.eventAt,
    this.watch,
  );
  Map<String, Object?> toJson() => {
    'id': id,
    'source': sourceId,
    'channel': channel,
    'event': eventAt.toIso8601String(),
    'saved': savedAt?.toIso8601String(),
    'save_us': saveMicros,
  };
}

class SmsLatencyTracker {
  static const enabled = bool.fromEnvironment(
    'SMS_LATENCY',
    defaultValue: !kReleaseMode,
  );
  static final instance = SmsLatencyTracker();
  final Map<String, SmsLatencyTrace> _pending = {};
  final Set<Future<void>> _writes = {};
  final bool active;
  final DateTime Function() now;
  final void Function(String) output;
  final bool persist;
  SmsLatencyTracker({
    this.active = enabled,
    DateTime Function()? now,
    void Function(String)? output,
    this.persist = true,
  }) : now = now ?? DateTime.now,
       output = output ?? debugPrint;

  void received(
    String sourceId,
    String channel, {
    DateTime? eventAt,
    Stopwatch? watch,
  }) {
    if (!active) return;
    // Bound in-memory diagnostics even during very long device sessions.
    if (_pending.length >= 100) _pending.remove(_pending.keys.first);
    final trace = SmsLatencyTrace(
      const Uuid().v4(),
      sourceId,
      channel,
      eventAt ?? now(),
      watch ?? (Stopwatch()..start()),
    );
    _pending[sourceId] = trace;
    output(
      'SMS_LATENCY trace=${trace.id} stage=event_received channel=$channel at=${trace.eventAt.toUtc().toIso8601String()}',
    );
  }

  Future<Directory> _directory() async {
    final root = await getApplicationSupportDirectory();
    return Directory(path.join(root.path, 'sms_latency'))
      ..createSync(recursive: true);
  }

  /// Call only after the database transaction has successfully committed.
  Future<void> committed(
    String sourceId, {
    required bool imported,
    required bool failed,
    required String outcome,
  }) async {
    final trace = _pending[sourceId];
    if (!active || trace == null) return;
    // Inbox reconciliation can encounter a background-committed SMS again.
    // Preserve its original receipt/save measurements until a visible frame.
    if (trace.savedAt != null) return;
    if (!imported) {
      _pending.remove(sourceId);
      output(
        'SMS_LATENCY trace=${trace.id} stage=${failed ? 'failed' : 'not_imported'} outcome=$outcome',
      );
      return;
    }
    trace.savedAt = now();
    trace.saveMicros = trace.watch?.elapsedMicroseconds;
    final line =
        'SMS_LATENCY trace=${trace.id} stage=local_save at=${trace.savedAt!.toUtc().toIso8601String()} event_to_save_us=${trace.saveMicros} outcome=$outcome';
    output(line);
    if (!persist) return;
    try {
      final directory = await _directory();
      await File(
        path.join(directory.path, '${trace.id}.json'),
      ).writeAsString(jsonEncode(trace.toJson()), flush: true);
      await ImportLogger.write(line);
    } catch (_) {
      /* Diagnostics must never affect financial ingestion. */
    }
  }

  /// A background isolate has no screen. Resume restores its committed trace
  /// and reports wall-clock elapsed time separately from monotonic timings.
  Future<void> restorePending() async {
    if (!active || !persist) return;
    try {
      final directory = await _directory();
      final files =
          directory
              .listSync()
              .whereType<File>()
              .where((f) => f.path.endsWith('.json'))
              .toList()
            ..sort(
              (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
            );
      for (var index = 0; index < files.length; index++) {
        final file = files[index];
        if (index >= 100 ||
            now().difference(file.lastModifiedSync()).inDays >= 7) {
          await file.delete();
          continue;
        }
        final data =
            jsonDecode(await file.readAsString()) as Map<String, dynamic>;
        final source = data['source'] as String;
        _pending.putIfAbsent(
          source,
          () =>
              SmsLatencyTrace(
                  data['id'] as String,
                  source,
                  data['channel'] as String,
                  DateTime.parse(data['event'] as String),
                  null,
                )
                ..savedAt = DateTime.parse(data['saved'] as String)
                ..saveMicros = data['save_us'] as int?,
        );
      }
    } catch (_) {
      /* Missing diagnostics do not block catch-up. */
    }
  }

  bool hasSaved(Iterable<String> sourceIds) =>
      active &&
      sourceIds.any(
        (id) => _pending[id]?.savedAt != null && !_pending[id]!.claimed,
      );

  /// Called after a visible frame using records that contain the saved source.
  /// Hidden tabs, locked UI, stale loading data and errors must not call this.
  void screenUpdated(Iterable<String> sourceIds, String screen) {
    if (!active) return;
    for (final source in sourceIds.toSet()) {
      final trace = _pending[source];
      if (trace == null || trace.savedAt == null || trace.claimed) continue;
      trace.claimed = true;
      final end = now();
      final micros = trace.watch?.elapsedMicroseconds;
      final eventToScreen =
          micros ?? end.difference(trace.eventAt).inMicroseconds;
      final saveToScreen = micros != null && trace.saveMicros != null
          ? micros - trace.saveMicros!
          : end.difference(trace.savedAt!).inMicroseconds;
      final line =
          'SMS_LATENCY trace=${trace.id} stage=screen_updated screen=$screen at=${end.toUtc().toIso8601String()} event_to_save_us=${trace.saveMicros} save_to_screen_us=$saveToScreen event_to_screen_us=$eventToScreen clock=${micros == null ? 'wall_resume' : 'monotonic'}';
      output(line);
      _pending.remove(source);
      if (persist) {
        final write = _finish(trace, line);
        _writes.add(write);
        unawaited(
          write.whenComplete(() {
            _writes.remove(write);
          }),
        );
      }
    }
  }

  Future<void> _finish(SmsLatencyTrace trace, String line) async {
    try {
      await ImportLogger.write(line);
      final file = File(
        path.join((await _directory()).path, '${trace.id}.json'),
      );
      if (await file.exists()) await file.delete();
    } catch (_) {
      /* Best effort diagnostics only. */
    }
  }

  /// Finish best-effort diagnostic I/O before a controlled shutdown or test
  /// removes its private storage. This does not delay the normal UI path.
  Future<void> flush() async {
    while (_writes.isNotEmpty) {
      await Future.wait(_writes.toList());
    }
  }
}
