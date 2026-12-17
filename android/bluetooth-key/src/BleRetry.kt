package io.github.cherycontrol

internal object BleRetry {
    // This permits preparation only. The SDK must still validate the local key and vehicle.
    fun canPrepare(account: String, vin: String, enabled: Boolean, paused: Boolean,
                   running: Boolean, permitted: Boolean) =
        account.isNotBlank() && vin.isNotBlank() && enabled && !paused && !running && permitted

    // Reacquire a recent drop quickly, then reduce scanning while away from the car.
    private val delays = longArrayOf(1_500, 3_000, 6_000, 12_000, 20_000, 30_000)
    fun delay(attempt: Int, elapsed: Long): Long =
        maxOf(delays[attempt.coerceIn(0,delays.lastIndex)], 7_000L-elapsed.coerceAtLeast(0))

    fun current(expected: Long, generation: Long, enabled: Boolean, stopped: Boolean) =
        expected == generation && enabled && !stopped
}
