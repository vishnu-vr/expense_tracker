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
