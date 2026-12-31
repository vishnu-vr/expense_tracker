import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/data/repositories.dart';
import '../../core/domain/account.dart';
import '../../core/format/money.dart';
import '../../core/theme/ledger_theme.dart';
import '../../core/widgets/common.dart';
import 'account_sheet.dart';

IconData accountIcon(Account a) => switch (a.kind) {
      AccountKind.bank => Icons.account_balance_outlined,
      AccountKind.card => Icons.credit_card_outlined,
      AccountKind.manual => Icons.account_balance_wallet_outlined,
    };

/// "Updated 3 days ago", with a nudge once the reading is old.
String accountUpdatedLine(Account a, DateTime now) =>
    isStale(a, now) ? '${updatedLabel(a.balanceAt, now)} · may be out of date' : updatedLabel(a.balanceAt, now);

/// Balances (D-035): the household total, then every member's accounts, then
/// cards with their available limit. Another member whose accounts come from
/// bank messages has "Ask to update" (D-036).
class AccountsScreen extends ConsumerStatefulWidget {
  const AccountsScreen({super.key});

  @override
  ConsumerState<AccountsScreen> createState() => _AccountsScreenState();
}

class _AccountsScreenState extends ConsumerState<AccountsScreen> {
  /// Members being asked right now, so a second tap does nothing.
  final _asking = <String>{};

  Future<void> _ask(String uid, String name) async {
    if (!_asking.add(uid)) return;
    setState(() {});
    String message;
    try {
      await ref.read(accountsRepositoryProvider).requestUpdate(uid);
      message = 'Asked $name to update. Their phone sends the enquiries once they tap Update.';
    } on AccountsException catch (e) {
      message = e.message;
    } catch (_) {
      message = 'Could not ask. Try again.';
    }
    if (!mounted) return;
    setState(() => _asking.remove(uid));
    showToast(context, message);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final now = ref.watch(nowProvider);
    final money = ref.watch(moneyProvider);
    final accounts = ref.watch(accountsProvider);
    final me = ref.watch(householdRepositoryProvider).currentUserId;
    final memberName = ref.watch(memberNameProvider);
    final memberIds = ref.watch(homeProvider).value?.memberIds ?? const <String>[];

    Widget row(Account a, bool first, {String? owner}) => ListRow(
          topBorder: !first,
          leading: Icon(accountIcon(a), color: p.muted),
          title: a.title,
          subtitle: [?owner, accountUpdatedLine(a, now)].join(' · '),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            Text(money(a.balance), style: LedgerText.body(weight: 600, tabular: true)),
            if (a.balance < 0 && !money.hidden) ...[
              const SizedBox(width: 6),
              Text('overdrawn', style: LedgerText.body(size: 11, color: p.danger)),
            ],
            Icon(Icons.chevron_right, color: p.muted),
          ]),
          onTap: () => context.push('/accounts/${a.id}'),
        );

    return Scaffold(
      appBar: AppBar(
        title: const Text('Balances'),
        actions: [
          TextButton.icon(
            onPressed: () => showAccountSheet(context),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Add account'),
          ),
          const SizedBox(width: 12),
        ],
      ),
      body: accounts.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (_, _) => ListView(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          children: [
            EmptyState('Could not load balances.', action: 'Retry', onAction: () => ref.invalidate(accountsProvider)),
          ],
        ),
        data: (list) {
          final groups = accountsByMember(list, currentUserId: me, memberOrder: memberIds);
          final cards = cardAccounts(list);
          // Members with something a bank message can refresh (cards included).
          final askable = {
            for (final a in list)
              if (a.ownerId != me && !a.isManual) a.ownerId,
          };
          final oldest = oldestReading(list);
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            children: [
              if (list.isEmpty) ...[
                EmptyState(
                  defaultTargetPlatform == TargetPlatform.android
                      ? 'No accounts yet. Turn on "Share account balances with home" in Bank SMS detection to read balances from bank messages, or add an account by hand.'
                      : 'No accounts yet. Add one by hand; members on Android can also share balances from bank messages.',
                  action: 'Add account',
                  onAction: () => showAccountSheet(context),
                ),
                if (defaultTargetPlatform == TargetPlatform.android)
                  Center(
                    child: TextButton(
                      onPressed: () => context.push('/sms'),
                      child: const Text('Bank SMS detection'),
                    ),
                  ),
              ],
              if (groups.isNotEmpty) ...[
                Container(
                  padding: const EdgeInsets.only(top: 8, bottom: 20),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.ink))),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('HOUSEHOLD TOTAL', style: LedgerText.eyebrow(p.muted)),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        householdTotal(list) < 0 ? money.signed(householdTotal(list)) : money(householdTotal(list)),
                        style: LedgerText.display(size: 44, height: 1, letterSpacing: -1.2),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      [
                        'Bank accounts and accounts kept by hand.',
                        if (cards.isNotEmpty) 'Cards are not counted.',
                        if (oldest != null && balanceAgeDays(oldest, now) > 0)
                          'Oldest reading: ${shortDate(oldest, now)}.',
                      ].join(' '),
                      style: LedgerText.body(size: 13, color: p.muted, height: 1.4),
                    ),
                  ]),
                ),
              ],
              for (final g in groups) ...[
                const SizedBox(height: 16),
                SectionTitle(
                  g.ownerId == me ? 'You' : memberName(g.ownerId),
                  action: !askable.contains(g.ownerId)
                      ? null
                      : (_asking.contains(g.ownerId) ? 'Asking…' : 'Ask to update'),
                  onAction: _asking.contains(g.ownerId) ? null : () => _ask(g.ownerId, memberName(g.ownerId)),
                ),
                for (final (i, a) in g.accounts.indexed) row(a, i == 0),
                if (g.accounts.length > 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: Text('Total ${money(g.total)}',
                          style: LedgerText.body(size: 13, color: p.muted, tabular: true)),
                    ),
                  ),
              ],
              if (cards.isNotEmpty) ...[
                const SizedBox(height: 16),
                const SectionTitle('Cards · available limit'),
                for (final (i, a) in cards.indexed)
                  row(a, i == 0, owner: a.ownerId == me ? 'You' : memberName(a.ownerId)),
              ],
              if (list.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text(
                  'Balances are as of the last bank message or manual update, so they can lag behind. They are shown to your household only and are never sent to the assistant.',
                  style: LedgerText.body(size: 12, color: p.muted, height: 1.4),
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}
