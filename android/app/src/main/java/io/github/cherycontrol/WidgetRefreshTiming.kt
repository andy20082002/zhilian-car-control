package io.github.cherycontrol
object WidgetRefreshTiming {
 const val DEFAULT_SECONDS=60L
 fun valid(seconds:Long)=seconds in 10L..86400L
 fun periodicMillis(seconds:Long)=seconds.coerceIn(900L,86400L)*1000
 fun nextDelayMillis(seconds:Long,failed:Boolean):Long {
  val delay=seconds.coerceIn(10L,86400L)*1000
  return if(failed)maxOf(delay,60000L) else delay
 }
}
