import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/models/financial_instrument.dart';
import 'package:inslate/core/enums/record_subtype.dart';
import 'package:inslate/core/enums/party_type.dart';
import 'package:inslate/models/party.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/repositories/financial_instruments_repository.dart';
import 'package:inslate/repositories/instrument_mappings_repository.dart';
import 'package:inslate/services/account_setup_service.dart';
import 'financial_summary_service_test.dart' show record;

void main() {
  late AppDatabase db;
  late AccountSetupService setup;
  late InstrumentMappingsRepository mappings;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    setup = AccountSetupService(db);
    mappings = InstrumentMappingsRepository(db);
  });
  tearDown(() => db.close());
  Future<({FinancialInstrument account, MappingResult? mapping})> save({
    bool shared = false,
    bool apply = true,
    String reference = 'ABC-123',
  }) => setup.save(
    name: 'My savings',
    type: InstrumentType.savingsProduct,
    provider: 'Example',
    reference: reference,
    purpose: InstrumentPurpose.savings,
    applyMapping: apply,
    sharedReference: shared,
  );

  test(
    'draft preview has no writes; confirmation registers and maps atomically',
    () async {
      await FinancialRecordsRepository(db).save(
        record(
          RecordSubtype.payBill,
          100,
          party: const Party(
            name: 'Example',
            type: PartyType.business,
            account: 'ABC-123',
          ),
        ),
      );
      final before = await db.select(db.financialRecords).getSingle();
      final preview = await mappings.previewNewAccount(
        provider: 'Example',
        reference: 'ABC-123',
        purpose: InstrumentPurpose.savings,
      );
      expect(preview.summary.matching, 1);
      expect(preview.transactions.single.treatment, 'Savings deposit');
      expect(await FinancialInstrumentsRepository(db).list(), isEmpty);
      expect(
        (await db.select(db.financialRecords).getSingle()).interpretedSubtype,
        isNull,
      );
      final result = await save();
      expect(result.mapping!.interpreted, 1);
      final after = await db.select(db.financialRecords).getSingle();
      expect(after.destinationAccountId, result.account.id);
      expect(after.interpretedSubtype, 'registeredSavingsDeposit');
      expect(after.subtype, before.subtype);
      expect(after.amount, before.amount);
      expect(after.rawMessage, before.rawMessage);
      expect(after.transactionCost, before.transactionCost);
    },
  );

  test(
    'duplicate exact reference rolls back the newly registered account',
    () async {
      await save();
      await expectLater(save(), throwsStateError);
      expect(await FinancialInstrumentsRepository(db).list(), hasLength(1));
      expect(
        await db.customSelect('SELECT * FROM instrument_mappings').get(),
        hasLength(1),
      );
    },
  );

  test(
    'shared references cannot bulk map; account-only save changes no transactions',
    () async {
      await expectLater(save(shared: true), throwsArgumentError);
      expect(await FinancialInstrumentsRepository(db).list(), isEmpty);
      final result = await save(shared: true, apply: false);
      expect(result.mapping, isNull);
      expect(await mappings.list(result.account.id), isEmpty);
    },
  );

  test(
    'future-only mapping is explicit; invalid reference rolls registration back',
    () async {
      await expectLater(save(reference: ''), throwsArgumentError);
      expect(await FinancialInstrumentsRepository(db).list(), isEmpty);
      final result = await save();
      expect(result.mapping!.matching, 0);
      expect(await mappings.list(result.account.id), hasLength(1));
    },
  );

  test(
    'draft cannot adopt an existing link; archived accounts cannot be mapped',
    () async {
      final existing = await save();
      await FinancialInstrumentsRepository(
        db,
      ).setArchived(existing.account.uuid, true);
      await expectLater(
        setup.save(
          existing: existing.account,
          name: 'Ignored',
          type: InstrumentType.other,
          provider: 'Example',
          reference: 'SECOND',
          purpose: InstrumentPurpose.unknown,
          applyMapping: true,
          sharedReference: false,
        ),
        throwsStateError,
      );
      expect(await mappings.list(existing.account.id), hasLength(1));
    },
  );
}
