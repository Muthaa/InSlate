import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_theme.dart';
import '../../core/enums/account_type.dart';
import '../../models/balance_observation.dart';
import '../../providers/balance_evidence_provider.dart';
import '../instruments/sms_balance_history_screen.dart';

/// Latest SMS evidence only. Never sums balances or substitutes debt/manual data.
class ProfileBalancesCard extends ConsumerStatefulWidget {
  const ProfileBalancesCard({super.key});
  @override
  ConsumerState<ProfileBalancesCard> createState() => _ProfileBalancesState();
}

class _ProfileBalancesState extends ConsumerState<ProfileBalancesCard>
    with WidgetsBindingObserver {
  final _visible = <AccountType>{};
  static const _wallets = [
    (AccountType.mpesa, 'M-PESA'),
    (AccountType.mshwariSavings, 'M-Shwari'),
    (AccountType.kcbMpesa, 'KCB M-PESA'),
  ];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed && _visible.isNotEmpty) {
      setState(_visible.clear);
    }
  }

  Widget _wallet(
    AccountType family,
    String label,
    List<SmsWalletBalance> balances,
  ) {
    final observation = balances
        .where(
          (b) =>
              b.latest.subjectFamily == family &&
              b.latest.currency == 'KES' &&
              b.latest.kind != BalanceKind.outstandingDebt &&
              b.latest.origin == 'sms_reported',
        )
        .firstOrNull
        ?.latest;

    return InkWell(
      key: ValueKey('profile.balance.${family.name}'),
      borderRadius: BorderRadius.circular(12),
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => SmsBalanceHistoryScreen(subjectFamily: family),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Tooltip(
              message:
                  '${_visible.contains(family) ? 'Hide' : 'Show'} $label balance',
              child: TextButton(
                key: ValueKey('profile.balance.toggle.${family.name}'),
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white70,
                  minimumSize: const Size(0, 48),
                  padding: EdgeInsets.zero,
                ),
                onPressed: () => setState(() {
                  if (!_visible.add(family)) _visible.remove(family);
                }),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Flexible(
                      child: Text(
                        label,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: Colors.white70,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    Icon(
                      _visible.contains(family)
                          ? Icons.visibility_off_outlined
                          : Icons.visibility_outlined,
                      size: 18,
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              !_visible.contains(family)
                  ? '••••'
                  : observation == null
                  ? 'Not recorded'
                  : 'KSh ${NumberFormat('#,##0.00').format(observation.amountMinor / 100)}',
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: Colors.white,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Card(
    key: const ValueKey('profile.balances'),
    color: AppTheme.darkBlue.withValues(alpha: 0.9),
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(24),
      side: const BorderSide(color: Colors.white12),
    ),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ref
              .watch(smsWalletBalancesProvider)
              .when(
                loading: () => const Padding(
                  padding: EdgeInsets.all(16),
                  child: LinearProgressIndicator(),
                ),
                error: (_, _) => TextButton(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  onPressed: () => ref.invalidate(smsWalletBalancesProvider),
                  child: const Text('Balances unavailable. Retry'),
                ),
                data: (balances) => LayoutBuilder(
                  builder: (context, constraints) {
                    final stacked =
                        constraints.maxWidth < 300 ||
                        MediaQuery.textScalerOf(context).scale(14) > 20;
                    final children = [
                      for (final wallet in _wallets)
                        _wallet(wallet.$1, wallet.$2, balances),
                    ];
                    if (stacked) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < children.length; i++) ...[
                            if (i > 0)
                              const Divider(height: 1, color: Colors.white12),
                            children[i],
                          ],
                        ],
                      );
                    }
                    return IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < children.length; i++) ...[
                            if (i > 0)
                              const VerticalDivider(
                                width: 1,
                                color: Colors.white12,
                              ),
                            Expanded(child: children[i]),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ),
        ],
      ),
    ),
  );
}
