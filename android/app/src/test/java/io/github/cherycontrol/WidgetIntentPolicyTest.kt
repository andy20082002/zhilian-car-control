package io.github.cherycontrol
import org.junit.Assert.*
import org.junit.Test
class WidgetIntentPolicyTest {
 @Test fun staleSnapshotRefreshCanUseLatestButOldConfigurationCannot() {assertTrue(WidgetIntentPolicy.accepts("config","new","config","old","REFRESH"));assertFalse(WidgetIntentPolicy.accepts("new-config","new","old-config","old","REFRESH"))}
 @Test fun controlAndReceiptCannotReuseStaleToken() {for(op in listOf("LOCK","UNLOCK","AIR_ON","RECEIPT"))assertFalse(WidgetIntentPolicy.accepts("config","new","config","old",op))}
 @Test fun freshTokenStillWorksAndDefaultIsOneMinute() {assertTrue(WidgetIntentPolicy.accepts("config","same","config","same","LOCK"));assertEquals(60L,WidgetRefreshTiming.DEFAULT_SECONDS)}
}
