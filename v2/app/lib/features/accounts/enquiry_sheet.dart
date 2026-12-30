import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/data/sms_detection.dart';
import '../../core/domain/account.dart';
import '../../core/domain/balance_enquiry.dart';
import '../../core/theme/ledger_theme.dart';
import '../../core/widgets/common.dart';

/// Send the bank's balance-enquiry SMS for [account] (D-036, Android). Shown
/// every time: the number and text are prefilled from what was saved on this
/// phone, else from the built-in table, and both can be edited. Nothing is
/// sent until Send is tapped. Without the permission to send, Send opens the
/// phone's SMS app with the same number and text instead.
Future<void> showEnquirySheet(BuildContext context, {required Account account}) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _EnquirySheet(account: account),
    );

class _EnquirySheet extends ConsumerStatefulWidget {
  const _EnquirySheet({required this.account});

  final Account account;

  @override
  ConsumerState<_EnquirySheet> createState() => _EnquirySheetState();
}

class _EnquirySheetState extends ConsumerState<_EnquirySheet> {
  final _number = TextEditingController();
  final _text = TextEditingController();
  List<SimCard> _sims = const [];
  int? _simId;
  String? _numberError;
  String? _textError;
  String? _simError;
  String? _error;
  var _fromTable = false;
  var _loading = true;
  var _sending = false;

  Account get _account => widget.account;
  String get _label => enquiryLabel(bank: _account.bank, last4: _account.last4);

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _number.dispose();
    _text.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final sms = ref.read(smsDetectionProvider);
    SavedEnquiry? saved;
    var sims = const <SimCard>[];
    try {
      saved = await sms.balanceEnquiry(_account.id);
      sims = await sms.simCards();
    } catch (_) {
      // No native side (tests, another platform): the table still prefills.
    }
    if (!mounted) return;
    final table = balanceEnquiryFor(_account.bank);
    final tableText = table?.smsText(_account.last4);
    setState(() {
      if (saved != null) {
        _number.text = saved.number;
        _text.text = saved.text;
      } else if (tableText != null) {
        _number.text = table!.smsTo!;
        _text.text = tableText;
        _fromTable = true;
      }
      _sims = sims;
      _simId = sims.any((s) => s.id == saved?.simId) ? saved?.simId : null;
      _loading = false;
    });
  }

  /// No permission, or no native side: hand the same message to the SMS app.
  Future<void> _openSmsApp(String number, String text) async {
    try {
      await ref.read(smsDetectionProvider).saveBalanceEnquiry(_account.id, label: _label, number: number, text: text, simId: _simId);
    } catch (_) {}
    final ok = await ref.read(linkOpenerProvider)(smsUri(number, text));
    if (!mounted) return;
    showToast(context, ok ? 'Opened in your messages app. Press send there.' : 'Could not open messages.');
    Navigator.pop(context);
  }

  Future<void> _send() async {
    final number = cleanEnquiryNumber(_number.text);
    final text = cleanEnquiryText(_text.text);
    setState(() {
      _numberError = number == null ? 'Enter the number, 5 to 15 digits' : null;
      _textError = text == null
          ? (_text.text.trim().isEmpty ? 'Enter the text to send' : 'Letters, digits and plain punctuation only')
          : null;
      _simError = null;
      _error = null;
    });
    if (number == null || text == null) return;

    setState(() => _sending = true);
    final sms = ref.read(smsDetectionProvider);
    try {
      var status = await sms.status();
      if (!status.sendGranted) {
        status = await sms.requestSendPermissions();
        if (!status.sendGranted) return await _openSmsApp(number, text);
        // The SIMs can be listed now.
        final sims = await sms.simCards();
        if (!mounted) return;
        setState(() => _sims = sims);
      }
      if (_sims.length > 1 && _simId == null) {
        setState(() {
          _sending = false;
          _simError = 'Choose the SIM registered with the bank, then tap Send.';
        });
        return;
      }
      final result = await sms.sendBalanceEnquiry(_account.id, label: _label, number: number, text: text, simId: _simId);
      if (!mounted) return;
      switch (result) {
        case EnquirySendResult.sent:
          showToast(context, 'Sent. The reply will update ${_account.title}.');
          Navigator.pop(context);
        case EnquirySendResult.unconfirmed:
          showToast(context, 'The phone has not confirmed sending yet. Check your messages app.');
          Navigator.pop(context);
        case EnquirySendResult.noPermission:
          await _openSmsApp(number, text);
        case EnquirySendResult.noSim:
          final sims = await sms.simCards();
          if (!mounted) return;
          setState(() {
            _sims = sims;
            _simId = null;
            _sending = false;
            _simError = 'That SIM is not in the phone any more. Choose another.';
          });
        case EnquirySendResult.invalid:
          setState(() {
            _sending = false;
            _error = 'That number or text cannot be sent. Check both.';
          });
        case EnquirySendResult.failed:
          setState(() {
            _sending = false;
            _error = 'Could not send. Check the signal and your SMS balance, then try again.';
          });
      }
    } on MissingPluginException {
      await _openSmsApp(number, text);
    } on PlatformException {
      await _openSmsApp(number, text);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.palette;
    final bank = _account.bank ?? 'the bank';
    return Padding(
      padding: EdgeInsets.fromLTRB(24, 0, 24, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Send balance enquiry', style: LedgerText.display(size: 18)),
          const SizedBox(height: 6),
          Text(
            _fromTable
                ? 'This SMS goes to $bank from this phone. The number and text are from $bank\'s website; check them, and change them if yours differ.'
                : 'This SMS goes to $bank from this phone. Use the balance-enquiry number and text from $bank\'s own website. They are kept on this phone only.',
            style: LedgerText.body(size: 13, color: p.muted, height: 1.4),
          ),
          const SizedBox(height: 16),
          if (_loading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else ...[
            TextField(
              controller: _number,
              keyboardType: TextInputType.phone,
              maxLength: 20,
              decoration: InputDecoration(labelText: 'Send to', counterText: '', errorText: _numberError),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _text,
              maxLength: enquiryTextMax,
              textCapitalization: TextCapitalization.characters,
              decoration: InputDecoration(labelText: 'Text', counterText: '', errorText: _textError),
            ),
            if (_sims.length > 1) ...[
              const SizedBox(height: 14),
              Text('SEND FROM', style: LedgerText.eyebrow(p.muted)),
              const SizedBox(height: 6),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final sim in _sims)
                  ChoiceChip(
                    label: Text(sim.label),
                    selected: _simId == sim.id,
                    onSelected: _sending ? null : (_) => setState(() {
                          _simId = sim.id;
                          _simError = null;
                        }),
                  ),
              ]),
              if (_simError != null) ...[
                const SizedBox(height: 6),
                Text(_simError!, style: LedgerText.body(size: 12, color: p.danger)),
              ],
            ],
            const SizedBox(height: 12),
            Text(
              'Your operator may charge for this SMS. It only works from the number registered with the bank. The reply arrives as a message and updates this account.',
              style: LedgerText.body(size: 12, color: p.muted, height: 1.4),
            ),
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(_error!, style: LedgerText.body(size: 13, color: p.danger, height: 1.4)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _sending ? null : _send,
              child: Text(_sending ? 'Sending…' : 'Send'),
            ),
          ],
        ],
      ),
    );
  }
}
