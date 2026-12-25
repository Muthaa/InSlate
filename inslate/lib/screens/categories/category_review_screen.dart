import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../core/theme/app_theme.dart';
import '../../core/presentation/financial_presentation.dart';
import '../../providers/app_preferences_provider.dart';
import '../../providers/database_provider.dart';
import '../../providers/activity_provider.dart';
import '../../repositories/category_review_repository.dart';
import '../../widgets/app_dialog.dart';
import '../activity/transaction_detail_screen.dart';

class CategoryReviewScreen extends ConsumerStatefulWidget {
  const CategoryReviewScreen({super.key});
  @override
  ConsumerState<CategoryReviewScreen> createState() => _CategoryReviewState();
}

class _CategoryReviewState extends ConsumerState<CategoryReviewScreen> {
  CategoryReviewScope _scope = CategoryReviewScope.suggestions;
  CategoryReviewPage? _page;
  CategoryAudit? _audit;
  final _selected = <int, CategoryReviewItem>{};
  final _overrides = <int, CategoryReviewItem>{};
  final _items = <CategoryReviewItem>[];
  final _listController = ScrollController();
  bool _loadingMore = false;
  @override
  void dispose() {
    _listController.dispose();
    super.dispose();
  }

  int _cursor = 0, _generation = 0;
  int? _through;
  bool _busy = true;
  String? _error;
  CategoryReviewRepository get _repository =>
      CategoryReviewRepository(ref.read(databaseProvider));
  @override
  void initState() {
    super.initState();
    _listController.addListener(() {
      if (_listController.position.extentAfter < 100 &&
          !_busy &&
          !_loadingMore &&
          _page?.hasMore == true) {
        _load(_page!.nextCursor, append: true);
      }
    });
    _load(0);
  }

  Future<bool> _load(
    int cursor, {
    bool refresh = false,
    bool append = false,
  }) async {
    final generation = ++_generation;
    setState(() {
      if (append) {
        _loadingMore = true;
      } else {
        _busy = true;
        _selected.clear();
        _overrides.clear();
        _page = null;
        _items.clear();
      }
      _error = null;
    });
    try {
      final page = await _repository.previewPage(
        limit: 6,
        scope: _scope,
        afterId: cursor,
        throughId: refresh ? null : _through,
      );
      final audit = refresh || _audit == null
          ? await _repository.audit(throughId: page.throughId)
          : _audit!;
      if (!mounted || generation != _generation) return false;
      setState(() {
        _page = page;
        _through = page.throughId;
        _audit = audit;
        _cursor = cursor;
        _items.addAll(page.items);
      });
      return true;
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(
          () => _error =
              'Unable to load the review. Your financial records are unchanged. Retry.',
        );
      }
      return false;
    } finally {
      if (mounted && generation == _generation) {
        setState(() {
          _busy = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _apply({List<CategoryReviewItem>? plan}) async {
    if (_busy || _selected.isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await _repository.applyReviewed(
        plan ?? _selected.values.toList(),
        remember: true,
      );
      if (!mounted) return;
      ref.read(financialDataRevisionProvider.notifier).state++;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${result.applied} reviewed categories applied. ${result.changedSincePreview} changed since preview and were left unchanged.',
          ),
        ),
      );
      await _load(0, refresh: true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error =
              'Unable to apply this review. Retry; your selections are kept.';
        });
      }
    }
  }

  Future<void> _automatic(bool enabled) async {
    setState(() => _busy = true);
    try {
      final preferences = await ref.read(appPreferencesProvider.future);
      await preferences.setAutomaticCategoriesEnabled(enabled);
      ref.invalidate(appPreferencesProvider);
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'Unable to save automatic categorization preference. Retry.',
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _loadingMore = false;
        });
      }
    }
  }

  Future<void> _undo() async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AppDialog(
        title: const Text('Remove system categories?'),
        content: const Text(
          'Turn off automatic airtime categorization and remove all categories with system origin, including earlier name-based assignments. Those transactions become uncategorized. Manual choices, explicit clears, saved-rule assignments and financial records are kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Remove system categories'),
          ),
        ],
      ),
    );
    if (approved != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final preferences = await ref.read(appPreferencesProvider.future);
      await preferences.setAutomaticCategoriesEnabled(false);
      ref.invalidate(appPreferencesProvider);
      final count = await _repository.removeAutomatic();
      if (!mounted) return;
      ref.read(financialDataRevisionProvider.notifier).state++;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '$count system categories removed. Your corrections were kept.',
          ),
        ),
      );
      await _load(0, refresh: true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error =
              'Unable to finish removal. Reload and retry. Automatic categorization may already be off.';
        });
      }
    }
  }

  Future<void> _details(CategoryReviewItem item) async {
    await Navigator.push(
      context,
      MaterialPageRoute<void>(
        builder: (_) => TransactionDetailScreen(recordId: item.record.id!),
      ),
    );
    if (mounted) await _load(0, refresh: true);
  }

  Future<void> _chooseCategory(CategoryReviewItem item) async {
    final kind = item.source != null ? 'income' : 'expense';
    final categories =
        await (ref
                .read(databaseProvider)
                .select(ref.read(databaseProvider).transactionCategories))
            .get();
    final choices = <String, String>{
      for (final c in categories.where((c) => c.kind == kind && !c.isHidden))
        c.id: c.displayName,
      if (kind == 'income')
        for (final e in CategoryReviewRepository.sourceNames.entries)
          if (!categories.any((c) => c.id == e.key && c.isHidden))
            e.key: e.value,
    };
    if (!mounted) return;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * .65,
          child: ListView(
            children: [
              const ListTile(title: Text('Choose category')),
              for (final category in choices.entries)
                ListTile(
                  title: Text(category.value),
                  onTap: () => Navigator.pop(context, category.key),
                ),
            ],
          ),
        ),
      ),
    );
    if (chosen == null || !mounted) return;

    setState(() {
      final updated = item.chooseCategory(chosen, choices[chosen]!);
      _overrides[item.record.id!] = updated;
      _selected[item.record.id!] = updated;
    });
  }

  String get _bulkLabel {
    if (_selected.isNotEmpty &&
        _selected.values.every(
          (i) =>
              i.record.subtype.name == 'airtimePurchase' ||
              i.record.subtype.name == 'airtimeTopUp',
        )) {
      return 'Apply to all airtime transactions';
    }
    final names = _selected.values
        .map((i) => i.record.party?.name.trim() ?? '')
        .where((n) => n.isNotEmpty)
        .toSet();
    if (names.length == 1) return 'Apply to all ${names.single} transactions';
    return 'Apply to all matching merchants/sources';
  }

  Widget _item(CategoryReviewItem original) {
    final item = _overrides[original.record.id] ?? original;
    final record = item.record;
    final party = record.party?.name.trim();
    final name = party == null || party.isEmpty ? record.title : party;
    final date = DateFormat.yMMMd().format(
      record.transactionDate ?? record.receivedAt,
    );
    final suggestion = item.suggestion;
    return ListTile(
      key: ValueKey('review.item.${record.id}'),
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: item.canApply
          ? Checkbox(
              value: _selected.containsKey(record.id),
              onChanged: _busy
                  ? null
                  : (value) => setState(() {
                      if (value == true) {
                        _selected[record.id!] = item;
                      } else {
                        _selected.remove(record.id);
                      }
                    }),
            )
          : null,
      title: Text(name, maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Wrap(
        spacing: 4,
        children: [
          Text('$date ·'),
          InkWell(
            key: ValueKey('review.choose.${record.id}'),
            onTap: _busy ? null : () => _chooseCategory(item),
            child: Text(
              item.suggestedCategoryName ??
                  item.currentCategoryName ??
                  item.source?.label ??
                  'Choose category',
              style: TextStyle(
                color: item.source != null
                    ? Colors.green.shade700
                    : Colors.red.shade700,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(formatMoney(record.amount)),
          IconButton(
            tooltip: 'Category details',
            icon: const Icon(Icons.info_outline, size: 20),
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(name),
                content: Text(
                  suggestion?.reason ??
                      item.source?.reason ??
                      'Previously assigned category.',
                ),
                actions: [
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context);
                      _details(item);
                    },
                    child: const Text('Transaction'),
                  ),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text('Close'),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      onTap: () => _details(item),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preferenceState = ref.watch(appPreferencesProvider);
    final preferences = preferenceState.valueOrNull;
    return Scaffold(
      backgroundColor: AppTheme.appBackground,
      bottomNavigationBar: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_scope != CategoryReviewScope.systemAssigned)
                FilledButton(
                  key: const ValueKey('review.apply'),
                  onPressed: _busy || _error != null || _selected.isEmpty
                      ? null
                      : () => _apply(),
                  child: Text('Apply selected (${_selected.length})'),
                ),
              if (_scope != CategoryReviewScope.systemAssigned)
                OutlinedButton(
                  onPressed: _busy || _error != null || _selected.isEmpty
                      ? null
                      : () async {
                          setState(() => _busy = true);
                          List<CategoryReviewItem> plan;
                          try {
                            plan = await _repository.previewSimilar(
                              _selected.values.toList(),
                            );
                          } catch (_) {
                            if (mounted) {
                              setState(() {
                                _busy = false;
                                _error =
                                    'Unable to preview similar transactions. Retry.';
                              });
                            }
                            return;
                          }
                          if (!mounted || !context.mounted) return;
                          setState(() {
                            _busy = false;
                            _loadingMore = false;
                          });
                          final approved = await showDialog<bool>(
                            context: context,
                            builder: (context) => AppDialog(
                              title: Text(
                                'Apply to ${plan.length} ${plan.length == 1 ? 'transaction' : 'transactions'}?',
                              ),
                              content: Text(
                                '${_selected.values.map((i) => i.suggestedCategoryName).toSet().join(', ')} across your saved history.\n\nManual choices and saved rules stay unchanged.',
                              ),
                              actions: [
                                TextButton(
                                  onPressed: () =>
                                      Navigator.pop(context, false),
                                  child: const Text('Cancel'),
                                ),
                                FilledButton(
                                  onPressed: () => Navigator.pop(context, true),
                                  child: const Text('Apply categories'),
                                ),
                              ],
                            ),
                          );
                          if (approved == true && mounted && context.mounted) {
                            await _apply(plan: plan);
                          }
                        },
                  child: Text(_bulkLabel),
                ),
            ],
          ),
        ),
      ),
      appBar: AppBar(
        title: const Text('Category review'),
        backgroundColor: AppTheme.darkBlue,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            tooltip: 'Refresh category review',
            onPressed: _busy ? null : () => _load(0, refresh: true),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            ExpansionTile(
              title: const Text('Review settings & information'),
              leading: const Icon(Icons.info_outline),
              children: [
                const Text(
                  'Preview first. A merchant name suggests a category; it does not prove what you bought. Nothing is selected or applied by default.',
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  key: const ValueKey('review.automatic'),
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Auto-categorize new airtime'),
                  subtitle: const Text(
                    'Off by default. Uses only an explicit parsed airtime type. Merchant-name hints and income sources always need review. Existing history is not changed by this switch. Your saved rules still apply.',
                  ),
                  value: preferences?.automaticCategoriesEnabled ?? false,
                  onChanged: _busy || preferences == null ? null : _automatic,
                ),
                if (preferenceState.isLoading)
                  const Text('Loading automatic setting...'),
                if (preferenceState.hasError)
                  TextButton(
                    onPressed: () => ref.invalidate(appPreferencesProvider),
                    child: const Text('Automatic setting unavailable. Retry'),
                  ),
                if (_audit case final audit?) ...[
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${audit.scanned} records checked',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(
                            '${audit.parsedSuggestions} parsed-type suggestions · ${audit.merchantSuggestions} merchant-name suggestions\n${audit.unmatchedExpenses} unmatched expenses · ${audit.systemAssignments} existing system categories',
                          ),
                          const Text(
                            'These are coverage counts, not measured accuracy. Income-source hints are separate from payment purpose.',
                          ),
                        ],
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: _busy || audit.systemAssignments == 0
                        ? null
                        : _undo,
                    icon: const Icon(Icons.undo),
                    label: const Text('Remove system categories'),
                  ),
                ],
                const SizedBox(height: 12),
              ],
            ),
            DropdownButtonFormField<CategoryReviewScope>(
              key: ValueKey(_scope),
              initialValue: _scope,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Review'),
              items: const [
                DropdownMenuItem(
                  value: CategoryReviewScope.suggestions,
                  child: Text('Expense purpose categories'),
                ),
                DropdownMenuItem(
                  value: CategoryReviewScope.incomeSources,
                  child: Text('Income source categories'),
                ),
                DropdownMenuItem(
                  value: CategoryReviewScope.systemAssigned,
                  child: Text('Previously system-assigned'),
                ),
              ],
              onChanged: _busy
                  ? null
                  : (scope) {
                      _scope = scope!;

                      _load(0, refresh: true);
                    },
            ),
            const SizedBox(height: 16),
            if (_busy) const LinearProgressIndicator(),
            if (_error != null) ...[
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
              TextButton(
                onPressed: _busy ? null : () => _load(_cursor, refresh: true),
                child: const Text('Retry review'),
              ),
            ],
            if (!_busy && _error == null && _page?.items.isEmpty == true)
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text(
                  'No records in this review page. Refresh after importing new transactions.',
                ),
              ),
            if (_scope != CategoryReviewScope.systemAssigned && _page != null)
              CheckboxListTile(
                dense: true,
                controlAffinity: ListTileControlAffinity.leading,
                title: const Text('Select all loaded'),
                value:
                    _items.any((i) => i.canApply) &&
                    _items
                        .where((i) => i.canApply)
                        .every((i) => _selected.containsKey(i.record.id)),
                onChanged: _busy
                    ? null
                    : (value) => setState(() {
                        _selected.clear();
                        if (value == true) {
                          for (final item in _items.where((i) => i.canApply)) {
                            _selected[item.record.id!] =
                                _overrides[item.record.id] ?? item;
                          }
                        }
                      }),
              ),
            SizedBox(
              height:
                  6 * (64 * MediaQuery.textScalerOf(context).scale(14) / 14) +
                  5,
              child: NotificationListener<ScrollNotification>(
                onNotification: (notification) {
                  if (notification is OverscrollNotification &&
                      notification.overscroll > 0 &&
                      !_busy &&
                      !_loadingMore &&
                      _page?.hasMore == true) {
                    _load(_page!.nextCursor, append: true);
                  }
                  return false;
                },
                child: ListView.separated(
                  key: const ValueKey('review.transactions'),
                  physics: const AlwaysScrollableScrollPhysics(),
                  controller: _listController,
                  itemCount: _items.length + (_loadingMore ? 1 : 0),
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (context, index) => index == _items.length
                      ? const Center(child: CircularProgressIndicator())
                      : SizedBox(
                          height:
                              64 *
                              MediaQuery.textScalerOf(context).scale(14) /
                              14,
                          child: _item(_items[index]),
                        ),
                ),
              ),
            ),
            const Text(
              'Confirmed merchant/source categories also apply to matching future transactions.',
              style: TextStyle(fontSize: 12),
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
