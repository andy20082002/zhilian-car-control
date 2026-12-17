package cn.wfsever.chery.blekey

import org.junit.Assert.*
import org.junit.Test

class AccountIdentityContextTest {
    private val vin = "L0000000000000001"
    @Test fun bindsPhoneVehicleAndLocalRecipientBeforeGeneratingPayload() {
        val context = AccountIdentityContext(vin,"13000000000","123456","local-test-device",1)
        val bytes = context.payload(vin,"13000000000","local-test-device")
        assertEquals(0x80,bytes[0].toInt() and 255)
        for (args in listOf(listOf("L0000000000000002","13000000000","local-test-device"),
                listOf(vin,"13000000001","local-test-device"),listOf(vin,"13000000000","other-device"))) {
            try { context.payload(args[0],args[1],args[2]); fail() } catch (_: IllegalArgumentException) { }
        }
    }
    @Test fun invalidRoleNeverDefaultsToOwner() {
        try { AccountIdentityContext(vin,"13000000000","123456","local-test-device",9); fail() } catch (_: IllegalArgumentException) { }
    }
}
