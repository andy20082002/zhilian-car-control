package io.github.cherycontrol

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Rect
import android.view.View
import android.widget.TextView
import androidx.test.platform.app.InstrumentationRegistry
import org.junit.Assert.*
import org.junit.Test

class ReportsCardTest {
    @Test fun opensPublicReportsFromFirstScreenWithoutVehicle() {
        val i = InstrumentationRegistry.getInstrumentation()
        val page = i.startActivitySync(Intent(i.targetContext, BluetoothKeyActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        val monitor = i.addMonitor(VehicleReportsActivity::class.java.name, null, false)
        try {
            i.waitForIdleSync()
            i.runOnMainSync {
                val hits = arrayListOf<View>()
                page.window.decorView.findViewsWithText(hits, "蓝牙钥匙实测库", View.FIND_VIEWS_WITH_CONTENT_DESCRIPTION)
                val button = hits.single()
                val visible = Rect()
                assertTrue(button.getGlobalVisibleRect(visible))
                assertEquals(button.height, visible.height())
                assertTrue(button.width < page.window.decorView.width * 0.45)
                val controls = arrayListOf<View>()
                page.window.decorView.findViewsWithText(controls, "关车窗", View.FIND_VIEWS_WITH_TEXT)
                val last = controls.filterIsInstance<TextView>().single()
                if (page.resources.configuration.screenHeightDp >= 560) {
                    assertTrue(last.getGlobalVisibleRect(visible))
                    assertEquals(last.height, visible.height())
                    assertTrue(last.height >= 48 * page.resources.displayMetrics.density - 1)
                }
                if (InstrumentationRegistry.getArguments().getString("capture") == "true") {
                    val root = page.window.decorView
                    val bitmap = Bitmap.createBitmap(root.width, root.height, Bitmap.Config.ARGB_8888)
                    root.draw(Canvas(bitmap))
                    page.openFileOutput("reports-preview.png", 0).use {
                        bitmap.compress(Bitmap.CompressFormat.PNG, 100, it)
                    }
                    bitmap.recycle()
                }
                assertTrue(button.performClick())
            }
            val reports = i.waitForMonitorWithTimeout(monitor, 8000)
            assertNotNull(reports)
            i.runOnMainSync { reports.finish() }
        } finally {
            i.removeMonitor(monitor)
            i.runOnMainSync { page.finish() }
        }
    }
}
