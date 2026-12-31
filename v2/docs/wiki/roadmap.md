# Roadmap and open items

Updated 2026-12-30. The approved plan lives in the owner's Claude Code plans
folder; this page is the working copy.

## Done

- Flutter app with every v1 screen, in the Ledger design, light and dark.
- Firebase backend for schema v2: rules, indexes, 8 functions, eval harness,
  migration script (not run).
- Live project `expense-tracker-v2-5c9fa`: Firestore (asia-south1), rules and
  indexes, functions, Vertex AI, Android + iOS apps registered, app connected.
- Live smoke test: all 11 checks pass, including a real assistant answer.
- Eval on `gemini-3.8-flash`: 35/35, all figures exact (D-020).
- v1 data migrated: 9 accounts, 6 households, 2,795 entries, totals match (D-023).
- Admin billing & usage dashboard live: `getAdminDashboard` deployed, owner is admin, build 1.0.0 (3) distributed (D-024, 2026-11-14).
- SMS category suggestions (D-032, experimental, build 1.0.0 (11)): default
  Storage bucket (asia-south1) with `storage.rules`, `suggestSmsCategory`
  deployed, live smoke 24/24 (2026-11-17). Gemma model file uploaded
  2026-11-18; first on-phone run pending.
- AI expense reports (D-033, experimental, branch `exp/ai-reports`, build
  1.0.0 (14) on App Distribution 2026-11-23): Reports screen from Insights,
  monthly report on the 1st with a push, on-demand reports with comparisons,
  AI narrative under a number guard, wait times per model while a report is
  written. Rules and functions deployed and the narrative eval run
  2026-11-23 (Flash and Flash-Lite 10/10 after raising the output cap;
  [reports.md](reports.md)).
- Account balances (D-035, D-036, experimental, branch
  `exp/account-balances`, build 1.0.0 (17), not distributed or deployed
  yet): balances read from bank SMS on Android and shared with the home,
  cards, manual accounts, daily history, a Refresh shortcut for 10 banks;
  the app sends the balance-enquiry SMS after a preview (any bank, per-account
  SIM), and a member can ask another to update with one tap on a
  notification ([accounts.md](accounts.md)).
- Google sign-in enabled and wired in the app; reaches Google's sign-in screen
  on Android.

## Blocked on the owner

| Item | Why it needs you |
|---|---|
| Request a Claude quota increase in Vertex AI (D-022) | Quota requests are made by the project owner in the console |
| Finish installing Xcode + CocoaPods | iOS build |
| Play Store SMS permission declaration (needed before any Play release; D-005, D-029); it now has to cover `SEND_SMS` as well as `RECEIVE_SMS` (D-036) | Your developer account |
| 10–20 real bank SMS samples (numbers and names changed) for the auto-add parser tests, your phone model for Gemini Nano, and the manual SMS auto-add checklist on your phone (testing.md, D-029, D-030) | Real messages and a real phone signed in to the live project |
| Go-ahead to deploy the stricter Firestore rule for `source` (the live rules already accept it; D-029) | A production deploy |
| Go-ahead for the Flash-Lite eval subset (billed, ~66k input tokens), then deploy `askAgent` and ship build 1.0.0 (6) (D-027) | Billed run and a production deploy |
| Go-ahead for the voice/Malayalam eval subset on Flash and Flash-Lite (billed, 8 questions × 2 models), then deploy `askAgent`, run the manual voice checklist on a real phone, and ship build 1.0.0 (7) (D-028) | Billed run, a production deploy and a real microphone |
| Go-ahead to deploy `getAdminDashboard` (shows SMS suggestion counts) and the Firestore rules for `aiRateLimits` (the live rules already deny it by default) (D-032) | Production deploys |
| Try category suggestions on your S24 Ultra: Cloud vs Gemma on a few unfamiliar shops and replies, and Gemma's speed (testing.md steps 20–24) | A real phone and real payments |
| Run the manual reports checklist on your phone with build 1.0.0 (14): last month vs the month before against the Ledger, open from the push on the 1st (testing.md, D-033) | Real data and a real phone |
| Real balance SMS samples from both members' banks, with amounts and digits changed (balance enquiry replies and payment messages that state a balance; D-035) | The balance wording is from public formats; without real messages capture may miss some banks |
| Go-ahead to deploy to `prod`, once, for D-035 and D-036: the Firestore rules (`accounts`), `leaveHome`, the new `requestBalanceUpdate` and the changed `onNotificationCreated` | A production deploy; until then Balances cannot load or save in the distributed build and Ask to update fails |
| Run the manual balance enquiry and request checklist on both phones with build 1.0.0 (17) (testing.md, D-036) | Two real phones, real SIMs registered with the banks, and the deploy; each send costs an SMS |
| HDFC and SBI balance-enquiry numbers, read from the bank's own page or app (D-035). Since D-036 you can type them into the enquiry sheet yourself; tell me and they go into the built-in table | Their sites could not be read automatically, and SBI's pages disagree |
| Turn on the Cloud Billing export to BigQuery (dataset `billing_export`, US multi-region; D-024) | Only a billing account admin can, in the console; see operations.md › Billing dashboard |

## Next up (in order)

1. Compare Claude in the eval once its quota is granted (D-022); pick the
   model on accuracy first, then latency and cost (D-010).
2. Household members install the v2 build and sign in with their usual
   accounts (data migrated 2026-11-14, D-023).
3. Release signing key, register its SHA-1, internal testing track.
4. Turn on App Check enforcement (`ENFORCE_APP_CHECK=true`) once release
   builds ship with Play Integrity / App Attest.

## Planned features

- **SMS auto-add** is built and experimental on branch `exp/sms-auto-add`
  (D-029, D-030, [sms.md](sms.md)), distributed as build 1.0.0 (9) with
  notification questions, payee memory and the evening catch-up. Next: tune
  the templates with real messages, then decide whether it leaves
  "experimental".
- **On-device AI.** Gemini Nano suggests categories in the SMS review list
  (D-029, foreground only); the SMS screen says why it is unavailable
  (D-030). Galaxy S24 phones are not on Google's Prompt API device list.
  Still to measure: accuracy and device coverage on real phones; Apple's on-device model for iOS has no SMS use.
- What-if tool for the assistant; category suggestions from embeddings.
- Talk mode: speak the answer sentence by sentence as it streams (D-028 v1
  waits for the whole answer, about 10 s).
- Retire the v1 Angular app once v2 is in use.
