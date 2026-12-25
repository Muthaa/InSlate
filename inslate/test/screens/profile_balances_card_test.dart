import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:inslate/core/theme/app_theme.dart';
import 'package:inslate/core/enums/account_type.dart';
import 'package:inslate/models/balance_observation.dart';
import 'package:inslate/providers/balance_evidence_provider.dart';
import 'package:inslate/screens/profile/profile_balances_card.dart';

SmsWalletBalance balance(
  AccountType type,
  int minor, {
  String currency = 'KES',
  BalanceKind kind = BalanceKind.reported,
}) => SmsWalletBalance(
  BalanceObservation(
    id: type.name,
    currency: currency,
    amountMinor: minor,
    accountId: null,
    revision: 0,
    kind: kind,
    subjectFamily: type,
    asOf: DateTime(2026, 12, 25, 10),
    createdAt: DateTime(2026, 12, 25),
    origin: 'sms_reported',
  ),
  1,
);

void main() {
  Future<void> open(
    WidgetTester tester,
    List<SmsWalletBalance> values, {
    bool large = false,
    bool dark = false,
  }) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          smsWalletBalancesProvider.overrideWith((ref) async => values),
        ],
        child: MaterialApp(
          theme: dark ? AppTheme.dark() : AppTheme.light(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(large ? 2 : 1)),
            child: child!,
          ),
          home: const Scaffold(
            body: SingleChildScrollView(
              child: Padding(
                padding: EdgeInsets.all(16),
                child: ProfileBalancesCard(),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'account toggles are independent; zero, missing and privacy states stay correct',
    (tester) async {
      await open(tester, [
        balance(AccountType.mpesa, 123456),
        balance(AccountType.mshwariSavings, 0),
        balance(AccountType.kcbMpesa, 99999, currency: 'USD'),
        balance(
          AccountType.mshwariLoan,
          88888,
          kind: BalanceKind.outstandingDebt,
        ),
      ]);
      expect(find.text('••••'), findsNWidgets(3));
      expect(find.textContaining('1,234.56'), findsNothing);
      expect(find.textContaining('Latest recorded SMS'), findsNothing);
      expect(find.textContaining('As of'), findsNothing);
      expect(find.text('Observed balances'), findsNothing);
      expect(find.byIcon(Icons.account_balance_wallet_outlined), findsNothing);
      for (final name in ['M-PESA', 'M-Shwari', 'KCB M-PESA']) {
        final label = tester.getRect(find.text(name));
        final icon = tester.getRect(
          find.descendant(
            of: find.byTooltip('Show $name balance'),
            matching: find.byIcon(Icons.visibility_outlined),
          ),
        );
        expect(icon.left, greaterThanOrEqualTo(label.right));
        expect((icon.center.dy - label.center.dy).abs(), lessThan(1));
      }
      await tester.tap(find.byTooltip('Show M-PESA balance'));
      await tester.pumpAndSettle();
      expect(find.text('KSh 1,234.56'), findsOneWidget);
      expect(find.text('••••'), findsNWidgets(2));
      expect(find.byTooltip('Show M-Shwari balance'), findsOneWidget);
      expect(find.byTooltip('Show KCB M-PESA balance'), findsOneWidget);
      await tester.tap(find.byTooltip('Show M-Shwari balance'));
      await tester.tap(find.byTooltip('Show KCB M-PESA balance'));
      await tester.pumpAndSettle();
      expect(find.text('KSh 0.00'), findsOneWidget);
      expect(find.text('Not recorded'), findsOneWidget);
      await tester.tap(find.byTooltip('Hide M-PESA balance'));
      await tester.pumpAndSettle();
      expect(find.text('••••'), findsOneWidget);
      expect(find.text('KSh 0.00'), findsOneWidget);
      expect(find.byTooltip('Hide M-Shwari balance'), findsOneWidget);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pumpAndSettle();
      expect(find.text('••••'), findsNWidgets(3));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.text('••••'), findsNWidgets(3));
    },
  );
  for (final dark in [false, true]) {
    testWidgets(
      'large text and ${dark ? 'dark' : 'light'} theme do not overflow',
      (tester) async {
        tester.view.physicalSize = const Size(360, 1000);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        await open(tester, [], large: true, dark: dark);
        expect(tester.takeException(), isNull);
        expect(find.text('M-PESA'), findsOneWidget);
        expect(find.text('M-Shwari'), findsOneWidget);
        expect(find.text('KCB M-PESA'), findsOneWidget);
      },
    );
  }
}
