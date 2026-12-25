import 'dart:convert';
import 'package:drift/drift.dart';
import '../database/app_database.dart';
import '../core/enums/transaction_status.dart';
import '../models/financial_records.dart' as domain;
import '../models/transaction_category.dart';
import '../services/automatic_category_matcher.dart';
import '../services/financial_semantics.dart';
import 'categories_repository.dart';
import 'financial_records_repository.dart';

enum CategoryReviewScope { suggestions, incomeSources, systemAssigned }

class CategoryReviewItem {
  final domain.FinancialRecord record;
  final AutomaticCategoryMatch? suggestion;
  final IncomeSourceAssessment? source;
  final String? currentCategoryName, suggestedCategoryName;
  final bool previouslySystemAssigned;
  final bool _groupApproved;
  final bool _userChosen;
  final String _recordSnapshot, _engineVersion;
  const CategoryReviewItem._(
    this.record,
    this.suggestion,
    this.source,
    this.currentCategoryName,
    this.suggestedCategoryName,
    this.previouslySystemAssigned,
    this._recordSnapshot,
    this._engineVersion, [
    this._groupApproved = false,
    this._userChosen = false,
  ]);
  CategoryReviewItem chooseCategory(String id, String name) =>
      CategoryReviewItem._(
        record,
        AutomaticCategoryMatch(id, 'Category selected by you'),
        source,
        currentCategoryName,
        name,
        false,
        _recordSnapshot,
        _engineVersion,
        true,
        true,
      );
  bool get canApply => suggestion != null && !previouslySystemAssigned;
}

class CategoryReviewPage {
  final List<CategoryReviewItem> items;
  final int throughId, nextCursor;
  final bool hasMore;
  const CategoryReviewPage(
    this.items,
    this.throughId,
    this.nextCursor,
    this.hasMore,
  );
}

class CategoryAudit {
  final int scanned,
      eligibleExpenses,
      eligibleIncome,
      protectedAssignments,
      systemAssignments,
      parsedSuggestions,
      merchantSuggestions,
      unmatchedExpenses;
  final Map<IncomeSourceHint, int> incomeSources;
  const CategoryAudit(
    this.scanned,
    this.eligibleExpenses,
    this.eligibleIncome,
    this.protectedAssignments,
    this.systemAssignments,
    this.parsedSuggestions,
    this.merchantSuggestions,
    this.unmatchedExpenses,
    this.incomeSources,
  );
  Map<String, Object> toJson() => {
    'scanned': scanned,
    'eligible_expenses': eligibleExpenses,
    'eligible_income': eligibleIncome,
    'protected_assignments': protectedAssignments,
    'existing_system_assignments': systemAssignments,
    'parsed_purpose_suggestions': parsedSuggestions,
    'merchant_name_suggestions': merchantSuggestions,
    'unmatched_expenses': unmatchedExpenses,
    'income_source_hints': {
      for (final e in incomeSources.entries) e.key.name: e.value,
    },
  };
}

class CategoryReviewApplyResult {
  final int applied, changedSincePreview;
  const CategoryReviewApplyResult(this.applied, this.changedSincePreview);
}

typedef _ReviewContext = ({
  Map<String, StoredCategory> categories,
  Map<(String, String), StoredCategoryRule> rules,
});

/// Read-only, bounded review. Purpose writes require explicit selected items,
/// revalidation and confirmation; source hints are never category assignments.
class CategoryReviewRepository {
  final AppDatabase database;
  CategoryReviewRepository(this.database);
  static const _matcher = AutomaticCategoryMatcher();

  static const sourceNames = {
    'source.income.person': 'People',
    'source.income.governmentInstitution': 'Government institutions',
    'source.income.organization': 'Companies',
    'source.income.financialInstitution': 'Financial institutions',
  };
  AutomaticCategoryMatch? _proposal(domain.FinancialRecord record) {
    final source = _matcher.assessIncomeSource(record);
    if (source != null && source.hint != IncomeSourceHint.unknown) {
      return AutomaticCategoryMatch(
        'source.income.${source.hint.name}',
        source.reason,
      );
    }
    return _matcher.match(record);
  }

  String? _name(String id, _ReviewContext context) =>
      context.categories[id]?.displayName ?? sourceNames[id];

  Future<_ReviewContext> _context() async {
    final categories = {
      for (final c in await database.categoriesDao.getCategories()) c.id: c,
    };
    final rules = {
      for (final r in await database.select(database.categoryRules).get())
        if (categories[r.categoryId]?.isHidden == false &&
            categories[r.categoryId]?.kind == r.kind)
          (r.identityKey, r.kind): r,
    };
    return (categories: categories, rules: rules);
  }

  String? _kind(domain.FinancialRecord record) =>
      record.status != TransactionStatus.successful ||
          FinancialSemantics.isExpenseReversal(record)
      ? null
      : switch (const FinancialSemantics().classify(record)) {
          MovementClass.expense => 'expense',
          MovementClass.income => 'income',
          _ => null,
        };
  bool _userRule(domain.FinancialRecord record, _ReviewContext context) =>
      context.rules.containsKey((
        CategoriesRepository.ruleIdentity(record),
        _kind(record),
      )) ||
      context.rules.containsKey((
        CategoriesRepository.confirmedNameIdentity(record),
        _kind(record),
      ));
  bool _available(AutomaticCategoryMatch? match, _ReviewContext context) =>
      match != null &&
      (context.categories[match.categoryId] != null
          ? context.categories[match.categoryId]!.isHidden == false
          : sourceNames.containsKey(match.categoryId));

  Future<int> _upper() async =>
      (await database
              .customSelect(
                'SELECT COALESCE(MAX(id),0) AS id FROM financial_records',
              )
              .getSingle())
          .read<int>('id');

  Future<Map<int, StoredCategoryAssignment>> _assignments(
    List<FinancialRecord> rows,
  ) async => {
    for (final a in await (database.select(
      database.recordCategoryAssignments,
    )..where((a) => a.financialRecordId.isIn(rows.map((r) => r.id)))).get())
      a.financialRecordId: a,
  };

  Future<List<FinancialRecord>> _batch(int after, int through) =>
      (database.select(database.financialRecords)
            ..where(
              (r) =>
                  r.id.isBiggerThanValue(after) &
                  r.id.isSmallerOrEqualValue(through),
            )
            ..orderBy([(r) => OrderingTerm.asc(r.id)])
            ..limit(250))
          .get();

  Future<CategoryReviewPage> previewPage({
    CategoryReviewScope scope = CategoryReviewScope.suggestions,
    int afterId = 0,
    int? throughId,
    int limit = 20,
  }) => database.transaction(() async {
    if (afterId < 0 || limit < 1 || limit > 50) {
      throw ArgumentError('Invalid review page.');
    }
    final upper = throughId ?? await _upper();
    final context = await _context();
    final mapper = FinancialRecordsRepository(database);
    final items = <CategoryReviewItem>[];
    var cursor = afterId;
    while (cursor < upper && items.length < limit) {
      final rows = await _batch(cursor, upper);
      if (rows.isEmpty) break;
      final assignments = await _assignments(rows);
      for (final row in rows) {
        cursor = row.id;
        final record = mapper.toDomain(row);
        final old = assignments[row.id];
        final system = old?.origin == CategoryAssignmentOrigin.automatic.name;
        final match = _proposal(record);
        final source = _matcher.assessIncomeSource(record);
        final canSuggest =
            old == null &&
            !_userRule(record, context) &&
            _available(match, context);
        final include = switch (scope) {
          CategoryReviewScope.suggestions =>
            canSuggest && _kind(record) == 'expense',
          CategoryReviewScope.incomeSources =>
            source != null && old == null && !_userRule(record, context),
          CategoryReviewScope.systemAssigned => system,
        };
        if (include) {
          items.add(
            CategoryReviewItem._(
              record,
              canSuggest ? match : null,
              source,
              context.categories[old?.categoryId]?.displayName,
              canSuggest ? _name(match!.categoryId, context) : null,
              system,
              jsonEncode(row.toJson()),
              AutomaticCategoryMatcher.version,
            ),
          );
        }
        if (items.length == limit) break;
      }
    }
    final more =
        await (database.select(database.financialRecords)
              ..where(
                (r) =>
                    r.id.isBiggerThanValue(cursor) &
                    r.id.isSmallerOrEqualValue(upper),
              )
              ..limit(1))
            .getSingleOrNull();
    return CategoryReviewPage(
      List.unmodifiable(items),
      upper,
      cursor,
      more != null,
    );
  });

  Future<CategoryAudit> audit({int? throughId}) => database.transaction(
    () async {
      final upper = throughId ?? await _upper(), context = await _context();
      final mapper = FinancialRecordsRepository(database);
      var cursor = 0,
          scanned = 0,
          expenses = 0,
          income = 0,
          protected = 0,
          system = 0,
          parsed = 0,
          merchants = 0,
          unmatched = 0;
      final sources = <IncomeSourceHint, int>{};
      while (cursor < upper) {
        final rows = await _batch(cursor, upper);
        if (rows.isEmpty) break;
        final assignments = await _assignments(rows);
        for (final row in rows) {
          scanned++;
          final record = mapper.toDomain(row), old = assignments[row.id];
          final kind = _kind(record);
          if (kind == 'expense') expenses++;
          if (kind == 'income') income++;
          if (old?.origin == CategoryAssignmentOrigin.automatic.name) {
            system++;
          } else if (old != null || _userRule(record, context)) {
            protected++;
          }
          final source = _matcher.assessIncomeSource(record);
          if (source != null) {
            sources.update(source.hint, (n) => n + 1, ifAbsent: () => 1);
          }
          if (kind == 'expense' && old == null && !_userRule(record, context)) {
            final match = _proposal(record);
            if (!_available(match, context)) {
              unmatched++;
            } else if (match!.mayApplyAutomatically) {
              parsed++;
            } else {
              merchants++;
            }
          }
        }
        cursor = rows.last.id;
      }
      return CategoryAudit(
        scanned,
        expenses,
        income,
        protected,
        system,
        parsed,
        merchants,
        unmatched,
        Map.unmodifiable(sources),
      );
    },
  );

  Future<CategoryReviewApplyResult> applyReviewed(
    List<CategoryReviewItem> selected, {
    bool remember = false,
  }) => database.transaction(() async {
    final context = await _context(),
        mapper = FinancialRecordsRepository(database);
    var applied = 0, changed = 0;
    final seen = <int>{};
    for (final item in selected) {
      final id = item.record.id;
      if (id == null || !seen.add(id)) continue;
      final row = await (database.select(
        database.financialRecords,
      )..where((r) => r.id.equals(id))).getSingleOrNull();
      final old = await database.categoriesDao.getAssignment(id);
      if (row == null ||
          old != null ||
          item._engineVersion != AutomaticCategoryMatcher.version ||
          jsonEncode(row.toJson()) != item._recordSnapshot ||
          item.suggestion == null) {
        changed++;
        continue;
      }
      final record = mapper.toDomain(row),
          current = item._groupApproved ? item.suggestion : _proposal(record);
      if (_userRule(record, context) ||
          !_available(current, context) ||
          (context.categories[current?.categoryId]?.kind ??
                  (sourceNames.containsKey(current?.categoryId)
                      ? 'income'
                      : null)) !=
              _kind(record) ||
          current!.categoryId != item.suggestion!.categoryId ||
          _name(current.categoryId, context) != item.suggestedCategoryName) {
        changed++;
        continue;
      }
      if (sourceNames.containsKey(current.categoryId)) {
        await database
            .into(database.transactionCategories)
            .insert(
              TransactionCategoriesCompanion.insert(
                id: current.categoryId,
                displayName: sourceNames[current.categoryId]!,
                kind: 'income',
                isBuiltIn: const Value(true),
              ),
              mode: InsertMode.insertOrIgnore,
            );
      }
      await database
          .into(database.recordCategoryAssignments)
          .insert(
            RecordCategoryAssignmentsCompanion.insert(
              financialRecordId: id,
              categoryId: Value(current.categoryId),
              origin: item._userChosen
                  ? CategoryAssignmentOrigin.manual.name
                  : CategoryAssignmentOrigin.automatic.name,
              assignedAt: Value(DateTime.now()),
            ),
          );
      if (remember) {
        final key = CategoriesRepository.confirmedNameIdentity(record);
        if (key != null) {
          await database
              .into(database.categoryRules)
              .insert(
                CategoryRulesCompanion.insert(
                  identityKey: key,
                  kind: _kind(record)!,
                  categoryId: current.categoryId,
                ),
                onConflict: DoUpdate(
                  (_) => CategoryRulesCompanion(
                    categoryId: Value(current.categoryId),
                  ),
                  target: [
                    database.categoryRules.identityKey,
                    database.categoryRules.kind,
                  ],
                ),
              );
        }
      }
      applied++;
    }
    return CategoryReviewApplyResult(applied, changed);
  });

  String? merchantGroup(domain.FinancialRecord record) {
    if (_matcher.match(record)?.mayApplyAutomatically == true) {
      return 'expense:parsed-airtime';
    }
    final name = record.party?.name
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    if (name != null && name.isNotEmpty) return '${_kind(record)}:$name';
    final identity = CategoriesRepository.ruleIdentity(record);
    return identity == null ? null : '${_kind(record)}:$identity';
  }

  /// A read-only, fixed preview; applying revalidates every row atomically.
  Future<List<CategoryReviewItem>> previewSimilar(
    List<CategoryReviewItem> selected,
  ) => database.transaction(() async {
    final groups = <String, CategoryReviewItem>{};
    for (final item in selected) {
      final stored = await (database.select(
        database.financialRecords,
      )..where((r) => r.id.equals(item.record.id ?? -1))).getSingleOrNull();
      if (stored == null ||
          jsonEncode(stored.toJson()) != item._recordSnapshot ||
          item._engineVersion != AutomaticCategoryMatcher.version) {
        throw StateError('Selection changed. Refresh the review.');
      }
      if (await database.categoriesDao.getAssignment(item.record.id ?? -1) !=
          null) {
        throw StateError('Selection already assigned. Refresh the review.');
      }
      final key = merchantGroup(item.record);
      if (key == null || item.suggestion == null) continue;
      if (groups[key]?.suggestion?.categoryId != null &&
          groups[key]!.suggestion!.categoryId != item.suggestion!.categoryId) {
        throw ArgumentError('Choose one category per merchant.');
      }
      groups[key] = item;
    }
    final context = await _context(),
        mapper = FinancialRecordsRepository(database);
    final upper = await _upper();
    final result = <CategoryReviewItem>[];
    var cursor = 0;
    while (cursor < upper) {
      final rows = await _batch(cursor, upper);
      if (rows.isEmpty) break;
      final assignments = await _assignments(rows);
      for (final row in rows) {
        final record = mapper.toDomain(row),
            seed = groups[merchantGroup(mapper.toDomain(row))];
        if (seed == null ||
            assignments.containsKey(row.id) ||
            _userRule(record, context) ||
            _kind(record) == null) {
          continue;
        }
        result.add(
          CategoryReviewItem._(
            record,
            seed.suggestion,
            _matcher.assessIncomeSource(record),
            null,
            seed.suggestedCategoryName,
            false,
            jsonEncode(row.toJson()),
            AutomaticCategoryMatcher.version,
            true,
            seed._userChosen,
          ),
        );
      }
      cursor = rows.last.id;
    }
    return result;
  });

  Future<CategoryReviewApplyResult> applyReviewedSimilar(
    List<CategoryReviewItem> selected,
  ) async => applyReviewed(await previewSimilar(selected));

  /// Explicit bulk removal affects only system provenance, including legacy
  /// v1 assignments. It never removes manual choices, clears or user-rule rows.
  Future<int> removeAutomatic() => database.transaction(
    () =>
        (database.delete(database.recordCategoryAssignments)..where(
              (a) => a.origin.equals(CategoryAssignmentOrigin.automatic.name),
            ))
            .go(),
  );
}
