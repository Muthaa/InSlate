import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/core/enums/record_subtype.dart';
import 'package:inslate/core/enums/party_type.dart';
import 'package:inslate/models/party.dart';
import 'package:inslate/models/transaction_category.dart';
import 'package:inslate/repositories/categories_repository.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/services/automatic_category_matcher.dart';
import '../services/financial_summary_service_test.dart' show record;

void main() {
  late AppDatabase db;
  late FinancialRecordsRepository records;
  late CategoriesRepository categories;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    records = FinancialRecordsRepository(db);
    categories = CategoriesRepository(db);
  });
  tearDown(() => db.close());
  Future<int> save(
    String name, {
    RecordSubtype subtype = RecordSubtype.buyGoods,
    PartyType type = PartyType.business,
    String? identifier,
  }) async {
    await records.save(
      record(
        subtype,
        100,
        party: Party(name: name, type: type, identifier: identifier),
      ),
    );
    return (await db
            .customSelect('SELECT MAX(id) AS id FROM financial_records')
            .getSingle())
        .read<int>('id');
  }

  test(
    'offline merchant hints categorize supported expenses and leave ambiguous names alone',
    () async {
      for (final example in {
        'NAIVAS WESTLANDS': 'food',
        'ABC SUPERMARKET': 'food',
        'Java House': 'dining',
        'KENYA POWER': 'utilities',
        'TOWN PHARMACY': 'health',
        'ABC ELECTRONICS LTD': 'shopping',
        'EXAMPLE UNIVERSITY': 'education',
      }.entries) {
        final id = await save(example.key);
        final assignment = (await categories.getAssignment(id))!;
        expect(assignment.categoryId, 'builtin.expense.${example.value}');
        expect(assignment.origin, CategoryAssignmentOrigin.automatic);
      }
      for (final name in [
        'SMART SOLUTIONS',
        'ABC MALL',
        'HOSPITAL CAFE',
        'UNKNOWN SHOP',
      ]) {
        expect(await categories.getAssignment(await save(name)), isNull);
      }
      expect(
        await categories.getAssignment(
          await save('CAFE', type: PartyType.person),
        ),
        isNull,
      );
    },
  );
  test(
    'income source labels do not invent salary, gifts, loan or investment income',
    () async {
      expect(
        (await categories.getAssignment(
          await save(
            'Person',
            subtype: RecordSubtype.receiveMoney,
            type: PartyType.person,
          ),
        ))!.categoryId,
        'builtin.income.people',
      );
      expect(
        (await categories.getAssignment(
          await save('EXAMPLE LTD', subtype: RecordSubtype.receiveMoney),
        ))!.categoryId,
        'builtin.income.companies',
      );
      expect(
        (await categories.getAssignment(
          await save('EXAMPLE BANK', subtype: RecordSubtype.receiveMoney),
        ))!.categoryId,
        'builtin.income.institutions',
      );
      for (final subtype in [
        RecordSubtype.fulizaLoan,
        RecordSubtype.loanDisbursement,
        RecordSubtype.savingsWithdrawal,
        RecordSubtype.investmentRedemption,
        RecordSubtype.instrumentReceipt,
      ]) {
        final id = await save('EXAMPLE BANK', subtype: subtype);
        expect(await categories.getAssignment(id), isNull);
      }
    },
  );
  test(
    'user choices, explicit clears and learned rules always win over built-in hints',
    () async {
      final id = await save('NAIVAS', identifier: 'TILL-1');
      await categories.assign(
        recordId: id,
        categoryId: 'builtin.expense.shopping',
      );
      await categories.applyAutomatic();
      expect(
        (await categories.getAssignment(id))!.categoryId,
        'builtin.expense.shopping',
      );
      await categories.removeAssignment(id);
      await categories.applyAutomatic();
      expect(
        (await categories.getAssignment(id))!.origin,
        CategoryAssignmentOrigin.manualUncategorized,
      );
      final learned = await save('NAIVAS', identifier: 'TILL-2');
      await categories.assignSimilar(
        recordId: learned,
        categoryId: 'builtin.expense.family',
      );
      final future = await save('NAIVAS', identifier: 'TILL-2');
      expect(
        (await categories.getAssignment(future))!.categoryId,
        'builtin.expense.family',
      );
      expect(
        (await categories.getAssignment(future))!.origin,
        CategoryAssignmentOrigin.ruleDerived,
      );
      final rule = (await db.select(db.categoryRules).get()).single;
      await categories.deleteRule(rule.id);
      await categories.applyAutomatic();
      expect(
        (await categories.getAssignment(future))!.categoryId,
        'builtin.expense.family',
      );
    },
  );
  test(
    'hidden categories stay hidden, reruns are idempotent and financial fields stay unchanged',
    () async {
      await categories.setHidden('builtin.expense.dining', true);
      final id = await save('EXAMPLE CAFE');
      expect(await categories.getAssignment(id), isNull);
      await categories.setHidden('builtin.expense.dining', false);
      final before = (await db.financialRecordsDao.getAllRecords())
          .map((r) => r.toJson())
          .toList();
      expect(await categories.applyAutomatic(), 1);
      expect(await categories.applyAutomatic(), 0);
      expect(
        (await db.financialRecordsDao.getAllRecords())
            .map((r) => r.toJson())
            .toList(),
        before,
      );
    },
  );
  test(
    'airtime uses the parsed subtype even without a merchant name',
    () async {
      final match = const AutomaticCategoryMatcher().match(
        record(RecordSubtype.airtimePurchase, 10),
      );
      expect(match!.categoryId, 'builtin.expense.airtime');
    },
  );
}
