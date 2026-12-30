import 'package:flutter_test/flutter_test.dart';
import 'package:track_expense/core/domain/account.dart';
import 'package:track_expense/core/domain/balance_enquiry.dart';

final _now = DateTime(2026, 12, 30, 21);

Account _acc(String id, String owner, double balance, {AccountKind kind = AccountKind.bank, String? name, String? bank = 'HDFC', String? last4 = '1234', int daysAgo = 0}) =>
    Account(
      id: id,
      ownerId: owner,
      kind: kind,
      bank: kind == AccountKind.manual ? null : bank,
      last4: kind == AccountKind.manual ? null : last4,
      name: name,
      balance: balance,
      balanceAt: _now.subtract(Duration(days: daysAgo)),
    );

void main() {
  group('accounts (D-035)', () {
    final accounts = [
      _acc('a', 'u1', 1000.5),
      _acc('b', 'u1', 200, kind: AccountKind.manual, name: 'Cash'),
      _acc('c', 'u1', 50000, kind: AccountKind.card, bank: 'ICICI', last4: '5678'),
      _acc('d', 'u2', -300, bank: 'SBI', last4: '4321', daysAgo: 9),
    ];

    test('the household total is bank plus manual; cards are left out', () {
      expect(householdTotal(accounts), 900.5);
      expect(householdTotal(const []), 0);
      expect(cardAccounts(accounts).map((a) => a.id), ['c']);
    });

    test('grouped by member, the signed-in member first, cards not in a group', () {
      final groups = accountsByMember(accounts, currentUserId: 'u2', memberOrder: ['u1', 'u2']);
      expect(groups.map((g) => g.ownerId), ['u2', 'u1']);
      expect(groups[1].accounts.map((a) => a.id), ['b', 'a']); // "Cash" before "HDFC ··1234"
      expect(groups[1].total, 1200.5);
      expect(groups[0].total, -300);
      // A member with only a card has no group; an owner no longer listed still shows.
      final odd = accountsByMember(
        [_acc('x', 'gone', 5), _acc('y', 'u3', 1, kind: AccountKind.card)],
        currentUserId: 'u1',
        memberOrder: ['u1', 'u3'],
      );
      expect(odd.map((g) => g.ownerId), ['gone']);
    });

    test('titles: the owner\'s label, else bank and last digits', () {
      expect(_acc('a', 'u1', 1).title, 'HDFC ··1234');
      expect(_acc('a', 'u1', 1, name: ' Salary ').title, 'Salary');
      expect(_acc('a', 'u1', 1, bank: null).title, 'A/c ··1234');
      expect(_acc('a', 'u1', 1, kind: AccountKind.manual).title, 'Account');
      expect(_acc('a', 'u1', 1, kind: AccountKind.manual).bankLabel, isNull);
      expect(AccountKind.fromWire('card'), AccountKind.card);
      expect(AccountKind.fromWire('wallet'), isNull);
    });

    test('stale after a week, with a plain "updated" label', () {
      expect(isStale(accounts[0], _now), isFalse);
      expect(isStale(_acc('a', 'u1', 1, daysAgo: 6), _now), isFalse);
      expect(isStale(_acc('a', 'u1', 1, daysAgo: 7), _now), isTrue);
      expect(updatedLabel(_now, _now), 'Updated today');
      expect(updatedLabel(DateTime(2026, 12, 29, 23, 59), _now), 'Updated yesterday');
      expect(updatedLabel(_now.subtract(const Duration(days: 3)), _now), 'Updated 3 days ago');
      // A clock a little behind the phone's never gives a negative age.
      expect(updatedLabel(_now.add(const Duration(days: 1)), _now), 'Updated today');
      expect(oldestReading(accounts), _now.subtract(const Duration(days: 9)));
      expect(oldestReading([accounts[2]]), isNull);
    });

    test('history day ids and the trend line', () {
      expect(balanceDayId(DateTime(2026, 1, 5, 23, 59)), '20260105');
      BalancePoint p(String day, double b) => BalancePoint(day: day, balance: b, at: _now);
      final sorted = historyOldestFirst([p('20261230', 30), p('20261228', 10), p('20261229', 20)]);
      expect(sorted.map((e) => e.day), ['20261228', '20261229', '20261230']);
      final line = balanceTrend(sorted, width: 100, height: 40);
      expect(line.map((e) => e.x), [0, 50, 100]);
      expect(line.map((e) => e.y), [40, 20, 0]); // the highest balance is at the top
      expect(balanceTrend([p('1', 5), p('2', 5)], width: 100, height: 40).map((e) => e.y), [20, 20]);
      expect(balanceTrend([p('1', 5)], width: 100, height: 40), isEmpty);
    });

    test('typed balances', () {
      expect(parseBalanceInput('1,20,000.50'), 120000.5);
      expect(parseBalanceInput('₹ 500'), 500);
      expect(parseBalanceInput('-250'), -250);
      expect(parseBalanceInput('−250'), -250);
      expect(parseBalanceInput(''), isNull);
      expect(parseBalanceInput('abc'), isNull);
      expect(parseBalanceInput('NaN'), isNull);
    });
  });

  group('balance enquiry (Refresh)', () {
    test('only banks with a confirmed number have an entry', () {
      expect(balanceEnquiryFor('ICICI')!.missedCall, '9594612612');
      expect(balanceEnquiryFor('Kotak')!.smsTo, '9971056767');
      // Not confirmed on the bank's own site, so not offered.
      for (final bank in ['HDFC', 'SBI', 'Yes', 'IDFC', 'Union', 'AU', 'BOI', 'Paytm', 'Nope', null]) {
        expect(balanceEnquiryFor(bank), isNull, reason: '$bank');
      }
    });

    test('every entry has digits-only numbers and a source on the bank\'s own site', () {
      final digits = RegExp(r'^\d{7,11}$');
      for (final bank in balanceEnquiryBanks) {
        final e = balanceEnquiryFor(bank)!;
        expect(e.missedCall != null || e.smsTo != null, isTrue, reason: bank);
        if (e.missedCall != null) expect(digits.hasMatch(e.missedCall!), isTrue, reason: bank);
        if (e.smsTo != null) {
          expect(digits.hasMatch(e.smsTo!), isTrue, reason: bank);
          expect(e.smsBody, isNotNull, reason: bank);
        }
        final host = Uri.parse(e.source).host;
        expect(e.source.startsWith('https://'), isTrue, reason: bank);
        expect(host.endsWith('.bank.in'), isTrue, reason: '$bank: $host');
      }
    });

    test('SMS text and links', () {
      expect(balanceEnquiryFor('ICICI')!.smsText('567'), 'IBAL');
      expect(balanceEnquiryFor('BoB')!.smsText('0811'), 'BAL 0811');
      // Bank of Baroda wants four digits; with fewer the SMS is not offered.
      expect(balanceEnquiryFor('BoB')!.smsText('811'), isNull);
      expect(balanceEnquiryFor('BoB')!.smsText(null), isNull);
      expect(balanceEnquiryFor('Canara')!.smsText('1234'), isNull);
      expect(dialUri('18004195959').toString(), 'tel:18004195959');
      expect(smsUri('8422009988', 'BAL 0811').toString(), 'sms:8422009988?body=BAL%200811');
    });

    // The same rules as EnquiryRules in Kotlin (BalanceEnquiryTest.kt).
    test('what may be sent (D-036): digits only, one SMS of plain characters', () {
      expect(cleanEnquiryNumber('55555-012 34'), '5555501234');
      expect(cleanEnquiryNumber('56161'), '56161');
      expect(cleanEnquiryNumber('1234'), isNull);
      expect(cleanEnquiryNumber('1234567890123456'), isNull);
      expect(cleanEnquiryNumber('+915555501234'), isNull);
      expect(cleanEnquiryNumber('*123#'), isNull);
      expect(cleanEnquiryNumber(''), isNull);

      expect(cleanEnquiryText('  BAL 1234 '), 'BAL 1234');
      expect(cleanEnquiryText('a' * enquiryTextMax), 'a' * enquiryTextMax);
      expect(cleanEnquiryText('a' * (enquiryTextMax + 1)), isNull);
      expect(cleanEnquiryText('   '), isNull);
      expect(cleanEnquiryText('BAL ₹'), isNull);
      expect(cleanEnquiryText('BAL\n1234'), isNull);
      expect(cleanEnquiryText('BAL {1234}'), isNull);
    });

    test('every built-in SMS enquiry passes those rules', () {
      for (final bank in balanceEnquiryBanks) {
        final e = balanceEnquiryFor(bank)!;
        final text = e.smsText('1234');
        if (text == null) continue;
        expect(cleanEnquiryNumber(e.smsTo!), e.smsTo, reason: bank);
        expect(cleanEnquiryText(text), text, reason: bank);
      }
    });

    test('the label a request notification shows', () {
      expect(enquiryLabel(bank: 'ICICI', last4: '1234'), 'ICICI XX1234');
      expect(enquiryLabel(bank: 'ICICI'), 'ICICI');
      expect(enquiryLabel(last4: '1234'), 'Account XX1234');
    });
  });
}
