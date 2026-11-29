package com.vapps.track_expense

import android.content.Context
import org.json.JSONArray
import org.json.JSONObject

/**
 * A detected entry waiting for the user in "Review detected entries".
 * Parsed fields, plus the original message text so the user can read it
 * in the list (D-034). The text is kept on this phone only, inside this
 * item, until the item leaves the queue (added, dismissed or pruned). It is
 * never uploaded, logged, put in a notification or sent to a model.
 */
data class ReviewItem(
    val id: String,
    val amount: Double?,
    val type: String,
    val merchant: String?,
    val account: String?,
    val receivedAt: Long,
    val categoryId: String?,
    val categorySource: String?,
    /** Salted payee hash for payee memory (D-030); never shown. */
    val payeeHash: String? = null,
    /** Words the user typed in a notification reply, kept until it is saved. */
    val words: String? = null,
    /**
     * The model that suggested [categoryId] when [categorySource] is "ai"
     * (D-032), e.g. "Gemini Flash-Lite". Such an entry is only ever saved
     * when the user approves it.
     */
    val aiModel: String? = null,
    /**
     * The original SMS text (D-034), at most [MAX_MESSAGE] chars; null for
     * items queued before D-034. Shown only in "Review detected entries".
     */
    val message: String? = null,
) {
    /** The category came from a model (Cloud, Gemma or Nano) and waits for approval. */
    val isAiSuggestion: Boolean get() = categoryId != null && (categorySource == AI_SOURCE || categorySource == CategorySource.NANO.wire)

    /** The entry note: "Ramesh K · HDFC XX1234" or "gift for amma · Ramesh K". */
    val note: String? get() = SmsNote.compose(words, merchant, account)

    fun toJson(): JSONObject = JSONObject().apply {
        put("id", id)
        amount?.let { put("amount", it) }
        put("type", type)
        merchant?.let { put("merchant", it) }
        account?.let { put("account", it) }
        put("receivedAt", receivedAt)
        categoryId?.let { put("categoryId", it) }
        categorySource?.let { put("categorySource", it) }
        payeeHash?.let { put("payeeHash", it) }
        words?.let { put("words", it) }
        aiModel?.let { put("aiModel", it) }
        message?.let { put("message", it) }
    }

    fun toMap(): Map<String, Any?> = mapOf(
        "id" to id, "amount" to amount, "type" to type, "merchant" to merchant,
        "account" to account, "receivedAt" to receivedAt, "categoryId" to categoryId,
        "categorySource" to categorySource, "words" to words,
        "aiModel" to (aiModel ?: if (categorySource == CategorySource.NANO.wire) "Gemini Nano" else null),
        "message" to message,
    )

    companion object {
        /** [categorySource] of a model's suggestion (D-032). */
        const val AI_SOURCE = "ai"

        /** Longest message text kept (D-034); well under WorkManager's 10 KB input limit. */
        const val MAX_MESSAGE = 2000

        /** [body] trimmed and cut to [MAX_MESSAGE]; null when blank. Pure. */
        fun clip(body: String?): String? = body?.trim()?.takeIf { it.isNotEmpty() }?.take(MAX_MESSAGE)

        fun fromJson(o: JSONObject) = ReviewItem(
            id = o.getString("id"),
            amount = if (o.has("amount")) o.getDouble("amount") else null,
            type = o.optString("type", "expense"),
            merchant = o.optString("merchant").ifEmpty { null },
            account = o.optString("account").ifEmpty { null },
            receivedAt = o.getLong("receivedAt"),
            categoryId = o.optString("categoryId").ifEmpty { null },
            categorySource = o.optString("categorySource").ifEmpty { null },
            payeeHash = o.optString("payeeHash").ifEmpty { null },
            words = o.optString("words").ifEmpty { null },
            aiModel = o.optString("aiModel").ifEmpty { null },
            message = o.optString("message").ifEmpty { null },
        )

        fun from(sms: ParsedSms, receivedAt: Long, suggestion: Placement?, message: String? = null) = ReviewItem(
            id = "r$receivedAt-${(sms.refHash ?: sms.hashCode().toString()).take(6)}",
            amount = sms.amount,
            type = sms.type,
            merchant = sms.merchant,
            account = sms.account,
            receivedAt = receivedAt,
            categoryId = suggestion?.categoryId,
            categorySource = suggestion?.source?.wire,
            payeeHash = sms.payeeHash,
            message = clip(message),
        )
    }
}

/** Pure list operations, so the limits are unit-tested without Android. */
object ReviewQueueCodec {
    const val MAX_ITEMS = 100
    const val MAX_AGE_MS = 30L * 24 * 60 * 60 * 1000

    fun decode(json: String?): List<ReviewItem> {
        if (json.isNullOrBlank()) return emptyList()
        return try {
            val arr = JSONArray(json)
            (0 until arr.length()).mapNotNull { runCatching { ReviewItem.fromJson(arr.getJSONObject(it)) }.getOrNull() }
        } catch (_: Exception) {
            emptyList()
        }
    }

    fun encode(items: List<ReviewItem>): String =
        JSONArray().apply { items.forEach { put(it.toJson()) } }.toString()

    /** Newest first, at most [MAX_ITEMS], nothing older than 30 days. */
    fun prune(items: List<ReviewItem>, now: Long): List<ReviewItem> =
        items.filter { now - it.receivedAt < MAX_AGE_MS }
            .sortedByDescending { it.receivedAt }
            .distinctBy { it.id }
            .take(MAX_ITEMS)

    fun add(items: List<ReviewItem>, item: ReviewItem, now: Long) = prune(items + item, now)

    fun remove(items: List<ReviewItem>, id: String) = items.filterNot { it.id == id }

    fun update(items: List<ReviewItem>, id: String, categoryId: String?, source: String?, aiModel: String? = null) =
        items.map { if (it.id == id) it.copy(categoryId = categoryId, categorySource = source, aiModel = aiModel) else it }

    fun setWords(items: List<ReviewItem>, id: String, words: String?) =
        items.map { if (it.id == id) it.copy(words = words) else it }
}

/** The queue in SharedPreferences `sms_detection`. */
object SmsReviewQueue {
    private const val KEY = "review_queue"

    private fun prefs(context: Context) =
        context.applicationContext.getSharedPreferences(SmsPrefs.FILE, Context.MODE_PRIVATE)

    @Synchronized
    fun all(context: Context, now: Long = System.currentTimeMillis()): List<ReviewItem> =
        ReviewQueueCodec.prune(ReviewQueueCodec.decode(prefs(context).getString(KEY, null)), now)

    @Synchronized
    fun add(context: Context, item: ReviewItem, now: Long = System.currentTimeMillis()) =
        save(context, ReviewQueueCodec.add(all(context, now), item, now))

    @Synchronized
    fun remove(context: Context, id: String) = save(context, ReviewQueueCodec.remove(all(context), id))

    fun find(context: Context, id: String): ReviewItem? = all(context).firstOrNull { it.id == id }

    @Synchronized
    fun setWords(context: Context, id: String, words: String?) =
        save(context, ReviewQueueCodec.setWords(all(context), id, words))

    @Synchronized
    fun setSuggestion(context: Context, id: String, categoryId: String?, source: String?, aiModel: String? = null) =
        save(context, ReviewQueueCodec.update(all(context), id, categoryId, source, aiModel))

    private fun save(context: Context, items: List<ReviewItem>) {
        prefs(context).edit().putString(KEY, ReviewQueueCodec.encode(items)).apply()
    }
}
