package cn.wfsever.chery.blekey

import cn.wfsever.chery.blekey.transport.Advertisement
import cn.wfsever.chery.blekey.transport.SerialWriteQueue
import cn.wfsever.chery.blekey.transport.StatusNotificationBuffer
import cn.wfsever.chery.blekey.transport.TransmissionLimits
import cn.wfsever.chery.blekey.protocol.RequestFragmenter
import cn.wfsever.chery.blekey.transport.ScanSelectionWindow
import org.junit.Assert.*
import org.junit.Test

class TransportPrimitivesTest {
    @Test fun manufacturerIncludesCompanyPrefixAndIgnoresOtherAdTypes() {
        val raw = byteArrayOf(2,1,6,5,0xff.toByte(),0x12,0x34,0x56,0x78,0)
        assertArrayEquals(byteArrayOf(0x12,0x34,0x56,0x78), Advertisement.manufacturerPayload(raw))
    }
    @Test fun manufacturerAfterNameAndFlagsIsUnchanged() {
        val raw = byteArrayOf(4,9,67,72,82,2,1,6,5,0xff.toByte(),0x34,0x12,1,2)
        assertArrayEquals(byteArrayOf(0x34,0x12,1,2), Advertisement.manufacturerPayload(raw))
    }
    @Test fun rejectsTruncationDuplicateAndMissingManufacturer() {
        assertNull(Advertisement.manufacturerPayload(byteArrayOf(5,0xff.toByte(),1,2)))
        assertNull(Advertisement.manufacturerPayload(byteArrayOf(3,0xff.toByte(),1,2,3,0xff.toByte(),3,4)))
        assertNull(Advertisement.manufacturerPayload(byteArrayOf(2,1,6,0)))
    }
    @Test fun writesSerializeCopyInputAndIgnoreLateTickets() {
        val queue = SerialWriteQueue()
        val input = byteArrayOf(1)
        queue.enqueue("one",input); input[0] = 9
        queue.enqueue("two",byteArrayOf(2))
        val first = queue.begin()!!
        assertEquals(1,first.value[0].toInt()); assertNull(queue.begin())
        assertFalse(queue.complete(first.id + 1,true)); assertFalse(queue.isIdle)
        assertTrue(queue.complete(first.id,true)); assertEquals("two",queue.begin()!!.kind)
    }
    @Test fun timeoutPoisonsLinkAndStaleTicketCannotTouchResetQueue() {
        val q = SerialWriteQueue()
        q.enqueue("one",byteArrayOf(1)); val old = q.begin()!!
        assertTrue(q.expire(old.id)); assertTrue(q.blocked)
        try { q.enqueue("no",byteArrayOf(1)); fail() } catch (_: IllegalStateException) { }
        q.reset(); q.enqueue("new",byteArrayOf(2)); val current = q.begin()!!
        assertFalse(q.expire(old.id)); assertEquals(current.id,q.active!!.id)
    }
    @Test fun diagnosticExportContainsOnlyBoundedEvents() {
        val log = DiagnosticLog(2)
        log.record(DiagnosticLog.Event.SCAN_STARTED)
        log.record(DiagnosticLog.Event.PAIRING_CODE_READY)
        log.record(DiagnosticLog.Event.VERIFIED_STATUS,1)
        val exported = log.export()
        assertFalse(exported.contains("SCAN_STARTED")); assertTrue(exported.contains("VERIFIED_STATUS"))
    }
    @Test fun encryptedStatusSpansNotificationsAndKeepsTrailingFrame() {
        val body = ByteArray(144) { (it + 1).toByte() }
        val first = byteArrayOf(0x10,0xa1.toByte(),0,144.toByte(),0,1) + body
        val second = byteArrayOf(0x10,0xa1.toByte(),0,32,0,2) + ByteArray(32)
        val buffer = StatusNotificationBuffer()
        assertTrue(buffer.append(first.copyOfRange(0,50)).isEmpty())
        assertTrue(buffer.append(first.copyOfRange(50,100)).isEmpty())
        val completed = buffer.append(first.copyOfRange(100,first.size) + second)
        assertEquals(2,completed.size); assertArrayEquals(first,completed[0]); assertArrayEquals(second,completed[1])
        assertFalse(buffer.hasPending)
    }
    @Test fun statusBufferRejectsOtherMessageTypesAndOversize() {
        val buffer = StatusNotificationBuffer()
        try { buffer.append(byteArrayOf(0x90.toByte(),0xa1.toByte(),0,32,0,1)); fail() } catch (_: IllegalArgumentException) { }
        buffer.reset()
        try { buffer.append(ByteArray(4097)); fail() } catch (_: IllegalArgumentException) { }
    }
    @Test fun commonMaterialFitsNegotiatedMinimumAndRejectsMtu23() {
        assertEquals(24,TransmissionLimits.minimumMtu(218))
        try { RequestFragmenter.fragment(ByteArray(218),2,1,23); fail() } catch (_: IllegalArgumentException) { }
        for (length in listOf(147,217,218,508)) {
            val mtu = TransmissionLimits.minimumMtu(length)
            val packets = RequestFragmenter.fragment(ByteArray(length),2,1,mtu)
            assertTrue(packets.size <= 15); assertTrue(packets.all { it.size <= mtu - 3 })
        }
    }
    @Test fun expiredScanDeadlineCannotCancelPostPairingContinuationOrNewRound() {
        val window = ScanSelectionWindow()
        window.begin(1); assertTrue(window.maySelect(1))
        // t11 pair81 disconnect schedules t14 retry; old t12 scan timeout has already retired.
        window.connectionStarted(1); assertFalse(window.maySelect(1))
        window.begin(2); window.connectionStarted(1)
        assertTrue(window.maySelect(2)); assertFalse(window.maySelect(1))
        window.cancel(); assertFalse(window.maySelect(2))
    }
}
