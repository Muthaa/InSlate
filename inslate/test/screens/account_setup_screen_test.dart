import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/core/theme/app_theme.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/models/financial_instrument.dart';
import 'package:inslate/providers/database_provider.dart';
import 'package:inslate/repositories/financial_instruments_repository.dart';
import 'package:inslate/repositories/instrument_mappings_repository.dart';
import 'package:inslate/screens/instruments/account_setup_screen.dart';

void main() {
  late AppDatabase db;
  setUp(() => db = AppDatabase.forTesting(NativeDatabase.memory()));
  tearDown(() => db.close());
  Future<void> open(WidgetTester tester, {bool large = false}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [databaseProvider.overrideWithValue(db)],
        child: MaterialApp(
          theme: AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
            child: child!,
          ),
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                child: const Text('Open setup'),
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<FinancialInstrument>(
                    builder: (_) => const AccountSetupScreen(
                      suggestedName: 'My savings',
                      suggestedProvider: 'Example',
                      suggestedReference: 'ACCOUNT12345',
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open setup'));
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    if (finder.evaluate().isEmpty) {
      await tester.scrollUntilVisible(
        finder,
        200,
        scrollable: find
            .descendant(
              of: find.byType(AccountSetupScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  final next = find.byKey(const ValueKey('setup.continue'));
  testWidgets(
    'three steps require ownership and leave no draft writes before final save',
    (tester) async {
      await open(tester);
      await tap(tester, next);
      expect(
        find.text('Confirm that this account belongs to you.'),
        findsOneWidget,
      );
      await tap(tester, find.byType(CheckboxListTile));
      await tap(tester, next);
      expect(find.text('Step 2 of 3 · Purpose'), findsOneWidget);
      await tap(tester, next);
      expect(find.text('Step 3 of 3 · Review'), findsOneWidget);
      expect(find.textContaining('No matching history.'), findsOneWidget);
      expect(await FinancialInstrumentsRepository(db).list(), isEmpty);
      await tap(tester, next);
      final account = (await FinancialInstrumentsRepository(db).list()).single;
      expect(
        (await InstrumentMappingsRepository(
          db,
        ).list(account.id)).single.reference,
        'account12345',
      );
      expect(find.text('Open setup'), findsOneWidget);
    },
  );
  testWidgets('shared reference saves account without automatic matching', (
    tester,
  ) async {
    await open(tester);
    await tap(tester, find.byType(CheckboxListTile));
    await tap(tester, next);
    await tap(tester, find.byType(CheckboxListTile));
    await tap(tester, next);
    expect(find.textContaining('Automatic matching is off.'), findsOneWidget);
    await tap(tester, next);
    final account = (await FinancialInstrumentsRepository(db).list()).single;
    expect(await InstrumentMappingsRepository(db).list(account.id), isEmpty);
  });
  testWidgets(
    'cancelled draft has no persisted registration; large text fits',
    (tester) async {
      await open(tester, large: true);
      await tap(tester, find.byType(CheckboxListTile));
      await tap(tester, next);
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(await FinancialInstrumentsRepository(db).list(), isEmpty);
    },
  );
}
