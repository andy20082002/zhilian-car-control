package io.github.cherycontrol

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.view.WindowInsets
import android.webkit.*
import android.widget.LinearLayout

/** Public reports only. No vehicle details, login data or native JavaScript bridge. */
class VehicleReportsActivity : Activity() {
    companion object {
        private const val PAGE="https://car.wfsever.cn/ble-reports/"
        fun open(activity: Activity) {
            activity.startActivity(Intent(activity,VehicleReportsActivity::class.java))
        }
    }

    private var web: WebView?=null

    @SuppressLint("SetJavaScriptEnabled")
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val ui=UiKit(this)
        val root=ui.column().apply {setBackgroundColor(ui.bg)}
        val header=ui.row().apply {setPadding(ui.dp(10),ui.dp(5),ui.dp(10),ui.dp(5))}
        header.addView(ui.iconButton(R.drawable.ic_back,"返回") {back()})
        ui.weighted(header,ui.text("车友实测",17f,ui.white,true).apply {gravity=Gravity.CENTER})
        val share=ui.text("分享",14f,ui.mint,true).apply {gravity=Gravity.CENTER}
        ui.interactive(share) {
            val send=Intent(Intent.ACTION_SEND).apply {
                type="text/plain"
                putExtra(Intent.EXTRA_TEXT,"智联车控 · 蓝牙钥匙实测库\n"+PAGE)
            }
            startActivity(Intent.createChooser(send,"分享实测库"))
        }
        header.addView(share,LinearLayout.LayoutParams(ui.dp(48),ui.dp(48)))
        root.addView(header)
        val error=ui.column().apply {
            gravity=Gravity.CENTER
            setPadding(ui.dp(24),0,ui.dp(24),0)
            visibility=View.GONE
        }
        ui.label(error,"实测库暂时无法打开",18f,ui.white,true)
        ui.space(error,16)
        error.addView(ui.action("重新加载") {
            error.visibility=View.GONE
            web?.visibility=View.VISIBLE
            web?.loadUrl(PAGE)
        })
        root.addView(error,LinearLayout.LayoutParams(-1,0,1f))
        setContentView(root)
        ui.fitSystemBars(this,root)
        if(Build.VERSION.SDK_INT>=30) root.setOnApplyWindowInsetsListener { v, insets ->
            val bars=insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.ime() or WindowInsets.Type.displayCutout())
            v.setPadding(bars.left,bars.top,bars.right,bars.bottom)
            insets
        }
        val browser=WebView(this)
        web=browser
        root.addView(browser,LinearLayout.LayoutParams(-1,0,1f))
        browser.settings.apply {
            allowFileAccess=false
            allowContentAccess=false
            mixedContentMode=WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setGeolocationEnabled(false)
            javaScriptEnabled=true
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(browser,false)
        browser.webViewClient=object: WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView,request: WebResourceRequest)=
                request.url.toString()!=PAGE
            override fun onReceivedError(view: WebView,request: WebResourceRequest,err: WebResourceError) {
                if(request.isForMainFrame) showError(view)
            }
            override fun onReceivedHttpError(view: WebView,request: WebResourceRequest,response: WebResourceResponse) {
                if(request.isForMainFrame) showError(view)
            }
            private fun showError(view: WebView) {
                view.visibility=View.GONE
                error.visibility=View.VISIBLE
            }
        }
        browser.loadUrl(PAGE)
    }

    private fun back() {
        val page=web
        if(page==null || page.visibility!=View.VISIBLE) {finish();return}
        page.evaluateJavascript("(()=>{const d=document.querySelector('dialog[open]');if(!d)return false;d.close();return true})()"){
            if(it!="true" && !isDestroyed) finish()
        }
    }

    @Deprecated("Activity back callback")
    override fun onBackPressed()=back()

    override fun onDestroy() {
        web?.let { (it.parent as? LinearLayout)?.removeView(it);it.destroy() }
        web=null
        super.onDestroy()
    }
}
