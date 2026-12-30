package com.vapps.track_expense

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * The balance enquiry the owner set up for one account (D-036): the bank's
 * number, the text to send and the SIM to send it from. Kept on this phone
 * only, in the app's private prefs (excluded from backup); never uploaded,
 * logged or put in a notification. Only [label] ("ICICI XX1234") is shown.
 *
 * [approved] is set once the owner has sent exactly this number and text
 * from the app. Only an approved enquiry can be sent by a member's request,
 * and changing the number or the text clears it.
 */
data class SavedEnquiry(
    val accountId: String,
    val label: String,
    val number: String,
    val text: String,
    /** The SIM's subscription id; null sends from the phone's default SMS SIM. */
    val simId: Int? = null,
    val approved: Boolean = false,
) {
    fun toJson(): JSONObject = JSONObject().apply {
        put("id", accountId)
        put("label", label)
        put("number", number)
        put("text", text)
        simId?.let { put("sim", it) }
        put("approved", approved)
    }

    fun toMap(): Map<String, Any?> = mapOf(
        "id" to accountId, "label" to label, "number" to number, "text" to text,
        "sim" to simId, "approved" to approved,
    )

    companion object {
        fun fromJson(o: JSONObject) = SavedEnquiry(
            accountId = o.getString("id"),
            label = o.optString("label"),
            number = o.getString("number"),
            text = o.getString("text"),
            simId = if (o.has("sim")) o.getInt("sim") else null,
            approved = o.optBoolean("approved", false),
        )
    }
}

/** What may be sent as a balance enquiry. Pure; the Dart sheet applies the same rules. */
object EnquiryRules {
    const val MIN_NUMBER = 5
    const val MAX_NUMBER = 15
    const val MAX_TEXT = 160
    const val MAX_LABEL = 40

    /** Letters, digits, space and plain punctuation: one SMS in the basic alphabet, never a long or multi-part one. */
    private val TEXT = Regex("""[A-Za-z0-9 .,\-_#*+/@:?!&()='"%;<>]+""")

    /** Digits only, 5 to 15, after dropping spaces and hyphens; else null. */
    fun number(raw: String?): String? {
        val digits = raw.orEmpty().filterNot { it == ' ' || it == '-' }
        return digits.takeIf { it.length in MIN_NUMBER..MAX_NUMBER && it.all { c -> c in '0'..'9' } }
    }

    /** Trimmed, 1 to 160 allowed characters; else null. */
    fun text(raw: String?): String? {
        val text = raw.orEmpty().trim()
        return text.takeIf { it.length in 1..MAX_TEXT && TEXT.matches(it) }
    }

    fun label(raw: String?): String = raw.orEmpty().trim().take(MAX_LABEL)

    fun valid(e: SavedEnquiry) = number(e.number) == e.number && text(e.text) == e.text
}

/** Pure list operations, unit-tested without Android. */
object BalanceEnquiryCodec {
    /** More accounts than anyone has; the oldest saved go first. */
    const val MAX_ITEMS = 40

    fun decode(json: String?): List<SavedEnquiry> {
        if (json.isNullOrBlank()) return emptyList()
        return try {
            val arr = JSONArray(json)
            (0 until arr.length()).mapNotNull { runCatching { SavedEnquiry.fromJson(arr.getJSONObject(it)) }.getOrNull() }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun encode(items: List<SavedEnquiry>): String =
        JSONArray().apply { items.forEach { put(it.toJson()) } }.toString()

    fun find(items: List<SavedEnquiry>, accountId: String) = items.firstOrNull { it.accountId == accountId }

    /**
     * Saves what the owner typed for [accountId]; null when the number or the
     * text is not allowed. The approval survives only when both are unchanged.
     */
    fun save(
        items: List<SavedEnquiry>,
        accountId: String,
        label: String?,
        number: String?,
        text: String?,
        simId: Int?,
    ): Pair<List<SavedEnquiry>, SavedEnquiry>? {
        if (accountId.isBlank()) return null
        val cleanNumber = EnquiryRules.number(number) ?: return null
        val cleanText = EnquiryRules.text(text) ?: return null
        val before = find(items, accountId)
        val next = SavedEnquiry(
            accountId = accountId,
            label = EnquiryRules.label(label).ifEmpty { before?.label.orEmpty() },
            number = cleanNumber,
            text = cleanText,
            simId = simId,
            approved = before != null && before.approved && before.number == cleanNumber && before.text == cleanText,
        )
        return (items.filterNot { it.accountId == accountId } + next).takeLast(MAX_ITEMS) to next
    }

    /** The owner sent exactly [number] and [text] from the app: a request may now send them too. */
    fun approve(items: List<SavedEnquiry>, accountId: String, number: String, text: String) =
        items.map { if (it.accountId == accountId && it.number == number && it.text == text) it.copy(approved = true) else it }

    fun remove(items: List<SavedEnquiry>, accountId: String) = items.filterNot { it.accountId == accountId }
}

/** Saved enquiries in SharedPreferences `sms_detection` (not backed up, see `backup_rules.xml`). */
object BalanceEnquiryStore {
    private const val KEY = "balance_enquiries"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(SmsPrefs.FILE, Context.MODE_PRIVATE)

    @Synchronized
    fun all(context: Context): List<SavedEnquiry> = BalanceEnquiryCodec.decode(prefs(context).getString(KEY, null))

    fun find(context: Context, accountId: String): SavedEnquiry? = BalanceEnquiryCodec.find(all(context), accountId)

    @Synchronized
    fun save(context: Context, accountId: String, label: String?, number: String?, text: String?, simId: Int?): SavedEnquiry? {
        val (next, saved) = BalanceEnquiryCodec.save(all(context), accountId, label, number, text, simId) ?: return null
        write(context, next)
        return saved
    }

    @Synchronized
    fun approve(context: Context, e: SavedEnquiry) =
        write(context, BalanceEnquiryCodec.approve(all(context), e.accountId, e.number, e.text))

    @Synchronized
    fun remove(context: Context, accountId: String) = write(context, BalanceEnquiryCodec.remove(all(context), accountId))

    private fun write(context: Context, items: List<SavedEnquiry>) {
        prefs(context).edit().putString(KEY, BalanceEnquiryCodec.encode(items)).commit()
    }
}
