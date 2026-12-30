package com.vapps.track_expense

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.os.Build
import android.telephony.SmsManager
import android.telephony.SubscriptionManager
import androidx.core.content.ContextCompat
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicInteger

/** How one balance enquiry ended. */
enum class SendResult(val wire: String) {
    /** The phone's radio accepted the message. */
    SENT("sent"),
    FAILED("failed"),

    /** Handed to the phone, but it did not say in time whether it went. */
    UNCONFIRMED("unconfirmed"),
    NO_PERMISSION("no-permission"),

    /** The SIM chosen for this account is no longer in the phone. */
    NO_SIM("no-sim"),
    INVALID("invalid"),
}

/** A SIM in the phone, for the picker. [name] is what the phone calls it ("Airtel"). */
data class SimCard(val id: Int, val slot: Int, val name: String) {
    fun toMap(): Map<String, Any?> = mapOf("id" to id, "slot" to slot, "name" to name)
}

/**
 * Sends balance enquiries by SMS (D-036), only ever after a tap on this
 * phone: Send in the app's sheet, or Update on a request notification. The
 * number, the text and SIM details are never logged.
 *
 * Blocking: call it off the main thread (the sent reports arrive there).
 */
object BalanceSender {
    private val batches = AtomicInteger()

    private fun granted(context: Context, permission: String) =
        ContextCompat.checkSelfPermission(context, permission) == PackageManager.PERMISSION_GRANTED

    fun canSend(context: Context) = granted(context, Manifest.permission.SEND_SMS)

    /** The SIMs in the phone; empty without `READ_PHONE_STATE` (the default SIM is used then). */
    @SuppressLint("MissingPermission")
    fun sims(context: Context): List<SimCard> {
        if (!granted(context, Manifest.permission.READ_PHONE_STATE)) return emptyList()
        return try {
            val manager = context.getSystemService(Context.TELEPHONY_SUBSCRIPTION_SERVICE) as? SubscriptionManager
            manager?.activeSubscriptionInfoList.orEmpty().map {
                SimCard(it.subscriptionId, it.simSlotIndex, (it.displayName ?: it.carrierName)?.toString().orEmpty().take(30))
            }.sortedBy { it.slot }
        } catch (_: Exception) {
            emptyList()
        }
    }

    @Suppress("DEPRECATION")
    private fun manager(context: Context, simId: Int?): SmsManager {
        val base = if (Build.VERSION.SDK_INT >= 31) context.getSystemService(SmsManager::class.java) else SmsManager.getDefault()
        return when {
            simId == null -> base
            Build.VERSION.SDK_INT >= 31 -> base.createForSubscriptionId(simId)
            else -> SmsManager.getSmsManagerForSubscriptionId(simId)
        }
    }

    fun send(context: Context, enquiry: SavedEnquiry, timeoutMs: Long): SendResult =
        sendAll(context, listOf(enquiry), timeoutMs).first()

    /**
     * Sends every enquiry and waits up to [timeoutMs] in all for the phone to
     * report each one. One result per enquiry, in order.
     */
    fun sendAll(context: Context, enquiries: List<SavedEnquiry>, timeoutMs: Long): List<SendResult> {
        if (enquiries.isEmpty()) return emptyList()
        val app = context.applicationContext
        if (!canSend(app)) return enquiries.map { SendResult.NO_PERMISSION }

        val results = arrayOfNulls<SendResult>(enquiries.size)
        // Null when the SIMs cannot be listed; the phone then decides at send time.
        val sims = sims(app).map { it.id }.takeIf { it.isNotEmpty() }
        val action = "${app.packageName}.BALANCE_SENT.${batches.incrementAndGet()}"
        val latch = CountDownLatch(enquiries.size)
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, intent: Intent) {
                val i = intent.getIntExtra(EXTRA_INDEX, -1)
                if (i !in results.indices) return
                synchronized(results) {
                    if (results[i] == null) {
                        results[i] = if (resultCode == Activity.RESULT_OK) SendResult.SENT else SendResult.FAILED
                        latch.countDown()
                    }
                }
            }
        }
        ContextCompat.registerReceiver(app, receiver, IntentFilter(action), ContextCompat.RECEIVER_NOT_EXPORTED)
        try {
            enquiries.forEachIndexed { i, e ->
                val early = when {
                    !EnquiryRules.valid(e) -> SendResult.INVALID
                    e.simId != null && sims != null && e.simId !in sims -> SendResult.NO_SIM
                    else -> null
                }
                val failed = early ?: try {
                    val sent = PendingIntent.getBroadcast(
                        app, i,
                        Intent(action).setPackage(app.packageName).putExtra(EXTRA_INDEX, i),
                        PendingIntent.FLAG_ONE_SHOT or PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
                    )
                    manager(app, e.simId).sendTextMessage(e.number, null, e.text, sent, null)
                    null
                } catch (_: SecurityException) {
                    SendResult.NO_PERMISSION
                } catch (_: Exception) {
                    SendResult.FAILED
                }
                if (failed != null) {
                    synchronized(results) { results[i] = failed }
                    latch.countDown()
                }
            }
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
        } catch (_: InterruptedException) {
            Thread.currentThread().interrupt()
        } finally {
            runCatching { app.unregisterReceiver(receiver) }
        }
        return synchronized(results) { results.map { it ?: SendResult.UNCONFIRMED } }
    }

    private const val EXTRA_INDEX = "i"
}
