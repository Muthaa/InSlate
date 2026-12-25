import 'package:drift/native.dart';
import 'package:inslate/repositories/insights_repository.dart';
import 'package:inslate/models/financial_period.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/core/enums/record_subtype.dart';
import 'package:inslate/core/enums/party_type.dart';
import 'package:inslate/models/party.dart';
import 'package:inslate/models/transaction_category.dart';
import 'package:inslate/repositories/categories_repository.dart';
import 'package:inslate/repositories/category_review_repository.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/services/automatic_category_matcher.dart';
import '../services/financial_summary_service_test.dart' show record;

void main() {
  late AppDatabase db;
  late FinancialRecordsRepository records;
  late CategoriesRepository categories;
  late CategoryReviewRepository review;
  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    records = FinancialRecordsRepository(db);
    categories = CategoriesRepository(db);
    review = CategoryReviewRepository(db);
  });
  tearDown(() => db.close());
  Future<int> save(
    String name, {
    RecordSubtype subtype = RecordSubtype.buyGoods,
    PartyType type = PartyType.business,
    String? identifier,
    String? phone,
  }) async {
    await records.save(
      record(
        subtype,
        100,
        party: Party(
          name: name,
          type: type,
          identifier: identifier,
          phone: phone,
        ),
      ),
    );
    return (await db
            .customSelect('SELECT MAX(id) AS id FROM financial_records')
            .getSingle())
        .read<int>('id');
  }

  test(
    'merchant matches require review; import and preview do not assign them',
    () async {
      for (final e in {
        'NAIVAS WESTLANDS': 'shopping',
        'ABC SUPERMARKET': 'shopping',
        'Java House': 'dining',
        'KENYA POWER': 'utilities',
        'TOWN PHARMACY': 'health',
        'ABC ELECTRONICS LTD': 'shopping',
        'EXAMPLE UNIVERSITY': 'education',
      }.entries) {
        final id = await save(e.key);
        expect(await categories.getAssignment(id), isNull);
        final match = const AutomaticCategoryMatcher().match(
          (await records.getById(id))!,
        )!;
        expect(match.categoryId, 'builtin.expense.${e.value}');
        expect(match.mayApplyAutomatically, false);
      }
      for (final name in [
        'SMART SOLUTIONS',
        'ABC MALL',
        'HOSPITAL CAFE',
        'UNKNOWN SHOP',
      ]) {
        final id = await save(name);
        expect(
          const AutomaticCategoryMatcher().match((await records.getById(id))!),
          isNull,
        );
      }
      expect((await review.previewPage()).items, hasLength(7));
      expect((await review.audit()).merchantSuggestions, 7);
      expect(await db.select(db.recordCategoryAssignments).get(), isEmpty);
    },
  );
  test(
    'income sources are hints; name-only person labels cannot establish source or purpose',
    () async {
      for (final e in [
        ('Name Only', PartyType.person, null, IncomeSourceHint.unknown),
        (
          'TEST PERSON',
          PartyType.person,
          '0700***000',
          IncomeSourceHint.person,
        ),
        ('EXAMPLE LTD', PartyType.person, null, IncomeSourceHint.organization),
        (
          'EXAMPLE BANK',
          PartyType.person,
          null,
          IncomeSourceHint.financialInstitution,
        ),
      ]) {
        final id = await save(
          e.$1,
          subtype: RecordSubtype.receiveMoney,
          type: e.$2,
          phone: e.$3,
        );
        final incoming = (await records.getById(id))!;
        expect(const AutomaticCategoryMatcher().match(incoming), isNull);
        expect(
          const AutomaticCategoryMatcher().assessIncomeSource(incoming)!.hint,
          e.$4,
        );
        expect(await categories.getAssignment(id), isNull);
      }
      expect(
        (await review.previewPage(
          scope: CategoryReviewScope.incomeSources,
        )).items,
        hasLength(4),
      );
      expect((await review.previewPage()).items, isEmpty);
      for (final subtype in [
        RecordSubtype.fulizaLoan,
        RecordSubtype.loanDisbursement,
        RecordSubtype.savingsWithdrawal,
        RecordSubtype.investmentRedemption,
        RecordSubtype.instrumentReceipt,
      ]) {
        final id = await save('EXAMPLE BANK', subtype: subtype);
        final excluded = (await records.getById(id))!;
        expect(const AutomaticCategoryMatcher().match(excluded), isNull);
        expect(
          const AutomaticCategoryMatcher().assessIncomeSource(excluded),
          isNull,
        );
      }
    },
  );
  test(
    'opt-in applies only parsed airtime in the requested new-record range',
    () async {
      final history = await save('', subtype: RecordSubtype.airtimePurchase);
      final merchant = await save('NAIVAS');
      final newId = await save('', subtype: RecordSubtype.airtimePurchase);
      expect(await categories.applyAutomatic(), 0);
      expect(
        await categories.applyAutomatic(enabled: true, afterId: merchant),
        1,
      );
      expect(await categories.getAssignment(history), isNull);
      expect(await categories.getAssignment(merchant), isNull);
      expect(
        (await categories.getAssignment(newId))!.categoryId,
        'builtin.expense.airtime',
      );
      expect(
        await categories.applyAutomatic(enabled: true, afterId: merchant),
        0,
      );
    },
  );
  test(
    'review rechecks manual choices, hidden categories and newly saved rules',
    () async {
      final id = await save('NAIVAS', identifier: 'TILL-1');
      var page = await review.previewPage();
      await categories.assign(
        recordId: id,
        categoryId: 'builtin.expense.shopping',
      );
      expect((await review.applyReviewed(page.items)).changedSincePreview, 1);
      expect(
        (await categories.getAssignment(id))!.origin,
        CategoryAssignmentOrigin.manual,
      );
      final second = await save('NAIVAS', identifier: 'TILL-2');
      page = await review.previewPage();
      await categories.setHidden('builtin.expense.shopping', true);
      expect((await review.applyReviewed(page.items)).applied, 0);
      await categories.setHidden('builtin.expense.shopping', false);
      page = await review.previewPage();
      await categories.assignSimilar(
        recordId: second,
        categoryId: 'builtin.expense.family',
      );
      expect((await review.applyReviewed(page.items)).applied, 0);
      expect(
        (await categories.getAssignment(second))!.origin,
        CategoryAssignmentOrigin.manual,
      );
    },
  );
  test(
    'bulk removal preserves manual corrections, explicit clears and user-rule rows',
    () async {
      final one = await save('NAIVAS'), two = await save('JAVA HOUSE');
      final before = (await db.financialRecordsDao.getAllRecords())
          .map((r) => r.toJson())
          .toList();
      final page = await review.previewPage();
      expect((await review.applyReviewed([])).applied, 0);
      expect((await review.applyReviewed(page.items)).applied, 2);
      expect((await review.applyReviewed(page.items)).applied, 0);
      await categories.assign(
        recordId: one,
        categoryId: 'builtin.expense.shopping',
      );
      final cleared = await save('PHARMACY');
      await categories.removeAssignment(cleared);
      final user = await save('UNSPECIFIED', identifier: 'USER-1');
      await categories.assignSimilar(
        recordId: user,
        categoryId: 'builtin.expense.transport',
      );
      final derived = await save('UNSPECIFIED', identifier: 'USER-1');
      expect(await review.removeAutomatic(), 1);
      expect(await categories.getAssignment(two), isNull);
      expect(
        (await categories.getAssignment(one))!.origin,
        CategoryAssignmentOrigin.manual,
      );
      expect(
        (await categories.getAssignment(cleared))!.origin,
        CategoryAssignmentOrigin.manualUncategorized,
      );
      expect(
        (await categories.getAssignment(derived))!.origin,
        CategoryAssignmentOrigin.ruleDerived,
      );
      expect(
        (await db.financialRecordsDao.getAllRecords())
            .take(2)
            .map((r) => r.toJson())
            .toList(),
        before,
      );
    },
  );
  test(
    'financial interpretation changes invalidate preview and preserve principal',
    () async {
      final id = await save('NAIVAS');
      final page = await review.previewPage();
      await db.customStatement(
        "UPDATE financial_records SET interpreted_type='transfer', interpreted_subtype='instrumentPayment' WHERE id=?",
        [id],
      );
      expect((await review.applyReviewed(page.items)).applied, 0);
      expect(await categories.getAssignment(id), isNull);
      expect((await records.getById(id))!.amount, 100);
    },
  );
  test(
    'keyset pages cross unrelated rows; audit has no assignment writes',
    () async {
      await records.saveAll(
        List.generate(270, (_) => record(RecordSubtype.sendMoney, 10)),
      );
      for (var i = 0; i < 23; i++) {
        await save('NAIVAS');
      }
      final first = await review.previewPage();
      expect(first.items, hasLength(20));
      expect(first.hasMore, true);
      final second = await review.previewPage(
        afterId: first.nextCursor,
        throughId: first.throughId,
      );
      expect(second.items, hasLength(3));
      expect(second.hasMore, false);
      expect({
        ...first.items.map((i) => i.record.id),
        ...second.items.map((i) => i.record.id),
      }, hasLength(23));
      expect((await review.audit()).scanned, 293);
      expect(await db.select(db.recordCategoryAssignments).get(), isEmpty);
    },
  );
  test(
    'exact merchant name bulk preview covers all dates, protects manual choices and updates Insights',
    () async {
      final first = await save('COOLMART SUPERMARKET', identifier: '111');
      final second = await save('Coolmart Supermarket', identifier: '222');
      final protected = await save('COOLMART SUPERMARKET');
      await categories.assign(
        recordId: protected,
        categoryId: 'builtin.expense.other',
      );
      await save('OTHER SUPERMARKET');
      final page = await review.previewPage();
      final seed = page.items.singleWhere((i) => i.record.id == first);
      final plan = await review.previewSimilar([seed]);
      expect(plan.map((i) => i.record.id).toSet(), {first, second});
      expect(await categories.getAssignment(first), isNull);
      final result = await review.applyReviewed(plan);
      expect(result.applied, 2);
      expect(
        (await categories.getAssignment(second))!.categoryId,
        'builtin.expense.shopping',
      );
      expect(
        (await categories.getAssignment(protected))!.categoryId,
        'builtin.expense.other',
      );
      final summary = await InsightsRepository(
        db,
      ).watch(FinancialPeriod.month(DateTime(2026, 9))).first;
      expect(
        summary.expenseCategories
            .singleWhere((g) => g.id == 'builtin.expense.shopping')
            .count,
        2,
      );
    },
  );

  test(
    'income source can be approved and bulk applied without inferring salary',
    () async {
      final first = await save(
        'EXAMPLE BANK',
        subtype: RecordSubtype.receiveMoney,
      );
      await save(
        'EXAMPLE BANK',
        subtype: RecordSubtype.receiveMoney,
        identifier: '999',
      );
      final page = await review.previewPage(
        scope: CategoryReviewScope.incomeSources,
      );
      final plan = await review.previewSimilar([
        page.items.singleWhere((i) => i.record.id == first),
      ]);
      expect(plan, hasLength(2));
      expect((await review.applyReviewed(plan)).applied, 2);
      final summary = await InsightsRepository(
        db,
      ).watch(FinancialPeriod.month(DateTime(2026, 9))).first;
      expect(summary.incomeCategories.single.name, 'Financial institutions');
      expect(summary.incomeCategories.single.count, 2);
    },
  );
  test(
    'chosen category propagates to similar as manual and stays protected',
    () async {
      await save('COOLMART SUPERMARKET');
      await save('COOLMART SUPERMARKET', identifier: 'different');
      final page = await review.previewPage();
      final choice = page.items.first.chooseCategory(
        'builtin.expense.shopping',
        'Shopping',
      );
      final plan = await review.previewSimilar([choice]);
      expect(plan, hasLength(2));
      expect((await review.applyReviewed(plan)).applied, 2);
      for (final row in await db.select(db.recordCategoryAssignments).get()) {
        expect(row.categoryId, 'builtin.expense.shopping');
        expect(row.origin, 'manual');
      }
      expect(await review.removeAutomatic(), 0);
    },
  );
  test(
    'similar group expands past a review page and rechecks manual edits after preview',
    () async {
      for (var i = 0; i < 61; i++) {
        await save('COOLMART SUPERMARKET', identifier: 'merchant-$i');
      }
      final page = await review.previewPage();
      expect(page.items, hasLength(20));
      final plan = await review.previewSimilar([page.items.first]);
      expect(plan, hasLength(61));
      await categories.assign(
        recordId: plan.last.record.id!,
        categoryId: 'builtin.expense.other',
      );
      final result = await review.applyReviewed(plan);
      expect(result.applied, 60);
      expect(result.changedSincePreview, 1);
    },
  );
  test(
    'cyber cafes are not dining and confirmed names categorize future imports',
    () async {
      final cyber = await save('CITY CYBER CAFE');
      final item = (await review.previewPage()).items.single;
      expect(item.suggestion!.categoryId, 'builtin.expense.other');
      await review.applyReviewed([item], remember: true);
      final future = await save('City Cyber Cafe', identifier: 'new-id');
      expect(
        (await categories.getAssignment(future))!.categoryId,
        'builtin.expense.other',
      );
      expect(
        (await categories.getAssignment(future))!.origin,
        CategoryAssignmentOrigin.ruleDerived,
      );
      expect(
        (await categories.getAssignment(cyber))!.categoryId,
        'builtin.expense.other',
      );
    },
  );
  test(
    'airtime bulk groups missing and different parties, preserves edits and handles future imports',
    () async {
      await records.save(record(RecordSubtype.airtimePurchase, 20));
      await save('DIFFERENT RECIPIENT', subtype: RecordSubtype.airtimeTopUp);
      final protected = await save(
        'OTHER PHONE',
        subtype: RecordSubtype.airtimePurchase,
      );
      await categories.assign(
        recordId: protected,
        categoryId: 'builtin.expense.other',
      );
      await save('UNRELATED SHOP');
      final page = await review.previewPage();
      final seed = page.items.firstWhere(
        (i) => i.record.subtype == RecordSubtype.airtimePurchase,
      );
      final plan = await review.previewSimilar([seed]);
      expect(plan, hasLength(2));
      expect((await review.applyReviewed(plan, remember: true)).applied, 2);
      expect(
        (await categories.getAssignment(protected))!.categoryId,
        'builtin.expense.other',
      );
      await records.save(record(RecordSubtype.airtimeTopUp, 30));
      final future = (await db.select(db.financialRecords).get()).last.id;
      expect(
        (await categories.getAssignment(future))!.categoryId,
        'builtin.expense.airtime',
      );
      expect(
        (await categories.getAssignment(future))!.origin,
        CategoryAssignmentOrigin.ruleDerived,
      );
    },
  );
  test(
    'KNEC is a government source and via does not invent payer nationality or salary',
    () async {
      final knec = await save(
        'KNEC',
        subtype: RecordSubtype.receiveMoney,
        type: PartyType.person,
      );
      final routed = await save(
        'KNEC VIA EXAMPLE BANK',
        subtype: RecordSubtype.receiveMoney,
      );
      final unknown = await save(
        'PAYMENT VIA EXAMPLE BANK',
        subtype: RecordSubtype.receiveMoney,
      );
      final company = await save(
        'EXAMPLE LTD VIA EXAMPLE BANK',
        subtype: RecordSubtype.receiveMoney,
      );
      final page = await review.previewPage(
        scope: CategoryReviewScope.incomeSources,
      );
      for (final id in [knec, routed]) {
        final item = page.items.singleWhere((i) => i.record.id == id);
        expect(
          item.suggestion!.categoryId,
          'source.income.governmentInstitution',
        );
      }
      expect(
        page.items.singleWhere((i) => i.record.id == unknown).suggestion,
        isNull,
      );
      expect(
        page.items
            .singleWhere((i) => i.record.id == company)
            .suggestion!
            .categoryId,
        'source.income.organization',
      );
      final result = await review.applyReviewed([
        page.items.singleWhere((i) => i.record.id == knec),
      ]);
      expect(result.applied, 1);
      expect(
        (await categories.getAssignment(knec))!.categoryId,
        'source.income.governmentInstitution',
      );
    },
  );
}
