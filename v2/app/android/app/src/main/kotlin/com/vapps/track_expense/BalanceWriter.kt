package com.vapps.track_expense

import com.google.firebase.Timestamp
import com.google.firebase.firestore.FieldValue
import com.google.firebase.firestore.FirebaseFirestore
import com.google.firebase.firestore.SetOptions
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Date
import java.util.Locale

/**
 * The native write path for account balances read from bank messages
 * (D-035): `homes/{homeId}/accounts/{id}` and that day's
 * `history/{yyyyMMdd}`, in one batch. Only parsed fields are written; the
 * security rules allow nothing else.
 */
object BalanceWriter {
    private val DAY = DateTimeFormatter.ofPattern("yyyyMMdd", Locale.US)

    /** `{uid}_{kind}_{bank}_{last4}`: deterministic, so a merge needs no read first. */
    fun accountId(userId: String, reading: BalanceReading): String {
        val bank = reading.bank.lowercase(Locale.US).filter { it in 'a'..'z' || it in '0'..'9' }
        val digits = reading.last4.filter { it in '0'..'9' }
        return "${userId}_${reading.kind}_${bank}_$digits"
    }

    /** The history doc id for [at] in the phone's own time zone. */
    fun dayId(at: Long, zone: ZoneId = ZoneId.systemDefault()): String =
        DAY.format(Instant.ofEpochMilli(at).atZone(zone))

    /**
     * The plain fields of an account (no timestamps). Pure, so the shape is
     * unit-tested; [write] adds `balanceAt`, `updatedAt` and, the first time,
     * `createdAt`. `name` is never written, so the owner's label survives.
     */
    fun fields(userId: String, reading: BalanceReading): Map<String, Any?> = mapOf(
        "ownerId" to userId,
        "kind" to reading.kind,
        "bank" to reading.bank,
        "last4" to reading.last4,
        "balance" to reading.balance,
        "source" to "sms",
    )

    /** False only when the write was refused or failed outright; offline it stays queued and counts as written. */
    fun write(
        db: FirebaseFirestore,
        table: CategoryTable,
        reading: BalanceReading,
        at: Long,
        first: Boolean,
        waitSeconds: Long = 10,
    ): Boolean = try {
        val userId = table.userId!!
        val account = db.collection("homes").document(table.homeId!!)
            .collection("accounts").document(accountId(userId, reading))
        val time = Timestamp(Date(at))
        val batch = db.batch()
        batch.set(
            account,
            HashMap(fields(userId, reading)).apply {
                put("balanceAt", time)
                put("updatedAt", FieldValue.serverTimestamp())
                if (first) put("createdAt", FieldValue.serverTimestamp())
            },
            SetOptions.merge(),
        )
        batch.set(account.collection("history").document(dayId(at)), mapOf("balance" to reading.balance, "at" to time))
        val task = batch.commit()
        SmsEntryWriter.await(task, waitSeconds)
        !(task.isComplete && task.exception != null)
    } catch (_: Exception) {
        false
    }
}
