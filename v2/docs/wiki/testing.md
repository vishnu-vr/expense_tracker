# Testing

What exists, how to run it, and what each layer proves. Run the fast layers
on every change; run the slow ones before a deploy or release.

| Layer | Command | Proves | Speed |
|---|---|---|---|
| Dart logic | `cd v2/app && flutter test test/core` | Ported v1 maths, note grouping (byte-for-byte against the original TypeScript), Firestore mapping and repository behaviour (fake Firestore) | seconds |
| Widget / flow | `cd v2/app && flutter test test/features test/app` | Every screen's main flows on the demo household, routing by session, privacy masking, SMS screen and deep link; enquiry sheet, Refresh, Ask to update and the request in Activity (D-036) | seconds |
| Kotlin | `cd v2/app/android && ./gradlew :app:testDebugUnitTest` | SMS parser cases (OTP ignored, amounts, credit/debit), per-bank auto-add templates, promo/reminder rejection, merchant key vectors shared with Dart, confidence decision, 7-day dedupe, duplicate check, review queue limits, Nano answer validation; balances (D-035): per-bank balance and card-limit wording, what is not a balance, balance-only messages no longer entries, balance-first messages keep the amount, written fields, newest-reading guard; category suggestions (D-032): setting and choice, what is sent, answers checked, AI never saves, download with resume and hash against a local server, download states, memory gate; balance enquiries (D-036): saved-enquiry codec, number and text rules, approval kept only for an unchanged number and text, which enquiries a request may send, request and result wording (labels only) | ~1 min |
| On-device | `cd v2/app && flutter test integration_test` (emulator or phone connected) | The real app boots, adds an entry, finds it, opens each tab | ~2 min |
| Backend unit | `cd v2/backend/functions && npm test` | Agent tools, insight detectors, golden answers, proposals, migration transform, agent loop with a scripted model; reports (D-033): every section on fixtures (empty and income-only months, a member with no spend, refunds, different lengths, month to date, average with a missing month, the 366-day limit), the number guard, retry and template | seconds |
| Rules + handlers | `cd v2/backend/functions && npm run test:rules:emulator` | Firestore and Storage rules allow/deny (Firestore + Storage emulators), every handler against the Firestore emulator (incl. `suggestSmsCategory`: validation, category check, usage, rate limit, no text in logs; account balances (D-035): members read, owner-only writes, field allowlist, history follows its owner, `leaveHome` deletes the leaver's accounts; reports: callable auth and validation, another household cannot read or refresh, rate limit, caller's model, template fallback, monthly job run twice → one report and one notification per member, push to the recipient only; `requestBalanceUpdate` (D-036): same home, not yourself, rate limit, data-only push for Android tokens with `balanceActions` and a normal one elsewhere, clients cannot create a `balance_request`) | ~1 min |
| Live smoke | `cd v2/backend && node scripts/smoke-live.mjs` | The deployed project: rules, triggers, embeddings, one real assistant answer, one SMS category suggestion for made-up text, Storage rules; cleans up after itself, including `aiRateLimits` (`--cleanup` sweeps leftovers) | ~1 min, tiny cost |
| Report narrative eval | `cd v2/backend/functions && npm run eval:reports -- --model <id>[,<id>]` (same token setup) | Ten fixture reports through the writer: number-guard pass rate (first try / after retry / template), latency, tokens; read the narratives in the results file (D-033). Not run yet | ~2 min, billed |
| Model eval | `cd v2/backend/functions && npm run eval -- --model <id>` (token setup: [operations.md](operations.md#run-the-model-eval)) | Assistant accuracy on 43 golden questions (35 typed English + 8 voice/Malayalam, D-028); last: gemini-3.8-flash 35/35 on the original 35 | ~6 min, billed |

CI (`.github/workflows/v2-app.yml`) runs `flutter analyze` and `flutter test`
on changes under `v2/app`, and `.github/workflows/v2-backend.yml` runs the
backend build, typecheck and unit tests on changes under `v2/backend`. Rules
tests (they need Java and the emulator) are run locally.

## Screenshots

```
SHOTS_DIR=/tmp/shots flutter test --update-goldens test/features
```
Writes a PNG of each key screen with the real fonts. Without `SHOTS_DIR` the
`shot()` calls do nothing, so the normal test run never writes files.

## Writing tests

- Use `test/support/harness.dart`: `pumpApp` (fixed clock 10 Nov 2026 21:00,
  demo household), `tapVisible` (scrolls lazy lists first), `toastGone`,
  `shot`.
- Find things the way a user would: visible text, `bySemanticsLabel`,
  `byTooltip`. Icon buttons always have a tooltip for this reason.
- Pure logic gets a unit test in `test/core/domain` with hand-computed
  expectations. If you port more v1 code, compare against the original as
  `note_grouping_test.dart` does.
- Backend: pure functions in `src/core` get vitest unit tests; anything that
  touches Firestore gets a handler test in `test/integration`; rule changes
  get a case in `test/rules`.

## Manual voice checklist (D-028)

Run on a real Android phone with `--dart-define=BACKEND=firebase` (the
emulator's microphone is unreliable; demo mode uses a scripted fake voice).

1. First tap on the Talk mic asks for the microphone; deny it once and check
   the explanation toast, then allow it in settings and tap Talk again.
2. English, three turns in one conversation: each answer is spoken briefly
   and the details are on screen; it listens again after each answer; the
   turns appear in the thread and in Past conversations.
3. Say "stop" (and once "that's all"): it ends without sending anything.
   Ask "how much did we spend at the bus stop" style questions: sent normally.
4. Tap while it is speaking: speech stops and it listens again. Tap while it
   is listening: it pauses with the transcript editable; fix it and Send.
5. Stay quiet: it ends after about 8 s with "Talk ended after a quiet spell."
6. Press Home or lock the phone mid-conversation: it ends; the screen stays on
   while talking.
7. Turn on Hide amounts and ask a money question: no figures are spoken.
8. Ask for a budget change: it says to tap Confirm; saying "yes" does not
   apply it; tapping Confirm does.
9. Profile › Assistant › Voice language › Malayalam: ask two questions in
   Malayalam (and one mixed with English names). Answers are in Malayalam
   with amounts as digits. On a phone without Malayalam speech, the row and
   the Talk panel say English is used.

## Manual reports checklist (D-033)

On the phone, against the live project, after the backend deploy:
1. Insights › Reports › New report: Last month vs the month before. It opens
   in about 10 s; "Written by" names your Profile › Assistant model.
2. Check the headline Spent, Income and the category totals against the
   Ledger and Insights › Breakdown for the same month.
3. Tap a notable entry: it opens the entry. Ask about this report: Ask
   answers for the same periods.
4. This month so far vs previous: the comparison is the same days of last
   month. Try Same time last year and Typical (3-period average).
5. Add an entry in the period, tap Refresh: the totals change and "Made on"
   moves.
6. On the 1st (or with `npm run monthly-report … --execute` for your home):
   the push "Your … report is ready" opens the report, only on your own
   phone(s) per member, and Home › For you's month review opens it too.

## Manual account balances checklist (D-035)

Needs the rules and `leaveHome` deployed, two members signed in to the live
project, and an Android phone with detection on. Not run yet.

1. Profile › Bank SMS detection: **Share account balances with home** is off.
   Send a balance SMS (accounts.md › Testing by hand): nothing appears.
2. Turn it on, send it again: Home shows the **Balances** card; `/accounts`
   lists "HDFC ··1234" under You with the right amount and "Updated today".
   No "Add this entry?" notification and no review item.
3. Send a payment SMS that also states a balance: the entry is handled as
   before with the payment's amount, and the account's balance updates.
4. The second member (any platform) sees the account under your name, with
   no rename, Refresh or Stop tracking.
5. Rename it; send another balance SMS: the name stays, the balance changes.
6. Add a manual account, edit its balance: the total and today's history row
   follow. Hide amounts masks every figure.
7. On an account of a listed bank, Refresh › Missed call opens the dialer
   with the number filled in; Send SMS opens the enquiry sheet (below).
8. Stop tracking: the account disappears for both members; the same SMS
   does not bring it back until "Track stopped accounts again".
9. A member leaves the home: their accounts disappear for the others.

## Manual balance enquiry and request checklist (D-036)

Needs build 1.0.0 (17) on two Android phones, both members signed in to the
live project with the rules and functions deployed. Not run yet. Steps 1–5
cost one SMS per send.

1. Your own account › Refresh › Send SMS: the sheet shows the bank's number
   and text (empty for HDFC and SBI: type them from the bank's site). Nothing
   has been sent yet.
2. Tap Send: Android asks to send SMS and to read phone state once. Deny:
   the SMS app opens with the same number and text. Allow (tap Send again):
   with two SIMs the sheet asks which; then "Sent. The reply will update …"
   and the message is in your SMS app's sent list.
3. The bank's reply updates the account with no notification or review item.
4. Open the sheet again: the number, text and SIM are remembered.
5. On the other phone open Balances › **Ask to update** beside your name:
   "Asked … to update". Twice within a minute: "You just asked. Give it a
   minute."
6. Your phone: "… asks you to update balances. Sends 1 SMS: ICICI XX1234."
   with Update and Not now, also with the app closed. On the lock screen only
   "A request to update balances" shows, and Update asks for the unlock.
7. Tap Update: "Balance enquiry sent"; the balance changes on both phones.
8. Change the text in the sheet without sending (deny, or cancel), ask
   again: that account is no longer in the list, and with none left there is
   no Update button and the tap opens Balances.
9. A phone still on build 15 or 16, or an iPhone, gets an ordinary
   notification that opens the app.

On an emulator only the sending half can be tried, with a harmless
destination typed into the sheet (see accounts.md › Testing by hand).

## Manual SMS auto-add checklist (D-029, D-030, D-031)

Run on a real Android phone with a build against the live project
(`--dart-define=BACKEND=firebase`), signed in. Profile › Bank SMS detection:
detection on, Auto-add on. Use real bank messages, or `adb emu sms send` on
an emulator signed in to the live project (see [sms.md](sms.md)).

1. A payment to a well-known merchant (Swiggy, Uber, Amazon…) or one you
   always file the same way: "Added … · Undo · Change" appears; the entry is
   in the Ledger with an **Auto** badge (D-031) and note "Merchant · BANK
   XX1234"; the lock screen shows only "Entry added from a bank message".
2. Undo removes the entry. Change opens it in the edit screen.
3. A payment to an unknown payee: "Review detected entry"; Home shows "1
   detected entry to review"; the list shows amount, payee · account, time.
4. In the review list: Add (with a suggested category) saves it; tapping a
   row opens the form prefilled; swiping dismisses it.
5. The same transaction twice (e.g. a bank SMS and a UPI app SMS with the
   same reference): only one entry.
6. A payment you already typed in by hand within 15 minutes: no second entry.
7. Airplane mode, then a message: the entry appears in the Ledger at once and
   syncs (household notification) when back online.
8. A promotion, a bill reminder ("due on"), a collect request, an OTP: nothing.
9. Auto-add off: the old "Add this entry?" suggestion comes back unchanged.
10. Gemini Nano row (under Category suggestions): note the status, the
    small line under it (AICore version or code) and the phone model; tap
    "Check again". On a supported phone pick Gemini Nano, open the review list
    and check unknown payees get "Suggested by AI · Gemini Nano", never saved
    by themselves.
11. Pay a person by UPI (phone-number id): the notification reads "₹… to UPI
    xxxxx1234 — what was this for?" (or the bank's name for them) with two
    category buttons and Reply; the lock screen shows only "A payment to
    describe". Tap a button: "Added …" with Undo/Change; the entry has the
    SMS badge and note "UPI xxxxx1234 · BANK XX1234".
12. Pay the same person again: it is added on its own with the same category.
13. Reply "auto to office" to another one: saved as Transportation with note
    "auto to office · …". Reply "for ramu": the notification asks "Which
    category for 'for ramu'?" with buttons; ignore it and the review list
    shows "for ramu" in the note field.
14. In the review list, type a few words and tap a chip: saved with the words
    first in the note. Change the category of an SMS entry in the Ledger, then
    pay that payee again: the new category is used.
15. "Forget remembered payees": the count goes to none and the next payment
    to a remembered person is asked about again.
16. Leave an item unlabelled and wait for 20:30: "1 payment needs a
    description" opens the review list; turning Evening reminder off stops
    it.
17. Auto-added marker (D-031): after step 1 Home shows "1 auto-added entry
    to check"; tapping it opens the Ledger with **Auto-added · 1** on, listing
    only that entry. Entries saved from a notification button, a reply or the
    review list show **SMS**, not Auto, and are not counted.
18. Open the auto-added entry: the card "Saved automatically from a bank
    message…" with **Looks right**. Tap it: "Marked as checked", the badge
    becomes SMS, the Home line goes away. For another auto-added entry,
    change something and tap Update entry: the marker is cleared too.
19. On a housemate's phone the entry shows the Auto badge and "Not checked
    yet" without Looks right, and is not in their Home count or filter.
20. Category suggestions (D-032), Cloud: pick Cloud (Flash-Lite). Pay an
    unfamiliar shop (e.g. a café): the notification reads "₹… to <SHOP> —
    AI suggests Food" with Approve, Change and Reply; the lock screen says "A
    payment to approve". Nothing is in the Ledger yet. Approve: "Added …",
    the entry shows **SMS** (not Auto). Pay the same shop again: added on
    its own from payee memory (Auto), no AI asked.
21. Leave one AI suggestion: the review list shows "Food · Suggested by AI ·
    Gemini Flash-Lite" with Approve; with two or more, "Approve all AI
    suggestions (N)" asks "Approve N AI suggestions?" first.
22. Reply something vague ("for ramu") to a question: after a few seconds
    the notification may change to "… — AI suggests …" with Approve.
23. On-device: pick "On-device: Gemma 3 1B", tap Download on Wi-Fi (on
    mobile data it says "Waiting for Wi-Fi"); progress shows in the
    notification and the screen, then "Ready on this phone". Turn on airplane
    mode and pay an unfamiliar shop: an AI suggestion still arrives (note how
    long it takes). Delete frees the space and sets the option to Off.
24. Switch between Cloud and Gemma on the same payees and compare.

## Known gaps

- Account balances (D-035): `BalanceWorker`'s native write has only unit
  tests on its pure parts (parser, fields, guard); demo and emulator builds
  have no Firebase ids, so receiver → worker → Firestore has never run. The
  rules are tested on the emulator but not deployed.
- Balance enquiries and requests (D-036): `BalanceSender`, the notification
  and `PushMessagingService` have unit tests on their pure parts only
  (rules, codec, selection, wording). The push from one phone to another has
  never run; it needs the deploy and two real phones. `ledger_entry_test`
  "adding an entry…" fails whenever the real month differs from the test
  clock's (November 2026), because the entry form's default date is the real
  clock; it predates D-035.

- `FunctionsAgentRepository` (the streaming client) and
  `FirebaseSessionRepository` have no automated tests; they were exercised by
  hand against the emulators and the live project.
- iOS has never been built or tested.
- `DeviceVoiceService` (the speech plugins) has no automated tests; the Talk
  flow is covered with `FakeVoiceService` and the manual checklist above.
- Push delivery and the daily insights schedule have not been observed live.
- Reports (D-033): the callables, the monthly schedule and its push have only
  run against the emulator with a fake model; the narrative eval on real
  models has not been run.
- SMS auto-add's native Firestore write, Undo and the duplicate check against
  saved entries have only been tested with unit tests and fakes: the emulator
  run (receiver → worker → review list, dedupe, promo/OTP rejection, deep
  link) used a demo build because signing in needs the owner's account.
  Gemini Nano has not run on a supported phone yet. The D-030 notification
  questions, reply guess, payee memory and evening job were run on the
  emulator with a fake table, so every save ended in "Could not save the
  entry"; a real save from a notification has not been observed. The
  `autoAdded` marker (D-031) is covered by Kotlin, mapper, repository and
  widget tests only.
