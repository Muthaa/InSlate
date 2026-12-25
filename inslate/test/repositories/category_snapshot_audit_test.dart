import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/repositories/category_review_repository.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/services/automatic_category_matcher.dart';

void main() {
  final input = Platform.environment['INSLATE_CATEGORY_AUDIT_COPY'];
  final output = Platform.environment['INSLATE_CATEGORY_AUDIT_REPORT'];
  test(
    'audit private snapshot copy without applying category assignments',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase(File(input!)));
      try {
        Future<Map<String, dynamic>> totals() async =>
            (await db
                    .customSelect(
                      'SELECT COUNT(*) AS records, SUM(amount) AS principal, SUM(transaction_cost) AS fees, MAX(id) AS max_id FROM financial_records',
                    )
                    .getSingle())
                .data;
        final before = await totals();
        final assignmentsBefore =
            (await db
                    .customSelect(
                      'SELECT COUNT(*) AS n FROM record_category_assignments',
                    )
                    .getSingle())
                .read<int>('n');
        final repo = CategoryReviewRepository(db);
        final audit = await repo.audit();
        final samples = <String, List<Map<String, Object>>>{};
        final mapper = FinancialRecordsRepository(db);
        var cursor = 0;
        while (true) {
          final rows =
              await (db.select(db.financialRecords)
                    ..where((r) => r.id.isBiggerThanValue(cursor))
                    ..orderBy([(r) => OrderingTerm.asc(r.id)])
                    ..limit(250))
                  .get();
          if (rows.isEmpty) break;
          for (final row in rows) {
            final record = mapper.toDomain(row);
            final match = const AutomaticCategoryMatcher().match(record);
            final source = const AutomaticCategoryMatcher().assessIncomeSource(
              record,
            );
            final key =
                match?.categoryId ??
                (source == null ? null : 'source.${source.hint.name}');
            if (key == null) continue;
            final list = samples.putIfAbsent(key, () => []);
            if (list.length >= 3) continue;
            list.add({
              'sample': '$key.${list.length + 1}',
              'proposal_or_source': key,
              'evidence': match?.evidenceLabel ?? 'Unverified source hint',
              'reason': match?.reason ?? source!.reason,
              'automatic_eligible_if_opted_in':
                  match?.mayApplyAutomatically ?? false,
              'purpose_assignment_from_income_source': false,
              'ground_truth':
                  'not independently labelled; requires user review',
            });
          }
          cursor = rows.last.id;
        }
        expect(await totals(), before);
        expect(
          (await db
                  .customSelect(
                    'SELECT COUNT(*) AS n FROM record_category_assignments',
                  )
                  .getSingle())
              .read<int>('n'),
          assignmentsBefore,
        );
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        if (output != null) {
          await File(output).writeAsString(
            const JsonEncoder.withIndent('  ').convert({
              'source':
                  'older saved repo snapshot, migrated only in a private copy; not current phone data',
              'coverage': audit.toJson(),
              'samples': samples.values.expand((s) => s).toList(),
              'financial_records_unchanged': true,
              'assignments_created_by_audit': 0,
              'accuracy':
                  'not measured: no independently labelled transaction purposes',
              'privacy':
                  'no SMS text, party names, phone numbers, amounts or record IDs exported',
            }),
          );
        }
      } finally {
        await db.close();
      }
    },
    skip: input == null,
  );
}
