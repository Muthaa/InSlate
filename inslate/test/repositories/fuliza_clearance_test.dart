import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/core/enums/account_type.dart';
import 'package:inslate/models/raw_message.dart' as domain;
import 'package:inslate/repositories/raw_messages_repository.dart';
import 'package:inslate/repositories/balance_evidence_repository.dart';
import 'package:inslate/services/mpesa_provider_balance_extractor.dart';

void main() {
  late AppDatabase db;
  late BalanceEvidenceRepository balances;
  final loan = File('test/fixtures/fuliza_loan.txt').readAsStringSync().trim();
  final paid = File(
    'test/fixtures/fuliza_repayment.txt',
  ).readAsStringSync().trim();
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    balances = BalanceEvidenceRepository(db);
  });
  tearDown(() => db.close());
  Future<void> sms(
    String id,
    String body,
    int day, {
    bool extract = true,
  }) async {
    await RawMessagesRepository(db).save(
      domain.RawMessage(
        id: id,
        sender: 'MPESA',
        body: body,
        receivedAt: DateTime(2026, 12, day),
      ),
    );
    if (extract) await balances.extractNewMpesaMessages([id]);
  }

  test(
    'explicit full settlement supersedes old debt; later borrowing restores a new observation',
    () async {
      await sms('old', loan, 22);
      await sms('paid', paid, 23);
      var wallet = (await balances.smsWallets()).singleWhere(
        (b) => b.latest.subjectFamily == AccountType.fuliza,
      );
      expect(wallet.latest.amountMinor, 0);
      expect(wallet.latest.asOf.toLocal().day, 23);
      expect(wallet.latest.matchedClause, contains('fully pay'));
      await sms('new', loan.replaceFirst('UFQNY935Z8', 'NEW1234567'), 24);
      wallet = (await balances.smsWallets()).singleWhere(
        (b) => b.latest.subjectFamily == AccountType.fuliza,
      );
      expect(wallet.latest.amountMinor, 88936);
    },
  );
  test(
    'stored repayment repair adds missing clearance once, without reimporting financial records',
    () async {
      await sms('old', loan, 22);
      await sms('paid', paid, 23, extract: false);
      expect(await balances.reconcileFulizaEvidence(), 1);
      expect(await balances.reconcileFulizaEvidence(), 0);
      expect(
        (await balances.smsWallets())
            .singleWhere((b) => b.latest.subjectFamily == AccountType.fuliza)
            .latest
            .amountMinor,
        0,
      );
      expect(await db.select(db.financialRecords).get(), isEmpty);
      expect(await db.select(db.rawMessages).get(), hasLength(2));
    },
  );
  test(
    'partial repayment, a credit limit and unconfirmed wording never clear debt',
    () {
      for (final body in [
        paid.replaceFirst('fully pay', 'partially pay'),
        'Available Fuliza M-PESA limit is Ksh2800.00.',
        'Please fully pay your outstanding Fuliza M-PESA.',
        paid.replaceFirst('Confirmed.', 'Failed.'),
      ]) {
        expect(
          MpesaProviderBalanceExtractor().extract(
            domain.RawMessage(
              id: 'test',
              sender: 'MPESA',
              body: body,
              receivedAt: DateTime(2026),
            ),
          ),
          isEmpty,
        );
      }
    },
  );
}
