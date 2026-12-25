# Account setup, observable balances and automatic purpose categories

Implemented from the December 25 workflow review. No device installation or live user database modification is part of this source change.

## Account setup

```mermaid
flowchart TD
  A[Accounts / Suggested provider / Catalogue] --> B[1. Confirm account, ownership and exact reference]
  B --> C[2. Choose Savings / Investment / Loan / Not sure]
  C --> D[3. Review actual transactions and treatment]
  D --> E{Shared reference?}
  E -->|No| F[Save account and exact-reference mapping atomically]
  E -->|Yes| G[Save account only; review individual transactions]
  F --> H[Account details, activity and recorded balances]
  G --> H
```

Drafts and previews have no writes. Final save uses the existing registration repository and exact-reference mapping engine within one database transaction. Mapping failures roll registration back. A read-only zero account-ID sentinel makes every existing numeric link a conflict during a new-registration preview. References remain paged at 50; previews at 20, with the existing 100-row engine traversal. No provider-only ownership, inferred balances, fuzzy reference matching or financial-policy changes are introduced. Existing loans, reversals and conflicting links retain their safeguards. Advanced mapping removal remains accessible from account details. Original identifier metadata remains available as optional fields; metadata alone never activates matching.

## Profile and typography

Profile's personal-finance subtitle is shortened and the crossed-out device/cloud copy is removed. Accounts replaces the long Financial Instruments menu label. The compact navy observed-balances card sits between the profile card and Manage your finances. It shows the latest recorded KES SMS evidence for M-PESA, M-Shwari savings and KCB M-PESA savings, with history links. The compact card omits the heading, wallet icon, explanatory subtitle and timestamps. Each account name has its own adjacent eye icon; the account-name/eye header toggles only that account. Debt, other currencies and manual snapshots cannot substitute for these balances. Missing observations are not zero. Amounts start hidden, have accessible per-account show/hide controls and hide when the application leaves the foreground. Large text/narrow widths stack the three columns.

The shared AppTheme explicitly requests Roboto. No custom font assets or Google Fonts dependency are declared. The dashboard uses a compatibility Material theme; Android's default Material text is also Roboto. This change retains the font family and existing screen-level font weights/sizes. Test captures load the installed SDK's Roboto fonts instead of the test-only Ahem font.

## Fuliza evidence repair

The older extractor accepted a numeric outstanding amount but ignored the already-fixtured confirmed SMS saying an amount from M-PESA was used to **fully pay your outstanding Fuliza M-PESA**. Product extractor v2 now accepts that exact confirmed full-settlement format as explicit clearance evidence (zero debt), preserving its matched clause and SMS receipt-time basis. It does not subtract principal, infer zero from a limit, treat partial repayment as full settlement, or change financial transaction parsing. Later numeric borrowing observations supersede an older clearance normally.

Startup/resume maintenance reconciles missing Fuliza evidence from stored raw SMS in bounded 200-row pages, using stable observation IDs. It does not reimport financial records or replace existing observations/associations. The existing historical extraction action also supports the new clause. A message not present in stored history, or an unsupported wording, cannot be reconstructed. All displays remain observations as of the SMS, not a live lender balance.

## Automatic purpose categories

Offline deterministic matching uses normalized whole merchant words, a small explicit merchant list and parsed airtime subtypes. It does not use payment amounts, personal surnames, SMS marketing text, location guesses or external services. Conflicting merchant descriptions stay uncategorized. Eligible income gets source labels (From people, From companies, From financial institutions) rather than invented salary/gift/profit purposes. Financial meaning is evaluated first: loans, savings, investments, internal transfers, unspecified provider movements and expense reversals are excluded.

Priority: manual choice or manual uncategorized override > user saved identity rule > automatic merchant/source hint. Deleting a saved rule still retains its old rule-derived assignments. Hidden categories are never chosen for new automatic matches. New imports run user rules then system hints. Startup maintenance also applies the same bounded 250-row process to stored history. Categories includes Categorize stored transactions and an all-time, kind-qualified Review uncategorized link. Transaction Details identifies automatic matching and allows correction using the existing transaction-only/similar workflow.

Schema v12 widens only the category-assignment origin constraint to add `automatic`, keeping system hints distinct from manual and saved-rule assignments. It seeds six additional built-in category IDs without replacing existing names or hidden settings. It does not change financial records, raw SMS, account references or money fields. Migration tests cover v11 assignment preservation and foreign-key integrity; older upgrade tests remain in the suite.

## SMS timings

`SMS_LATENCY` diagnostics are enabled by default in debug/profile builds, disabled in release, and can be explicitly controlled with `--dart-define=SMS_LATENCY=true|false`.

Stages:

1. `event_received`: entry to the Dart telephony callback; timestamp is independent of the SMS-declared transaction time.
2. `local_save`: after successful transaction commit, before audit-log writes.
3. `screen_updated`: a post-frame callback on a current, unlocked, foreground Home/Activity route using refreshed records containing that source message. Hidden tabs, failed/loading Activity results and mismatched Home periods cannot complete the trace.

This is a refreshed data-frame boundary, not a physical display measurement, individual row visibility guarantee, native broadcast timestamp or network/carrier latency. Background traces survive to resume; their elapsed screen delay includes time when the user was away. Same-session samples use a monotonic Stopwatch; resumed samples are labelled `wall_resume`. Diagnostics add some overhead and synthetic widget-test timings are not device benchmarks.

Only random trace IDs and timing metadata are emitted in diagnostic log lines. No SMS body, party name or amount is logged by this instrumentation. Pending trace files in app-support `sms_latency/` contain an internal source ID for correlation; resume prunes them to 100 and seven days. Completed traces are removed. Diagnostics failures cannot roll back or invalidate a successful import.

Device procedure:

```text
flutter run --profile --dart-define=SMS_LATENCY=true
adb logcat -v time > sms-timing.txt
# Receive a supported M-PESA SMS while Home or Activity is visible.
# Repeat with the app backgrounded, then resume it.
python tool/summarize_sms_latency.py sms-timing.txt
```

The summary separates monotonic and resume samples, deduplicates trace IDs and reports p50/p95. No Android device was connected during implementation, so real delivery measurements remain a device check. Flutter previews and the saved timing sample use synthetic data only.
