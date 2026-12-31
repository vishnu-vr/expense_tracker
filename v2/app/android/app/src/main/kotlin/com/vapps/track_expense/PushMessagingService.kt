package com.vapps.track_expense

import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

/**
 * The app's one FCM service. It replaces the plugin's service in the
 * manifest and extends it, so tokens and every ordinary push behave exactly
 * as before. The one thing handled here is a data-only `balance_request`
 * (D-036): the notification is built natively, from what this phone has
 * saved, because no Flutter engine runs in the background (D-029).
 *
 * Receiving a request sends nothing. Only the Update button does, after a
 * tap on this phone.
 */
class PushMessagingService : FlutterFirebaseMessagingService() {
    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        val request = if (remoteMessage.notification == null) BalanceRequests.parse(remoteMessage.data) else null
        if (request == null) return super.onMessageReceived(remoteMessage)
        try {
            val now = System.currentTimeMillis()
            if (!BalanceRequests.fresh(remoteMessage.sentTime, now)) return
            if (!BalanceRequests.isFor(request, NativeFirebase.currentUid(this))) return
            SmsNotifications.balanceRequest(this, request.fromName, remoteMessage.sentTime.takeIf { it > 0 } ?: now)
        } catch (_: Exception) {
            // A request that cannot be shown is dropped; the Activity list still has it.
        }
    }
}
