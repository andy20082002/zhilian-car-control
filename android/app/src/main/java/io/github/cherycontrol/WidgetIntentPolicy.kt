package io.github.cherycontrol
/** Only a read-only refresh may follow a newer snapshot token; configuration revision stays bound. */
object WidgetIntentPolicy {
 fun accepts(storedRevision:String,storedToken:String,revision:String,token:String,operation:String)=
  storedRevision==revision && (storedToken==token || operation=="REFRESH")
}
