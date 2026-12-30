package com.vapps.track_expense

import android.content.Context
import androidx.work.CoroutineWorker
import androidx.work.Data
import androidx.work.ExistingWorkPolicy
import androidx.work.OneTimeWorkRequestBuilder
import androidx.work.WorkManager
import androidx.work.WorkerParameters
import androidx.work.workDataOf
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

/**
 * Saves one balance reading from a bank message (D-035) with the native
 * Firestore SDK, queued offline like the app's own writes. Input is the
 * parsed fields only: bank, last digits, kind, balance and the time. The
 * message text never gets here, and nothing is logged or notified.
 *
 * Dropped silently when: nobody is signed in to a household (or this is a
 * demo or emulator build), the owner stopped tracking the account on this
 * phone, or a reading at least as new was already written.
 */
class BalanceWorker(context: Context, params: WorkerParameters) : CoroutineWorker(context, params) {

    override suspend fun doWork(): Result = withContext(Dispatchers.IO) {
        val reading = fromData(inputData) ?: return@withContext Result.success()
        val at = inputData.getLong(K_AT, System.currentTimeMillis())
        val context = applicationContext
        val table = SmsPrefs.table(context)
        if (!table.canWrite) return@withContext Result.success()

        val id = BalanceWriter.accountId(table.userId!!, reading)
        if (id in SmsPrefs.ignoredBalanceAccounts(context)) return@withContext Result.success()
        if (!SmsPrefs.balanceIsNewer(context, id, at)) return@withContext Result.success()

        val db = NativeFirebase.forTable(context, table)?.second ?: return@withContext Result.success()
        val first = !SmsPrefs.balanceKnown(context, id)
        if (BalanceWriter.write(db, table, reading, at, first)) SmsPrefs.setBalanceAt(context, id, at)
        Result.success()
    }

    companion object {
        private const val K_BANK = "bank"
        private const val K_LAST4 = "last4"
        private const val K_KIND = "kind"
        private const val K_BALANCE = "balance"
        private const val K_AT = "at"

        /** Parsed fields only; there is no key for the message text. */
        fun toData(reading: BalanceReading, at: Long): Data = workDataOf(
            K_BANK to reading.bank,
            K_LAST4 to reading.last4,
            K_KIND to reading.kind,
            K_BALANCE to reading.balance,
            K_AT to at,
        )

        fun fromData(data: Data): BalanceReading? {
            val bank = data.getString(K_BANK) ?: return null
            val last4 = data.getString(K_LAST4) ?: return null
            val kind = data.getString(K_KIND) ?: return null
            if (!data.keyValueMap.containsKey(K_BALANCE)) return null
            return BalanceReading(bank, last4, kind, data.getDouble(K_BALANCE, 0.0), balanceOnly = false)
        }

        fun enqueue(context: Context, reading: BalanceReading, at: Long) {
            val request = OneTimeWorkRequestBuilder<BalanceWorker>().setInputData(toData(reading, at)).build()
            WorkManager.getInstance(context).enqueueUniqueWork(
                "balance-$at-${reading.kind}-${reading.bank}-${reading.last4}",
                ExistingWorkPolicy.KEEP,
                request,
            )
        }
    }
}
