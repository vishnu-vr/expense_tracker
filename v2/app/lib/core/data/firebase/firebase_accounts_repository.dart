import 'dart:async';

import 'package:clock/clock.dart';
import 'package:cloud_firestore/cloud_firestore.dart';

import '../../domain/account.dart';
import '../repositories.dart';
import 'mappers.dart';

/// Account balances in Firestore (D-035): `homes/{homeId}/accounts/{id}` with
/// one `history/{yyyyMMdd}` doc per day. Accounts read from bank messages are
/// written by the phone (`BalanceWriter.kt`); this class reads them all and
/// writes what the owner does by hand.
///
/// Writes are queued locally and synced by Firestore, so they are not awaited
/// to completion: offline saves must not hang the UI.
class FirebaseAccountsRepository implements AccountsRepository {
  FirebaseAccountsRepository({
    required FirebaseFirestore firestore,
    required this.homeId,
    required this.currentUserId,
  }) : _db = firestore;

  final FirebaseFirestore _db;
  final String homeId;
  final String currentUserId;

  /// How many days of history the detail screen reads.
  static const historyLimit = 90;

  CollectionReference<Map<String, dynamic>> get _accounts =>
      _db.collection('homes').doc(homeId).collection('accounts');

  @override
  Stream<List<Account>> watchAccounts() =>
      _accounts.snapshots().map((s) => [for (final d in s.docs) ?accountFromDoc(d.id, d.data())]);

  @override
  Stream<List<BalancePoint>> watchHistory(String accountId) => _accounts
      .doc(accountId)
      .collection('history')
      .orderBy(FieldPath.documentId, descending: true)
      .limit(historyLimit)
      .snapshots()
      .map((s) => [for (final d in s.docs) ?balancePointFromDoc(d.id, d.data())]);

  static void _quiet(Future<void> write) => unawaited(write.catchError((Object _) {}));

  @override
  Future<String> saveManual({required String name, required double balance}) async {
    final ref = _accounts.doc();
    final at = clock.now();
    final batch = _db.batch()
      ..set(ref, {
        ...manualAccountToDoc(ownerId: currentUserId, name: name, balance: balance),
        'balanceAt': Timestamp.fromDate(at),
        'createdAt': FieldValue.serverTimestamp(),
        'updatedAt': FieldValue.serverTimestamp(),
      })
      ..set(ref.collection('history').doc(balanceDayId(at)), {'balance': balance, 'at': Timestamp.fromDate(at)});
    _quiet(batch.commit());
    return ref.id;
  }

  @override
  Future<void> setBalance(String id, double balance) async {
    final ref = _accounts.doc(id);
    final at = clock.now();
    final batch = _db.batch()
      ..update(ref, {
        'balance': balance,
        'balanceAt': Timestamp.fromDate(at),
        'source': 'manual',
        'updatedAt': FieldValue.serverTimestamp(),
      })
      ..set(ref.collection('history').doc(balanceDayId(at)), {'balance': balance, 'at': Timestamp.fromDate(at)});
    _quiet(batch.commit());
  }

  @override
  Future<void> rename(String id, String? name) async {
    final label = name?.trim() ?? '';
    _quiet(_accounts.doc(id).update({
      'name': label.isEmpty ? null : label,
      'updatedAt': FieldValue.serverTimestamp(),
    }));
  }

  @override
  Future<void> delete(String id) async => _quiet(_deleteWithHistory(id));

  /// History first (the rules read the account to allow it), the account in
  /// the last batch. Batches stay under Firestore's 500-write limit.
  Future<void> _deleteWithHistory(String id) async {
    final ref = _accounts.doc(id);
    final history = await ref.collection('history').get();
    final docs = [for (final d in history.docs) d.reference];
    const chunk = 400;
    var i = 0;
    do {
      final batch = _db.batch();
      for (final d in docs.skip(i).take(chunk)) {
        batch.delete(d);
      }
      i += chunk;
      if (i >= docs.length) batch.delete(ref);
      _quiet(batch.commit());
    } while (i < docs.length);
  }
}
