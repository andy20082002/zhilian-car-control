package io.github.cherycontrol
import org.junit.Test
import org.junit.Assert.*
class WidgetRefreshTimingTest {
 @Test fun acceptsTenSecondsButRejectsTooFastAndUnboundedValues() {assertTrue(WidgetRefreshTiming.valid(10));assertFalse(WidgetRefreshTiming.valid(9));assertFalse(WidgetRefreshTiming.valid(Long.MAX_VALUE))}
 @Test fun tenSecondPollingDoesNotPretendToBeTenSecondSystemJob() {assertEquals(10000L,WidgetRefreshTiming.nextDelayMillis(10,false));assertEquals(900000L,WidgetRefreshTiming.periodicMillis(10))}
 @Test fun failuresBackOffAndMalformedStoredValuesCannotOverflow() {assertEquals(60000L,WidgetRefreshTiming.nextDelayMillis(10,true));assertEquals(86400000L,WidgetRefreshTiming.nextDelayMillis(Long.MAX_VALUE,false));assertEquals(86400000L,WidgetRefreshTiming.periodicMillis(Long.MAX_VALUE))}
}
