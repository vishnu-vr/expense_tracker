import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:fake_cloud_firestore/fake_cloud_firestore.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:track_expense/core/data/firebase/firebase_accounts_repository.dart';
import 'package:track_expense/core/data/repositories.dart';
import 'package:track_expense/core/domain/account.dart';

/// Lets queued (un-awaited) Firestore writes land before reading back.
Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 10));

void main() {
  late FakeFirebaseFirestore db;
  late FirebaseAccountsRepository repo;
  final now = DateTime(2026, 12, 30, 21);
  CollectionReference<Map<String, dynamic>> accounts() => db.collection('homes').doc('h1').collection('accounts');

  setUp(() async {
    db = FakeFirebaseFirestore();
    repo = FirebaseAccountsRepository(firestore: db, homeId: 'h1', currentUserId: 'u1');
    // What the phone writes for a bank message (BalanceWriter.kt).
    await accounts().doc('u1_bank_hdfc_1234').set({
      'ownerId': 'u1', 'kind': 'bank', 'bank': 'HDFC', 'last4': '1234', 'balance': 12345.67,
      'balanceAt': Timestamp.fromDate(now.subtract(const Duration(days: 1))), 'source': 'sms',
    });
    for (final (day, balance) in [('20261228', 15000.0), ('20261229', 12345.67)]) {
      await accounts().doc('u1_bank_hdfc_1234').collection('history').doc(day).set({
        'balance': balance, 'at': Timestamp.fromDate(DateTime(2026, 12, int.parse(day.substring(6)), 10)),
      });
    }
    await accounts().doc('u2_bank_sbi_4321').set({
      'ownerId': 'u2', 'kind': 'bank', 'bank': 'SBI', 'last4': '4321', 'balance': 900,
      'balanceAt': Timestamp.fromDate(now), 'source': 'sms',
    });
    await accounts().doc('broken').set({'ownerId': 'u1', 'kind': 'bank'});
    await db.collection('homes').doc('other').collection('accounts').doc('x').set({
      'ownerId': 'u9', 'kind': 'bank', 'balance': 1, 'balanceAt': Timestamp.fromDate(now), 'source': 'sms',
    });
  });

  test('watches every member\'s accounts in this home only, skipping unusable documents', () async {
    final list = await repo.watchAccounts().first;
    expect(list.map((a) => a.id), unorderedEquals(['u1_bank_hdfc_1234', 'u2_bank_sbi_4321']));
    expect(list.firstWhere((a) => a.ownerId == 'u2').balance, 900);
  });

  test('history is one reading per day, newest first', () async {
    final history = await repo.watchHistory('u1_bank_hdfc_1234').first;
    expect(history.map((p) => p.day), ['20261229', '20261228']);
    expect(history.first.balance, 12345.67);
    expect(await repo.watchHistory('u2_bank_sbi_4321').first, isEmpty);
  });

  test('a manual account is created for the signed-in member with today\'s history', () async {
    final id = await withClock(Clock.fixed(now), () => repo.saveManual(name: 'Cash', balance: 500));
    await settle();
    final doc = (await accounts().doc(id).get()).data()!;
    expect(doc, containsPair('ownerId', 'u1'));
    expect(doc, containsPair('kind', 'manual'));
    expect(doc, containsPair('name', 'Cash'));
    expect(doc, containsPair('balance', 500.0));
    expect(doc, containsPair('source', 'manual'));
    expect(doc['bank'], isNull);
    expect((doc['balanceAt'] as Timestamp).toDate(), now);
    expect(doc['createdAt'], isA<Timestamp>());
    expect(doc['updatedAt'], isA<Timestamp>());
    // Only the fields the security rules allow.
    expect(doc.keys.toSet().difference({'ownerId', 'kind', 'bank', 'last4', 'name', 'balance', 'balanceAt', 'source', 'createdAt', 'updatedAt'}), isEmpty);
    final history = (await accounts().doc(id).collection('history').doc('20261230').get()).data()!;
    expect(history.keys.toSet(), {'balance', 'at'});
    expect(history['balance'], 500.0);
  });

  test('a typed balance updates the account and rewrites the day\'s history', () async {
    final id = await withClock(Clock.fixed(now), () => repo.saveManual(name: 'Cash', balance: 500));
    await settle();
    await withClock(Clock.fixed(now.add(const Duration(hours: 1))), () => repo.setBalance(id, 350.5));
    await settle();
    final doc = (await accounts().doc(id).get()).data()!;
    expect(doc['balance'], 350.5);
    expect(doc['source'], 'manual');
    expect(doc['name'], 'Cash');
    final history = await accounts().doc(id).collection('history').get();
    expect(history.docs.map((d) => (d.id, d['balance'])), [('20261230', 350.5)]);
  });

  test('rename sets or clears the label and leaves the balance alone', () async {
    await repo.rename('u1_bank_hdfc_1234', '  Salary account ');
    await settle();
    expect((await accounts().doc('u1_bank_hdfc_1234').get()).data(), allOf(containsPair('name', 'Salary account'), containsPair('balance', 12345.67), containsPair('source', 'sms')));
    await repo.rename('u1_bank_hdfc_1234', ' ');
    await settle();
    expect((await accounts().doc('u1_bank_hdfc_1234').get()).data()!['name'], isNull);
    expect((await repo.watchAccounts().first).firstWhere((a) => a.id == 'u1_bank_hdfc_1234').title, 'HDFC ··1234');
  });

  test('delete removes the account and all of its history, and nothing else', () async {
    await repo.delete('u1_bank_hdfc_1234');
    await settle();
    expect((await accounts().doc('u1_bank_hdfc_1234').get()).exists, isFalse);
    expect((await accounts().doc('u1_bank_hdfc_1234').collection('history').get()).docs, isEmpty);
    expect((await accounts().doc('u2_bank_sbi_4321').get()).exists, isTrue);
    expect(balanceDayId(now), '20261230');
  });

  test('asking a member to update: error codes become plain messages, and nothing is sent without the callable', () async {
    String m(String code, [String? message]) => FirebaseAccountsRepository.requestErrorMessage(code, message);
    expect(m('resource-exhausted', 'You just asked. Give it a minute.'), 'You just asked. Give it a minute.');
    expect(m('resource-exhausted'), 'You have asked a lot today. Try again later.');
    expect(m('permission-denied', 'x'), 'That person is not in your household any more.');
    expect(m('failed-precondition'), 'Join a household first.');
    expect(m('unavailable'), 'No connection. Check your internet and try again.');
    expect(m('internal', 'stack trace'), 'Could not ask. Try again.');
    await expectLater(
      repo.requestUpdate('u2'),
      throwsA(isA<AccountsException>().having((e) => e.message, 'message', 'Could not ask. Try again.')),
    );
  });
}
