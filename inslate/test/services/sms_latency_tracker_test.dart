import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/library/classifiers/mpesa_message_classifier.dart';
import 'package:inslate/models/raw_message.dart' as domain;
import 'package:inslate/models/financial_period.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/repositories/raw_messages_repository.dart';
import 'package:inslate/services/transaction_import_service.dart';
import 'package:inslate/services/sms_latency_tracker.dart';
import 'package:inslate/widgets/sms_latency_frame_probe.dart';

const syntheticSms =
    'ABC1234567 Confirmed. Ksh250.00 sent to TEST PERSON 0700000000 on 25/12/26 at 10:00 AM. New M-PESA balance is Ksh750.00. Transaction cost, Ksh0.00.';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('inslate_latency_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => directory.path,
    );
  });
  tearDownAll(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });

  testWidgets(
    'synthetic SMS measures post-commit save and first visible data frame',
    (tester) async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final logs = <String>[];
      final tracker = SmsLatencyTracker(
        active: true,
        persist: false,
        output: logs.add,
      );
      final records = FinancialRecordsRepository(db);
      tracker.received('synthetic-latency', 'foreground');
      final importer = TransactionImportService(
        classifier: MpesaMessageClassifier(),
        rawMessagesRepository: RawMessagesRepository(db),
        financialRecordsRepository: records,
        onBatchCommitted: (audit) async {
          // A separate query can read the committed row before the stamp.
          expect(await db.select(db.financialRecords).get(), hasLength(1));
          for (final entry in audit) {
            await tracker.committed(
              entry.sourceId,
              imported: entry.outcome == SmsImportOutcome.imported,
              failed: entry.outcome == SmsImportOutcome.failed,
              outcome: entry.reason,
            );
          }
        },
      );
      final result = await tester.runAsync(
        () => importer.importMessages([
          domain.RawMessage(
            id: 'synthetic-latency',
            sender: 'MPESA',
            body: syntheticSms,
            receivedAt: DateTime(2026, 12, 25, 10),
          ),
        ]),
      );
      expect(result!.imported, 1);
      final saved = await records.getForPeriod(
        FinancialPeriod.month(DateTime(2026, 12)),
      );
      final sources = saved
          .map((r) => r.sourceMessageId)
          .whereType<String>()
          .toList();
      Widget app(bool visible) => MaterialApp(
        home: Scaffold(
          body: TickerMode(
            enabled: visible,
            child: SmsLatencyFrameProbe(
              sources: sources,
              screen: 'SyntheticActivity',
              tracker: tracker,
              child: const Text('Refreshed transaction data'),
            ),
          ),
        ),
      );
      await tester.pumpWidget(app(false));
      await tester.pump();
      expect(logs.where((s) => s.contains('stage=screen_updated')), isEmpty);
      await tester.pumpWidget(app(true));
      await tester.pump();
      expect(
        logs.where((s) => s.contains('stage=screen_updated')),
        hasLength(1),
      );
      expect(logs.last, contains('clock=monotonic'));
      expect(logs.last, isNot(contains('TEST PERSON')));
      expect(logs.last, isNot(contains('synthetic-latency')));
      await tester.pumpWidget(app(true));
      await tester.pump();
      expect(
        logs.where((s) => s.contains('stage=screen_updated')),
        hasLength(1),
      );
      // Host-side timing is recorded as synthetic evidence, never device latency.
      final output = Platform.environment['SLATE_LATENCY_REPORT'];
      if (output != null) {
        await tester.runAsync(
          () => File(output).writeAsString(
            'Synthetic host test; not Android/carrier timing.\n${logs.join('\n')}\n',
          ),
        );
      }
      await tester.pumpWidget(const SizedBox.shrink());
      await db.close();
    },
  );

  test(
    'background trace survives reconciliation and resumes using labelled wall clock',
    () async {
      var clock = DateTime(2026, 12, 25, 10);
      final logs = <String>[];
      final background = SmsLatencyTracker(
        active: true,
        now: () => clock,
        output: logs.add,
      );
      background.received('background-test', 'background');
      clock = clock.add(const Duration(milliseconds: 20));
      await background.committed(
        'background-test',
        imported: true,
        failed: false,
        outcome: 'MOVEMENT_PERSISTED',
      );
      final foreground = SmsLatencyTracker(
        active: true,
        now: () => clock,
        output: logs.add,
      );
      await foreground.restorePending();
      await foreground.committed(
        'background-test',
        imported: false,
        failed: false,
        outcome: 'EXISTING_SOURCE_ID',
      );
      clock = clock.add(const Duration(seconds: 2));
      foreground.screenUpdated(['background-test'], 'Home');
      expect(logs.last, contains('clock=wall_resume'));
      expect(logs.last, contains('save_to_screen_us=2000000'));
      await foreground.flush();
    },
  );

  test(
    'failed and duplicate events never claim a save or screen update',
    () async {
      final logs = <String>[];
      final tracker = SmsLatencyTracker(
        active: true,
        persist: false,
        output: logs.add,
      );
      for (final failed in [false, true]) {
        tracker.received('ignored', 'foreground');
        await tracker.committed(
          'ignored',
          imported: false,
          failed: failed,
          outcome: failed ? 'PERSISTENCE_FAILED' : 'DUPLICATE',
        );
        tracker.screenUpdated(['ignored'], 'Home');
      }
      expect(logs.where((s) => s.contains('stage=local_save')), isEmpty);
      expect(logs.where((s) => s.contains('stage=screen_updated')), isEmpty);
    },
  );
}
