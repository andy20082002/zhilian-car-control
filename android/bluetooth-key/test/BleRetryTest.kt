package io.github.cherycontrol

import org.junit.Assert.*
import org.junit.Test

class BleRetryTest {
    @Test fun existingKeyCanBeCheckedWithoutAHistoryMarker() {
        assertTrue(BleRetry.canPrepare("account","vin",true,false,false,true))
        assertFalse(BleRetry.canPrepare("","vin",true,false,false,true))
        assertFalse(BleRetry.canPrepare("account"," ",true,false,false,true))
    }

    @Test fun pausedDisabledRunningOrMissingPermissionsPreventAutoStart() {
        assertFalse(BleRetry.canPrepare("account","vin",true,true,false,true))
        assertFalse(BleRetry.canPrepare("account","vin",false,false,false,true))
        assertFalse(BleRetry.canPrepare("account","vin",true,false,true,true))
        assertFalse(BleRetry.canPrepare("account","vin",true,false,false,false))
    }

    @Test fun transientLossRecoversQuicklyThenBacksOff() {
        assertEquals(1500L, BleRetry.delay(0, 60_000L))
        assertEquals(30000L, BleRetry.delay(100, 60_000L))
        assertTrue((0..8).map { BleRetry.delay(it,12_000L) }.zipWithNext().all { (a,b) -> a <= b })
    }

    @Test fun repeatedImmediateFailuresDoNotFloodTheScanner() {
        for (elapsed in listOf(0L, 50L, 1000L, 6000L)) {
            assertTrue(elapsed+BleRetry.delay(0,elapsed)>=7000L)
        }
    }

    @Test fun queuedReconnectCannotReplaceNewVehicleOrUndoStop() {
        assertTrue(BleRetry.current(7,7,true,false))
        assertFalse(BleRetry.current(7,8,true,false))
        assertFalse(BleRetry.current(7,7,false,false))
        assertFalse(BleRetry.current(7,7,true,true))
    }
}
