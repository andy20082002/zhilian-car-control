package io.github.cherycontrol
import android.app.Activity
import android.os.Bundle
import android.os.Build
import android.content.Intent
import android.content.pm.PackageManager
import android.widget.*

class WidgetRefreshSettingsActivity:Activity() {
 override fun onCreate(b:Bundle?) {
  super.onCreate(b)
  val prefs=getSharedPreferences("widget_refresh",0)
  val box=LinearLayout(this).apply {orientation=LinearLayout.VERTICAL;setPadding(32,64,32,48)}
  box.addView(TextView(this).apply {text="小组件刷新间隔";textSize=24f})
  box.addView(TextView(this).apply {text="最低10秒，默认60秒（1分钟）。周期从上次查询完成后计算，接口慢时会延长。\n低于15分钟需手动开启持续刷新，并显示常驻通知；更耗电、更费流量，也可能触发服务端限流。\n只查询当前账号与车辆，同车组件同步；存在待确认指令时暂停查询。不发送车控。\n系统省电或强行停止会影响刷新。Android 15起持续数据同步服务有运行时限，需重新从此页面开启；不保证全天每10秒执行。";setPadding(0,20,0,20)})
  val input=EditText(this).apply {hint="刷新间隔（秒）";inputType=android.text.InputType.TYPE_CLASS_NUMBER;setText(prefs.getLong("seconds",60).toString())};box.addView(input)
  fun seconds():Long? {val n=input.text.toString().toLongOrNull();if(n==null || n !in 10L..86400L) {input.error="请输入10至86400秒";return null};return n}
  box.addView(Button(this).apply {text="保存间隔";setOnClickListener {val n=seconds() ?: return@setOnClickListener;stopService(Intent(this@WidgetRefreshSettingsActivity,WidgetFastRefreshService::class.java));prefs.edit().putLong("seconds",n).apply();WidgetRefreshSchedule.ensure(this@WidgetRefreshSettingsActivity);Toast.makeText(this@WidgetRefreshSettingsActivity,if(n<900)"已保存，请手动开启持续刷新" else "已保存；后台周期由系统调度",Toast.LENGTH_LONG).show()}})
  box.addView(Button(this).apply {text="开启持续刷新（常驻通知）";setOnClickListener {
   val n=seconds() ?: return@setOnClickListener
   if(WidgetStore.ids(this@WidgetRefreshSettingsActivity).isEmpty()) {Toast.makeText(this@WidgetRefreshSettingsActivity,"请先添加桌面小组件",Toast.LENGTH_SHORT).show();return@setOnClickListener}
   if(Build.VERSION.SDK_INT>=33 && checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS)!=PackageManager.PERMISSION_GRANTED) {requestPermissions(arrayOf(android.Manifest.permission.POST_NOTIFICATIONS),1);return@setOnClickListener}
   prefs.edit().putLong("seconds",n).apply();WidgetRefreshSchedule.ensure(this@WidgetRefreshSettingsActivity)
   try {startForegroundService(Intent(this@WidgetRefreshSettingsActivity,WidgetFastRefreshService::class.java));Toast.makeText(this@WidgetRefreshSettingsActivity,"已请求开启，请确认通知栏显示刷新通知",Toast.LENGTH_LONG).show()} catch(_:Exception) {Toast.makeText(this@WidgetRefreshSettingsActivity,"系统暂不允许启动持续刷新，请稍后再试",Toast.LENGTH_LONG).show()}
  }})
  box.addView(Button(this).apply {text="停止持续刷新";setOnClickListener {stopService(Intent(this@WidgetRefreshSettingsActivity,WidgetFastRefreshService::class.java));Toast.makeText(this@WidgetRefreshSettingsActivity,"已停止持续刷新，后台任务仍按系统调度",Toast.LENGTH_SHORT).show()}})
  setContentView(ScrollView(this).apply {addView(box)})
 }
}
