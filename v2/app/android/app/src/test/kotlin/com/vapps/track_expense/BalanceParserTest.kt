package com.vapps.track_expense

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.time.ZoneId

/**
 * Balance and card-limit wording per bank for [BalanceParser] (D-035). The
 * samples are written from common public formats (no real messages were
 * provided); numbers are made up.
 */
class BalanceParserTest {
    private data class Expect(
        val bank: String,
        val last4: String,
        val kind: String,
        val balance: Double,
        val balanceOnly: Boolean,
    )

    private fun check(sender: String, body: String, e: Expect) {
        val r = BalanceParser.parse(sender, body)
        assertNotNull("not parsed: $body", r)
        r!!
        assertEquals("bank: $body", e.bank, r.bank)
        assertEquals("last4: $body", e.last4, r.last4)
        assertEquals("kind: $body", e.kind, r.kind)
        assertEquals("balance: $body", e.balance, r.balance, 0.001)
        assertEquals("balanceOnly: $body", e.balanceOnly, r.balanceOnly)
    }

    // ------------------------------------------------------------ balance only

    @Test
    fun hdfcBalanceEnquiry() = check(
        "AD-HDFCBK",
        "Avl Bal in HDFC Bank A/c XX1234 as on 30-DEC-26 is INR 12,345.67. Cheques are subject to clearing.",
        Expect("HDFC", "1234", "bank", 12345.67, true),
    )

    @Test
    fun hdfcAvailableBalance() = check(
        "VM-HDFCBK",
        "Available Bal in A/c XX1234 on 30-DEC-26: INR 12,345.67",
        Expect("HDFC", "1234", "bank", 12345.67, true),
    )

    @Test
    fun iciciBalanceEnquiry() = check(
        "VK-ICICIB",
        "Dear Customer, Available Balance for A/c XX567 is Rs 8,200.50 as on 30-Dec-26.",
        Expect("ICICI", "567", "bank", 8200.50, true),
    )

    @Test
    fun sbiQuickBalance() = check(
        "AD-SBIINB",
        "Avl Bal in A/c XXXXX1234 as on 30/12/26 is Rs 10,000.00. -SBI",
        Expect("SBI", "1234", "bank", 10000.0, true),
    )

    @Test
    fun axisBalance() = check(
        "AX-AXISBK",
        "Balance in A/c no. XX4321 as on 30-12-26 12:30:11 is INR 54,321.00 - Axis Bank",
        Expect("Axis", "4321", "bank", 54321.0, true),
    )

    @Test
    fun kotakBalance() = check(
        "VM-KOTAKB",
        "Your Kotak Bank AC X5678 Bal: Rs.5,000 as on 30-12-26.",
        Expect("Kotak", "5678", "bank", 5000.0, true),
    )

    @Test
    fun clearAndTotalBalancePrefersTheAvailableOne() = check(
        "AD-PNBSMS",
        "A/c XX1111 Total Bal Rs.9,000.00 CR, Clear Bal Rs.8,500.00 CR as on 30-12-26",
        Expect("PNB", "1111", "bank", 8500.0, true),
    )

    @Test
    fun overdrawnBalancesAreNegative() {
        check("AD-HDFCBK", "A/c XX1234 Avl Bal: INR -250.75", Expect("HDFC", "1234", "bank", -250.75, true))
        check("AD-FEDBNK", "A/c XX1234 Clear Bal Rs 250.75 DR", Expect("Federal", "1234", "bank", -250.75, true))
    }

    @Test
    fun balanceWithoutCurrency() = check(
        "AD-HDFCBK",
        "A/c XX1234 Avl Bal 12345",
        Expect("HDFC", "1234", "bank", 12345.0, true),
    )

    // ------------------------------------------------------------ with a transaction

    @Test
    fun balanceAfterATransaction() {
        check(
            "AD-HDFCBK",
            "Update! INR 50,000.00 deposited in HDFC Bank A/c XX1234 on 01-NOV-26 for NEFT Cr-ACME CORP-SALARY. Avl bal INR 1,00,000.00",
            Expect("HDFC", "1234", "bank", 100000.0, false),
        )
        check(
            "AD-SBIINB",
            "Your A/C XXXXX1234 has a debit by transfer of Rs 1,499.00 on 10/11/26. Avl Bal Rs 10,000.00.-SBI",
            Expect("SBI", "1234", "bank", 10000.0, false),
        )
    }

    @Test
    fun balanceStatedBeforeTheAmount() = check(
        "AD-HDFCBK",
        "A/c XX1234 Avl Bal Rs 8,501.00. Rs 1,499.00 debited to VPA swiggy@icici on 10-11-26.",
        Expect("HDFC", "1234", "bank", 8501.0, false),
    )

    // ------------------------------------------------------------ cards

    @Test
    fun cardAvailableLimit() {
        check(
            "VK-ICICIB",
            "INR 2,350.00 spent using ICICI Bank Card XX5678 on 10-Nov-26 on AMAZON PAY IN. Avl Limit: INR 47,650.00.",
            Expect("ICICI", "5678", "card", 47650.0, false),
        )
        check(
            "AX-AXISBK",
            "Spent INR 999\nAxis Bank Card no. XX9012\n10-11-26, 12:30:11 IST\nBIG BAZAAR\nAvl Lmt INR 49001.00",
            Expect("Axis", "9012", "card", 49001.0, false),
        )
        check(
            "AD-HDFCBK",
            "Available Credit Limit on HDFC Bank Card 5678 is Rs.1,20,000",
            Expect("HDFC", "5678", "card", 120000.0, true),
        )
    }

    // ------------------------------------------------------------ dropped

    @Test
    fun needsBothBankAndLastDigits() {
        // No account digits.
        assertNull(BalanceParser.parse("AD-HDFCBK", "Your Avl Bal is Rs 12,345.67"))
        // No bank in the sender or the text.
        assertNull(BalanceParser.parse("AD-NOTICE", "A/c XX1234 Avl Bal Rs 12,345.67"))
        // A person, not a bank sender id.
        assertNull(BalanceParser.parse("+919876543210", "my HDFC a/c XX1234 avl bal Rs 500"))
        assertNull(BalanceParser.parse(null, "HDFC A/c XX1234 Avl Bal Rs 500"))
    }

    @Test
    fun ignoresOtpsAndThingsThatAreNotTheBalance() {
        val sender = "AD-HDFCBK"
        assertNull(BalanceParser.parse(sender, "123456 is your OTP for A/c XX1234. Avl Bal Rs 500"))
        assertNull(BalanceParser.parse(sender, "Maintain minimum balance of Rs 10,000 in A/c XX1234 to avoid charges"))
        assertNull(BalanceParser.parse(sender, "Monthly average balance Rs 5,000 not maintained in A/c XX1234"))
        assertNull(BalanceParser.parse(sender, "Txn of Rs 1,499.00 at SWIGGY on card XX1234 declined due to insufficient balance"))
        assertNull(BalanceParser.parse(sender, "Total outstanding balance Rs 4,000 on card XX1234 is due on 05-01-27"))
        assertNull(BalanceParser.parse(sender, "For A/c XX1234, SMS BAL 1234 to 5676712 to know your balance"))
        assertNull(BalanceParser.parse(sender, "A/c XX1234: for bal 18002586161 give a missed call"))
        assertNull(BalanceParser.parse(sender, "Rs.1,499.00 debited from A/c XX1234 on 10-11-26 to VPA swiggy@icici"))
        assertNull(BalanceParser.parse(sender, ""))
        assertNull(BalanceParser.parse(sender, null))
    }

    @Test
    fun stripBlanksOnlyTheBalanceClauseAndKeepsTheLength() {
        val body = "Rs 1,499.00 debited from A/c XX1234. Avl Bal Rs 8,501.00"
        val stripped = BalanceParser.strip(body)
        assertEquals(body.length, stripped.length)
        assertTrue(stripped.startsWith("Rs 1,499.00 debited from A/c XX1234."))
        assertFalse(stripped.contains("8,501"))
        assertNull(BalanceParser.scan("no balance here"))
    }

    // ------------------------------------------------------------ write shape and guards

    private val reading = BalanceReading("HDFC", "1234", "bank", 12345.67, balanceOnly = true)

    @Test
    fun accountIdIsDeterministic() {
        assertEquals("u1_bank_hdfc_1234", BalanceWriter.accountId("u1", reading))
        assertEquals("u1_card_indusind_567", BalanceWriter.accountId("u1", reading.copy(bank = "IndusInd", last4 = "567", kind = "card")))
    }

    @Test
    fun writtenFieldsAreTheParsedOnesOnly() {
        val fields = BalanceWriter.fields("u1", reading)
        assertEquals(setOf("ownerId", "kind", "bank", "last4", "balance", "source"), fields.keys)
        assertEquals("u1", fields["ownerId"])
        assertEquals("sms", fields["source"])
        assertEquals(12345.67, fields["balance"] as Double, 0.0)
        // The owner's label is never overwritten by a merge.
        assertFalse(fields.containsKey("name"))
    }

    @Test
    fun historyDayIsLocal() {
        val kolkata = ZoneId.of("Asia/Kolkata")
        // 2026-12-30T20:00:00Z is 31 Dec, 01:30 in India.
        assertEquals("20261231", BalanceWriter.dayId(1798660800000L, kolkata))
        assertEquals("20261230", BalanceWriter.dayId(1798660800000L, ZoneId.of("UTC")))
    }

    @Test
    fun aLateOrRepeatedReadingNeverOverwritesANewerOne() {
        var log = emptyMap<String, Long>()
        assertTrue(BalanceLog.isNewer(log, "a", 1000))
        log = BalanceLog.record(log, "a", 1000)
        assertFalse(BalanceLog.isNewer(log, "a", 1000)) // the same message again
        assertFalse(BalanceLog.isNewer(log, "a", 900)) // a late one
        assertTrue(BalanceLog.isNewer(log, "a", 1001))
        assertTrue(BalanceLog.isNewer(log, "b", 1)) // another account
        assertEquals(log, SeenLog.decode(SeenLog.encode(log)))
    }
}
