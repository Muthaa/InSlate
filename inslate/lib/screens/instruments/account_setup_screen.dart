import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/app_theme.dart';
import '../../core/presentation/financial_presentation.dart';
import '../../models/financial_instrument.dart';
import '../../providers/database_provider.dart';
import '../../providers/repository_providers.dart';
import '../../providers/activity_provider.dart';
import '../../repositories/instrument_mappings_repository.dart';
import '../../services/account_setup_service.dart';
import '../activity/transaction_detail_screen.dart';
import 'instrument_presentation.dart';

/// A write-free draft until the user confirms the final review.
class AccountSetupScreen extends ConsumerStatefulWidget {
  final FinancialInstrument? existing;
  final String? suggestedProvider, suggestedName, suggestedReference;
  final InstrumentType? suggestedType;
  const AccountSetupScreen({
    super.key,
    this.existing,
    this.suggestedProvider,
    this.suggestedName,
    this.suggestedReference,
    this.suggestedType,
  });
  @override
  ConsumerState<AccountSetupScreen> createState() => _AccountSetupState();
}

class _AccountSetupState extends ConsumerState<AccountSetupScreen> {
  final _form = GlobalKey<FormState>();
  final _scroll = ScrollController();
  late final TextEditingController _name, _provider, _reference;
  final _accountNumber = TextEditingController(),
      _wallet = TextEditingController(),
      _membership = TextEditingController(),
      _policy = TextEditingController();
  late InstrumentType _type;
  InstrumentPurpose _purpose = InstrumentPurpose.unknown;
  int _step = 0, _referencePage = 0, _previewPage = 0;
  bool _busy = false, _shared = false, _automatic = true, _owned = false;
  String? _error;
  MappingResult? _preview;
  List<MappingPreviewTransaction> _transactions = [];
  Future<List<DetectedReferenceReview>>? _references;
  InstrumentMappingsRepository get _repository =>
      InstrumentMappingsRepository(ref.read(databaseProvider));
  bool get _canMap =>
      _automatic &&
      !_shared &&
      _reference.text.trim().isNotEmpty &&
      _provider.text.trim().isNotEmpty;

  @override
  void initState() {
    super.initState();
    final account = widget.existing;
    _name = TextEditingController(
      text: account?.name ?? widget.suggestedName ?? '',
    );
    _provider = TextEditingController(
      text: account?.provider ?? widget.suggestedProvider ?? '',
    );
    _reference = TextEditingController(text: widget.suggestedReference ?? '');
    _type = account?.type ?? widget.suggestedType ?? InstrumentType.other;
    _owned = account != null;
    _loadReferences();
  }

  void _loadReferences() {
    _references = _repository.referenceReviewPage(
      accountId: widget.existing?.id ?? 0,
      provider: _provider.text.trim().isEmpty ? null : _provider.text,
      offset: _referencePage * 50,
    );
  }

  @override
  void dispose() {
    for (final controller in [_name, _provider, _reference]) {
      controller.dispose();
    }
    for (final controller in [_accountNumber, _wallet, _membership, _policy]) {
      controller.dispose();
    }
    _scroll.dispose();
    super.dispose();
  }

  String _mask(String value) =>
      value.length <= 4 ? '••••' : '••••${value.substring(value.length - 4)}';

  void _go(int step) {
    setState(() {
      _step = step;
      _error = null;
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  Future<void> _review({int page = 0, bool open = true}) async {
    setState(() {
      _busy = true;
      _error = null;
      _preview = null;
    });
    try {
      if (_canMap) {
        final existing = widget.existing;
        final result = existing == null
            ? await _repository.previewNewAccount(
                provider: _provider.text,
                reference: _reference.text,
                purpose: _purpose,
                offset: page * 20,
              )
            : await _repository.previewPage(
                accountId: existing.id,
                provider: _provider.text,
                reference: _reference.text,
                purpose: _purpose,
                offset: page * 20,
              );
        if (!mounted) return;
        _preview = result.summary;
        _transactions = result.transactions;
      } else {
        _transactions = [];
      }
      if (mounted) {
        setState(() => _previewPage = page);
        if (open) _go(2);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Unable to load the review. Your input is kept. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_busy || !_owned || (_canMap && _preview == null)) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result =
          await AccountSetupService(
            ref.read(databaseProvider),
            accounts: ref.read(financialInstrumentsRepositoryProvider),
          ).save(
            existing: widget.existing,
            name: _name.text,
            type: _type,
            provider: _provider.text,
            reference: _reference.text,
            purpose: _purpose,
            applyMapping: _canMap,
            sharedReference: _shared,
            identifiers: InstrumentIdentifiers(
              reference: _reference.text,
              accountNumber: _accountNumber.text,
              walletNumber: _wallet.text,
              membershipNumber: _membership.text,
              policyNumber: _policy.text,
            ),
          );
      if (!mounted) return;
      ref.read(financialDataRevisionProvider.notifier).state++;
      final mapping = result.mapping;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            mapping == null
                ? 'Account saved. Automatic matching is off; review transactions individually.'
                : 'Account ready. ${mapping.linked} links created; ${mapping.interpreted} purpose updates; ${mapping.conflicts} conflicts need review; ${mapping.protected} protected transactions.',
          ),
        ),
      );
      Navigator.pop(context, result.account);
    } catch (error) {
      if (mounted) {
        setState(
          () => _error = error is ArgumentError || error is StateError
              ? error.toString().replaceFirst(
                  RegExp(r'^(Invalid argument\(s\)|Bad state): '),
                  '',
                )
              : 'Unable to save account. Your input is kept. Try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _field(
    String key,
    String label,
    TextEditingController controller, {
    bool required = false,
    bool readOnly = false,
    ValueChanged<String>? changed,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      enabled: !_busy,
      readOnly: readOnly,
      onChanged: changed,
      decoration: InputDecoration(labelText: label),
      validator: required
          ? (v) =>
                v == null || v.trim().isEmpty ? 'Enter an account name' : null
          : null,
    ),
  );

  List<Widget> _accountStep() => [
    Text('Confirm your account', style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 8),
    const Text(
      'Suggestions come from SMS. Confirm only an account that belongs to you.',
    ),
    const SizedBox(height: 16),
    _field(
      'setup.name',
      'Account name',
      _name,
      required: true,
      readOnly: widget.existing != null,
    ),
    _field('setup.provider', 'Provider / institution', _provider),
    if (widget.existing == null) ...[
      DropdownButtonFormField<InstrumentType>(
        key: const ValueKey('setup.type'),
        initialValue: _type,
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Account type'),
        items: [
          for (final type in InstrumentType.values)
            DropdownMenuItem(
              value: type,
              child: Text(instrumentTypeLabel(type)),
            ),
        ],
        onChanged: _busy ? null : (value) => setState(() => _type = value!),
      ),
      const SizedBox(height: 16),
    ],
    ExpansionTile(
      title: const Text('Choose a reference found in SMS'),
      initiallyExpanded: widget.suggestedReference == null,
      children: [
        TextButton.icon(
          icon: const Icon(Icons.refresh),
          label: const Text('Find references for this provider'),
          onPressed: _busy
              ? null
              : () => setState(() {
                  _referencePage = 0;
                  _loadReferences();
                }),
        ),
        FutureBuilder(
          future: _references,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return TextButton(
                onPressed: () => setState(_loadReferences),
                child: const Text('References unavailable. Retry'),
              );
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();
            final rows = snapshot.data!;
            return Column(
              children: [
                if (rows.isEmpty)
                  const ListTile(
                    title: Text(
                      'No reference found. Enter one below or set up without matching.',
                    ),
                  ),
                for (final row in rows)
                  ListTile(
                    title: Text('${row.provider} · ${_mask(row.reference)}'),
                    subtitle: Text(
                      '${row.detected} detected · ${row.eligible} eligible · ${row.conflicts} conflicts${row.mappedAccountId != null ? ' · Already mapped' : ''}',
                    ),
                    enabled: !_busy && row.mappedAccountId == null,
                    onTap: () => setState(() {
                      _provider.text = row.provider;
                      _reference.text = row.reference;
                    }),
                  ),
                Wrap(
                  spacing: 8,
                  children: [
                    TextButton(
                      onPressed: _busy || _referencePage == 0
                          ? null
                          : () => setState(() {
                              _referencePage--;
                              _loadReferences();
                            }),
                      child: const Text('Previous references'),
                    ),
                    TextButton(
                      onPressed: _busy || rows.length < 50
                          ? null
                          : () => setState(() {
                              _referencePage++;
                              _loadReferences();
                            }),
                      child: const Text('Next references'),
                    ),
                  ],
                ),
              ],
            );
          },
        ),
      ],
    ),
    const SizedBox(height: 12),
    _field(
      'setup.reference',
      'Exact SMS account reference (optional)',
      _reference,
    ),
    const Text(
      'A missing reference is never guessed. You can save the account and link transactions individually.',
    ),
    if (widget.existing == null)
      ExpansionTile(
        title: const Text('Optional account details'),
        subtitle: const Text(
          'Saved for reference; these details do not activate matching.',
        ),
        children: [
          _field('setup.account', 'Account number', _accountNumber),
          _field('setup.wallet', 'Wallet number / phone', _wallet),
          _field('setup.membership', 'Membership number', _membership),
          _field('setup.policy', 'Policy number', _policy),
        ],
      ),
    CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      value: _owned,
      title: const Text('This account belongs to me'),
      onChanged: _busy ? null : (value) => setState(() => _owned = value!),
    ),
  ];

  List<Widget> _purposeStep() => [
    Text(
      'What is this account for?',
      style: Theme.of(context).textTheme.titleLarge,
    ),
    const SizedBox(height: 12),
    DropdownButtonFormField<InstrumentPurpose>(
      key: const ValueKey('setup.purpose'),
      initialValue: _purpose,
      decoration: const InputDecoration(
        labelText: 'Purpose for this reference',
      ),
      items: [
        for (final p in InstrumentPurpose.values)
          DropdownMenuItem(
            value: p,
            child: Text(switch (p) {
              InstrumentPurpose.savings => 'Savings',
              InstrumentPurpose.investment => 'Investment',
              InstrumentPurpose.loan => 'Loan',
              InstrumentPurpose.unknown => 'Not sure',
            }),
          ),
      ],
      onChanged: _busy ? null : (p) => setState(() => _purpose = p!),
    ),
    const SizedBox(height: 12),
    const Text(
      'Savings: deposits and withdrawals. Investment: purchases and redemptions. Loan: repayments and borrowing. Not sure: keep direction without treating the principal as income or expenses.',
    ),
    CheckboxListTile(
      contentPadding: EdgeInsets.zero,
      value: _shared,
      title: const Text('This reference covers more than one product'),
      subtitle: const Text(
        'Save the account, then review and link transactions individually. Automatic matching stays off.',
      ),
      onChanged: _busy ? null : (v) => setState(() => _shared = v!),
    ),
    SwitchListTile(
      contentPadding: EdgeInsets.zero,
      value: _automatic && !_shared,
      title: const Text('Match past and future transactions'),
      subtitle: const Text('Only this exact provider and account reference.'),
      onChanged: _busy || _shared
          ? null
          : (v) => setState(() => _automatic = v),
    ),
  ];

  List<Widget> _reviewStep() => [
    Text('Review and save', style: Theme.of(context).textTheme.titleLarge),
    const SizedBox(height: 12),
    ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(_name.text),
      subtitle: Text(
        '${_provider.text}\n${_reference.text.isEmpty ? 'No SMS reference' : _mask(_reference.text)}',
      ),
    ),
    Text(
      'Purpose: ${switch (_purpose) {
        InstrumentPurpose.savings => 'Savings',
        InstrumentPurpose.investment => 'Investment',
        InstrumentPurpose.loan => 'Loan',
        InstrumentPurpose.unknown => 'Not sure',
      }}',
    ),
    const SizedBox(height: 8),
    const Text(
      'Existing conflicting links are preserved. Explicit loan wording and reversed payments keep their financial treatment. Original SMS, amounts, fees and dates remain intact.',
    ),
    const SizedBox(height: 12),
    if (!_canMap)
      const Text(
        'Automatic matching is off. Saving will not change any transactions. Review transactions individually from the account details.',
      ),
    if (_preview case final p?) ...[
      Text(
        '${p.matching} matching transactions · ${p.matching - p.conflicts} eligible\n${p.interpreted} purpose updates · ${p.conflicts} conflicts · ${p.protected} protected',
      ),
      const SizedBox(height: 12),
      if (p.matching == 0)
        const Text(
          'No matching history. Only eligible future exact matches will be handled automatically.',
        ),
      for (final row in _transactions)
        ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(
            '${row.incoming ? 'Received' : 'Paid'} · ${formatMoney(row.amount)}',
          ),
          subtitle: Text(
            '${row.asOf.toIso8601String().split('T').first} · ${row.treatment}',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: _busy
              ? null
              : () async {
                  await Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => TransactionDetailScreen(recordId: row.id),
                    ),
                  );
                  if (mounted) await _review(page: _previewPage, open: false);
                },
        ),
      Wrap(
        spacing: 8,
        children: [
          TextButton(
            onPressed: _busy || _previewPage == 0
                ? null
                : () => _review(page: _previewPage - 1, open: false),
            child: const Text('Previous preview'),
          ),
          TextButton(
            onPressed: _busy || (_previewPage + 1) * 20 >= p.matching
                ? null
                : () => _review(page: _previewPage + 1, open: false),
            child: const Text('Next preview'),
          ),
        ],
      ),
      const Text(
        'Saving confirms this purpose for eligible matching history and future transactions. Conflicts remain unchanged for individual review.',
      ),
    ],
  ];

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      backgroundColor: AppTheme.appBackground,
      appBar: AppBar(
        title: const Text('Set up account'),
        backgroundColor: AppTheme.darkBlue,
        foregroundColor: Colors.white,
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: const EdgeInsets.all(16),
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          child: Form(
            key: _form,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Step ${_step + 1} of 3 · ${['Account', 'Purpose', 'Review'][_step]}',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: (_step + 1) / 3),
                const SizedBox(height: 24),
                ...switch (_step) {
                  0 => _accountStep(),
                  1 => _purposeStep(),
                  _ => _reviewStep(),
                },
                if (_error != null)
                  Semantics(
                    liveRegion: true,
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ),
                if (_step == 2 && _canMap && _preview == null && !_busy)
                  TextButton(
                    onPressed: () => _review(open: false),
                    child: const Text('Retry transaction review'),
                  ),
                if (_busy) const LinearProgressIndicator(),
                const SizedBox(height: 16),
                FilledButton(
                  key: const ValueKey('setup.continue'),
                  onPressed: _busy
                      ? null
                      : () {
                          FocusScope.of(context).unfocus();
                          if (_step == 0) {
                            if (_form.currentState!.validate() && _owned) {
                              _go(1);
                            } else if (!_owned) {
                              setState(
                                () => _error =
                                    'Confirm that this account belongs to you.',
                              );
                            }
                          } else if (_step == 1) {
                            _review();
                          } else {
                            _save();
                          }
                        },
                  child: Text(
                    _step == 2
                        ? (_canMap ? 'Save account and apply' : 'Save account')
                        : _step == 1
                        ? 'Review transactions'
                        : 'Continue',
                  ),
                ),
                if (_step > 0)
                  TextButton(
                    onPressed: _busy ? null : () => _go(_step - 1),
                    child: const Text('Back'),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}
