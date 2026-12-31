package com.vapps.track_expense

import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import androidx.core.app.RemoteInput
import com.google.android.gms.tasks.Tasks
import java.util.concurrent.TimeUnit
import kotlin.concurrent.thread

/**
 * Actions on this app's SMS notifications. Not exported: only this app's own
 * notifications can send them.
 *
 * - Undo on "Added …": deletes the new entry (owner delete is already allowed
 *   by the rules) and drops the payee memory that entry created.
 * - A category button on "what was this for?": saves the entry (D-030).
 * - Reply: the typed words become the note; the category is guessed from
 *   them, or the notification asks again. The words are never logged.
 * - Update / Not now on a member's balance request (D-036).
 */
class SmsActionReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        when (intent.action) {
            UNDO -> undo(context, intent)
            PICK, REPLY -> label(context, intent)
            BALANCE_UPDATE -> updateBalances(context, intent)
            BALANCE_LATER -> SmsNotifications.manager(context).cancel(SmsNotifications.BALANCE_REQUEST_ID)
        }
    }

    /**
     * Update on a member's request (D-036): sends this phone's approved
     * balance enquiries, then says what was sent and what was not. What to
     * send is read from the phone's own store at the moment of the tap; the
     * request carries no number or text. Nothing is sent from a locked phone
     * or for a request older than a day.
     */
    private fun updateBalances(context: Context, intent: Intent) {
        val at = intent.getLongExtra(EXTRA_AT, 0)
        val from = intent.getStringExtra(EXTRA_FROM).orEmpty()
        if (!BalanceRequests.fresh(at, System.currentTimeMillis())) {
            SmsNotifications.manager(context).cancel(SmsNotifications.BALANCE_REQUEST_ID)
            return
        }
        // Android 11 and older cannot ask for the unlock on the button itself.
        val keyguard = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        if (keyguard?.isDeviceLocked == true) {
            SmsNotifications.balanceRequest(context, from, at, BalanceRequests.LOCKED)
            return
        }
        val pending = goAsync()
        thread {
            try {
                val enquiries = BalanceRequests.sendable(BalanceEnquiryStore.all(context), NativeFirebase.currentUid(context))
                val results = BalanceSender.sendAll(context, enquiries, UPDATE_TIMEOUT_MS)
                SmsNotifications.balanceResult(context, enquiries, results)
            } catch (_: Exception) {
                SmsNotifications.balanceResult(context, emptyList(), emptyList())
            } finally {
                pending.finish()
            }
        }
    }

    private fun undo(context: Context, intent: Intent) {
        val docId = intent.getStringExtra(EXTRA_DOC) ?: return
        val notification = intent.getIntExtra(EXTRA_NOTIFICATION, 0)
        SmsNotifications.manager(context).cancel(notification)

        val pending = goAsync()
        thread {
            try {
                PayeeMemory.undo(context, docId)
                val firebase = NativeFirebase.forTable(context, SmsPrefs.table(context)) ?: return@thread
                val task = firebase.second.collection("transactions").document(docId).delete()
                // Offline the delete stays queued, like any other write.
                runCatching { Tasks.await(task, 8, TimeUnit.SECONDS) }
            } finally {
                pending.finish()
            }
        }
    }

    private fun label(context: Context, intent: Intent) {
        val itemId = intent.getStringExtra(EXTRA_ITEM) ?: return
        val notification = intent.getIntExtra(EXTRA_NOTIFICATION, 0)
        val pick = if (intent.action == PICK) intent.getStringExtra(EXTRA_CATEGORY) ?: return else null
        val reply = if (intent.action == REPLY) {
            RemoteInput.getResultsFromIntent(intent)?.getCharSequence(KEY_REPLY)?.toString() ?: return
        } else {
            null
        }
        val pending = goAsync()
        thread {
            try {
                SmsLabeller.handle(context, itemId, notification, pick, reply)
            } catch (_: Exception) {
                // Nothing is lost: the item stays in the review list.
            } finally {
                pending.finish()
            }
        }
    }

    companion object {
        const val UNDO = "com.vapps.track_expense.SMS_UNDO"
        const val PICK = "com.vapps.track_expense.SMS_PICK"
        const val REPLY = "com.vapps.track_expense.SMS_REPLY"
        const val EXTRA_DOC = "docId"
        const val EXTRA_ITEM = "itemId"
        const val EXTRA_CATEGORY = "categoryId"
        const val EXTRA_NOTIFICATION = "notificationId"
        const val KEY_REPLY = "note"
        const val BALANCE_UPDATE = "com.vapps.track_expense.BALANCE_UPDATE"
        const val BALANCE_LATER = "com.vapps.track_expense.BALANCE_LATER"
        const val EXTRA_FROM = "fromName"
        const val EXTRA_AT = "requestedAt"

        /** A broadcast receiver has about ten seconds; the phone usually reports a send within one or two. */
        const val UPDATE_TIMEOUT_MS = 8_000L
    }
}
