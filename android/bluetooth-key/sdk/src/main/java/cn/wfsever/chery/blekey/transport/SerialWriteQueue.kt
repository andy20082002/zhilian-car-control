package cn.wfsever.chery.blekey.transport

/** One acknowledged GATT operation at a time; a timeout poisons the entire link. */
internal class SerialWriteQueue(private val maximum: Int = 128) {
    data class Ticket(val id: Long, val kind: String, val value: ByteArray)
    private val waiting = java.util.ArrayDeque<Ticket>()
    private var sequence = 0L
    var active: Ticket? = null; private set
    var blocked = false; private set
    val isIdle: Boolean get() = active == null && waiting.isEmpty()
    fun enqueue(kind: String, value: ByteArray) {
        check(!blocked) { "Gatt link requires reconnect" }
        require(value.isNotEmpty() && waiting.size < maximum) { "Gatt queue limit" }
        waiting.add(Ticket(++sequence, kind, value.copyOf()))
    }
    fun begin(): Ticket? {
        if (blocked || active != null || waiting.isEmpty()) return null
        return waiting.removeFirst().also { active = it }
    }
    fun complete(id: Long, success: Boolean): Boolean {
        if (active?.id != id) return false
        active = null
        if (!success) { blocked = true; waiting.clear() }
        return true
    }
    fun expire(id: Long): Boolean = complete(id, false)
    fun reset() { waiting.clear(); active = null; blocked = false }
}
