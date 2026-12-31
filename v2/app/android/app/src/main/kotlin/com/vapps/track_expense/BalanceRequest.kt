package com.vapps.track_expense

/**
 * A member asked this phone's owner to update their balances (D-036). Pure:
 * what the push must contain, which saved enquiries it may send, and the
 * wording of the notification. Nothing here carries a number or a text.
 */
data class BalanceRequest(val fromName: String, val recipientId: String, val notificationId: String)

object BalanceRequests {
    const val TYPE = "balance_request"

    /** A request older than this is dropped, and its notification removes itself. */
    const val TTL_MS = 24L * 60 * 60 * 1000
    private const val MAX_NAME = 40

    /** The request in a data push, or null when it is another kind of message. */
    fun parse(data: Map<String, String>): BalanceRequest? {
        if (data["type"] != TYPE) return null
        val recipient = data["recipientId"].orEmpty()
        if (recipient.isEmpty()) return null
        val name = data["fromName"].orEmpty().replace(Regex("\\s+"), " ").trim().take(MAX_NAME)
        return BalanceRequest(name.ifEmpty { "Someone in your household" }, recipient, data["notificationId"].orEmpty())
    }

    /** [sentAt] 0 means the time is unknown; such a request is taken as new. */
    fun fresh(sentAt: Long, now: Long): Boolean = sentAt <= 0 || now - sentAt < TTL_MS

    /** Only for the member signed in on this phone. */
    fun isFor(request: BalanceRequest, uid: String?): Boolean = !uid.isNullOrEmpty() && request.recipientId == uid

    /**
     * What a request may send: enquiries the owner already sent once from the
     * app ([SavedEnquiry.approved]), still valid, for accounts of the member
     * signed in now (SMS account ids start with their uid).
     */
    fun sendable(saved: List<SavedEnquiry>, uid: String?): List<SavedEnquiry> {
        if (uid.isNullOrEmpty()) return emptyList()
        return saved.filter { it.approved && EnquiryRules.valid(it) && it.accountId.startsWith("${uid}_") }
    }

    private fun name(e: SavedEnquiry) = e.label.ifEmpty { "an account" }

    fun title(fromName: String) = "$fromName asks you to update balances"

    /** "Sends 2 SMS: ICICI XX1234, HDFC XX9876. Your operator may charge for them." */
    fun body(enquiries: List<SavedEnquiry>): String =
        "Sends ${enquiries.size} SMS: ${enquiries.joinToString(", ", transform = ::name)}. " +
            if (enquiries.size == 1) "Your operator may charge for it." else "Your operator may charge for them."

    /** No approved enquiry, or no permission to send: the tap opens Balances. */
    const val SETUP = "Open Balances and send an enquiry once from an account to allow this."
    const val LOCKED = "Unlock the phone, then tap Update."
    const val PUBLIC_TITLE = "A request to update balances"

    private fun why(r: SendResult) = when (r) {
        SendResult.NO_SIM -> "SIM not in the phone"
        SendResult.NO_PERMISSION -> "no permission to send"
        SendResult.UNCONFIRMED -> "not confirmed"
        else -> "failed"
    }

    fun resultTitle(results: List<SendResult>): String {
        val sent = results.count { it == SendResult.SENT }
        return when {
            results.isEmpty() || sent == 0 -> "Balance enquiries not sent"
            sent == results.size -> if (sent == 1) "Balance enquiry sent" else "Balance enquiries sent"
            else -> "Sent $sent of ${results.size} balance enquiries"
        }
    }

    /** "Sent: ICICI XX1234. Not sent: HDFC XX9876 (SIM not in the phone)." */
    fun resultText(enquiries: List<SavedEnquiry>, results: List<SendResult>): String {
        if (enquiries.isEmpty()) return SETUP
        val pairs = enquiries.zip(results)
        val sent = pairs.filter { it.second == SendResult.SENT }.joinToString(", ") { name(it.first) }
        val failed = pairs.filter { it.second != SendResult.SENT }.joinToString(", ") { "${name(it.first)} (${why(it.second)})" }
        return listOfNotNull(
            sent.takeIf { it.isNotEmpty() }?.let { "Sent: $it. The replies update your balances." },
            failed.takeIf { it.isNotEmpty() }?.let { "Not sent: $it." },
        ).joinToString(" ")
    }
}
