package io.github.cherycontrol

import android.app.Activity
import android.content.Intent
import android.content.res.ColorStateList
import android.widget.FrameLayout
import android.widget.ImageView
import android.widget.LinearLayout
import org.json.JSONObject

/** The header observes the service, never the key page or its pairing data. */
internal class HomeKey(private val activity: Activity) : BleKeyForegroundService.StateObserver {
    private val service = BleKeyForegroundService
    private var car: JSONObject? = null
    private var account = ""
    private var name = ""
    private var foreground = false
    private var button: FrameLayout? = null
    private var ui: UiKit? = null
    private var attempted = false
    private var selection = 0L

    fun resume() {
        foreground = true
        attempted = false
        service.registerObserver(this)
        onBleSessionChanged()
        service.onAppVisible(activity, car?.optString("vin").orEmpty())
        restoreIfNeeded()
    }

    fun pause() {
        selection++
        foreground = false
        service.unregisterObserver(this)
    }

    fun select(car: JSONObject?, name: String, account: String) {
        val vin = car?.optString("vin").orEmpty()
        if (this.account != account || this.car?.optString("vin") != vin) {
            selection++
            attempted = false
        }
        this.car = car
        this.account = account
        this.name = name
        if (service.isRunning && (vin != service.liveVin || account != service.liveAccount)) {
            service.stopKeepAlive(activity)
        }
        restoreIfNeeded()
    }

    private fun restoreIfNeeded() {
        val vehicle = car ?: return
        if (!foreground || attempted) return
        val vin = vehicle.optString("vin")
        if (!service.canRestore(activity, account, vin)) return
        attempted = true
        val expected = account
        val ticket = selection
        BluetoothKeyActivity.restoreWhenVisible(activity.applicationContext, vehicle, name, expected) {
            foreground && ticket == selection && account == expected && car?.optString("vin") == vin &&
                !activity.isFinishing && !activity.isDestroyed
        }
    }

    fun addTo(header: LinearLayout, ui: UiKit, enabled: Boolean) {
        val vin = car?.optString("vin") ?: return
        this.ui = ui
        val key = ui.iconButton(R.drawable.ic_key_nearby,"蓝牙钥匙",enabled) {
            if (car?.optString("vin")==vin && VehicleProviders.active(activity)=="chery") {
                activity.startActivity(Intent(activity,BluetoothKeyActivity::class.java)
                    .putExtra("vin",vin).putExtra("name",name))
            }
        }
        button = key
        header.addView(key)
        ui.gap(header,6)
        onBleSessionChanged()
    }

    override fun onBleSessionChanged() {
        val colors = ui ?: return
        val current = service.isRunning && service.liveVin == car?.optString("vin") && service.liveAccount == account
        val (status,tint) = when {
            !current -> "未连接" to colors.secondary
            service.liveStepVerified -> "已连接" to colors.ready
            service.liveStepSession -> "验证中" to if (colors.light) 0xFF0E7490.toInt() else 0xFF22D3EE.toInt()
            service.liveReconnectWaiting && !service.radioEnabled(activity) -> "蓝牙已关" to colors.red
            service.liveReconnectWaiting -> "等待近车" to colors.orange
            service.livePairingCode != null -> "配对中" to if (colors.light) 0xFF7C3AED.toInt() else 0xFFC4B5FD.toInt()
            else -> "连接中" to if (colors.light) 0xFF2563EB.toInt() else 0xFF60A5FA.toInt()
        }
        button?.apply {
            (getChildAt(0) as ImageView).imageTintList = ColorStateList.valueOf(tint)
            contentDescription = "蓝牙钥匙，$status，打开钥匙管理"
            tooltipText = status
        }
    }
}
