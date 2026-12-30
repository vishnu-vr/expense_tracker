# Track Expense — Firestore schema v2

This is the contract between the Flutter app (`v2/app`) and the backend (`v2/backend`).
"Server" means Cloud Functions / Admin SDK, which bypass security rules.

## Collections

### `users/{uid}`
| field | type | notes |
|---|---|---|
| `email` | string | |
| `name` | string | |
| `photoURL` | string | |
| `createdAt` | Timestamp | |
| `homeId` | string | Pointer to the user's home. Rules only allow a value whose home lists the user in `memberIds`; the server additionally re-checks `memberIds` on every call. |

Subcollection `users/{uid}/fcmTokens/{token}` — `{ token, platform: 'android'|'iOS'|…, balanceActions?: true, updatedAt }` (doc id = the FCM token). Private to the user. `balanceActions` is written by Android builds from 1.0.0 (17), which build the `balance_request` notification themselves (D-036); the server sends that type data-only to those tokens only.

Access: read by self and by members of the same home (single `get`, or `where('homeId','==', myHomeId)`); create/update by self; no delete.

### `homes/{homeId}`
| field | type | notes |
|---|---|---|
| `name` | string | |
| `displayId` | string | 6-character invite code; immutable from clients |
| `ownerId` | string | uid; immutable from clients |
| `memberIds` | string[] | uids |
| `createdAt` | Timestamp | |

Access: read by members. **Create** only with `ownerId == uid` and `memberIds == [uid]` (may be batched with the `users/{uid}.homeId` update). Update by owner only. Joining an existing home goes through the `joinHome` callable and leaving through `leaveHome` (a non-owner cannot edit `memberIds` from the client). No client delete.

Subcollections (all read/write by home members unless stated):

- `categories/{id}` — `{ name, icon, color, type: 'income'|'expense' }`. Custom categories only; the built-in defaults (same ids as v1: `food`, `grocery`, `salary`, …) are merged in by the app and by the server (`functions/src/core/categories.ts`). A home doc with a default's id overrides it.
- `categoryBudgets/{categoryId}` — `{ categoryId, amount: number, updatedAt: Timestamp }`. Monthly budget; doc id = category id.
- `tags/{id}` — `{ name, color?, note?, createdBy?, createdAt? }`.
- `aiThreads/{threadId}` — `{ title, createdBy, createdAt, updatedAt, usage?: { questions, inputTokens, outputTokens, modelCalls }, lastModel?, lastMessagePreview? }`. **Personal and read-only for clients** (D-025): only the member whose uid is `createdBy` can read the thread, its messages and its proposals; list queries must filter `where('createdBy','==', uid)` (index: `createdBy` ASC, `updatedAt` DESC). Created/updated by `askAgent`, which also rejects continuing someone else's thread (`not-found`). `usage` is incremented (`FieldValue.increment`) after each successful answer; `lastModel` is the model id (e.g. `vertexai/gemini-3.8-flash`); `lastMessagePreview` is the first ~80 characters of the latest answer's first text block (or its first stat). Threads created before D-025 have no `usage`/preview until their next answer.
  - `messages/{id}` — `{ role: 'user'|'assistant', blocks: Block[], createdAt, usage? }`. Read-only for clients. Order by `createdAt`. Assistant messages carry `usage: { inputTokens, outputTokens, modelCalls, model, latencyMs }` (that one answer).
  - `proposals/{id}` — `{ action, params, summary, status: 'pending'|'applied'|'rejected', createdBy, createdAt, resolvedBy?, resolvedAt?, result? }`. Read-only for clients; resolved through `confirmProposal` (by `createdBy` only).
- `insights/{id}` — `{ kind, title, body, data, periodKey, createdAt, dismissedBy: string[] }`. Read by members; the only client write is adding/removing **your own uid** in `dismissedBy`. Doc id is stable: `<kind>_<periodKey>[_<subject>]`. A `month_review` card's `data.reportId` points at that month's report once it exists (D-033).
- `reports/{reportId}` — expense reports (D-033). **Read by every member of the home; clients never write** (only `generateReport`, `refreshReport` and the monthly job). Monthly ids are stable, `monthly_YYYY-MM`; on-demand reports have auto ids.
  ```
  { kind: 'monthly' | 'custom',
    period: { from, to /* YYYY-MM-DD */, label, days, shape: 'month' | 'month_to_date' | 'range' },
    compare: { mode: 'previous' | 'last_year' | 'average' | 'custom', label, from, to, days,
               periods /* baseline periods asked for */, periodsUsed /* with entries */ } | null,
    sections: { headline: { metrics: Metric[], baselineNote: string | null },
                categories?, members?, rhythm?, merchants?, notable?, bills?, budgets?, tags? },
    narrative: { headline, summary, changes: string[] /* ≤ 4 */, suggestions: string[] /* ≤ 3 */ },
    narrativeSource: 'model' | 'template',
    model: string | null /* e.g. vertexai/gemini-3.8-flash; null for the template */,
    modelLabel: string | null /* "Gemini Flash" */,
    timeZone, schemaVersion: 1,
    createdBy: uid | 'system', createdAt, generatedBy: uid | 'system', generatedAt }
  ```
  `Metric` = `{ key: 'spent'|'income'|'net'|'savingsRate'|'entries'|'dailyAverage', label, value: number | null, display: string | null, compare: FigureCompare | null }`; `FigureCompare` = `{ base, baseDisplay, delta, deltaDisplay, deltaPct: number | null, deltaPctDisplay: string | null }` (this − baseline; `deltaPct` null when the baseline is 0). Section shapes are the `ReportSections` type in `functions/src/core/report.ts`; every figure has a `…Display` string. Sections with nothing to show are absent, and clients must skip sections and fields they do not know. Entries are referenced by `id` with display fields (date, label, category, amount, member). `generatedAt` is the "Made on" time (changes on Refresh); `createdAt` stays. Custom reports are deleted by the monthly job after 180 days; monthly reports are kept. List query: `orderBy('createdAt','desc')` (single-field index).
- `accounts/{accountId}` — account balances (D-035). **Read by every member of the home; written only by the member in `ownerId`** (create with `ownerId == uid`; update and delete by that owner; `ownerId` never changes).
  | field | type | notes |
  |---|---|---|
  | `ownerId` | string | uid of the member whose phone or hand entered it |
  | `kind` | `'bank'` \| `'card'` \| `'manual'` | |
  | `bank` | string? | short name ("HDFC"), ≤ 40 chars; null for manual accounts |
  | `last4` | string? | last digits of the account or card, ≤ 6 chars; null for manual accounts |
  | `name` | string? | label set by the owner, ≤ 60 chars |
  | `balance` | number | for `card` it is the available limit (kept out of the household total) |
  | `balanceAt` | Timestamp | time of the bank message or the manual edit |
  | `source` | `'sms'` \| `'manual'` | how the last reading arrived |
  | `createdAt` | Timestamp? | set on the first write |
  | `updatedAt` | Timestamp | |

  The rules allow these fields only, so the message text can never be stored. Accounts read from bank messages have a deterministic id, `{uid}_{kind}_{bank}_{last4}` (bank lower-cased, letters and digits only), which lets the phone `set(merge)` offline without reading first; manual accounts have auto ids. `leaveHome` deletes the leaver's accounts and their history. Balances are never read by the assistant, reports or insights.
  - `history/{yyyyMMdd}` — `{ balance: number, at: Timestamp }`, one doc per local day (the day's last reading wins). Read by members; written and deleted only by the account's owner.

### `transactions/{id}`
| field | type | notes |
|---|---|---|
| `amount` | number | ≥ 0 |
| `categoryId` | string | |
| `date` | **Timestamp** | changed from the v1 ISO string |
| `note` | string? | |
| `type` | `'income'` \| `'expense'` | |
| `userId` | string | owner; must equal the creator's uid; immutable |
| `userEmail` | string | |
| `homeId` | string | immutable |
| `tagIds` | string[] | required (use `[]`) |
| `source` | `'sms'`? | absent when typed in; `'sms'` when added from a bank message (D-029). Rules accept only `'sms'`. Edits leave it as it is |
| `autoAdded` | bool? | `true` only when the phone saved the entry from a bank message without asking (rules, history, remembered payee; D-031); requires `source: 'sms'`. Absent for everything confirmed by a person. The owner clears it ("Looks right" or saving an edit removes the field; `false` is also accepted); an update can never set it to `true`. The live rules have no field allowlist and accept it; the stricter local rule is not deployed yet |
| `createdAt` | Timestamp | set to "now" by the client on create (see note below) |
| `updatedAt` | Timestamp | |

No `accountId`, no `embedding` (rules reject both).

Access: read by home members — list queries **must** filter `where('homeId','==', myHomeId)`. Create by a member for themselves. Update/delete by the entry's owner only.

Note: a transaction created with a `createdAt` more than 24 h in the past is treated as an import and produces no household notification.

### `transactionEmbeddings/{txId}` — server only
`{ homeId, vector: Vector(768), text, model, updatedAt }`. No client access at all. Maintained by the `onTransactionWritten` trigger. Only entries with a note have one. `text` is `"<note> | <category name> | <matched merchant> | <tag names>"` — amount, date and type are never embedded.

### `aiUsage/{YYYY-MM}_{homeId}` — server only
`{ month: 'YYYY-MM', homeId, questions, inputTokens, outputTokens, modelCalls, smsSuggestions?, smsInputTokens?, smsOutputTokens?, reports?, reportInputTokens?, reportOutputTokens?, updatedAt }`. Monthly assistant usage per household (month in Asia/Kolkata), incremented by `askAgent` after each successful answer and read by `getAdminDashboard`. `smsSuggestions` (items asked about) and `smsInputTokens` / `smsOutputTokens` are incremented by `suggestSmsCategory` (D-032) and are not part of the assistant's counts. `reports` (reports written) and `reportInputTokens` / `reportOutputTokens` are incremented by `generateReport`, `refreshReport` and the monthly job (D-033), also apart. Counts only, no text. No client access at all (D-025).

### `aiRateLimits/{YYYY-MM-DD}_{uid}` — server only
`{ day: 'YYYY-MM-DD', uid, smsSuggestCalls?, reportCalls?, balanceRequests?, balanceRequestAtMs?, updatedAt }`. Daily per-user call counters (India-time day): `smsSuggestCalls` for `suggestSmsCategory` (limit `SMS_SUGGEST.dailyCallsPerUser`, 100); `reportCalls` for `generateReport` + `refreshReport` together (limit `REPORTS.dailyCallsPerUser`, 10; D-033); `balanceRequests` and the time of the last one for `requestBalanceUpdate` (limit `BALANCE_REQUESTS.dailyPerUser`, 10, and one per 60 s; D-036). Counted before the model runs or anything is written. No client access at all (D-032).

## Cloud Storage (default bucket `expense-tracker-v2-5c9fa.firebasestorage.app`, asia-south1)

Rules in `storage.rules` (D-032): signed-in users may read `models/**`; no client writes anywhere; everything else is closed.

| object | what |
|---|---|
| `models/gemma3-1b-it-int4.json` | Manifest the app reads first: `{ file, size, sha256, license }` |
| `models/gemma3-1b-it-int4.litertlm` | Gemma 3 1B IT int4 for LiteRT-LM (from `litert-community/Gemma3-1B-IT`), downloaded by the app on Wi-Fi and checked against `size` and `sha256`. Gemma is provided under and subject to the Gemma Terms of Use (ai.google.dev/gemma/terms) |

Uploaded with `node scripts/model-storage.mjs upload <file>` (admin API, as the Firebase CLI user).

### `notifications/{id}`
`{ type: 'transaction_added'|'transaction_updated'|'transaction_deleted', message, transactionId, homeId, createdBy, createdByName, createdAt: Timestamp, readBy: string[] }`

or, for a monthly report (D-033): `{ type: 'report_ready', title: 'Your October report is ready', message, reportId, recipientId: uid, homeId, createdBy: 'system', createdByName: 'Track Expense', createdAt, readBy: [] }`, doc id `report_<homeId>_<YYYY-MM>_<uid>` (created once, so a rerun never notifies twice). The push goes only to `recipientId`, with `title`, and `data.route = /reports/<reportId>`; the app hides other members' `report_ready` docs from Activity (the rules still let any member read them; the text has no figures).

or, when a member asks another to update their account balances (D-036): `{ type: 'balance_request', title: 'Update balances?', message: 'Priya asks you to update your account balances.', recipientId: uid, homeId, createdBy: uid, createdByName, createdAt, readBy: [] }`, auto id, written by the `requestBalanceUpdate` callable. Nothing about accounts, numbers or message text is in it. The push goes only to `recipientId`: Android tokens with `balanceActions: true` get a data-only, high-priority message (`data: { notificationId, type, homeId, recipientId, fromName, route: '/accounts' }`, TTL 24 h) and the phone builds the notification with its Update button; every other token gets a normal notification (`title`, `message`) with `data.route = /accounts`.

Created by the server trigger on transaction create/update/delete, by the monthly report job and by `requestBalanceUpdate` (clients never create them). Clients may read (`where('homeId','==', myHomeId)`, `orderBy('createdAt','desc')`) and add **their own uid** to `readBy`; nothing else.

## Block (AI response blocks)

```
{ type: 'text', text }
{ type: 'stat', label, value, caption? }
{ type: 'bars', title?, items: [{ label, value: number, display: string }] }
{ type: 'transactions', items: [{ id, note, categoryName, amount, type, date /* ISO-8601 instant */ }] }
{ type: 'proposal', proposalId, action: 'set_budget'|'tag_transactions'|'recategorise', summary }
```
Source of truth: `functions/src/core/blocks.ts` (`BlockSchema`). At most 12 blocks per message.

## Insight kinds

`month_review`, `subscription_price_change`, `subscription_new`, `subscription_stopped`, `bill_missing`, `unusual_transaction`, `budget_forecast`, `merchant_habit`, `category_drift`, `budget_suggestion`, `likely_duplicate`. `data` holds the exact figures and ids behind each card (e.g. `transactionId`, `categoryId`, `spent`, `budget`, `crossingDay`); see `functions/src/core/insights/detectors.ts`.

## Indexes (`firestore.indexes.json`)

- `transactions`: (`homeId` ASC, `date` ASC) and (`homeId` ASC, `date` DESC)
- `notifications`: (`homeId` ASC, `createdAt` DESC)
- `aiThreads` (collection scope): (`createdBy` ASC, `updatedAt` DESC) — the Past conversations list
- `transactionEmbeddings`: (`homeId` ASC, `vector` VECTOR dimension 768, flat)

## Callable functions (region `asia-south1`)

| name | request | response |
|---|---|---|
| `joinHome` | `{ displayId }` | `{ id, name, displayId, ownerId, memberIds }` |
| `leaveHome` | `{}` | `{ homeId, ownershipTransferredTo: string \| null }` |
| `requestBalanceUpdate` | `{ targetUid }` — another member of the caller's home (D-036) | `{ notificationId }` once the `balance_request` notification is written. `invalid-argument` for yourself or a malformed uid; `permission-denied` when the target is not in the caller's home; `failed-precondition` when the caller has no home; `resource-exhausted` after 10 requests per caller per India-time day or within 60 s of the last one (`aiRateLimits/{day}_{uid}`: `balanceRequests`, `balanceRequestAtMs`). Reads no `accounts` doc |
| `exportTransactionsCsv` | `{ from: 'YYYY-MM-DD', to: 'YYYY-MM-DD', timeZone }` | `{ csv, filename, count }` |
| `askAgent` (streaming) | `{ threadId?, message, timeZone, model?, reply?, language? }` — `model` is a choice key (`flash`, `flash-lite`; `[a-z0-9-]{1,32}`, else `invalid-argument`); missing or unknown means the server default (D-027). `reply`: `'text'` (default) or `'voice'` (a short spoken answer comes first); `language`: `'en'` (default) or `'ml'` (Malayalam, amounts as digits) (D-028); any other value of either is `invalid-argument` | `{ threadId, messageId, blocks: Block[] }`; stream chunks `{ type:'status', text }` \| `{ type:'text', delta }` |
| `suggestSmsCategory` | `{ items: [{ text, type: 'expense'\|'income', kind?: 'payee'\|'words' }], model? }` — 1–5 items; `text` is a payee name or the user's reply words, whitespace collapsed, 1–80 characters (never SMS text); `model` is a D-027 key, default and unknown → `flash-lite`; anything else is `invalid-argument` (D-032) | `{ suggestions: (categoryId \| null)[], model }` — one per item, only ids of the household's categories of that item's direction; `model` is the display name ("Gemini Flash-Lite"). `resource-exhausted` after 100 calls per user per India-time day; `unavailable` (generic message) when the model fails. Logs counts only |
| `generateReport` | `{ from: 'YYYY-MM-DD', to, compare?: { mode: 'previous'\|'last_year'\|'average'\|'custom'\|'none', from?, to? }, timeZone, model? }` — period at most 366 days, `from ≤ to`, not after today in `timeZone`; `custom` needs `from`/`to` with the same rules; `compare` missing means `previous`; `model` is a D-027 key (missing/unknown → default; malformed → `invalid-argument`) (D-033) | `{ reportId }` once `homes/{homeId}/reports/{reportId}` is written (about 5–10 s). `resource-exhausted` after 10 generate + refresh calls per user per India-time day; the narrative falls back to a template when the model fails, so there is no `unavailable` for the model |
| `refreshReport` | `{ reportId, timeZone, model? }` (D-033) | `{ reportId }`; rebuilds the caller's household's report in place (same period and comparison); `not-found` for another household's or a missing report; same daily limit |
| `confirmProposal` | `{ threadId, proposalId, accept: boolean }` | `{ proposalId, status: 'applied'|'rejected', appliedCount, skippedTransactionIds }`; `not-found` unless the caller created the proposal |
| `getAdminDashboard` (admin only) | `{ month: 'YYYY-MM' }` | `{ month, billing, usage, assistant, households }`, see below |

`leaveHome` removes the caller from their home's `memberIds` and deletes `users/{uid}.homeId`. If the caller owned the home and members remain, `ownerId` moves to the first remaining member (returned as `ownershipTransferredTo`). An empty home and all its data are left in place; the caller's transactions stay with the household, but their `accounts` docs and history in that home are deleted (D-035). `failed-precondition` if the user has no `homeId`; a stale `homeId` is simply cleared.

All require Firebase Auth. See `README.md` for error codes and streaming notes.

### `getAdminDashboard` (D-024)

Requires the custom claim `admin: true` (`permission-denied` otherwise,
`unauthenticated` when signed out). `invalid-argument` for a malformed or
future month (months are India time). `unavailable` only when both the billing
and the usage reads fail. Amounts are in the billing currency, rounded to 2
decimals, net of credits (credits are negative).

```
{
  month: "2026-11",
  billing:
    { configured: true, currency: "INR", dataAsOf: ISO string | null,
      net, gross, credits, previousMonthNet: number | null,
      forecastNet: number | null,          // current month only
      changeVsPreviousMonth: number | null, // (forecastNet ?? net) - previousMonthNet
      byService: [{ service, amount }],    // net, sorted, small ones summed into "Other"
      topSkus:   [{ service, sku, amount, usage, unit }],  // top 10 by gross cost
      daily:     [{ date: "YYYY-MM-DD", amount }] }        // India time
  | { configured: false, reason: "not_set_up" | "no_data" | "unavailable" },
  usage: { available: boolean,             // false for months past Monitoring retention (~6 weeks)
           assistantQuestions,              // askagent requests
           functionCalls: [{ name, count }],
           firestore: { reads, writes, deletes },
           tokens: [{ model, input, output }] },
  assistant: { available: boolean,         // false if the aiUsage read failed
               questions, inputTokens, outputTokens, modelCalls,
               activeHouseholds,            // households with ≥ 1 question
               byHousehold: [{ homeId, homeName, questions, inputTokens, outputTokens }],
                                            // sorted by inputTokens + outputTokens, highest first
               sms: { suggestions, inputTokens, outputTokens } }
                                            // SMS category suggestions (D-032), not in the totals above
  households: { available: boolean,        // false if the read failed
                households, entries,         // all households; entries ever recorded
                entriesInMonth,              // entries dated in the month (Asia/Kolkata)
                activeInMonth,               // households with ≥ 1 entry in the month
                byHousehold: [{ homeId, homeName, members, entries, entriesInMonth,
                                lastEntryAt /* ISO | null; latest entry dated up to now,
                                               future-dated entries (EMIs entered ahead) are
                                               counted in `entries` but skipped here */ }] }
                                            // sorted by entriesInMonth, then entries, then name
}
```
`households` uses `count()` aggregations on `transactions` per household plus
one latest-entry lookup (index `homeId` + `date` desc). Counts and dates only:
no amounts, notes or other entry content (D-026). A failed read gives
`households.available: false` and does not fail the call.
`assistant` comes from the `aiUsage` rollup for the month; `homeName` is read
from `homes/{homeId}` ("Deleted household" if it no longer exists). Thread
titles and message text are never read or returned.
`not_set_up`: the BigQuery export dataset/table does not exist yet.
`no_data`: it exists but has no rows for the month. `unavailable`: the query
failed (usage is still returned). A failed `aiUsage` read gives
`assistant.available: false` and does not fail the call. Cached in memory for 15 minutes per month.
