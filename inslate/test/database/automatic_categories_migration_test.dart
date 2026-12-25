import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/core/enums/record_subtype.dart';
import 'package:inslate/models/transaction_category.dart';
import 'package:inslate/repositories/categories_repository.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import '../services/financial_summary_service_test.dart' show record;

void main() {
  test(
    'v11 to v12 preserves all old assignments, rules and financial records',
    () async {
      final directory = await Directory.systemTemp.createTemp('inslate_v12_');
      final file = File('${directory.path}/migration.db');
      var db = AppDatabase.forTesting(NativeDatabase(file));
      try {
        final records = FinancialRecordsRepository(db);
        final categories = CategoriesRepository(db);
        for (var i = 0; i < 3; i++) {
          await records.save(
            record(RecordSubtype.buyGoods, 100 + i.toDouble()),
          );
        }
        final rows = await db.financialRecordsDao.getAllRecords();
        await categories.assign(
          recordId: rows[0].id,
          categoryId: 'builtin.expense.food',
        );
        await categories.assign(
          recordId: rows[1].id,
          categoryId: 'builtin.expense.transport',
          origin: CategoryAssignmentOrigin.ruleDerived,
        );
        await categories.removeAssignment(rows[2].id);
        final before = (await db.select(db.recordCategoryAssignments).get())
            .map((r) => r.toJson())
            .toList();
        final financial = (await db.financialRecordsDao.getAllRecords())
            .map((r) => r.toJson())
            .toList();
        await db.customStatement(
          'ALTER TABLE record_category_assignments RENAME TO old_assignments',
        );
        await db.customStatement(
          "CREATE TABLE record_category_assignments (financial_record_id INTEGER NOT NULL PRIMARY KEY REFERENCES financial_records(id) ON DELETE CASCADE, category_id TEXT REFERENCES transaction_categories(id) ON DELETE CASCADE, origin TEXT NOT NULL CHECK(origin IN ('manual','ruleDerived','manualUncategorized')), rule_id INTEGER REFERENCES category_rules(id) ON DELETE SET NULL, assigned_at INTEGER NOT NULL DEFAULT (strftime('%s',CURRENT_TIMESTAMP)), CHECK((origin='manualUncategorized' AND category_id IS NULL AND rule_id IS NULL) OR (origin IN ('manual','ruleDerived') AND category_id IS NOT NULL)), CHECK(origin='ruleDerived' OR rule_id IS NULL)) WITHOUT ROWID",
        );
        await db.customStatement(
          'INSERT INTO record_category_assignments SELECT * FROM old_assignments',
        );
        await db.customStatement('DROP TABLE old_assignments');
        await db.customStatement('PRAGMA user_version=11');
        await db.close();
        db = AppDatabase.forTesting(NativeDatabase(file));
        expect(
          (await db.select(db.recordCategoryAssignments).get())
              .map((r) => r.toJson())
              .toList(),
          before,
        );
        expect(
          (await db.financialRecordsDao.getAllRecords())
              .map((r) => r.toJson())
              .toList(),
          financial,
        );
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        final reopened = CategoriesRepository(db);
        expect(
          (await reopened.getAssignment(rows[2].id))!.origin,
          CategoryAssignmentOrigin.manualUncategorized,
        );
        await reopened.assign(
          recordId: rows[0].id,
          categoryId: 'builtin.expense.food',
          origin: CategoryAssignmentOrigin.automatic,
        );
        expect(
          (await reopened.getAssignment(rows[0].id))!.origin,
          CategoryAssignmentOrigin.manual,
        );
        await FinancialRecordsRepository(
          db,
        ).save(record(RecordSubtype.airtimePurchase, 10));
        final newest = (await db.financialRecordsDao.getAllRecords()).last.id;
        expect(
          (await reopened.getAssignment(newest))!.origin,
          CategoryAssignmentOrigin.automatic,
        );
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
  );
}
