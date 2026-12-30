import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/domain/account.dart';
import '../../core/theme/ledger_theme.dart';

/// Add an account kept by hand, or edit one the user owns (D-035). For an
/// account read from bank messages only the label can be changed; its
/// balance comes from the bank. Returns true when something was saved.
Future<bool> showAccountSheet(BuildContext context, {Account? account}) async {
  final saved = await showModalBottomSheet<bool>(
    context: context,
    isScrollControlled: true,
    builder: (_) => _AccountSheet(account: account),
  );
  return saved ?? false;
}

class _AccountSheet extends ConsumerStatefulWidget {
  const _AccountSheet({this.account});

  final Account? account;

  @override
  ConsumerState<_AccountSheet> createState() => _AccountSheetState();
}

class _AccountSheetState extends ConsumerState<_AccountSheet> {
  late final _name = TextEditingController(text: widget.account?.name ?? '');
  late final _balance = TextEditingController(text: _initialBalance());
  String? _nameError;
  String? _balanceError;
  var _saving = false;

  bool get _isNew => widget.account == null;

  /// The balance can be typed only for accounts kept by hand.
  bool get _editsBalance => widget.account?.isManual ?? true;

  String _initialBalance() {
    final b = widget.account?.balance;
    if (b == null) return '';
    return b == b.roundToDouble() ? b.toStringAsFixed(0) : b.toStringAsFixed(2);
  }

  @override
  void dispose() {
    _name.dispose();
    _balance.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    final balance = _editsBalance ? parseBalanceInput(_balance.text) : null;
    setState(() {
      // A manual account has nothing else to be called by.
      _nameError = name.isEmpty && _editsBalance ? 'Enter a name' : null;
      _balanceError = _editsBalance && balance == null ? 'Enter the balance' : null;
    });
    if (_nameError != null || _balanceError != null) return;

    setState(() => _saving = true);
    final repo = ref.read(accountsRepositoryProvider);
    final account = widget.account;
    try {
      if (account == null) {
        await repo.saveManual(name: name, balance: balance!);
      } else {
        if (name != (account.name ?? '')) await repo.rename(account.id, name);
        if (balance != null && balance != account.balance) await repo.setBalance(account.id, balance);
      }
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          _saving = false;
          _nameError = 'Could not save. Try again.';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final account = widget.account;
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            _isNew ? 'Add account' : (_editsBalance ? 'Edit account' : 'Rename account'),
            style: LedgerText.display(size: 18),
          ),
          const SizedBox(height: 6),
          Text(
            _isNew
                ? 'For money you keep track of by hand, like cash or a wallet. Everyone in your household can see it.'
                : _editsBalance
                    ? 'Everyone in your household can see it.'
                    : '${account!.bankLabel ?? 'This account'} keeps its balance from bank messages. The name is yours to choose.',
            style: LedgerText.body(size: 13, color: p.muted, height: 1.4),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _name,
            autofocus: true,
            maxLength: accountNameMax,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: _editsBalance ? 'Name' : 'Name (optional)',
              counterText: '',
              errorText: _nameError,
            ),
          ),
          if (_editsBalance) ...[
            const SizedBox(height: 12),
            TextField(
              controller: _balance,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: InputDecoration(labelText: 'Balance', prefixText: '₹ ', errorText: _balanceError),
              onSubmitted: (_) => _save(),
            ),
          ],
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _saving ? null : _save,
            child: Text(_saving ? 'Saving…' : 'Save'),
          ),
        ],
      ),
    );
  }
}
