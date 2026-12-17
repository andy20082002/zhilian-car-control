package cn.wfsever.chery.blekey.transport

/** Uses raw AD bytes, preserving the two manufacturer company bytes present on iOS. */
object Advertisement {
    fun manufacturerPayload(raw: ByteArray): ByteArray? {
        var i = 0
        var found: ByteArray? = null
        while (i < raw.size) {
            val length = raw[i].toInt() and 255
            if (length == 0) break
            if (length < 1 || i + 1 + length > raw.size) return null
            val type = raw[i + 1].toInt() and 255
            if (type == 0xff) {
                if (found != null || length < 3) return null
                found = raw.copyOfRange(i + 2, i + 1 + length)
            }
            i += 1 + length
        }
        return found
    }
}
