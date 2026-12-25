import '../database/app_database.dart';
import '../models/financial_instrument.dart';
import '../repositories/financial_instruments_repository.dart';
import '../repositories/instrument_mappings_repository.dart';

/// Registration and confirmed mapping commit together, using existing rules.
/// Cancellation and preview never create an account. Mapping failures roll
/// back registration, including exact-reference uniqueness conflicts.
class AccountSetupService {
  final AppDatabase database;
  final FinancialInstrumentsRepository accounts;
  AccountSetupService(this.database, {FinancialInstrumentsRepository? accounts})
    : accounts = accounts ?? FinancialInstrumentsRepository(database);

  Future<({FinancialInstrument account, MappingResult? mapping})> save({
    FinancialInstrument? existing,
    required String name,
    required InstrumentType type,
    required String provider,
    required String reference,
    required InstrumentPurpose purpose,
    required bool applyMapping,
    required bool sharedReference,
    InstrumentIdentifiers? identifiers,
  }) => database.transaction(() async {
    if (applyMapping && sharedReference) {
      throw ArgumentError('Review shared-reference transactions individually.');
    }
    if (!identical(accounts.database, database)) {
      throw ArgumentError('Account setup repositories must share a database.');
    }
    final account = existing == null
        ? await accounts.create(
            name: name,
            type: type,
            provider: provider,
            identifiers: identifiers,
          )
        : await accounts.getByUuid(existing.uuid);
    if (account == null || !account.isActive) {
      throw StateError('Choose an active registered account.');
    }
    final mapping = applyMapping
        ? await InstrumentMappingsRepository(database).confirm(
            accountId: account.id,
            provider: provider,
            reference: reference,
            purpose: purpose,
          )
        : null;
    return (account: account, mapping: mapping);
  });
}
