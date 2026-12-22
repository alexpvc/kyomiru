package com.animeapp.anime_app

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The same cases as in test/updates_test.dart, plus once per version. */
class UpdateVersionsTest {
    @Test
    fun comparesNumbersNotText() {
        assertTrue(UpdateVersions.isNewer("v0.2.0", "0.1.0"))
        assertTrue(UpdateVersions.isNewer("0.1.10", "0.1.9"))
        assertTrue(UpdateVersions.isNewer("1.0", "0.9.9"))
        assertFalse(UpdateVersions.isNewer("0.1.0", "0.1.0"))
        assertFalse(UpdateVersions.isNewer("0.1", "0.1.0"))
        assertFalse(UpdateVersions.isNewer("0.0.9", "0.1.0"))
    }

    @Test
    fun testBuildsAndOddTagsNeverCount() {
        for (tag in listOf("v0.2.0-test.4", "latest", "", "v", "1..2", "99999999999.0")) {
            assertNull(tag, UpdateVersions.parse(tag))
            assertFalse(tag, UpdateVersions.shouldTell(tag, "0.1.0", null))
        }
        assertFalse(UpdateVersions.isNewer("0.2.0", "unknown"))
    }

    @Test
    fun titleHasNoV() {
        assertEquals("0.1.3", UpdateVersions.plain("v0.1.3"))
        assertEquals("0.1.3", UpdateVersions.plain("0.1.3"))
    }

    @Test
    fun tellsOncePerVersion() {
        // Nothing told yet.
        assertTrue(UpdateVersions.shouldTell("v0.1.3", "0.1.2", null))
        // The same version the next day, however it's written.
        assertFalse(UpdateVersions.shouldTell("v0.1.3", "0.1.2", "v0.1.3"))
        assertFalse(UpdateVersions.shouldTell("v0.1.3", "0.1.2", "0.1.3"))
        // The next version tells again, also when the last one was skipped.
        assertTrue(UpdateVersions.shouldTell("v0.1.4", "0.1.2", "v0.1.3"))
        // A release that was taken back doesn't bring the older one again.
        assertFalse(UpdateVersions.shouldTell("v0.1.3", "0.1.2", "v0.1.4"))
    }

    @Test
    fun nothingToTellOnceInstalled() {
        assertFalse(UpdateVersions.shouldTell("v0.1.3", "0.1.3", null))
        assertFalse(UpdateVersions.shouldTell("v0.1.3", "0.1.4", "v0.1.2"))
    }
}
