import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/core/enums/record_subtype.dart';
import 'package:inslate/library/classifiers/mpesa_message_classifier.dart';
import 'package:inslate/models/raw_message.dart' as domain;
import 'package:inslate/repositories/categories_repository.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/repositories/raw_messages_repository.dart';
import 'package:inslate/services/transaction_import_service.dart';
import 'financial_summary_service_test.dart' show record;

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  late Directory directory;
  late AppDatabase db;
  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp('category_import_');
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      channel,
      (_) async => directory.path,
    );
  });
  tearDownAll(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null);
    await directory.delete(recursive: true);
  });
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());
  Future<int> run({Future<bool> Function()? enabled}) async {
    final result =
        await TransactionImportService(
          classifier: MpesaMessageClassifier(),
          rawMessagesRepository: RawMessagesRepository(db),
          financialRecordsRepository: FinancialRecordsRepository(db),
          systemCategorizationEnabled: enabled,
        ).importMessages([
          domain.RawMessage(
            id: 'airtime-test',
            sender: 'MPESA',
            receivedAt: DateTime(2026, 12, 25),
            body:
                'ABC1234567 Confirmed. You bought Ksh50.00 of airtime on 25/12/26 at 10:00 AM. New M-PESA balance is Ksh950.00.',
          ),
        ]);
    expect(result.imported, 1);
    return (await db
            .customSelect('SELECT MAX(id) AS id FROM financial_records')
            .getSingle())
        .read<int>('id');
  }

  test('new imports leave system categories off by default', () async {
    final id = await run();
    expect(await CategoriesRepository(db).getAssignment(id), isNull);
  });
  test(
    'explicit opt-in categorizes new airtime and does not backfill old history',
    () async {
      await FinancialRecordsRepository(
        db,
      ).save(record(RecordSubtype.airtimePurchase, 10));
      final old = (await db.financialRecordsDao.getAllRecords()).single.id;
      final id = await run(enabled: () async => true);
      expect(await CategoriesRepository(db).getAssignment(old), isNull);
      expect(
        (await CategoriesRepository(db).getAssignment(id))!.categoryId,
        'builtin.expense.airtime',
      );
    },
  );
  test(
    'preference failures fail closed without failing the SMS import',
    () async {
      final id = await run(
        enabled: () async => throw StateError('Preference unavailable'),
      );
      expect(await CategoriesRepository(db).getAssignment(id), isNull);
    },
  );
  test(
    'switching off before commit prevents a previously enabled import from assigning',
    () async {
      var reads = 0;
      final id = await run(enabled: () async => ++reads == 1);
      expect(reads, 2);
      expect(await CategoriesRepository(db).getAssignment(id), isNull);
    },
  );
}
