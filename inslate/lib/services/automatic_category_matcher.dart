import '../core/enums/record_subtype.dart';
import '../core/enums/party_type.dart';
import '../core/enums/transaction_status.dart';
import '../models/financial_records.dart';
import 'financial_semantics.dart';

enum CategoryEvidence { parsedTransaction, merchantNameHint }

enum IncomeSourceHint {
  person,
  organization,
  financialInstitution,
  governmentInstitution,
  unknown,
}

class IncomeSourceAssessment {
  final IncomeSourceHint hint;
  final String reason;
  const IncomeSourceAssessment(this.hint, this.reason);
  String get label => switch (hint) {
    IncomeSourceHint.person => 'Possible individual sender',
    IncomeSourceHint.organization => 'Organization wording',
    IncomeSourceHint.financialInstitution => 'Financial-institution wording',
    IncomeSourceHint.governmentInstitution => 'Government-institution wording',
    IncomeSourceHint.unknown => 'Source not established',
  };
}

class AutomaticCategoryMatch {
  final String categoryId, reason;
  final CategoryEvidence evidence;
  const AutomaticCategoryMatch(
    this.categoryId,
    this.reason, {
    this.evidence = CategoryEvidence.merchantNameHint,
  });
  bool get mayApplyAutomatically =>
      evidence == CategoryEvidence.parsedTransaction;
  String get evidenceLabel => mayApplyAutomatically
      ? 'Parsed transaction type'
      : 'Name hint - needs your review';
}

/// Offline, explainable merchant/source hints. No location, amount, surname,
/// raw SMS marketing text, fuzzy ownership or salary/loan guesses.
class AutomaticCategoryMatcher {
  static const version = 'purpose_review_v5';
  const AutomaticCategoryMatcher();

  IncomeSourceAssessment? assessIncomeSource(FinancialRecord record) {
    if (record.status != TransactionStatus.successful ||
        const FinancialSemantics().classify(record) != MovementClass.income ||
        FinancialSemantics.isExpenseReversal(record)) {
      return null;
    }
    final fullName = _name(record);
    final routed = fullName.contains(' via ');
    // The intermediary after "via" is not necessarily the original payer.
    final name = routed ? fullName.split(' via ').first.trim() : fullName;
    bool has(List<String> words) =>
        words.any((w) => ' $name '.contains(' $w '));
    if (has(['knec', 'kenya national examinations council'])) {
      return const IncomeSourceAssessment(
        IncomeSourceHint.governmentInstitution,
        'KNEC identifies a government institution. Salary, examination fees, reimbursement or another purpose must be confirmed separately.',
      );
    }
    if (has([
      'bank',
      'microfinance',
      'sacco',
      'insurance',
      'ncba',
      'absa',
      'stanbic',
      'kcb',
      'dtb',
    ])) {
      return const IncomeSourceAssessment(
        IncomeSourceHint.financialInstitution,
        'Institution wording in the sender name. This does not establish ownership, salary, interest or profit.',
      );
    }
    if ((!routed && record.party?.type == PartyType.business) ||
        has([
          'limited',
          'ltd',
          'plc',
          'llc',
          'company',
          'corporation',
          'enterprises',
        ])) {
      return const IncomeSourceAssessment(
        IncomeSourceHint.organization,
        'Business metadata or organization wording. Payment purpose is unknown.',
      );
    }
    if (routed) {
      return const IncomeSourceAssessment(
        IncomeSourceHint.unknown,
        'The payment names an intermediary after via. This establishes a route, not the original payer, country or salary. Choose the source if known.',
      );
    }
    final phone =
        record.party?.phone?.replaceAll(RegExp(r'[^0-9*+]'), '') ?? '';
    if (record.party?.type == PartyType.person && phone.length >= 7) {
      return const IncomeSourceAssessment(
        IncomeSourceHint.person,
        'A phone-bearing sender is a possible individual, not verified person identity. A gift or salary is not inferred.',
      );
    }
    return const IncomeSourceAssessment(
      IncomeSourceHint.unknown,
      'The parser person label alone is insufficient: name-only senders can also be companies. Choose the payment purpose separately.',
    );
  }

  String _name(FinancialRecord record) => (record.party?.name ?? '')
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
      .trim();

  AutomaticCategoryMatch? match(FinancialRecord record) {
    if (record.status != TransactionStatus.successful ||
        FinancialSemantics.isExpenseReversal(record)) {
      return null;
    }
    final movement = const FinancialSemantics().classify(record);
    if (movement != MovementClass.expense) {
      return null;
    }
    final name = _name(record);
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
    if (record.subtype == RecordSubtype.airtimePurchase ||
        record.subtype == RecordSubtype.airtimeTopUp) {
      return const AutomaticCategoryMatch(
        'builtin.expense.airtime',
        'The parsed transaction explicitly identifies airtime; no merchant-name guess is used.',
        evidence: CategoryEvidence.parsedTransaction,
      );
    }
    // A person's display name is not a merchant category.
    if (record.party?.type == PartyType.person ||
        record.party?.type == PartyType.self) {
      return null;
    }
    final cyber = contains([
      'cyber cafe',
      'cybercafe',
      'cyber café',
      'internet cafe',
      'internet café',
      'printing',
      'photocopy',
      'photocopying',
    ]);
    if (cyber) {
      return const AutomaticCategoryMatch(
        'builtin.expense.other',
        'Internet, printing or document-service wording; not dining. Choose the actual purpose if known.',
      );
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
          'builtin.expense.shopping',
          'General supermarket shopping; purchased items are unknown. Choose a more specific category if appropriate.',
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
