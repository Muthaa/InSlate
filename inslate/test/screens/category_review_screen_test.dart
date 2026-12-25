import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:inslate/core/theme/app_theme.dart';
import 'package:inslate/core/enums/record_subtype.dart';
import 'package:inslate/core/enums/party_type.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/models/party.dart';
import 'package:inslate/models/transaction_category.dart';
import 'package:inslate/providers/database_provider.dart';
import 'package:inslate/providers/app_preferences_provider.dart';
import 'package:inslate/repositories/categories_repository.dart';
import 'package:inslate/repositories/category_review_repository.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/screens/categories/category_review_screen.dart';
import '../helpers/widget_capture.dart';
import '../services/financial_summary_service_test.dart' show record;

void main() {
  late AppDatabase db;
  late CategoriesRepository categories;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    db = AppDatabase.forTesting(NativeDatabase.memory());
    categories = CategoriesRepository(db);
  });
  tearDown(() => db.close());
  Future<void> seed() => FinancialRecordsRepository(db).saveAll([
    record(
      RecordSubtype.buyGoods,
      100,
      party: const Party(name: 'NAIVAS', type: PartyType.business),
    ),
    record(
      RecordSubtype.receiveMoney,
      200,
      party: const Party(name: 'EXAMPLE LTD', type: PartyType.person),
    ),
    record(RecordSubtype.airtimePurchase, 50),
  ]);
  Future<void> open(
    WidgetTester tester, {
    bool large = false,
    bool failPreferences = false,
    GlobalKey? boundary,
  }) async {
    if (!large && tester.view.physicalSize == const Size(800, 600)) {
      tester.view.physicalSize = const Size(430, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
    }
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          if (failPreferences)
            appPreferencesProvider.overrideWith(
              (ref) async => throw StateError('Preference unavailable'),
            ),
        ],
        child: RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: AppTheme.light(),
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(
                context,
              ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
              child: child!,
            ),
            home: const CategoryReviewScreen(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        150,
        scrollable: find.byType(Scrollable).first,
      );
    }
    await Scrollable.ensureVisible(tester.element(finder), alignment: .5);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'preview selects nothing; purpose writes require explicit selected approval',
    (tester) async {
      await seed();
      await open(tester);
      expect(await db.select(db.recordCategoryAssignments).get(), isEmpty);
      await tester.drag(find.byType(ListView).first, const Offset(0, -180));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('review.apply')))
            .onPressed,
        isNull,
      );
      final check = find.text('Select all loaded');
      await tap(tester, check);
      await tap(tester, find.byKey(const ValueKey('review.apply')));
      expect(await db.select(db.recordCategoryAssignments).get(), hasLength(2));
      final incoming = (await db.select(db.financialRecords).get()).firstWhere(
        (r) => r.subtype == 'receiveMoney',
      );
      expect(await categories.getAssignment(incoming.id), isNull);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'automatic setting starts off and changes future mode without assigning history',
    (tester) async {
      await seed();
      await open(tester);
      await tap(tester, find.text('Review settings & information'));
      expect(
        tester
            .widget<SwitchListTile>(
              find.byKey(const ValueKey('review.automatic')),
            )
            .value,
        false,
      );
      await tap(tester, find.byKey(const ValueKey('review.automatic')));
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'automatic_categories_v2_enabled',
        ),
        true,
      );
      expect(await db.select(db.recordCategoryAssignments).get(), isEmpty);
    },
  );
  testWidgets(
    'preference read errors are visible and never enable the future mode',
    (tester) async {
      await seed();
      await open(tester, failPreferences: true);
      await tap(tester, find.text('Review settings & information'));
      expect(find.text('Automatic setting unavailable. Retry'), findsOneWidget);
      final control = tester.widget<SwitchListTile>(
        find.byKey(const ValueKey('review.automatic')),
      );
      expect(control.onChanged, isNull);
      expect(await db.select(db.recordCategoryAssignments).get(), isEmpty);
    },
  );
  testWidgets(
    'bulk undo needs confirmation, disables system mode and preserves manual edits',
    (tester) async {
      await seed();
      final review = CategoryReviewRepository(db);
      await review.applyReviewed((await review.previewPage()).items);
      final assignments = await db.select(db.recordCategoryAssignments).get();
      await categories.assign(
        recordId: assignments.first.financialRecordId,
        categoryId: 'builtin.expense.shopping',
      );
      await open(tester);
      await tap(tester, find.text('Review settings & information'));
      await tap(tester, find.text('Remove system categories'));
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(
        (await db.select(db.recordCategoryAssignments).get()).where(
          (a) => a.origin == 'automatic',
        ),
        hasLength(1),
      );
      await tap(tester, find.text('Remove system categories'));
      await tester.tap(
        find.descendant(
          of: find.byType(Dialog),
          matching: find.widgetWithText(
            FilledButton,
            'Remove system categories',
          ),
        ),
      );
      await tester.pumpAndSettle();
      final remaining = await db.select(db.recordCategoryAssignments).get();
      expect(remaining, hasLength(1));
      expect(remaining.single.origin, CategoryAssignmentOrigin.manual.name);
      expect(
        (await SharedPreferences.getInstance()).getBool(
          'automatic_categories_v2_enabled',
        ),
        false,
      );
    },
  );
  testWidgets(
    'income-source mode shows hints without checkboxes or inferred purposes',
    (tester) async {
      await seed();
      await open(tester);
      await tap(
        tester,
        find.byType(DropdownButtonFormField<CategoryReviewScope>),
      );
      await tester.tap(find.text('Income source categories').last);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('Companies').first);
      expect(find.text('Select all loaded'), findsOneWidget);
      expect(find.textContaining('Companies'), findsWidgets);
      expect(await db.select(db.recordCategoryAssignments).get(), isEmpty);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('choose a category then preview and confirm similar count', (
    tester,
  ) async {
    await seed();
    await open(tester);
    final id = (await db.select(db.financialRecords).get()).first.id;
    await tap(tester, find.byKey(ValueKey('review.choose.$id')));
    await tester.scrollUntilVisible(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Shopping'),
      ),
      100,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(BottomSheet),
        matching: find.text('Shopping'),
      ),
    );
    await tester.pumpAndSettle();
    expect(await categories.getAssignment(id), isNull);
    await tap(
      tester,
      find.widgetWithText(OutlinedButton, 'Apply to all NAIVAS transactions'),
    );
    expect(find.text('Apply to 1 transaction?'), findsOneWidget);
    expect(await categories.getAssignment(id), isNull);
    await tester.tap(
      find.descendant(
        of: find.byType(Dialog),
        matching: find.widgetWithText(FilledButton, 'Apply categories'),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      (await categories.getAssignment(id))!.categoryId,
      'builtin.expense.shopping',
    );
    expect(
      (await categories.getAssignment(id))!.origin,
      CategoryAssignmentOrigin.manual,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('loads six first and preserves selection while scrolling more', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(430, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final records = FinancialRecordsRepository(db);
    for (var i = 0; i < 19; i++) {
      await records.save(
        record(
          RecordSubtype.buyGoods,
          100,
          party: Party(name: 'SHOP $i SUPERMARKET', type: PartyType.business),
        ),
      );
    }
    await open(tester);
    expect(find.text('Next page'), findsNothing);
    await tap(tester, find.text('Select all loaded'));
    expect(find.text('Apply selected (6)'), findsOneWidget);
    final list = find.byKey(const ValueKey('review.transactions'));
    await tester.drag(list, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.text('Apply selected (6)'), findsOneWidget);
    await tap(tester, find.text('Select all loaded'));
    final label = tester
        .widget<Text>(find.textContaining('Apply selected ('))
        .data!;
    final count = int.parse(RegExp(r'\d+').firstMatch(label)!.group(0)!);
    expect(count, inInclusiveRange(12, 19));
    expect(tester.takeException(), isNull);
  });
  testWidgets('large text fits review controls', (tester) async {
    tester.view.physicalSize = const Size(360, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await seed();
    await open(tester, large: true);
    await tester.drag(find.byType(ListView).first, const Offset(0, -300));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });
  testWidgets(
    'capture the read-only default review with synthetic data',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1300);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await loadCaptureFonts(tester);
      await seed();
      final boundary = GlobalKey();
      await open(tester, boundary: boundary);
      await captureWidget(tester, boundary, 'category-review');
      expect(await db.select(db.recordCategoryAssignments).get(), isEmpty);
    },
    skip: Platform.environment['SLATE_CAPTURE_DIR'] == null,
  );
}
