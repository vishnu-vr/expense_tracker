import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:track_expense/app/providers.dart';
import 'package:track_expense/app/router.dart';
import 'package:track_expense/core/data/demo_repository.dart';
import 'package:track_expense/core/domain/account.dart';
import 'package:track_expense/core/domain/models.dart';

import '../support/harness.dart';

GoRouter _router(WidgetTester tester) =>
    ProviderScope.containerOf(tester.element(find.byType(MaterialApp))).read(routerProvider);

String _location(WidgetTester tester) => _router(tester).state.uri.toString();

Future<void> _open(WidgetTester tester, String location) async {
  _router(tester).push(location);
  await tester.pumpAndSettle();
}

void main() {
  setUpAll(loadAppFonts);

  testWidgets('Home shows a Balances card with the household total and opens the list', (tester) async {
    await pumpApp(tester);
    await tester.scrollUntilVisible(find.text('BALANCES'), 200, scrollable: find.byType(Scrollable).first);
    // 84,250.75 + 6,500 + 31,200; the card's 1,47,650 limit is not counted.
    expect(find.text('₹1,21,950.75'), findsOneWidget);
    expect(find.text('3 accounts · 1 card · oldest reading 9 days ago'), findsOneWidget);

    await tapVisible(tester, find.text('BALANCES'));
    expect(_location(tester), '/accounts');
    expect(find.text('HOUSEHOLD TOTAL'), findsOneWidget);
  });

  testWidgets('Home has no Balances card until the home has an account', (tester) async {
    await pumpApp(tester, overrides: [
      accountsRepositoryProvider.overrideWithValue(DemoAccountsRepository(testNow, seed: const [])),
    ]);
    await tester.scrollUntilVisible(find.text('Recent'), 300, scrollable: find.byType(Scrollable).first);
    expect(find.text('BALANCES'), findsNothing);

    // Profile still leads to the screen, where the first account can be added.
    await _open(tester, '/accounts');
    expect(find.textContaining('No accounts yet'), findsOneWidget);
    expect(find.text('HOUSEHOLD TOTAL'), findsNothing);
  });

  testWidgets('Balances lists accounts by member, cards apart, with how old each reading is', (tester) async {
    await pumpApp(tester);
    await _open(tester, '/accounts');

    expect(find.text('₹1,21,950.75'), findsOneWidget);
    expect(find.textContaining('Cards are not counted.'), findsOneWidget);
    expect(find.text('You'), findsOneWidget);
    expect(find.text('Rohan'), findsOneWidget);
    expect(find.text('HDFC ··1234'), findsOneWidget);
    expect(find.text('Cash at home'), findsOneWidget);
    expect(find.text('Total ₹90,750.75'), findsOneWidget);
    expect(find.text('Updated 9 days ago · may be out of date'), findsOneWidget);
    expect(find.text('Cards · available limit'), findsOneWidget);
    expect(find.text('You · Updated 2 days ago'), findsOneWidget);
    expect(find.text('₹1,47,650'), findsOneWidget);
    await shot(tester, 'accounts');
  });

  testWidgets('Hide amounts masks every balance', (tester) async {
    await pumpApp(tester, prefs: {'hideAmounts': true});
    await _open(tester, '/accounts');
    expect(find.textContaining('₹'), findsNothing);
    expect(find.text('••••'), findsWidgets);

    await _open(tester, '/accounts/u1_bank_hdfc_1234');
    expect(find.textContaining('₹'), findsNothing);
  });

  testWidgets('adding an account by hand puts it in the list and the total', (tester) async {
    await pumpApp(tester);
    await _open(tester, '/accounts');
    await tester.tap(find.text('Add account'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter a name'), findsOneWidget);
    expect(find.text('Enter the balance'), findsOneWidget);

    await tester.enterText(find.byType(TextField).at(0), 'Wallet');
    await tester.enterText(find.byType(TextField).at(1), '1,000');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();

    expect(find.text('Wallet'), findsOneWidget);
    expect(find.text('₹1,22,950.75'), findsOneWidget);
  });

  testWidgets('an account shows its balance and history; only its owner can change it', (tester) async {
    await pumpApp(tester);
    await _open(tester, '/accounts/u1_bank_hdfc_1234');

    expect(find.text('BALANCE'), findsOneWidget);
    expect(find.text('₹84,250.75'), findsNWidgets(2)); // the balance and today's reading
    expect(find.text('You · Updated today · from a bank message'), findsOneWidget);
    expect(find.text('History'), findsOneWidget);
    expect(find.text('Today'), findsOneWidget);
    expect(find.text('Yesterday'), findsOneWidget);
    expect(find.byTooltip('Rename account'), findsOneWidget);
    // HDFC is not in the built-in table: no missed call, but on Android the
    // owner can still send an enquiry they type in themselves (D-036).
    expect(find.text('Refresh'), findsOneWidget);
    expect(find.text('Missed call'), findsNothing);
    expect(find.text('Send SMS'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Stop tracking'), 300, scrollable: find.byType(Scrollable).first);
    await shot(tester, 'account');

    _router(tester).pop();
    await tester.pumpAndSettle();
    await _open(tester, '/accounts/u2_bank_sbi_4321');
    expect(find.text('Rohan · Updated 9 days ago · may be out of date · from a bank message'), findsOneWidget);
    expect(find.byTooltip('Rename account'), findsNothing);
    expect(find.text('Stop tracking'), findsNothing);
    expect(find.text('Refresh'), findsNothing);
    expect(find.text('Only Rohan can change or remove this account.'), findsOneWidget);
  });

  testWidgets('off Android, Refresh opens the dialer or the SMS app with the bank\'s enquiry filled in', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    final opened = <String>[];
    try {
      await pumpApp(tester, overrides: [
        linkOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri.toString());
          return !uri.isScheme('sms');
        }),
      ]);
      await _open(tester, '/accounts/u1_card_icici_5678');

      expect(find.text('AVAILABLE LIMIT'), findsOneWidget);
      expect(find.text('Not counted in the household total.'), findsOneWidget);
      expect(find.textContaining('only works from the number registered with the bank'), findsOneWidget);

      await tapVisible(tester, find.text('Missed call'));
      expect(opened, ['tel:9594612612']);
      await tapVisible(tester, find.text('Send SMS'));
      expect(opened.last, 'sms:9215676766?body=IBAL');
      expect(find.text('Could not open messages.'), findsOneWidget);
      expect(find.text('Send balance enquiry'), findsNothing);

      // A bank that is not listed has no Refresh there.
      _router(tester).pop();
      await tester.pumpAndSettle();
      await _open(tester, '/accounts/u1_bank_hdfc_1234');
      expect(find.text('Refresh'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });

  group('enquiry sheet (D-036)', () {
    const channel = MethodChannel('track_expense/sms');

    /// Fakes the phone: [state] is what `status` answers, [saved] the stored enquiry.
    List<MethodCall> phone(
      WidgetTester tester, {
      Map<String, Object?> state = const {'sendGranted': true},
      Map<String, Object?> afterAsking = const {'sendGranted': true},
      Map<String, Object?>? saved,
      List<Map<String, Object?>> sims = const [],
      String result = 'sent',
    }) {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return switch (call.method) {
          'reviewQueue' => const <Object?>[],
          'simCards' => sims,
          'balanceEnquiry' => saved,
          'requestSendPermissions' => afterAsking,
          'saveBalanceEnquiry' => {...(call.arguments as Map), 'approved': false},
          'sendBalanceEnquiry' => {'result': result},
          _ => state,
        };
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      return calls;
    }

    Future<void> openSheet(WidgetTester tester, String accountId, {List<String>? opened, bool linkOpens = true}) async {
      await pumpApp(tester, overrides: [
        linkOpenerProvider.overrideWithValue((uri) async {
          opened?.add(uri.toString());
          return linkOpens;
        }),
      ]);
      await _open(tester, '/accounts/$accountId');
      await tapVisible(tester, find.text('Send SMS'));
      expect(find.text('Send balance enquiry'), findsOneWidget);
    }

    String field(WidgetTester tester, int i) => tester.widget<TextField>(find.byType(TextField).at(i)).controller!.text;

    testWidgets('shows the bank\'s number and text, asks which SIM, and sends only on Send', (tester) async {
      final calls = phone(tester, sims: [
        {'id': 3, 'slot': 0, 'name': 'Airtel'},
        {'id': 7, 'slot': 1, 'name': 'Jio'},
      ]);
      final opened = <String>[];
      await openSheet(tester, 'u1_card_icici_5678', opened: opened);

      expect(field(tester, 0), '9215676766');
      expect(field(tester, 1), 'IBAL');
      expect(find.textContaining('Your operator may charge for this SMS'), findsOneWidget);
      expect(find.text('SIM 1 · Airtel'), findsOneWidget);
      expect(find.text('SIM 2 · Jio'), findsOneWidget);
      expect(calls.where((c) => c.method == 'sendBalanceEnquiry'), isEmpty);

      // Two SIMs and none chosen yet: nothing goes out.
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(find.text('Choose the SIM registered with the bank, then tap Send.'), findsOneWidget);
      expect(calls.where((c) => c.method == 'sendBalanceEnquiry'), isEmpty);

      await tester.tap(find.text('SIM 2 · Jio'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();

      expect(calls.where((c) => c.method == 'sendBalanceEnquiry').single.arguments,
          {'id': 'u1_card_icici_5678', 'label': 'ICICI XX5678', 'number': '9215676766', 'text': 'IBAL', 'sim': 7});
      expect(find.text('Send balance enquiry'), findsNothing);
      expect(find.text('Sent. The reply will update ICICI ··5678.'), findsOneWidget);
      expect(opened, isEmpty);
      expect(calls.where((c) => c.method == 'requestSendPermissions'), isEmpty);
    });

    testWidgets('a bank that is not listed starts empty; what is typed is checked, then sent', (tester) async {
      final calls = phone(tester);
      await openSheet(tester, 'u1_bank_hdfc_1234');
      expect(field(tester, 0), '');
      expect(field(tester, 1), '');
      expect(find.textContaining('kept on this phone only'), findsOneWidget);
      expect(find.text('SEND FROM'), findsNothing); // one SIM, or none listed

      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(find.text('Enter the number, 5 to 15 digits'), findsOneWidget);
      expect(find.text('Enter the text to send'), findsOneWidget);

      await tester.enterText(find.byType(TextField).at(0), '12 34');
      await tester.enterText(find.byType(TextField).at(1), 'BAL ₹');
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(find.text('Enter the number, 5 to 15 digits'), findsOneWidget);
      expect(find.text('Letters, digits and plain punctuation only'), findsOneWidget);
      expect(calls.where((c) => c.method == 'sendBalanceEnquiry'), isEmpty);

      await tester.enterText(find.byType(TextField).at(0), '55555-01234');
      await tester.enterText(find.byType(TextField).at(1), ' BAL 1234 ');
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'sendBalanceEnquiry').single.arguments,
          {'id': 'u1_bank_hdfc_1234', 'label': 'HDFC XX1234', 'number': '5555501234', 'text': 'BAL 1234', 'sim': null});
    });

    testWidgets('what was saved on the phone comes back, and a failed send stays open', (tester) async {
      final calls = phone(
        tester,
        saved: {'id': 'u1_card_icici_5678', 'label': 'ICICI XX5678', 'number': '5555500000', 'text': 'MYBAL', 'sim': 7, 'approved': true},
        sims: [
          {'id': 3, 'slot': 0, 'name': ''},
          {'id': 7, 'slot': 1, 'name': 'Jio'},
        ],
        result: 'failed',
      );
      await openSheet(tester, 'u1_card_icici_5678');
      expect(field(tester, 0), '5555500000');
      expect(field(tester, 1), 'MYBAL');
      expect(tester.widget<ChoiceChip>(find.widgetWithText(ChoiceChip, 'SIM 2 · Jio')).selected, isTrue);
      expect(find.text('SIM 1'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect((calls.where((c) => c.method == 'sendBalanceEnquiry').single.arguments as Map)['sim'], 7);
      expect(find.textContaining('Could not send.'), findsOneWidget);
      expect(find.text('Send balance enquiry'), findsOneWidget);
    });

    testWidgets('asks for the permission on the first Send; refused, it opens the SMS app instead', (tester) async {
      final calls = phone(tester, state: const {'sendGranted': false}, afterAsking: const {'sendGranted': false});
      final opened = <String>[];
      await openSheet(tester, 'u1_card_icici_5678', opened: opened);
      expect(calls.where((c) => c.method == 'requestSendPermissions'), isEmpty);

      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'requestSendPermissions'), hasLength(1));
      expect(calls.where((c) => c.method == 'sendBalanceEnquiry'), isEmpty);
      expect(calls.where((c) => c.method == 'saveBalanceEnquiry'), hasLength(1));
      expect(opened, ['sms:9215676766?body=IBAL']);
      expect(find.text('Opened in your messages app. Press send there.'), findsOneWidget);
      expect(find.text('Send balance enquiry'), findsNothing);
    });

    testWidgets('once the permission is granted, two SIMs are offered before anything is sent', (tester) async {
      var granted = false;
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        if (call.method == 'requestSendPermissions') granted = true;
        return switch (call.method) {
          'reviewQueue' => const <Object?>[],
          'balanceEnquiry' => null,
          'simCards' => granted
              ? [
                  {'id': 1, 'slot': 0, 'name': 'Airtel'},
                  {'id': 2, 'slot': 1, 'name': 'Jio'},
                ]
              : const <Object?>[],
          'sendBalanceEnquiry' => {'result': 'unconfirmed'},
          _ => {'sendGranted': granted},
        };
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      await openSheet(tester, 'u1_card_icici_5678');
      expect(find.text('SEND FROM'), findsNothing);

      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(find.text('SEND FROM'), findsOneWidget);
      expect(calls.where((c) => c.method == 'sendBalanceEnquiry'), isEmpty);

      await tester.tap(find.text('SIM 1 · Airtel'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect((calls.where((c) => c.method == 'sendBalanceEnquiry').single.arguments as Map)['sim'], 1);
      expect(find.textContaining('has not confirmed sending yet'), findsOneWidget);
    });

    testWidgets('when the phone side fails, Send falls back to the SMS app', (tester) async {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'reviewQueue') return const <Object?>[];
        throw PlatformException(code: 'unavailable');
      });
      addTearDown(() => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, null));
      final opened = <String>[];
      await openSheet(tester, 'u1_card_icici_5678', opened: opened, linkOpens: false);
      expect(field(tester, 0), '9215676766');
      await tester.tap(find.widgetWithText(FilledButton, 'Send'));
      await tester.pumpAndSettle();
      expect(opened, ['sms:9215676766?body=IBAL']);
      expect(find.text('Could not open messages.'), findsOneWidget);
    });

    testWidgets('a missed call still opens the dialer, and other members\' accounts have no Refresh', (tester) async {
      phone(tester);
      final opened = <String>[];
      await pumpApp(tester, overrides: [
        linkOpenerProvider.overrideWithValue((uri) async {
          opened.add(uri.toString());
          return true;
        }),
      ]);
      await _open(tester, '/accounts/u1_card_icici_5678');
      await tapVisible(tester, find.text('Missed call'));
      expect(opened, ['tel:9594612612']);

      _router(tester).pop();
      await tester.pumpAndSettle();
      await _open(tester, '/accounts/u2_bank_sbi_4321');
      expect(find.text('Refresh'), findsNothing);
      _router(tester).pop();
      await tester.pumpAndSettle();
      await _open(tester, '/accounts/demo-cash');
      expect(find.text('Refresh'), findsNothing);
    });
  });

  group('ask a member to update (D-036)', () {
    testWidgets('another member with accounts from bank messages has Ask to update; you do not', (tester) async {
      final repo = DemoAccountsRepository(testNow);
      await pumpApp(tester, overrides: [accountsRepositoryProvider.overrideWithValue(repo)]);
      await _open(tester, '/accounts');

      expect(find.text('Ask to update'), findsOneWidget); // Rohan's group only
      await tapVisible(tester, find.text('Ask to update'));
      expect(repo.updateRequests, ['u2']);
      expect(find.text('Asked Rohan to update. Their phone sends the enquiries once they tap Update.'), findsOneWidget);
      expect(find.text('Ask to update'), findsOneWidget); // ready again
    });

    testWidgets('a refusal from the server is shown as it is worded', (tester) async {
      final repo = DemoAccountsRepository(testNow)..requestError = 'You just asked. Give it a minute.';
      await pumpApp(tester, overrides: [accountsRepositoryProvider.overrideWithValue(repo)]);
      await _open(tester, '/accounts');
      await tapVisible(tester, find.text('Ask to update'));
      expect(repo.updateRequests, isEmpty);
      expect(find.text('You just asked. Give it a minute.'), findsOneWidget);
    });

    testWidgets('the request in Activity opens Balances', (tester) async {
      await pumpApp(tester, overrides: [
        notificationsProvider.overrideWith((ref) => Stream.value([
              HouseholdNotification(
                id: 'req1',
                type: HouseholdNotificationType.balanceRequest,
                message: 'Rohan asks you to update your account balances.',
                createdBy: 'u2',
                createdByName: 'Rohan',
                createdAt: testNow.subtract(const Duration(minutes: 5)),
                recipientId: 'u1',
              ),
            ])),
      ]);
      await _open(tester, '/notifications');
      await tapVisible(tester, find.text('Rohan asks you to update your account balances.'));
      expect(_location(tester), '/accounts');
    });

    testWidgets('a member whose accounts are all kept by hand cannot be asked', (tester) async {
      final repo = DemoAccountsRepository(testNow, seed: [
        Account(id: 'a', ownerId: 'u1', kind: AccountKind.bank, bank: 'HDFC', last4: '1234', balance: 10, balanceAt: testNow, fromSms: true),
        Account(id: 'b', ownerId: 'u2', kind: AccountKind.manual, name: 'Rohan cash', balance: 20, balanceAt: testNow),
      ]);
      await pumpApp(tester, overrides: [accountsRepositoryProvider.overrideWithValue(repo)]);
      await _open(tester, '/accounts');
      expect(find.text('Rohan cash'), findsOneWidget);
      expect(find.text('Ask to update'), findsNothing);
    });
  });

  testWidgets('renaming an SMS account keeps its balance; a manual account edits both', (tester) async {
    await pumpApp(tester);
    await _open(tester, '/accounts/u1_bank_hdfc_1234');
    await tester.tap(find.byTooltip('Rename account'));
    await tester.pumpAndSettle();
    expect(find.text('Rename account'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget); // no balance field
    await tester.enterText(find.byType(TextField), 'Salary');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Salary'), findsOneWidget);
    expect(find.text('BALANCE · HDFC ··1234'), findsOneWidget);
    expect(find.text('₹84,250.75'), findsWidgets);

    _router(tester).pop();
    await tester.pumpAndSettle();
    await _open(tester, '/accounts/demo-cash');
    expect(find.text('You · Updated 3 days ago · entered by hand'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit account'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).at(1), '7250');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('₹7,250'), findsNWidgets(2));
    expect(find.text('You · Updated today · entered by hand'), findsOneWidget);
  });

  testWidgets('Stop tracking asks first, deletes the account and tells the phone to skip it', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('track_expense/sms'),
      (call) async {
        calls.add(call);
        return call.method == 'reviewQueue' ? const <Object?>[] : const <String, Object?>{};
      },
    );
    try {
      await pumpApp(tester);
      await _open(tester, '/accounts');
      await tester.tap(find.text('HDFC ··1234'));
      await tester.pumpAndSettle();
      await tapVisible(tester, find.text('Stop tracking'));
      expect(find.text('Stop tracking HDFC ··1234?'), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(calls.where((c) => c.method == 'ignoreBalanceAccount'), isEmpty);

      await tapVisible(tester, find.text('Stop tracking'));
      await tester.tap(find.widgetWithText(TextButton, 'Stop tracking').last);
      await tester.pumpAndSettle();

      expect(calls.where((c) => c.method == 'ignoreBalanceAccount').single.arguments, {'id': 'u1_bank_hdfc_1234'});
      expect(_location(tester), '/accounts');
      expect(find.text('HDFC ··1234'), findsNothing);
      expect(find.text('₹37,700'), findsOneWidget); // 6,500 + 31,200
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('track_expense/sms'), null);
    }
  });

  testWidgets('a missing account says so', (tester) async {
    await pumpApp(tester);
    await _open(tester, '/accounts/nope');
    expect(find.text('This account is no longer here.'), findsOneWidget);
  });

  testWidgets('sms settings: sharing balances is off by default and has its own switch', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    var state = <String, Object?>{'enabled': true, 'smsGranted': true, 'notificationsGranted': true, 'ignoredBalanceAccounts': 1};
    final calls = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('track_expense/sms'),
      (call) async {
        calls.add(call.method);
        if (call.method == 'reviewQueue') return const <Object?>[];
        if (call.method == 'setBalanceCapture') {
          state = {...state, 'balanceCapture': (call.arguments as Map)['enabled']};
        } else if (call.method == 'clearIgnoredBalanceAccounts') {
          state = {...state, 'ignoredBalanceAccounts': 0};
        }
        return state;
      },
    );
    try {
      await pumpApp(tester);
      await _open(tester, '/sms');
      final title = find.text('Share account balances with home');
      await tester.scrollUntilVisible(title, 200, scrollable: find.byType(Scrollable).first);
      expect(find.textContaining('Uploads the bank, last 4 digits, balance and time'), findsOneWidget);
      expect(find.textContaining('Never the message'), findsOneWidget);
      Switch toggle() => tester.widget<Switch>(
          find.descendant(of: find.ancestor(of: title, matching: find.byType(MergeSemantics)), matching: find.byType(Switch)));
      expect(toggle().value, isFalse);

      await tapVisible(tester, title);
      expect(calls, contains('setBalanceCapture'));
      expect(toggle().value, isTrue);

      await tapVisible(tester, find.text('Track stopped accounts again'));
      expect(calls, contains('clearIgnoredBalanceAccounts'));
      await toastGone(tester);
      expect(find.text('Track stopped accounts again'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('track_expense/sms'), null);
    }
  });
}
