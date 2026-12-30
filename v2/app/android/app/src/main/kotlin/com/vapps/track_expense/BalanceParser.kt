package com.vapps.track_expense

import java.util.Locale

/**
 * The balance a bank message states (D-035): the only things kept are the
 * bank, the last digits of the account, the amount and whether it is a bank
 * balance or a card's available limit. The message text is never kept.
 */
data class BalanceReading(
    /** Short bank name, e.g. "HDFC". */
    val bank: String,
    /** Last digits of the account or card (3 to 4). */
    val last4: String,
    /** [BalanceParser.BANK] or [BalanceParser.CARD]. */
    val kind: String,
    /** The balance; for a card, the available limit. Negative when overdrawn. */
    val balance: Double,
    /** True when the message reports a balance and nothing else (no money moved). */
    val balanceOnly: Boolean,
)

/**
 * Finds the balance in a bank message. Pure, so it is unit-tested per bank
 * wording. Written from common public formats; real samples are still needed
 * (roadmap, blocked on the owner).
 *
 * - Bank wording: "Avl Bal Rs 1,234.56", "Avbl Bal:", "Available Balance is",
 *   "Clear Bal", "Total Bal", "Bal: INR 500", "balance in A/c XX1234 is Rs 500".
 * - Card wording: "Avl Lmt", "Avl Limit", "Available Credit Limit" → [CARD].
 * - A reading needs both a bank and the last digits, from a sender id (not a
 *   phone number); otherwise it is dropped rather than guessed.
 * - One-time-password messages are ignored, as are minimum, average and
 *   outstanding balances and "SMS BAL to …" instructions.
 */
object BalanceParser {
    const val BANK = "bank"
    const val CARD = "card"

    /** What [scan] found in the text alone, before the bank and account are known. */
    data class Found(val kind: String, val balance: Double, val balanceOnly: Boolean)

    private const val N = SmsParser.NUMBER
    private const val C = SmsParser.CURRENCY

    /** "is Rs 1,234.56", ": INR -500", "- 1,234.56 CR". Groups: sign, number, cr/dr. */
    private const val VALUE =
        "(?:is\\s+|of\\s+|[:=\\-]\\s*)?($C[\\s.:]*)?(-)?\\s*$N(?:\\s*(cr|dr)\\b)?"

    /** The value further along the sentence: "… is INR 500", "… on 30-DEC-26: INR 500". Same groups. */
    private const val LATER = "(?:\\bis\\s*:?|:)\\s*($C[\\s.:]*)(-)?\\s*$N(?:\\s*(cr|dr)\\b)?"

    /** The word right before "bal", when there is one. Group 1. */
    private const val QUALIFIER =
        "(?:(?<![a-z])(avl|avbl|avail|available|clear|cleared|total|net|closing|current|ledger|eff|effective|" +
            "a/c|ac|acct|account|min|minimum|avg|average|monthly|quarterly|required|insufficient|low|" +
            "outstanding|o/s|due|sms|send|type|text)(?:\\.\\s*|\\s+))?"

    /** Balances that are not what the account holds, and keyword instructions. */
    private val notABalance = setOf(
        "min", "minimum", "avg", "average", "monthly", "quarterly", "required", "insufficient", "low",
        "outstanding", "o/s", "due", "sms", "send", "type", "text",
    )
    private val preferred = setOf("avl", "avbl", "avail", "available", "clear", "cleared")

    // Groups: 1 qualifier, 2 currency, 3 sign, 4 number, 5 cr/dr.
    private val tight = Regex("$QUALIFIER\\bbal(?:ance)?\\b\\.?\\s*$VALUE", RegexOption.IGNORE_CASE)

    /** "Balance in A/c XX1234 as on 30-12-26 is INR 12,345.67": needs "is" or ":" and a currency. */
    private val loose = Regex(
        "$QUALIFIER\\bbal(?:ance)?\\b[^\\n]{0,60}?$LATER",
        RegexOption.IGNORE_CASE,
    )

    // Groups: 1 currency, 2 sign, 3 number, 4 cr/dr.
    private val cardLimit = Regex(
        "\\b(?:avl|avbl|avail|available)\\.?\\s*(?:cr(?:edit)?\\.?\\s*)?(?:lmt|limit)\\b\\.?\\s*$VALUE",
        RegexOption.IGNORE_CASE,
    )

    /** "Available Credit Limit on HDFC Bank Card 5678 is Rs.1,20,000". */
    private val cardLimitLoose = Regex(
        "\\b(?:avl|avbl|avail|available)\\.?\\s*(?:cr(?:edit)?\\.?\\s*)?(?:lmt|limit)\\b[^\\n]{0,60}?$LATER",
        RegexOption.IGNORE_CASE,
    )

    private data class Hit(val range: IntRange, val qualifier: String, val balance: Double)

    private fun number(sign: String, digits: String, suffix: String, hasCurrency: Boolean): Double? {
        // Without a currency, a long unbroken number is a phone or reference number.
        if (!hasCurrency && digits.length >= 9 && digits.all { it.isDigit() }) return null
        val value = digits.replace(",", "").toDoubleOrNull() ?: return null
        return if (sign == "-" || suffix.equals("dr", ignoreCase = true)) -value else value
    }

    private fun bankHits(body: String): List<Hit> =
        (tight.findAll(body) + loose.findAll(body)).mapNotNull { m ->
            val g = m.groupValues
            val qualifier = g[1].lowercase(Locale.US)
            if (qualifier in notABalance) return@mapNotNull null
            number(g[3], g[4], g[5], g[2].isNotEmpty())?.let { Hit(m.range, qualifier, it) }
        }.sortedBy { it.range.first }.toList()

    private fun cardHits(body: String): List<Hit> =
        (cardLimit.findAll(body) + cardLimitLoose.findAll(body)).mapNotNull { m ->
            val g = m.groupValues
            number(g[2], g[3], g[4], g[1].isNotEmpty())?.let { Hit(m.range, "", it) }
        }.sortedBy { it.range.first }.toList()

    /** [body] with every balance and limit clause blanked, so the amount parser steps around them. */
    fun strip(body: String): String {
        val out = StringBuilder(body)
        for (hit in cardHits(body) + bankHits(body)) {
            for (i in hit.range) if (out[i] != '\n') out.setCharAt(i, ' ')
        }
        return out.toString()
    }

    /** The balance the text states, or null. Says nothing about whose account it is. */
    fun scan(body: String?): Found? {
        if (body.isNullOrBlank()) return null
        val text = body.lowercase(Locale.US)
        if (SmsParser.otpWords.any { text.contains(it) }) return null

        val card = cardHits(body).firstOrNull()
        val bank = bankHits(body).let { hits -> hits.firstOrNull { it.qualifier in preferred } ?: hits.firstOrNull() }
        val (kind, hit) = when {
            card != null -> CARD to card
            bank != null -> BANK to bank
            else -> return null
        }
        val rest = strip(body)
        val moved = SmsParser.definiteWords.containsMatchIn(body)
        val otherAmount = SmsParser.extractAmount(rest) != null || SmsParser.bareAmount.containsMatchIn(rest)
        return Found(kind, hit.balance, balanceOnly = !moved && !otherAmount)
    }

    /** A reading for one account, or null when the bank or the last digits are unknown. */
    fun parse(sender: String?, body: String?): BalanceReading? {
        val found = scan(body) ?: return null
        // Banks send from sender ids ("AD-HDFCBK"); a phone number is a person.
        if (sender.isNullOrBlank() || sender.none { it.isLetter() }) return null
        val bank = SmsParser.bankFrom(sender, body!!) ?: return null
        val last4 = SmsParser.extractLast4(body) ?: return null
        return BalanceReading(bank, last4, found.kind, found.balance, found.balanceOnly)
    }
}
