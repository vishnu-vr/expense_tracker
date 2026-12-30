import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../app/providers.dart';
import '../../core/domain/account.dart';
import '../../core/domain/balance_enquiry.dart';
import '../../core/format/money.dart';
import '../../core/theme/ledger_theme.dart';
import '../../core/widgets/common.dart';
import 'account_sheet.dart';
import 'accounts_screen.dart' show accountIcon, accountUpdatedLine;
import 'enquiry_sheet.dart';

/// One account (D-035): balance, trend, daily history, and for its owner
/// Refresh, rename, edit balance and stop tracking / delete. On Android,
/// Refresh › Send SMS opens the enquiry sheet for every account read from
/// bank messages (D-036); elsewhere it opens the SMS app for listed banks.
class AccountScreen extends ConsumerWidget {
  const AccountScreen({super.key, required this.accountId});

  final String accountId;

  Future<void> _open(BuildContext context, WidgetRef ref, Uri uri, String failed) async {
    final ok = await ref.read(linkOpenerProvider)(uri);
    if (!ok && context.mounted) showToast(context, failed);
  }

  Future<void> _remove(BuildContext context, WidgetRef ref, Account a) async {
    final tracked = !a.isManual;
    final ok = await confirmDialog(
      context,
      title: tracked ? 'Stop tracking ${a.title}?' : 'Delete ${a.title}?',
      message: tracked
          ? 'The account and its history are deleted for everyone in your household, and this phone will not add it again from bank messages.'
          : 'The account and its history are deleted for everyone in your household.',
      confirmLabel: tracked ? 'Stop tracking' : 'Delete',
      destructive: true,
    );
    if (!ok || !context.mounted) return;
    if (tracked) {
      // Android only; elsewhere there is no SMS capture to stop.
      try {
        await ref.read(smsDetectionProvider).ignoreBalanceAccount(a.id);
      } catch (_) {}
    }
    await ref.read(accountsRepositoryProvider).delete(a.id);
    if (!context.mounted) return;
    showToast(context, tracked ? 'Stopped tracking ${a.title}' : 'Account deleted');
    if (context.canPop()) context.pop();
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final p = context.palette;
    final now = ref.watch(nowProvider);
    final money = ref.watch(moneyProvider);
    final accounts = ref.watch(accountsProvider);
    final me = ref.watch(householdRepositoryProvider).currentUserId;
    final account = accounts.value?.where((a) => a.id == accountId).firstOrNull;

    if (account == null) {
      return Scaffold(
        appBar: AppBar(title: const Text('Account')),
        body: accounts.isLoading
            ? const Center(child: CircularProgressIndicator())
            : const Center(child: EmptyState('This account is no longer here.')),
      );
    }

    final mine = account.ownerId == me;
    final owner = mine ? 'You' : ref.watch(memberNameProvider)(account.ownerId);
    final history = ref.watch(accountHistoryProvider(accountId)).value ?? const <BalancePoint>[];
    final trend = historyOldestFirst(history);
    final tracked = mine && !account.isManual;
    final enquiry = tracked ? balanceEnquiryFor(account.bank) : null;
    final smsText = enquiry?.smsText(account.last4);
    // The app sends the enquiry itself, for any bank (D-036). Android only.
    final sendsSms = tracked && defaultTargetPlatform == TargetPlatform.android;
    final bank = account.bank ?? 'the bank';

    return Scaffold(
      appBar: AppBar(
        title: Text(account.title),
        actions: [
          if (mine)
            IconButton(
              tooltip: account.isManual ? 'Edit account' : 'Rename account',
              onPressed: () => showAccountSheet(context, account: account),
              icon: const Icon(Icons.edit_outlined, size: 20),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
        children: [
          Row(children: [
            Icon(accountIcon(account), size: 18, color: p.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                [
                  account.isCard ? 'AVAILABLE LIMIT' : 'BALANCE',
                  if (account.name != null && account.bankLabel != null) account.bankLabel!.toUpperCase(),
                ].join(' · '),
                style: LedgerText.eyebrow(p.muted),
              ),
            ),
          ]),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              account.balance < 0 ? money.signed(account.balance) : money(account.balance),
              style: LedgerText.display(size: 44, height: 1, letterSpacing: -1.2),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            [
              owner,
              accountUpdatedLine(account, now),
              account.fromSms ? 'from a bank message' : 'entered by hand',
            ].join(' · '),
            style: LedgerText.body(size: 13, color: p.muted, height: 1.4),
          ),
          if (account.isCard) ...[
            const SizedBox(height: 4),
            Text('Not counted in the household total.', style: LedgerText.body(size: 13, color: p.muted)),
          ],
          if (trend.length >= 2 && !money.hidden) ...[
            const SizedBox(height: 20),
            _Trend(points: trend),
          ],
          if (sendsSms || enquiry?.missedCall != null || smsText != null) ...[
            const SizedBox(height: 20),
            const SectionTitle('Refresh'),
            Text(
              sendsSms
                  ? 'Ask $bank for the balance. Send SMS shows the number and text before anything is sent. The reply arrives as a message and updates this account. It only works from the number registered with the bank; your operator may charge for the SMS.'
                  : 'Ask $bank for the balance. The reply arrives as a message and updates this account. It only works from the number registered with the bank; your operator may charge for the SMS.',
              style: LedgerText.body(size: 13, color: p.muted, height: 1.4),
            ),
            const SizedBox(height: 10),
            Wrap(spacing: 8, runSpacing: 8, children: [
              if (enquiry?.missedCall != null)
                OutlinedButton.icon(
                  onPressed: () => _open(context, ref, dialUri(enquiry!.missedCall!), 'Could not open the dialer.'),
                  icon: const Icon(Icons.call_outlined, size: 18),
                  label: const Text('Missed call'),
                ),
              if (sendsSms)
                OutlinedButton.icon(
                  onPressed: () => showEnquirySheet(context, account: account),
                  icon: const Icon(Icons.sms_outlined, size: 18),
                  label: const Text('Send SMS'),
                )
              else if (smsText != null)
                OutlinedButton.icon(
                  onPressed: () => _open(context, ref, smsUri(enquiry!.smsTo!, smsText), 'Could not open messages.'),
                  icon: const Icon(Icons.sms_outlined, size: 18),
                  label: const Text('Send SMS'),
                ),
            ]),
            if (enquiry?.note != null) ...[
              const SizedBox(height: 8),
              Text(enquiry!.note!, style: LedgerText.body(size: 12, color: p.muted, height: 1.4)),
            ],
          ],
          const SizedBox(height: 20),
          const SectionTitle('History'),
          if (history.isEmpty)
            Text('No earlier readings yet.', style: LedgerText.body(size: 13, color: p.muted))
          else
            for (final (i, h) in history.indexed)
              ListRow(
                topBorder: i != 0,
                title: relativeDay(h.at, now),
                subtitle: timeOfDay(h.at),
                trailing: Text(
                  h.balance < 0 ? money.signed(h.balance) : money(h.balance),
                  style: LedgerText.body(tabular: true),
                ),
              ),
          if (mine) ...[
            const SizedBox(height: 24),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => _remove(context, ref, account),
                style: TextButton.styleFrom(foregroundColor: p.danger, padding: EdgeInsets.zero),
                child: Text(account.isManual ? 'Delete account' : 'Stop tracking'),
              ),
            ),
          ] else ...[
            const SizedBox(height: 24),
            Text('Only $owner can change or remove this account.',
                style: LedgerText.body(size: 12, color: p.muted)),
          ],
        ],
      ),
    );
  }
}

/// The balance over the days it was read, oldest on the left.
class _Trend extends StatelessWidget {
  const _Trend({required this.points});

  final List<BalancePoint> points;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: SizedBox(
        height: 56,
        width: double.infinity,
        child: CustomPaint(painter: _TrendPainter(points, context.palette.ink)),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter(this.points, this.ink);

  final List<BalancePoint> points;
  final Color ink;

  @override
  void paint(Canvas canvas, Size size) {
    // Keep the stroke inside the box.
    final line = balanceTrend(points, width: size.width, height: size.height - 4);
    if (line.isEmpty) return;
    final path = Path()..moveTo(line.first.x, line.first.y + 2);
    for (final pt in line.skip(1)) {
      path.lineTo(pt.x, pt.y + 2);
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2
        ..strokeJoin = StrokeJoin.round
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(_TrendPainter old) => old.points != points || old.ink != ink;
}
