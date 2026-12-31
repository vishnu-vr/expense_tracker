import 'package:flutter_test/flutter_test.dart';
import 'package:track_expense/core/data/firebase/push_service.dart';

void main() {
  test('a tapped push leads to the screen its data names', () {
    expect(PushService.routeForData({'type': 'balance_request', 'route': '/accounts'}), '/accounts');
    expect(PushService.routeForData({'type': 'report_ready', 'reportId': 'monthly_2026-10'}), '/reports/monthly_2026-10');
    expect(PushService.routeForData({'type': 'transaction_added', 'transactionId': 't1'}), '/edit/t1');
    expect(PushService.routeForData({'type': 'transaction_deleted', 'transactionId': 't1'}), '/notifications');
    expect(PushService.routeForData(const {}), '/notifications');
  });
}
