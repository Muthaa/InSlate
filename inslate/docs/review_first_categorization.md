# Review-first categorization

This supersedes the earlier automatic merchant/source categorization behavior. It does not change transaction principal, fees, dates, SMS parsing, account ownership or financial movement treatment.

## Default behavior

System categorization is **off by default**. The v2 preference is separate from any older setting. New transactions still use explicitly saved user identity rules. Startup no longer automatically categorizes stored history. Name-based merchant suggestions never write categories without selected review approval.

The opt-in switch covers only newly imported records whose existing parsed transaction type explicitly identifies airtime. It does not backfill history or enable merchant-name guesses. The importer reads the setting again before applying the system assignment; a preference-read failure leaves the transaction uncategorized without failing ingestion. Foreground and background import paths use the same policy. This relies on existing parsing and is not a claim of measured accuracy.

## Review workflow

```mermaid
flowchart TD
  A[Categories: Preview and review] --> B[Read-only coverage audit and bounded suggestions]
  B --> C{Review mode}
  C --> D[Purpose suggestions: evidence and reason]
  C --> E[Income source hints: purpose kept separate]
  C --> F[Previously system-assigned: inspect legacy results]
  D --> G[User selects suggestions on this page]
  G --> H[Apply selected: revalidate records, rules and categories]
  H --> I[Save only unchanged eligible selections]
  D --> J[Transaction details: correct purpose or create a reliable identity rule]
  E --> J
  F --> J
  F --> K[Confirmed removal: disable system mode and remove system-origin assignments]
```

No suggestions are selected by default. Preview and coverage audit do not assign categories. Pages show at most 20 items and use numeric-ID keyset traversal through 250-row database batches. The history boundary stays fixed until refresh. Selections apply only to the current page.

Apply rechecks the persisted financial record, current assignment, active category/name, matcher version and applicable user rule inside one transaction. New manual edits, hidden/renamed categories, account-purpose interpretation changes and new saved rules cannot be silently overwritten. Changed items are skipped with a count. Incoming source hints cannot be applied as purposes.

The removal action has a confirmation dialog. It turns off the optional automatic mode, then removes only assignments whose origin is `automatic`. Transactions become uncategorized. Manual choices, manual-uncategorized overrides, saved rules and their derived assignments remain. This is bulk removal of current system assignments, not a per-batch time-travel history. The preference and database operation use separate stores; if interrupted after preference saving, mode may already be off and removal can safely be retried.

## Evidence and income sources

Evidence labels are **Parsed transaction type** and **Name hint - needs your review**. They are not calibrated probability scores. The merchant dictionary remains a locally authored heuristic list, not a verified external merchant registry. A supermarket name cannot establish the individual items purchased.

Income purposes such as salary, business income, gifts and refunds remain separate from source descriptions. Source hints are explicitly unverified. Company/institution wording can inform a source hint, but the receive parser's default person label alone is insufficient. Name-only senders remain source-unknown unless there is other evidence; a phone-bearing sender is still only a possible individual. Source hints never create category assignments or change cash-flow classification.

The three older source-as-purpose built-in IDs are no longer seeded or offered for new purpose selection. Stored legacy categories and manual choices remain readable and are labelled for review; they are not silently deleted. Previously system-assigned source labels can be removed using the confirmed system-removal action.

User priority remains: manual decision or explicit clear > user-created saved identity rule > selected system suggestion / opted-in parsed-type rule. New rules require the existing reliable party-identity safeguards; a merchant display name alone does not create a learned ownership or identity rule.

## Audit limits

An older saved repo snapshot was inspected through a private SQLite backup. Only that private copy was migrated for compatibility. Coverage audit and preview created no assignments and left financial records unchanged. The original database was not migrated or edited. The exported report excludes SMS text, party names, phone numbers, record IDs and amounts.

Coverage counts and anonymized examples are not an accuracy evaluation. No independently labelled purchase-purpose dataset or live phone audit is available. A current phone history and a representative user-labelled sample are needed before reporting precision/coverage trade-offs or promoting merchant rules to automatic status.

`INSLATE_CATEGORY_AUDIT_COPY` and `INSLATE_CATEGORY_AUDIT_REPORT` enable the optional `category_snapshot_audit_test.dart` against a disposable private copy. Do not point it at a live database: application migrations can run on the supplied copy before the read-only audit.

No schema or dependency change is required for this review-first revision. The existing schema-v12 `automatic` provenance is reused. Financial/account mapping and reversal guards remain in place.


## Compact review and explicit merchant/source groups

The review list uses compact transaction rows. Tap the category text to choose another visible category; choosing it selects the row without writing immediately. Select all selects the current page only. Apply selected writes those rows; Apply selected and similar first builds a fixed preview across all existing dates, displays its eligible count, then applies only the confirmed preview. Every row is revalidated for changes and protected assignments at save time.

Similarity for this explicitly confirmed operation uses exact normalized party names plus financial kind, falling back to a reliable identity when no name exists. It does not require matching merchant identifiers or an independent matcher suggestion on every peer. It does not use fuzzy branch/name matching. Manual choices, explicit clears, existing assignments and active saved rules are excluded. This bulk operation does not create a future rule.

Income review now supports explicit source-category approval (People, Companies, Financial institutions). These labels describe source, not salary/profit/payment purpose or account ownership. Unknown sources can be assigned by the user. Source categories are inserted on explicit application only; no historical migration or silent bulk backfill occurs. A user-chosen replacement is manual provenance, including its similar rows, and is preserved by system-category undo.

Insights displays category totals only for the selected period and shows its categorized transaction count. Its existing assignment joins and update streams are covered by reviewed-expense, merchant-group, income-source and manual-choice regression tests. The instrument movement card is named Unresolved instrument movements to distinguish financial-role uncertainty from missing expense/source categories.
