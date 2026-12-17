package io.github.cherycontrol

/**
 * Reflection bridge from the main app to the optional private BLE keep-alive service.
 * Keeps standard (non-BLE) builds compiling with zero dependency on ble-private.
 */
object BleHomeBridge {
    private val supportedActions = setOf(
        Action.LOCK,
        Action.UNLOCK,
        Action.FIND,
        Action.START,
        Action.STOP,
        Action.VENT,
        Action.CLOSE,
        Action.TAIL_OPEN
    )

    fun supports(action: Action): Boolean = action in supportedActions

    fun isSessionReady(vin: String?): Boolean {
        if (vin.isNullOrBlank()) return false
        return try {
            val cls = Class.forName("io.github.cherycontrol.BleKeyForegroundService")
            val companion = cls.getField("Companion").get(null) ?: return false
            val method = companion.javaClass.getMethod("isSessionReadyForVin", String::class.java)
            (method.invoke(companion, vin) as? Boolean) == true
        } catch (_: Throwable) {
            false
        }
    }

    fun sendControl(vin: String, action: Action, callback: (Boolean, String) -> Unit): Boolean {
        if (!supports(action)) return false
        return try {
            val cls = Class.forName("io.github.cherycontrol.BleKeyForegroundService")
            val companion = cls.getField("Companion").get(null) ?: return false
            val method = companion.javaClass.getMethod(
                "sendHomeControl",
                String::class.java,
                String::class.java,
                Function2::class.java
            )
            (method.invoke(companion, vin, action.name, callback) as? Boolean) == true
        } catch (_: Throwable) {
            false
        }
    }
}
