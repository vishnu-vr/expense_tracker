import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:track_expense/app/providers.dart';
import 'package:track_expense/app/router.dart';
import 'package:track_expense/core/data/demo_repository.dart';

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
    // HDFC's enquiry number could not be confirmed, so there is no Refresh.
    expect(find.text('Refresh'), findsNothing);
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

  testWidgets('Refresh opens the dialer or the SMS app with the bank\'s enquiry filled in', (tester) async {
    final opened = <String>[];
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
