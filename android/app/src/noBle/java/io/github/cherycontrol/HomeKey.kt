package io.github.cherycontrol

import android.app.Activity
import android.widget.LinearLayout
import org.json.JSONObject

@Suppress("UNUSED_PARAMETER")
internal class HomeKey(activity: Activity) {
    fun resume() {}
    fun pause() {}
    fun select(car: JSONObject?, name: String, account: String) {}
    fun addTo(header: LinearLayout, ui: UiKit, enabled: Boolean) {}
}
