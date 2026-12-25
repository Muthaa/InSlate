import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:inslate/core/theme/app_theme.dart';
import 'package:inslate/core/enums/account_type.dart';
import 'package:inslate/core/enums/record_subtype.dart';
import 'package:inslate/core/enums/party_type.dart';
import 'package:inslate/database/app_database.dart';
import 'package:inslate/models/party.dart';
import 'package:inslate/models/balance_observation.dart';
import 'package:inslate/providers/database_provider.dart';
import 'package:inslate/providers/balance_evidence_provider.dart';
import 'package:inslate/repositories/financial_records_repository.dart';
import 'package:inslate/screens/profile/profile_overview_screen.dart';
import 'package:inslate/screens/instruments/account_setup_screen.dart';
import '../helpers/widget_capture.dart';
import '../services/financial_summary_service_test.dart' show record;

void main() {
  testWidgets(
    'capture profile and three-step setup with synthetic data',
    (tester) async {
      tester.view.physicalSize = const Size(430, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await loadCaptureFonts(tester);
      SharedPreferences.setMockInitialValues({'local_display_name': 'Phil'});
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      final boundary = GlobalKey();
      final observations = [
        for (final entry in [
          (AccountType.mpesa, 125050),
          (AccountType.mshwariSavings, 485000),
          (AccountType.kcbMpesa, 0),
        ])
          SmsWalletBalance(
            BalanceObservation(
              id: entry.$1.name,
              currency: 'KES',
              amountMinor: entry.$2,
              accountId: null,
              revision: 0,
              kind: BalanceKind.reported,
              subjectFamily: entry.$1,
              asOf: DateTime(2026, 12, 25, 10, 24),
              createdAt: DateTime(2026, 12, 25),
              origin: 'sms_reported',
            ),
            1,
          ),
      ];
      Future<void> open(Widget screen) async {
        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              databaseProvider.overrideWithValue(db),
              smsWalletBalancesProvider.overrideWith(
                (ref) async => observations,
              ),
            ],
            child: RepaintBoundary(
              key: boundary,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: AppTheme.light(),
                home: screen,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      try {
        await open(const ProfileOverviewScreen());
        await captureWidget(tester, boundary, 'profile-balances-hidden');
        for (final name in ['M-PESA', 'M-Shwari', 'KCB M-PESA']) {
          await tester.tap(find.byTooltip('Show $name balance'));
        }
        await tester.pumpAndSettle();
        await captureWidget(tester, boundary, 'profile-balances-visible');
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        for (var i = 0; i < 3; i++) {
          await FinancialRecordsRepository(db).save(
            record(
              RecordSubtype.payBill,
              (i + 1) * 100.0,
              date: DateTime(2026, 12, 25, 9, i),
              party: const Party(
                name: 'Example Savings',
                type: PartyType.business,
                account: 'ACCOUNT12345',
              ),
            ),
          );
        }
        await open(
          const AccountSetupScreen(
            suggestedName: 'My savings',
            suggestedProvider: 'Example Savings',
            suggestedReference: 'ACCOUNT12345',
          ),
        );
        await captureWidget(tester, boundary, 'account-setup-step-1');
        Future<void> tap(Finder finder) async {
          if (finder.evaluate().isEmpty) {
            await tester.scrollUntilVisible(finder, 150);
          }
          await tester.ensureVisible(finder);
          await tester.pumpAndSettle();
          await tester.tap(finder);
          await tester.pumpAndSettle();
        }

        await tap(find.byType(CheckboxListTile));
        await tap(find.byKey(const ValueKey('setup.continue')));
        await captureWidget(tester, boundary, 'account-setup-step-2');
        await tap(find.byKey(const ValueKey('setup.purpose')));
        await tester.tap(find.text('Savings').last);
        await tester.pumpAndSettle();
        await tap(find.byKey(const ValueKey('setup.continue')));
        await captureWidget(tester, boundary, 'account-setup-step-3');
        expect(tester.takeException(), isNull);
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await db.close();
      }
    },
    skip: Platform.environment['SLATE_CAPTURE_DIR'] == null,
  );
}
