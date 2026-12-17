package io.github.cherycontrol
import android.app.*
import android.content.Intent
import android.os.IBinder

class WidgetCommandService: Service() {
 private var working=false
 override fun onBind(intent: Intent?): IBinder?=null
 override fun onStartCommand(intent: Intent?,flags: Int,startId: Int): Int {
  val channel="vehicle_widget"
  getSystemService(NotificationManager::class.java).createNotificationChannel(NotificationChannel(channel,"桌面车控执行状态",NotificationManager.IMPORTANCE_LOW))
  val open=PendingIntent.getActivity(this,0,Intent(this,MainActivity::class.java),PendingIntent.FLAG_IMMUTABLE)
  startForeground(410,Notification.Builder(this,channel).setSmallIcon(R.drawable.ic_car).setContentTitle("桌面车控").setContentText("正在处理组件操作…").setContentIntent(open).setOngoing(true).build())
  if(working) return START_NOT_STICKY
  val id=intent?.getIntExtra("id",-1) ?: -1
  val requestedOp=intent?.getStringExtra("operation").orEmpty()
  if(!VehicleWidgetProvider.owns(this,id) || (VehicleExecution.isBusy && requestedOp!="REFRESH")) {stopForeground(STOP_FOREGROUND_REMOVE);stopSelf();return START_NOT_STICKY}
  val revision=intent?.getStringExtra("revision").orEmpty();val token=intent?.getStringExtra("token").orEmpty();val op=intent?.getStringExtra("operation").orEmpty()
  working=true
  VehicleExecution.executor.execute {
   try {
    val journal=WidgetStore(this)
    val old=journal.read(id)
    if(old!=null && WidgetIntentPolicy.accepts(old.revision,old.token,revision,token,op)) {
     if(!WidgetFollow.matches(old,WidgetFollow.target(this))) {journal.replace(old,old.copy(status="车辆已切换，请刷新组件",armed="",expires=0))}
     else if(old.provider!=VehicleProviders.active(this)) {journal.replace(old,old.copy(status="请在 App 切换到组件绑定的车辆服务"))}
     else if(getSystemService(KeyguardManager::class.java).isDeviceLocked) {journal.replace(old,old.copy(status="请先解锁手机，再操作组件",armed="",expires=0))}
     else WidgetEngine(journal,WidgetBackendFactory.create(this),changed={VehicleWidgetProvider.renderAll(this)}).run(id,revision,if(op=="REFRESH") old.token else token,op,getSharedPreferences("preferences",MODE_PRIVATE).getBoolean("confirm",true))
    }
   } catch(_: Exception) { } finally {
    android.os.Handler(mainLooper).post {working=false;VehicleWidgetProvider.renderAll(this);stopForeground(STOP_FOREGROUND_REMOVE);stopSelf()}
   }
  }
  return START_NOT_STICKY
 }
 override fun onTimeout(startId: Int,fgsType: Int) {stopSelf()}
}
