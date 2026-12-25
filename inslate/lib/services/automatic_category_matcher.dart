import '../core/enums/record_subtype.dart';
import '../core/enums/party_type.dart';
import '../models/financial_records.dart';
import 'financial_semantics.dart';

class AutomaticCategoryMatch {
  final String categoryId, reason;
  const AutomaticCategoryMatch(this.categoryId, this.reason);
}

/// Offline, explainable merchant/source hints. No location, amount, surname,
/// raw SMS marketing text, fuzzy ownership or salary/loan guesses.
class AutomaticCategoryMatcher {
  const AutomaticCategoryMatcher();
  AutomaticCategoryMatch? match(FinancialRecord record) {
    if (FinancialSemantics.isExpenseReversal(record)) return null;
    final movement = const FinancialSemantics().classify(record);
    if (movement != MovementClass.income && movement != MovementClass.expense) {
      return null;
    }
    final name = (record.party?.name ?? '')
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
    bool contains(List<String> terms) =>
        terms.any((term) => ' $name '.contains(' $term '));
    final institution = contains([
      'bank',
      'microfinance',
      'sacco',
      'insurance',
      'equity bank',
      'co operative bank',
      'kcb',
      'ncba',
      'absa',
      'stanbic',
      'dtb',
      'i m bank',
    ]);
    if (movement == MovementClass.income) {
      if (institution) {
        return const AutomaticCategoryMatch(
          'builtin.income.institutions',
          'Recognized financial-institution wording; source only, not proof of salary or profit.',
        );
      }
      if (record.party?.type == PartyType.business ||
          contains([
            'limited',
            'ltd',
            'plc',
            'company',
            'corporation',
            'enterprises',
          ])) {
        return const AutomaticCategoryMatch(
          'builtin.income.companies',
          'Business sender; the payment purpose is not assumed to be salary.',
        );
      }
      if (record.party?.type == PartyType.person) {
        return const AutomaticCategoryMatch(
          'builtin.income.people',
          'Person sender; the payment is not assumed to be a gift.',
        );
      }
      return null;
    }
    if (record.subtype == RecordSubtype.airtimePurchase ||
        record.subtype == RecordSubtype.airtimeTopUp) {
      return const AutomaticCategoryMatch(
        'builtin.expense.airtime',
        'Parsed airtime transaction.',
      );
    }
    // A person's display name is not a merchant category.
    if (record.party?.type == PartyType.person ||
        record.party?.type == PartyType.self) {
      return null;
    }
    final candidates = <AutomaticCategoryMatch>[
      if (contains([
        'naivas',
        'quickmart',
        'carrefour',
        'chandarana',
        'cleanshelf',
        'magunas',
        'supermarket',
        'supermarkets',
        'hypermarket',
        'superstore',
      ]))
        const AutomaticCategoryMatch(
          'builtin.expense.food',
          'Supermarket merchant name; individual purchased items are unknown.',
        ),
      if (contains([
        'restaurant',
        'restaurants',
        'cafe',
        'eatery',
        'bistro',
        'kfc',
        'java house',
        'artcaffe',
        'coffee house',
      ]))
        const AutomaticCategoryMatch(
          'builtin.expense.dining',
          'Dining merchant wording.',
        ),
      if (contains([
        'hospital',
        'clinic',
        'pharmacy',
        'chemist',
        'dental',
        'medical centre',
        'medical center',
        'health centre',
        'health center',
      ]))
        const AutomaticCategoryMatch(
          'builtin.expense.health',
          'Healthcare merchant wording.',
        ),
      if (contains([
        'kplc',
        'kenya power',
        'nairobi water',
        'water company',
        'water services',
        'water sewerage',
        'zuku',
        'home fibre',
        'home fiber',
        'internet services',
      ]))
        const AutomaticCategoryMatch(
          'builtin.expense.utilities',
          'Utility-provider wording.',
        ),
      if (contains([
        'boutique',
        'clothing',
        'fashions',
        'electronics',
        'hardware',
        'bookshop',
        'stationery',
        'minimart',
        'mini mart',
        'mart',
        'marts',
      ]))
        const AutomaticCategoryMatch(
          'builtin.expense.shopping',
          'Retail merchant wording.',
        ),
      if (contains(['school', 'university', 'college', 'tuition']))
        const AutomaticCategoryMatch(
          'builtin.expense.education',
          'Education-provider wording.',
        ),
      if (institution)
        const AutomaticCategoryMatch(
          'builtin.expense.financial',
          'Financial-service provider; only an existing expense is categorized.',
        ),
    ];
    // Mixed merchant descriptions remain unclassified for user review.
    return candidates.length == 1 ? candidates.single : null;
  }
}
