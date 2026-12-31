package com.vapps.track_expense

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Saved balance enquiries and what may be sent (D-036). Numbers are made up. */
class BalanceEnquiryTest {
    private val icici = SavedEnquiry("u1_bank_icici_1234", "ICICI XX1234", "5555501234", "IBAL", simId = 3, approved = true)

    // ------------------------------------------------------------------ rules

    @Test
    fun numberIsDigitsOnlyFiveToFifteen() {
        assertEquals("5555501234", EnquiryRules.number("5555501234"))
        assertEquals("5555501234", EnquiryRules.number("55555-012 34"))
        assertEquals("56161", EnquiryRules.number("56161"))
        assertEquals("123456789012345", EnquiryRules.number("123456789012345"))
        assertNull(EnquiryRules.number("1234"))
        assertNull(EnquiryRules.number("1234567890123456"))
        assertNull(EnquiryRules.number("+915555501234"))
        assertNull(EnquiryRules.number("55555O1234"))
        assertNull(EnquiryRules.number("*123#"))
        assertNull(EnquiryRules.number(""))
        assertNull(EnquiryRules.number(null))
    }

    @Test
    fun textIsOneSmsOfPlainCharacters() {
        assertEquals("BAL 1234", EnquiryRules.text("  BAL 1234 "))
        assertEquals("a".repeat(160), EnquiryRules.text("a".repeat(160)))
        assertNull(EnquiryRules.text("a".repeat(161)))
        assertNull(EnquiryRules.text("   "))
        assertNull(EnquiryRules.text(null))
        assertNull(EnquiryRules.text("BAL ₹"))
        assertNull(EnquiryRules.text("BAL\n1234"))
        assertNull(EnquiryRules.text("BAL {1234}"))
    }

    @Test
    fun validMeansAlreadyClean() {
        assertTrue(EnquiryRules.valid(icici))
        assertFalse(EnquiryRules.valid(icici.copy(number = "55555 01234")))
        assertFalse(EnquiryRules.valid(icici.copy(text = "")))
    }

    // ------------------------------------------------------------------ codec

    @Test
    fun roundTripsEveryField() {
        val noSim = SavedEnquiry("u1_card_hdfc_9876", "HDFC XX9876", "56161", "BAL 9876")
        assertEquals(listOf(icici, noSim), BalanceEnquiryCodec.decode(BalanceEnquiryCodec.encode(listOf(icici, noSim))))
    }

    @Test
    fun badJsonGivesNothingAndABadItemIsSkipped() {
        assertTrue(BalanceEnquiryCodec.decode(null).isEmpty())
        assertTrue(BalanceEnquiryCodec.decode("not json").isEmpty())
        val mixed = """[{"id":"a","number":"56161","text":"BAL"},{"id":"b"}]"""
        assertEquals(listOf("a"), BalanceEnquiryCodec.decode(mixed).map { it.accountId })
        assertFalse(BalanceEnquiryCodec.decode(mixed).first().approved)
    }

    @Test
    fun savingNewIsNotApproved() {
        val (items, saved) = BalanceEnquiryCodec.save(emptyList(), "a1", " HDFC XX1 ", "56161", " BAL ", 2)!!
        assertEquals(SavedEnquiry("a1", "HDFC XX1", "56161", "BAL", 2, approved = false), saved)
        assertEquals(listOf(saved), items)
    }

    @Test
    fun savingRefusesWhatCannotBeSent() {
        assertNull(BalanceEnquiryCodec.save(emptyList(), "a1", "x", "12", "BAL", null))
        assertNull(BalanceEnquiryCodec.save(emptyList(), "a1", "x", "56161", "", null))
        assertNull(BalanceEnquiryCodec.save(emptyList(), " ", "x", "56161", "BAL", null))
    }

    @Test
    fun approvalSurvivesOnlyWhenNumberAndTextAreUnchanged() {
        val items = listOf(icici)
        // Another SIM or label: still what the owner approved.
        assertTrue(BalanceEnquiryCodec.save(items, icici.accountId, "Salary", icici.number, icici.text, 9)!!.second.approved)
        assertFalse(BalanceEnquiryCodec.save(items, icici.accountId, icici.label, "5555509999", icici.text, 3)!!.second.approved)
        assertFalse(BalanceEnquiryCodec.save(items, icici.accountId, icici.label, icici.number, "BAL", 3)!!.second.approved)
        // One entry per account.
        assertEquals(1, BalanceEnquiryCodec.save(items, icici.accountId, icici.label, icici.number, "BAL", 3)!!.first.size)
    }

    @Test
    fun approveNeedsTheSameNumberAndText() {
        val draft = icici.copy(approved = false)
        assertTrue(BalanceEnquiryCodec.approve(listOf(draft), draft.accountId, draft.number, draft.text).single().approved)
        assertFalse(BalanceEnquiryCodec.approve(listOf(draft), draft.accountId, "5555509999", draft.text).single().approved)
        assertFalse(BalanceEnquiryCodec.approve(listOf(draft), "other", draft.number, draft.text).single().approved)
    }

    @Test
    fun keepsABlankLabelFromBeforeAndCapsTheList() {
        val kept = BalanceEnquiryCodec.save(listOf(icici), icici.accountId, "", icici.number, icici.text, null)!!.second
        assertEquals("ICICI XX1234", kept.label)
        var items = emptyList<SavedEnquiry>()
        repeat(BalanceEnquiryCodec.MAX_ITEMS + 5) { items = BalanceEnquiryCodec.save(items, "a$it", "L", "56161", "BAL", null)!!.first }
        assertEquals(BalanceEnquiryCodec.MAX_ITEMS, items.size)
        assertNotNull(BalanceEnquiryCodec.find(items, "a${BalanceEnquiryCodec.MAX_ITEMS + 4}"))
        assertNull(BalanceEnquiryCodec.find(items, "a0"))
        assertTrue(BalanceEnquiryCodec.remove(listOf(icici), icici.accountId).isEmpty())
    }
}

/** A member's request to update balances (D-036): what it may send and what the notification says. */
class BalanceRequestTest {
    private val icici = SavedEnquiry("u1_bank_icici_1234", "ICICI XX1234", "5555501234", "IBAL", approved = true)
    private val hdfc = SavedEnquiry("u1_card_hdfc_9876", "HDFC XX9876", "56161", "BAL 9876", simId = 2, approved = true)

    @Test
    fun parsesOnlyABalanceRequestWithARecipient() {
        val r = BalanceRequests.parse(mapOf("type" to "balance_request", "recipientId" to "u1", "fromName" to "  Priya \n K ", "notificationId" to "n1"))
        assertEquals(BalanceRequest("Priya K", "u1", "n1"), r)
        assertNull(BalanceRequests.parse(mapOf("type" to "transaction_added", "recipientId" to "u1")))
        assertNull(BalanceRequests.parse(mapOf("type" to "balance_request")))
        assertEquals("Someone in your household", BalanceRequests.parse(mapOf("type" to "balance_request", "recipientId" to "u1"))!!.fromName)
        assertEquals(40, BalanceRequests.parse(mapOf("type" to "balance_request", "recipientId" to "u1", "fromName" to "x".repeat(90)))!!.fromName.length)
    }

    @Test
    fun onlyForTheMemberSignedInAndOnlyForADay() {
        val r = BalanceRequest("Priya", "u1", "n1")
        assertTrue(BalanceRequests.isFor(r, "u1"))
        assertFalse(BalanceRequests.isFor(r, "u2"))
        assertFalse(BalanceRequests.isFor(r, null))
        assertFalse(BalanceRequests.isFor(r, ""))
        val now = 1_800_000_000_000L
        assertTrue(BalanceRequests.fresh(now - 60_000, now))
        assertTrue(BalanceRequests.fresh(0, now))
        assertFalse(BalanceRequests.fresh(now - BalanceRequests.TTL_MS, now))
    }

    @Test
    fun sendsOnlyApprovedValidEnquiriesOfTheSignedInMember() {
        val saved = listOf(
            icici,
            hdfc,
            icici.copy(accountId = "u1_bank_axis_1111", label = "Axis XX1111", approved = false), // typed, never sent
            icici.copy(accountId = "u2_bank_sbi_4321", label = "SBI XX4321"), // someone else signed in here before
            icici.copy(accountId = "u1_bank_kotak_2222", number = "12"), // not a number that can be sent
            icici.copy(accountId = "u10_bank_icici_1234"), // a uid that only starts the same
        )
        assertEquals(listOf(icici, hdfc), BalanceRequests.sendable(saved, "u1"))
        assertTrue(BalanceRequests.sendable(saved, null).isEmpty())
        assertTrue(BalanceRequests.sendable(saved, "").isEmpty())
        assertTrue(BalanceRequests.sendable(saved, "u3").isEmpty())
    }

    @Test
    fun requestWordingNamesAccountsNeverNumbersOrTexts() {
        assertEquals("Priya asks you to update balances", BalanceRequests.title("Priya"))
        val two = BalanceRequests.body(listOf(icici, hdfc))
        assertEquals("Sends 2 SMS: ICICI XX1234, HDFC XX9876. Your operator may charge for them.", two)
        assertEquals("Sends 1 SMS: ICICI XX1234. Your operator may charge for it.", BalanceRequests.body(listOf(icici)))
        assertEquals("Sends 1 SMS: an account. Your operator may charge for it.", BalanceRequests.body(listOf(icici.copy(label = ""))))
        for (secret in listOf(icici.number, icici.text, hdfc.number, hdfc.text)) assertFalse(two.contains(secret))
    }

    @Test
    fun resultWordingSaysWhatWentAndWhatDidNot() {
        val both = listOf(icici, hdfc)
        assertEquals("Balance enquiries sent", BalanceRequests.resultTitle(listOf(SendResult.SENT, SendResult.SENT)))
        assertEquals("Balance enquiry sent", BalanceRequests.resultTitle(listOf(SendResult.SENT)))
        assertEquals("Sent 1 of 2 balance enquiries", BalanceRequests.resultTitle(listOf(SendResult.SENT, SendResult.NO_SIM)))
        assertEquals("Balance enquiries not sent", BalanceRequests.resultTitle(listOf(SendResult.FAILED)))
        assertEquals("Balance enquiries not sent", BalanceRequests.resultTitle(emptyList()))
        assertEquals(
            "Sent: ICICI XX1234, HDFC XX9876. The replies update your balances.",
            BalanceRequests.resultText(both, listOf(SendResult.SENT, SendResult.SENT)),
        )
        assertEquals(
            "Sent: ICICI XX1234. The replies update your balances. Not sent: HDFC XX9876 (SIM not in the phone).",
            BalanceRequests.resultText(both, listOf(SendResult.SENT, SendResult.NO_SIM)),
        )
        assertEquals(
            "Not sent: ICICI XX1234 (not confirmed), HDFC XX9876 (no permission to send).",
            BalanceRequests.resultText(both, listOf(SendResult.UNCONFIRMED, SendResult.NO_PERMISSION)),
        )
        assertEquals(BalanceRequests.SETUP, BalanceRequests.resultText(emptyList(), emptyList()))
    }
}
