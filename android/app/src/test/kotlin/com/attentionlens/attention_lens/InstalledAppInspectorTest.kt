package com.attentionlens.attention_lens

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class InstalledAppInspectorTest {
    @Test
    fun deduplicate_mergesDuplicateActivitiesSameUserAndPreservesWorkProfileCopy() {
        val candidates = listOf(
            RawLaunchableApp(
                packageId = "com.whatsapp",
                appLabel = "WhatsApp",
                osCategory = 4,
                isSystem = false,
                installTimeMs = 1_000_000L,
                lastTimeUsedMs = 2_000_000L,
                userSerial = 0L,
                isWorkProfile = false,
            ),
            RawLaunchableApp(
                packageId = "com.whatsapp",
                appLabel = "",
                osCategory = -1,
                isSystem = false,
                installTimeMs = 1_500_000L,
                lastTimeUsedMs = 2_500_000L,
                userSerial = 0L,
                isWorkProfile = false,
            ),
            RawLaunchableApp(
                packageId = "com.whatsapp",
                appLabel = "WhatsApp",
                osCategory = 4,
                isSystem = false,
                installTimeMs = 3_000_000L,
                lastTimeUsedMs = 1_800_000L,
                userSerial = 10L,
                isWorkProfile = true,
            ),
        )

        val result = InstalledAppDeduplicator.deduplicate(candidates)
        assertEquals(2, result.size)

        val personal = result.first { it.userSerial == 0L }
        val work = result.first { it.userSerial == 10L }
        assertEquals("com.whatsapp", personal.appKey)
        assertEquals("WhatsApp", personal.appLabel)
        assertEquals(2_500_000L, personal.lastTimeUsedMs)
        assertEquals(1_000_000L, personal.installTimeMs)
        assertFalse(personal.isWorkProfile)

        assertEquals("com.whatsapp#u10", work.appKey)
        assertTrue(work.isWorkProfile)
        assertEquals("com.whatsapp", work.packageId)
    }

    @Test
    fun deduplicate_assignsSystemRoleFlagsAccuratelyAndExcludesBrowserFromEssentialSet() {
        val roles = OsRoleHolders(
            dialerPackages = InstalledAppDeduplicator.normalizeRoleSet("com.oem.customdialer", "android"),
            smsPackages = InstalledAppDeduplicator.normalizeRoleSet("com.oem.customsms"),
            browserPackages = InstalledAppDeduplicator.normalizeRoleSet("com.android.chrome"),
            launcherPackages = InstalledAppDeduplicator.normalizeRoleSet("com.oem.launcher"),
        )

        val candidates = listOf(
            RawLaunchableApp("com.oem.customdialer", "Phone", -1, true, 100L, 200L),
            RawLaunchableApp("com.oem.customsms", "Messages", -1, true, 100L, 200L),
            RawLaunchableApp("com.android.chrome", "Chrome", -1, true, 100L, 500L),
            RawLaunchableApp("com.oem.launcher", "Home", -1, true, 100L, 200L),
        )

        val result = InstalledAppDeduplicator.deduplicate(candidates, roles)
        val dialer = result.first { it.packageId == "com.oem.customdialer" }
        val sms = result.first { it.packageId == "com.oem.customsms" }
        val chrome = result.first { it.packageId == "com.android.chrome" }
        val launcher = result.first { it.packageId == "com.oem.launcher" }

        assertTrue(dialer.isDefaultDialer)
        assertTrue(sms.isDefaultSms)
        assertTrue(chrome.isDefaultBrowser)
        assertTrue(launcher.isDefaultLauncher)

        // Dialer, SMS, Launcher are system-essential; Chrome (browser) is NOT so
        // content detection on mobile web cannot be bypassed.
        assertTrue(roles.essentialExemptPackages.contains("com.oem.customdialer"))
        assertTrue(roles.essentialExemptPackages.contains("com.oem.customsms"))
        assertTrue(roles.essentialExemptPackages.contains("com.oem.launcher"))
        assertFalse(roles.essentialExemptPackages.contains("com.android.chrome"))
        assertFalse(roles.dialerPackages.contains("android"))
    }

    @Test
    fun iconVersionPolicy_refreshesOnlyWhenInstalledVersionChanges() {
        assertTrue(IconVersionPolicy.shouldRefresh(cachedVersion = null, currentVersion = 100L))
        assertTrue(IconVersionPolicy.shouldRefresh(cachedVersion = 0L, currentVersion = 100L))
        assertFalse(IconVersionPolicy.shouldRefresh(cachedVersion = 100L, currentVersion = 100L))
        assertTrue(IconVersionPolicy.shouldRefresh(cachedVersion = 100L, currentVersion = 101L))
        // Uninstalled package (`currentVersion == null`) preserves persistent cached thumbnail.
        assertFalse(IconVersionPolicy.shouldRefresh(cachedVersion = 100L, currentVersion = null))
    }
}
