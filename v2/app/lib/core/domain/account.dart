/// Account balances (D-035): pure model and helpers, no Flutter imports.
///
/// Balances are shown to the household and nowhere else: nothing here is read
/// by the assistant, reports or insights.
library;

enum AccountKind {
  bank('bank'),
  card('card'),
  manual('manual');

  const AccountKind(this.wire);
  final String wire;

  static AccountKind? fromWire(Object? raw) => values.where((k) => k.wire == raw).firstOrNull;
}

/// One account of a household member. For a [AccountKind.card], [balance] is
/// the available limit and is kept out of the household total.
class Account {
  const Account({
    required this.id,
    required this.ownerId,
    required this.kind,
    required this.balance,
    required this.balanceAt,
    this.bank,
    this.last4,
    this.name,
    this.fromSms = false,
  });

  final String id;

  /// The member whose phone or hand entered it; only they can change it.
  final String ownerId;
  final AccountKind kind;

  /// Short bank name ("HDFC"); null for manual accounts.
  final String? bank;

  /// Last digits of the account or card; null for manual accounts.
  final String? last4;

  /// The owner's own label, if they set one.
  final String? name;
  final double balance;

  /// Time of the bank message or the manual edit.
  final DateTime balanceAt;

  /// True when the last reading came from a bank message.
  final bool fromSms;

  bool get isCard => kind == AccountKind.card;
  bool get isManual => kind == AccountKind.manual;

  /// "HDFC ··1234", or null for a manual account.
  String? get bankLabel {
    final b = bank?.trim() ?? '';
    final d = last4?.trim() ?? '';
    if (b.isEmpty && d.isEmpty) return null;
    if (d.isEmpty) return b;
    return '${b.isEmpty ? 'A/c' : b} ··$d';
  }

  /// The owner's label, else the bank and last digits, else a plain word.
  String get title {
    final n = name?.trim() ?? '';
    if (n.isNotEmpty) return n;
    return bankLabel ?? (isCard ? 'Card' : 'Account');
  }
}

/// One day's reading in an account's history (the day's last one).
class BalancePoint {
  const BalancePoint({required this.day, required this.balance, required this.at});

  /// `yyyyMMdd`, the document id.
  final String day;
  final double balance;
  final DateTime at;
}

/// A reading older than this is shown as possibly out of date.
const staleAfterDays = 7;

/// The longest label an owner can give an account (the rules enforce it too).
const accountNameMax = 60;

/// `yyyyMMdd` in local time: the history document id for [at].
String balanceDayId(DateTime at) =>
    '${at.year.toString().padLeft(4, '0')}${at.month.toString().padLeft(2, '0')}${at.day.toString().padLeft(2, '0')}';

/// What the household holds: bank and manual accounts. Cards are left out
/// (their figure is an available limit, not money held).
double householdTotal(Iterable<Account> accounts) =>
    accounts.where((a) => !a.isCard).fold(0, (sum, a) => sum + a.balance);

List<Account> cardAccounts(Iterable<Account> accounts) => _sorted(accounts.where((a) => a.isCard));

List<Account> _sorted(Iterable<Account> accounts) => accounts.toList()
  ..sort((a, b) {
    final byTitle = a.title.toLowerCase().compareTo(b.title.toLowerCase());
    return byTitle != 0 ? byTitle : a.id.compareTo(b.id);
  });

/// One member's bank and manual accounts with their sum.
class MemberAccounts {
  const MemberAccounts({required this.ownerId, required this.accounts, required this.total});

  final String ownerId;
  final List<Account> accounts;
  final double total;
}

/// Bank and manual accounts grouped by owner: [currentUserId] first, then
/// [memberOrder], then anyone else (a member who is no longer listed).
List<MemberAccounts> accountsByMember(
  Iterable<Account> accounts, {
  required String currentUserId,
  List<String> memberOrder = const [],
}) {
  final groups = <String, List<Account>>{};
  for (final a in accounts) {
    if (!a.isCard) groups.putIfAbsent(a.ownerId, () => []).add(a);
  }
  final order = <String>{currentUserId, ...memberOrder, ...(groups.keys.toList()..sort())};
  return [
    for (final id in order)
      if (groups[id] case final list?)
        MemberAccounts(ownerId: id, accounts: _sorted(list), total: householdTotal(list)),
  ];
}

/// Whole days between the reading and [now], never negative.
int balanceAgeDays(DateTime at, DateTime now) {
  final a = DateTime(at.year, at.month, at.day);
  final n = DateTime(now.year, now.month, now.day);
  final days = n.difference(a).inHours ~/ 24;
  return days < 0 ? 0 : days;
}

bool isStale(Account account, DateTime now) => balanceAgeDays(account.balanceAt, now) >= staleAfterDays;

/// "Updated today", "Updated yesterday", "Updated 3 days ago".
String updatedLabel(DateTime at, DateTime now) => switch (balanceAgeDays(at, now)) {
      0 => 'Updated today',
      1 => 'Updated yesterday',
      final n => 'Updated $n days ago',
    };

/// The oldest reading among the accounts in the total; null when there are none.
DateTime? oldestReading(Iterable<Account> accounts) {
  DateTime? oldest;
  for (final a in accounts) {
    if (a.isCard) continue;
    if (oldest == null || a.balanceAt.isBefore(oldest)) oldest = a.balanceAt;
  }
  return oldest;
}

/// History oldest first, for the trend line.
List<BalancePoint> historyOldestFirst(Iterable<BalancePoint> points) =>
    points.toList()..sort((a, b) => a.day.compareTo(b.day));

/// Points of the trend line in a [width] × [height] box, oldest on the left.
/// Days are spaced evenly; a flat history draws a line through the middle.
/// Empty for fewer than two readings.
List<({double x, double y})> balanceTrend(List<BalancePoint> oldestFirst, {required double width, required double height}) {
  if (oldestFirst.length < 2 || width <= 0 || height <= 0) return const [];
  var min = oldestFirst.first.balance, max = oldestFirst.first.balance;
  for (final p in oldestFirst) {
    if (p.balance < min) min = p.balance;
    if (p.balance > max) max = p.balance;
  }
  final span = max - min;
  final step = width / (oldestFirst.length - 1);
  return [
    for (final (i, p) in oldestFirst.indexed)
      (x: i * step, y: span == 0 ? height / 2 : height - (p.balance - min) / span * height),
  ];
}

/// The typed balance as a number: "1,20,000.50", "₹ 500", "-250". Null when
/// it is not one.
double? parseBalanceInput(String text) {
  final cleaned = text.replaceAll(RegExp(r'[,\s₹]'), '').replaceAll('−', '-');
  if (cleaned.isEmpty) return null;
  final v = double.tryParse(cleaned);
  return v == null || !v.isFinite ? null : v;
}
