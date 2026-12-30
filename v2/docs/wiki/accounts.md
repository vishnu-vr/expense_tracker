# Account balances (D-035)

Every member of a home sees every member's account balances: bank accounts
read from bank SMS on Android, credit cards (available limit, kept out of
the total), and accounts kept by hand. **Experimental**, on branch
`exp/account-balances`, build 1.0.0 (16).

## What the user sees

| Where | What |
|---|---|
| Home › **Balances** card (once the home has an account; under "For you") | Household total, "3 accounts · 1 card · oldest reading 9 days ago" → `/accounts` |
| Profile › Manage › **Account balances** | The same screen; the way in before the first account exists |
| `/accounts` | Household total (bank + manual), accounts grouped by member (you first) with "Updated 3 days ago" and "may be out of date" after 7 days, cards in their own section, **Add account** |
| `/accounts/:id` | Balance (or available limit), who owns it and how the last reading arrived, trend line, one history row per day; for the owner: **Refresh**, rename, edit balance (manual only), **Stop tracking** (SMS) or **Delete account** (manual) |
| Profile › Bank SMS detection › **Share account balances with home** | The capture switch, off by default, with what is uploaded; "Track stopped accounts again" when some were stopped on this phone |

All amounts go through `moneyProvider`, so **Hide amounts** masks them (the
trend line is hidden too). iPhone members have manual accounts only (no SMS
on iOS, D-005) and see everyone's.

## Privacy

- Uploaded from a bank message: **bank, last digits, balance or limit, kind
  and the time**. Never the message text: `BalanceWorker` has no input for
  it and the security rules allow those fields only.
- Balances are **never** read by the assistant, reports, insights or any
  prompt (D-032 stands). Nothing in `backend/functions/src` reads
  `accounts` except `leaveHome`, which deletes.
- Nothing is logged or notified. Capture is off until the member turns it on.
- **Stop tracking** deletes the account and its history for everyone and
  adds the account to this phone's ignore list. Leaving the home deletes the
  leaver's accounts and history (`leaveHome`).

## Parts

| Part | File |
|---|---|
| Balance parser (pure): bank balance, card limit, balance-only | `app/android/app/src/main/kotlin/com/vapps/track_expense/BalanceParser.kt` |
| Amount parser steps around the balance | `…/SmsParser.kt` (`parse`, `parseDetails`) |
| Receiver branch (before suggest / auto-add) | `…/SmsReceiver.kt` |
| Worker and native write (account + day's history in one batch) | `…/BalanceWorker.kt`, `…/BalanceWriter.kt`, `…/NativeFirebase.kt` |
| Switch, newest-reading guard (`BalanceLog`), ignore list | `…/SmsPrefs.kt` |
| Channel methods `setBalanceCapture`, `ignoreBalanceAccount`, `clearIgnoredBalanceAccounts` | `…/MainActivity.kt` ↔ `app/lib/core/data/sms_detection.dart` |
| Model and helpers (total, grouping, stale, trend) | `app/lib/core/domain/account.dart` |
| Refresh table (bank → enquiry number) | `app/lib/core/domain/balance_enquiry.dart` |
| Repository, demo and Firestore implementations | `AccountsRepository` in `core/data/repositories.dart`, `DemoAccountsRepository`, `core/data/firebase/firebase_accounts_repository.dart`, `mappers.dart` |
| Providers (`accountsProvider`, `accountHistoryProvider`, `linkOpenerProvider`), stub and override, routes | `app/providers.dart`, `app/backend.dart`, `app/router.dart` |
| Screens | `features/accounts/accounts_screen.dart`, `account_screen.dart`, `account_sheet.dart`; Home card in `features/home/home_screen.dart` |
| Rules, schema, leave cleanup | `backend/firestore.rules`, `backend/SCHEMA.md`, `backend/functions/src/handlers/leave-home.ts` |

## Capture flow

```
SMS → SmsReceiver: detection on, RECEIVE_SMS granted
    → "Share account balances" on?
        BalanceParser.parse(sender, body):
          OTP? no reading.  Sender is a phone number? no reading.
          card wording (Avl Lmt / Avl Limit / Available Credit Limit) → kind card
          bank wording (Avl/Avbl/Available/Clear/Total Bal, "Bal:", "Balance in
            A/c … is Rs …"); minimum, average, outstanding balances and
            "SMS BAL to …" instructions are not readings
          needs a bank (sender id, else text) AND last digits, else dropped
        → BalanceWorker (bank, last digits, kind, balance, time; no text)
        → balance-only message? stop here
    → otherwise on to suggest / auto-add as before
Worker → signed in to a home with Firebase ids (real project only)? else drop
       → account on this phone's ignore list? drop
       → a reading at least as new already written from this phone? drop
       → batch: set(merge) homes/{homeId}/accounts/{uid}_{kind}_{bank}_{last4}
                set          …/history/{yyyyMMdd}   (the day's last reading wins)
         offline it stays queued in Firestore's cache like any other write
```

`SmsParser` changes that apply whether or not sharing is on:
- a stated balance or limit is blanked before the amount is read, so a
  message that gives the balance first keeps the right amount;
- a message with a balance, no "money moved" word and no other amount is
  **balance-only**: `parse` and `parseDetails` return null, so it is no
  longer suggested as an expense or queued for review.

The `name` field is never written by the phone, so a rename survives later
readings. `createdAt` is written the first time this phone sees the account.
Demo and emulator builds push no Firebase ids (D-029), so there the worker
drops every reading; capture can only be seen end to end on the real project.

## Refresh

`balance_enquiry.dart` maps the short bank name to that bank's own
missed-call number and/or balance SMS. The buttons open `tel:` / `sms:` links
(`url_launcher`): the user places the call or presses send, the app sends
nothing and has no new permission. The bank's reply is captured like any
other message. It only works from the number registered with the bank, and
the button is hidden for banks without an entry and for other members'
accounts.

Every number was read on the bank's own website on 2026-12-30:

| Bank | Missed call | SMS | Source |
|---|---|---|---|
| ICICI | 9594612612 | `IBAL` to 9215676766 | icici.bank.in › SMS banking |
| Axis | 18004195959 | `BAL` to 9951860002 | axis.bank.in › Missed call service |
| Kotak | 18002740110 | `BAL` to 9971056767 | kotak.bank.in › Help center › account balance |
| IndusInd | 18002741000 | | indusind.bank.in › Missed call banking |
| PNB | 18001802223 | | pnb.bank.in/Missed-Call.html |
| Bank of Baroda | 8468001155 | `BAL <last 4>` to 8422009988 | bankofbaroda.bank.in › Missed call service, SMS banking |
| Canara | 8886610360 | | canarabank.bank.in › Missed call banking |
| Federal | 8431900900 (one-time SMS registration first) | | federal.bank.in/missed-call-balance-enquiry |
| IOB | 9210622122 | | iob.bank.in › Contact centre information |
| Central Bank | 9555244442 | | centralbank.bank.in › Missed call facility |

Full URLs are in the file. **Not listed, because the bank's own page could
not be read or was unclear:** HDFC (site refused automated reads), SBI (two
official pages disagree on the numbers, and it needs a one-time `REG`),
Yes, IDFC FIRST, Union, AU, Bank of India. Add a bank only after reading
its own page; never from memory or a third-party site. The pages were read
through an automated fetch, so check a number by hand if a bank's button
ever misbehaves.

## Data

`homes/{homeId}/accounts/{id}` and `…/history/{yyyyMMdd}`: see
[`../../backend/SCHEMA.md`](../../backend/SCHEMA.md). Members read; only
`ownerId` writes; the field allowlist keeps anything else out. Nothing is
added to `transactions`, and the `accountId` ban there stays (D-008).

## Limits and open items

- The balance wording comes from public formats, not real messages. Real
  samples from both members' banks are needed
  ([roadmap.md](roadmap.md) › Blocked on the owner).
- Rules and `leaveHome` are **not deployed** to `prod` yet. Until they are,
  the distributed build shows an error state on Balances and saves nothing.
- The newest-reading guard and the ignore list are per phone. A second phone
  of the same member, or a reinstall, starts fresh.
- A balance is what the last message said; a payment that sent no SMS is not
  reflected. Readings older than 7 days say "may be out of date".
- History is one doc per day with no pruning; the screen reads the last 90.

## Testing by hand

Real project only (see Capture flow). Detection and sharing on, both
permissions granted, signed in to a home:

```
adb emu sms send HDFCBK "Avl Bal in HDFC Bank A/c XX1234 as on 30-DEC-26 is INR 12,345.67. Cheques are subject to clearing."
adb emu sms send HDFCBK "Rs.1,499.00 debited from A/c XX1234 on 30-12-26 to VPA swiggy@icici (UPI Ref No 123456789012). Avl Bal Rs 10,846.67"
```

The first creates "HDFC ··1234" at ₹12,345.67 with no notification and no
review item; the second updates it to ₹10,846.67 and is also handled as a
payment. A second member signed in to the same home sees both. Checklist:
[testing.md](testing.md#manual-account-balances-checklist-d-035).
