package cn.wfsever.chery.blekey.transport

/** Plain frame headers, still encrypted bodies. Response90/64 fragments must never enter this stream. */
internal class StatusNotificationBuffer {
    private var buffer = ByteArray(0)
    val hasPending: Boolean get() = buffer.isNotEmpty()
    fun reset() { buffer = ByteArray(0) }
    fun append(bytes: ByteArray): List<ByteArray> {
        require(buffer.size + bytes.size <= 4096) { "Status stream too large" }
        buffer += bytes
        val result = mutableListOf<ByteArray>()
        while (buffer.size >= 6) {
            require(buffer[0] == 0x10.toByte() && buffer[1] == 0xa1.toByte()) { "Unexpected status frame" }
            val length = ((buffer[2].toInt() and 255) shl 8) or (buffer[3].toInt() and 255)
            require(length in 32..512 && length % 16 == 0) { "Invalid status envelope length" }
            if (buffer.size < length + 6) break
            result.add(buffer.copyOfRange(0,length+6))
            buffer = buffer.copyOfRange(length+6,buffer.size)
        }
        return result
    }
}
