package io.github.cherycontrol
import android.app.*
import android.content.Intent
import android.os.*
import java.util.concurrent.atomic.AtomicBoolean

class WidgetFastRefreshService:Service() {
 private val stopped=AtomicBoolean(false)
 private val handler=Handler(Looper.getMainLooper())
 private var inFlight=false
 private val tick=object:Runnable {override fun run() {
  if(stopped.get() || inFlight)return
  if(WidgetStore.ids(this@WidgetFastRefreshService).isEmpty()) {stopSelf();return}
  inFlight=true
  VehicleExecution.executor.execute {
   val retry=WidgetBackgroundRefresh.run(this@WidgetFastRefreshService) {stopped.get()}
   handler.post {inFlight=false;if(!stopped.get()) {val seconds=getSharedPreferences("widget_refresh",0).getLong("seconds",60L).coerceIn(10,86400);handler.postDelayed(this,WidgetRefreshTiming.nextDelayMillis(seconds,retry))}}
  }
 }}
 override fun onCreate() {
  super.onCreate();getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel("widget_refresh","小组件持续刷新",NotificationManager.IMPORTANCE_LOW))
  val stop=PendingIntent.getService(this,1,Intent(this,javaClass).setAction("STOP"),PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
  val open=PendingIntent.getActivity(this,1,Intent(this,WidgetRefreshSettingsActivity::class.java),PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
  try {startForeground(4103,Notification.Builder(this,"widget_refresh").setSmallIcon(R.drawable.ic_refresh).setContentTitle("小组件持续刷新已开启").setContentText("按配置查询车况 · 不发送车控指令").setContentIntent(open).setOngoing(true).addAction(Notification.Action.Builder(null,"停止",stop).build()).build())} catch(_:RuntimeException) {stopped.set(true);stopSelf()}
 }
 override fun onStartCommand(i:Intent?,flags:Int,startId:Int):Int {
  if(i?.action=="STOP") {stopSelf();return START_NOT_STICKY}
  if(!inFlight) {handler.removeCallbacks(tick);handler.post(tick)}
  return START_NOT_STICKY
 }
 override fun onBind(i:Intent?)=null
 override fun onTimeout(startId:Int,fgsType:Int) {stopped.set(true);stopSelf()}
 override fun onDestroy() {stopped.set(true);handler.removeCallbacksAndMessages(null);stopForeground(STOP_FOREGROUND_REMOVE);super.onDestroy()}
}
