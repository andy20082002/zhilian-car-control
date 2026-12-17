package cn.wfsever.chery.blekey.transport

object TransmissionLimits {
    /** 3 ATT bytes + 6 protocol bytes; the protocol can represent at most 15 pieces. */
    fun minimumMtu(authorizationBytes: Int): Int {
        require(authorizationBytes in 1..508)
        return maxOf(23,9 + (authorizationBytes + 14)/15)
    }
}
