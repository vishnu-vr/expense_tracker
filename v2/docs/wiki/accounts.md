# Account balances (D-035, D-036)

Every member of a home sees every member's account balances: bank accounts
read from bank SMS on Android, credit cards (available limit, kept out of
the total), and accounts kept by hand. The app can send the bank's
balance-enquiry SMS after a preview, and a member can ask another to update
(D-036). **Experimental**, on branch `exp/account-balances`, build
1.0.0 (17).

## What the user sees

| Where | What |
|---|---|
| Home › **Balances** card (once the home has an account; under "For you") | Household total, "3 accounts · 1 card · oldest reading 9 days ago" → `/accounts` |
| Profile › Manage › **Account balances** | The same screen; the way in before the first account exists |
| `/accounts` | Household total (bank + manual), accounts grouped by member (you first) with "Updated 3 days ago" and "may be out of date" after 7 days, cards in their own section, **Add account**; **Ask to update** beside another member who has accounts read from bank messages (D-036) |
| `/accounts/:id` | Balance (or available limit), who owns it and how the last reading arrived, trend line, one history row per day; for the owner: **Refresh** (Missed call, and Send SMS, which on Android opens the enquiry sheet), rename, edit balance (manual only), **Stop tracking** (SMS) or **Delete account** (manual) |
| Notification on the other member's Android phone | "Priya asks you to update balances. Sends 2 SMS: ICICI XX1234, HDFC XX9876." with **Update** and **Not now**; afterwards what was sent and what was not (D-036) |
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
- The enquiry number, text and SIM for an account stay in the phone's
  `sms_detection` prefs (not backed up). They are never uploaded or logged;
  a request and its notification carry account labels only (D-036).
- Nothing is sent without a tap on the sending phone (see Refresh).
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
| Refresh table (bank → enquiry number), what may be sent (`cleanEnquiryNumber`, `cleanEnquiryText`) | `app/lib/core/domain/balance_enquiry.dart` |
| Enquiry sheet (D-036) | `features/accounts/enquiry_sheet.dart` |
| Saved enquiry per account, rules, approval (pure codec + prefs) | `…/BalanceEnquiryStore.kt` (`SavedEnquiry`, `EnquiryRules`, `BalanceEnquiryCodec`) |
| Sending with `SmsManager` on the chosen SIM, sent reports, SIM list | `…/BalanceSender.kt` |
| Channel methods `simCards`, `balanceEnquiry`, `saveBalanceEnquiry`, `sendBalanceEnquiry`, `requestSendPermissions`; `status.sendGranted` | `…/MainActivity.kt` ↔ `app/lib/core/data/sms_detection.dart` |
| Ask to update: callable, push per platform | `backend/functions/src/handlers/request-balance-update.ts`, `handlers/notifications.ts`, limits `BALANCE_REQUESTS` in `config.ts` |
| Request on the phone: what it may send and the wording (pure), FCM service, notification, Update / Not now | `…/BalanceRequest.kt`, `…/PushMessagingService.kt`, `…/SmsNotifications.kt` (`balanceRequest`, `balanceResult`), `…/SmsActionReceiver.kt` |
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
missed-call number and/or balance SMS. **Missed call** opens the dialer
(`tel:` link); the user places the call. The bank's reply is captured like
any other message. It only works from the number registered with the bank,
and Refresh is hidden for other members' accounts and manual accounts.

**Send SMS on Android (D-036)** is offered for every account of yours read
from bank messages, listed bank or not:

```
Send SMS → enquiry sheet, every time
         number + text: saved on this phone, else the built-in table, else empty
         both editable; two SIMs → "SEND FROM" picker (must choose once)
         "Your operator may charge for this SMS."
Send     → number 5–15 digits, text one SMS (≤160 plain characters)?
         → SEND_SMS granted? else ask for SEND_SMS + READ_PHONE_STATE (first time)
             refused → the enquiry is kept (not approved) and the SMS app opens
                       with the same number and text, as before D-036
         → MainActivity `sendBalanceEnquiry`: BalanceEnquiryStore.save
           (a changed number or text is no longer approved)
           → BalanceSender: SmsManager for that SIM, sent report within 20 s
           → reported sent: the enquiry is marked approved
         → "Sent. The reply will update …", or the reason it failed
```

On iPhone, and for the SMS on other platforms, Send SMS still opens the SMS
app for listed banks only. **Stop tracking** also deletes the saved enquiry.

## Ask to update (D-036)

```
Balances › Ask to update (another member with SMS accounts)
  → callable requestBalanceUpdate({targetUid})
      same home? not yourself? ≤10 a day and ≥60 s apart (aiRateLimits)
      → notifications doc {type: balance_request, recipientId, …}; no
        number, text or account in it; `accounts` is not read
  → onNotificationCreated → sendNotificationPush, to recipientId's tokens:
      Android token with balanceActions (build 17+): data-only, high
        priority, TTL 24 h
      any other token (iPhone, older builds): normal notification → Balances
Other phone → PushMessagingService (extends and replaces the plugin's FCM
  service; everything else passes through to the plugin)
      older than 24 h, or not for the member signed in here? drop
      → notification, labels only:
        approved enquiries + SEND_SMS: "Sends 2 SMS: ICICI XX1234, HDFC
          XX9876." [Update] [Not now]
        none approved or no permission: "Open Balances and send an enquiry
          once…" (no Update; the tap opens /accounts)
Update → the phone must be unlocked → SmsActionReceiver.BALANCE_UPDATE
      → re-reads the store: approved, valid, account id starts with this uid
      → BalanceSender.sendAll (8 s in all) → "Sent: … Not sent: … (SIM not in
        the phone)"
Replies → ordinary bank messages → the capture flow above
```

An enquiry becomes approved only by being sent once from the sheet, so the
first refresh of each account is always done by its owner in the app. The
request is also listed in the other member's Activity; tapping it opens
Balances.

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
Yes, IDFC FIRST, Union, AU, Bank of India. For these the owner types the
number and text into the enquiry sheet once (D-036); it is remembered on
that phone. Add a bank only after reading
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
- Rules, `leaveHome`, `requestBalanceUpdate` and the changed
  `onNotificationCreated` are **not deployed** to `prod` yet. Until they are,
  the distributed build shows an error state on Balances, saves nothing, and
  Ask to update fails with "Could not ask".
- The push from one phone to another has never run: it needs the deploy and
  two real phones. Sending was checked on the emulator only
  ([testing.md](testing.md)).
- A saved enquiry and its approval are per phone; a reinstall starts fresh.
- The app cannot tell whether the bank accepted the SMS, only that the phone
  sent it. A premium short code may make Android ask for confirmation, which
  a notification tap cannot answer; such an enquiry shows as "not confirmed".
- A member who has only a card is not offered Ask to update (the button sits
  on the member's group, which lists bank and manual accounts).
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
payment. To try sending on an emulator, type a harmless destination into the
enquiry sheet (another emulator's port, e.g. `5556`, or a dummy short
number); never a real bank number. A second member signed in to the same home sees both. Checklist:
[testing.md](testing.md#manual-account-balances-checklist-d-035).
