/// Refresh (D-035, D-036): a bank's own balance-enquiry missed-call number
/// or SMS. On Android the app sends the SMS itself after showing the number
/// and text for the owner to approve or edit (`enquiry_sheet.dart`); what
/// they approve is kept on the phone and can cover a bank missing from this
/// table. A missed call, and the SMS on other platforms or without the
/// permission, still open the dialer or the SMS app. The bank's reply arrives
/// as an ordinary SMS and is captured like any other.
///
/// Every entry was read on the bank's own website on [balanceEnquiryCheckedOn]
/// (URL in [BalanceEnquiry.source]). A bank is left out unless its number
/// could be confirmed there: HDFC, SBI, Yes, IDFC FIRST, Union, AU and Bank of
/// India are not listed for that reason. Do not add numbers from memory or
/// from third-party sites. Keys are the short bank names `SmsParser.kt` gives.
library;

const balanceEnquiryCheckedOn = '2026-12-30';

class BalanceEnquiry {
  const BalanceEnquiry({this.missedCall, this.smsTo, this.smsBody, this.note, required this.source});

  /// Number to give a missed call to, digits only.
  final String? missedCall;

  /// Number to text, with [smsBody].
  final String? smsTo;

  /// The message; `{last4}` stands for the account's last four digits.
  final String? smsBody;

  /// A condition the bank states, shown under the buttons.
  final String? note;

  /// The bank's own page the numbers were read from.
  final String source;

  /// The SMS text for an account, or null when this bank has no SMS enquiry
  /// or the text needs four digits the account does not have.
  String? smsText(String? last4) {
    final body = smsBody;
    if (smsTo == null || body == null) return null;
    if (!body.contains('{last4}')) return body;
    final digits = last4?.trim() ?? '';
    return RegExp(r'^\d{4}$').hasMatch(digits) ? body.replaceAll('{last4}', digits) : null;
  }
}

const _enquiries = <String, BalanceEnquiry>{
  'ICICI': BalanceEnquiry(
    missedCall: '9594612612',
    smsTo: '9215676766',
    smsBody: 'IBAL',
    source: 'https://www.icici.bank.in/personal-banking/ways-to-bank/mobile-banking/sms-banking',
  ),
  'Axis': BalanceEnquiry(
    missedCall: '18004195959',
    smsTo: '9951860002',
    smsBody: 'BAL',
    note: 'Axis asks that the number is registered for SMS banking.',
    source: 'https://www.axis.bank.in/bank-smart/missed-call-service',
  ),
  'Kotak': BalanceEnquiry(
    missedCall: '18002740110',
    smsTo: '9971056767',
    smsBody: 'BAL',
    source: 'https://www.kotak.bank.in/en/help-center/bank-account/account-balance-related/how-can-check-my-account-balance-.html',
  ),
  'IndusInd': BalanceEnquiry(
    missedCall: '18002741000',
    source: 'https://www.indusind.bank.in/in/en/personal/mobile-banking-services/missed-call-banking.html',
  ),
  'PNB': BalanceEnquiry(
    missedCall: '18001802223',
    note: 'PNB answers at most once every 45 minutes, for savings and current accounts.',
    source: 'https://pnb.bank.in/Missed-Call.html',
  ),
  'BoB': BalanceEnquiry(
    missedCall: '8468001155',
    smsTo: '8422009988',
    smsBody: 'BAL {last4}',
    source: 'https://bankofbaroda.bank.in/digital-products/other-digital-services/phone-banking/missed-call-service',
  ),
  'Canara': BalanceEnquiry(
    missedCall: '8886610360',
    source: 'https://www.canarabank.bank.in/pages/missed-call-banking',
  ),
  'Federal': BalanceEnquiry(
    missedCall: '8431900900',
    note: 'Federal Bank needs a one-time registration by SMS first (see its missed-call page).',
    source: 'https://www.federal.bank.in/missed-call-balance-enquiry',
  ),
  'IOB': BalanceEnquiry(
    missedCall: '9210622122',
    source: 'https://www.iob.bank.in/en/contact-centre-information',
  ),
  'Central': BalanceEnquiry(
    missedCall: '9555244442',
    source: 'https://centralbank.bank.in/en/missed-call-facility',
  ),
};

/// Banks with a confirmed enquiry, for tests and docs.
Iterable<String> get balanceEnquiryBanks => _enquiries.keys;

/// The built-in enquiry for a bank's short name, or null.
BalanceEnquiry? balanceEnquiryFor(String? bank) => _enquiries[bank?.trim()];

/// `tel:` link for the dialer; the user places the call.
Uri dialUri(String number) => Uri(scheme: 'tel', path: number);

/// `sms:` link with the text filled in; the user presses send.
Uri smsUri(String to, String body) => Uri.parse('sms:$to?body=${Uri.encodeComponent(body)}');

/// Longest enquiry text the app sends: one SMS. Same as `EnquiryRules` in Kotlin.
const enquiryTextMax = 160;

final _enquiryText = RegExp(r"""^[A-Za-z0-9 .,\-_#*+/@:?!&()='"%;<>]+$""");

/// The number as it will be dialled: digits only, 5 to 15, after dropping
/// spaces and hyphens; null when it is anything else.
String? cleanEnquiryNumber(String raw) {
  final digits = raw.replaceAll(RegExp(r'[ -]'), '');
  return RegExp(r'^\d{5,15}$').hasMatch(digits) ? digits : null;
}

/// The text as it will be sent: trimmed, 1 to [enquiryTextMax] letters,
/// digits, spaces and plain punctuation; null when it is anything else.
String? cleanEnquiryText(String raw) {
  final text = raw.trim();
  return text.isNotEmpty && text.length <= enquiryTextMax && _enquiryText.hasMatch(text) ? text : null;
}

/// "ICICI XX1234": how an account is named in a request notification.
String enquiryLabel({String? bank, String? last4}) {
  final b = bank?.trim() ?? '';
  final d = last4?.trim() ?? '';
  return [if (b.isNotEmpty) b else 'Account', if (d.isNotEmpty) 'XX$d'].join(' ');
}
