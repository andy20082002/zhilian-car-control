package io.github.cheryvehiclesdk

import android.app.Activity
import android.app.Dialog
import android.graphics.Color
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.view.ViewGroup
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature

enum class SliderPresentation { LIGHTWEIGHT, OFFICIAL }

/** Manual slider page. Completion does not send an SMS. Call on the UI thread. */
object SliderCaptchaDialog {
    private var prepared:WebView?=null
    private var preparedAt=0L
    /** Warm native WebView creation only. Never loads a document, runs JS or creates a proof. */
    fun prepare(activity:Activity) {
        if(Looper.myLooper()!=Looper.getMainLooper())return
        if(prepared!=null && android.os.SystemClock.elapsedRealtime()-preparedAt>240000)clearPrepared()
        if(prepared==null) {prepared=WebView(android.content.MutableContextWrapper(activity.applicationContext));preparedAt=android.os.SystemClock.elapsedRealtime()}
    }
    fun clearPrepared() {if(Looper.myLooper()==Looper.getMainLooper()) {prepared?.destroy();prepared=null}}
    private fun take(activity:Activity):WebView {val value=prepared;prepared=null;if(value!=null && android.os.SystemClock.elapsedRealtime()-preparedAt<240000) {(value.context as android.content.MutableContextWrapper).baseContext=activity;return value};value?.destroy();return WebView(activity)}
    fun show(activity: Activity, session: SliderSession, completion: (Result<SliderSession>) -> Unit): Dialog = show(activity, session, SliderPresentation.LIGHTWEIGHT, completion)
    fun show(activity: Activity, session: SliderSession, presentation: SliderPresentation, completion: (Result<SliderSession>) -> Unit): Dialog {
        check(Looper.myLooper() == Looper.getMainLooper()) { "Present slider on UI thread" }
        check(session.status == "pending") { "Create a new slider session" }
        check(WebViewFeature.isFeatureSupported(WebViewFeature.WEB_MESSAGE_LISTENER)) { "Update Android System WebView to support origin-scoped messages" }
        val lightweight = presentation == SliderPresentation.LIGHTWEIGHT
        val source = if(lightweight) "https://appassets.androidplatform.net/assets/chery_slider.html" else session.descriptor().getString("url")
        val html = if(lightweight) session.prepareLightweight(source).getString("html") else null
        val bridgeOrigin = if(lightweight) "https://appassets.androidplatform.net" else "https://hybrid-sapp.chery.cn"
        val dialog = Dialog(activity)
        val web = take(activity)
        val handler = Handler(Looper.getMainLooper())
        val loading=android.widget.TextView(activity).apply {text="正在加载验证组件…";setTextColor(Color.rgb(70,80,90));setPadding(24,12,24,12)}
        val progress=android.widget.ProgressBar(activity,null,android.R.attr.progressBarStyleHorizontal).apply {max=100}
        web.webChromeClient=object:android.webkit.WebChromeClient() {override fun onProgressChanged(view:WebView,value:Int) {progress.progress=value;progress.visibility=if(value>=100)android.view.View.GONE else android.view.View.VISIBLE;loading.text=if(value>=100)"请手动完成下方滑块验证，通过后将请求短信。" else "正在加载验证组件… $value%"}}
        var done = false
        lateinit var timeout: Runnable
        fun finish(result: Result<SliderSession>) {
            if (done) return
            done = true
            handler.removeCallbacks(timeout)
            if (result.isFailure) session.cancel()
            WebViewCompat.removeWebMessageListener(web, "spBridge")
            web.stopLoading()
            dialog.dismiss()
            web.webChromeClient=null
            web.destroy()
            completion(result)
        }
        timeout = Runnable { finish(Result.failure(IllegalStateException("Slider expired"))) }
        fun trusted(url: Uri): Boolean = if(lightweight) url.toString()==source else url.scheme == "https" && url.host?.lowercase(java.util.Locale.ROOT) == "hybrid-sapp.chery.cn" && url.port in listOf(-1, 443) && url.userInfo == null && url.path == "/pages/switch/indexTX"
        web.settings.apply {
            cacheMode=WebSettings.LOAD_DEFAULT
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            javaScriptCanOpenWindowsAutomatically = false
            setSupportMultipleWindows(false)
        }
        web.setBackgroundColor(Color.WHITE)
        web.webViewClient = object : WebViewClient() {
            override fun onReceivedSslError(view:WebView,handler:android.webkit.SslErrorHandler,error:android.net.http.SslError) {handler.cancel();finish(Result.failure(IllegalStateException("Slider TLS validation failed")))}
            override fun onReceivedHttpError(view:WebView,request:WebResourceRequest,response:android.webkit.WebResourceResponse) {if(request.isForMainFrame)finish(Result.failure(IllegalStateException("Slider HTTP error")))}
            override fun onRenderProcessGone(view:WebView,detail:android.webkit.RenderProcessGoneDetail):Boolean {finish(Result.failure(IllegalStateException("Slider WebView stopped")));return true}
            override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                if (request.isForMainFrame) !trusted(request.url) else request.url.scheme != "https"
            override fun onReceivedError(view: WebView, request: WebResourceRequest, error: android.webkit.WebResourceError) {
                if (request.isForMainFrame) finish(Result.failure(IllegalStateException("Slider page failed to load")))
            }
        }
        if(WebViewFeature.isFeatureSupported(WebViewFeature.DOCUMENT_START_SCRIPT)) {
            WebViewCompat.addDocumentStartJavaScript(web,"if(window.top===window){try{sessionStorage.clear();localStorage.clear();}catch(_){}}",setOf(bridgeOrigin))
        }
        WebViewCompat.addWebMessageListener(web, "spBridge", setOf(bridgeOrigin)) { view, message, origin, mainFrame, _ ->
            if (!done && mainFrame && origin.scheme == "https" && origin.host == Uri.parse(bridgeOrigin).host && origin.port in listOf(-1,443) && origin.userInfo==null) {
                try {
                    val url = view.url ?: throw IllegalStateException("Missing page URL")
                    when (session.acceptMessage(message.data ?: "", url)) {
                        "verified" -> finish(Result.success(session))
                        "cancelled" -> finish(Result.failure(IllegalStateException("Slider cancelled")))
                    }
                } catch (error: Exception) { finish(Result.failure(error)) }
            }
        }
        val column = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL; setBackgroundColor(Color.WHITE); fitsSystemWindows=true }
        if(android.os.Build.VERSION.SDK_INT>=30) {
            column.setOnApplyWindowInsetsListener {view,insets->val bars=insets.getInsets(android.view.WindowInsets.Type.systemBars() or android.view.WindowInsets.Type.displayCutout());view.setPadding(bars.left,bars.top,bars.right,bars.bottom);insets}
        }
        column.addView(Button(activity).apply { text = "取消验证"; setTextColor(Color.rgb(30,90,180)); setOnClickListener { finish(Result.failure(IllegalStateException("Slider cancelled"))) } })
        column.addView(loading)
        column.addView(progress,LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT,4))
        column.addView(web, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        dialog.setContentView(column)
        dialog.setOnDismissListener { if (!done) finish(Result.failure(IllegalStateException("Slider cancelled"))) }
        dialog.show()
        dialog.window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
        if(android.os.Build.VERSION.SDK_INT>=30) {dialog.window?.setDecorFitsSystemWindows(false);column.requestApplyInsets()}
        handler.postDelayed(timeout, 300000)
        if(html!=null) web.loadDataWithBaseURL(source,html,"text/html","UTF-8",source) else web.loadUrl(source)
        return dialog
    }
}
