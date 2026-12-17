package io.github.cherycontrol

import android.content.Context
import android.content.ComponentName
import android.appwidget.AppWidgetManager
import android.content.pm.ApplicationInfo
import org.json.JSONObject

class WidgetStore(context: Context): WidgetJournal {
    private val app=context.applicationContext
    private val store=SecureStore(app)
    override fun read(id: Int): WidgetRecord?=synchronized(lock) {store.read("widget.$id")?.let(WidgetRecord::parse)}
    override fun publishSnapshot(source: WidgetRecord) = synchronized(lock) {
        // The source must still be the same binding/capability after its network request.
        val latest=read(source.id) ?: return@synchronized
        if(latest.revision!=source.revision || latest.token!=source.token) return@synchronized
        if(currentAccount(app)!=source.account) return@synchronized
        for(id in ids(app)) {
            val current=read(id) ?: continue
            WidgetStateSync.sibling(current,source)?.let {save(it)}
        }
    }
    fun save(record: WidgetRecord)=synchronized(lock) {store.write("widget.${record.id}",record.json())}
    fun remove(id: Int)=synchronized(lock) {store.write("widget.$id",null)}
    override fun replace(expected: WidgetRecord,replacement: WidgetRecord): Boolean=synchronized(lock) {
        val current=read(expected.id) ?: return@synchronized false
        if(current.revision!=expected.revision || current.token!=expected.token) return@synchronized false
        // A concurrent app refresh may have newer snapshot fields; commands own their explicit replacement.
        save(replacement);true
    }
    companion object {
        private val lock=Any()
        const val DEMO_ACCOUNT="debug-widget-demo"
        fun demo(context: Context)=context.applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE!=0 && context.getSharedPreferences("widget_debug",Context.MODE_PRIVATE).getBoolean("enabled",false)
        fun currentAccount(context: Context,provider: String=VehicleProviders.active(context)): String? {
            if(provider=="jetour") return JetourVehicleService.storedAccount(SecureStore(context))
            if(provider=="qq") {
                val session=SecureStore(context).read("qq.session")?.let(io.github.cheryvehiclesdk.Session::fromJson) ?: return null
                return if(session.app.optString("accessToken").isBlank() || session.phone.isBlank()) null else "qq:"+AppUpdateProtocol.digest(session.phone.toByteArray())
            }
            if(provider=="zhiyun") {
                val store=SecureStore(context)
                val session=store.read("zhiyun.session")?.let(io.github.cheryvehiclesdk.ZhiyunSession::fromJson) ?: return null
                val phone=store.read("zhiyun.phone") ?: return null
                return if(session.globalId.isBlank()) null else "zhiyun:"+AppUpdateProtocol.digest(phone.toByteArray())
            }
            if(demo(context)) return DEMO_ACCOUNT
            val text=SecureStore(context).read("session") ?: return null
            val j=JSONObject(text)
            if(j.optJSONObject("app")?.optString("accessToken").isNullOrBlank()) return null
            val phone=j.optString("phone");return if(phone.isBlank()) null else AppUpdateProtocol.digest(phone.toByteArray())
        }
        fun pending(context: Context): io.github.cheryvehiclesdk.CommandTicket? {
            val key=if(demo(context) && VehicleProviders.active(context)=="chery") "demo.ticket" else if(VehicleProviders.active(context)=="jetour") "jetour.ticket" else if(VehicleProviders.active(context)=="zhiyun") "zhiyun.ticket" else if(VehicleProviders.active(context)=="qq") "qq.ticket" else "ticket"
            return SecureStore(context).read(key)?.let(VehicleService::decodeTicket)
        }
        fun ids(context: Context)=VehicleWidgetProvider.providers.flatMap {AppWidgetManager.getInstance(context).getAppWidgetIds(ComponentName(context,it)).toList()}.toIntArray()
        fun cacheSnapshot(context: Context,vin: String,snapshot: JSONObject,status: String="App 已同步车况",provider: String=VehicleProviders.active(context),feedback: String="info") {
            synchronized(lock) {
                val account=currentAccount(context,provider) ?: return
                val journal=WidgetStore(context)
                for(id in ids(context)) {
                    val old=journal.read(id) ?: continue
                    if(old.vin==vin && old.provider==provider && old.account==account) journal.save(old.copy(running=false,snapshot=JSONObject(snapshot.toString()).put("_widgetFetchedAt",System.currentTimeMillis()),armed="",expires=0,token=java.util.UUID.randomUUID().toString(),status=status,feedback=feedback))
                }
            }
        }
    }
}
