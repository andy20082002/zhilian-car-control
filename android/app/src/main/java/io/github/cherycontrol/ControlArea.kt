package io.github.cherycontrol

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.view.*
import android.widget.*
import org.json.JSONObject
import org.json.JSONArray
import io.github.cheryvehiclesdk.ControlCatalog
import java.util.UUID


class ControlArea(private val activity: Activity,private val key: String,private val platform: String,private val execute: (ConfiguredControl)->Unit,private val redraw: ()->Unit,private val pureElectric: Boolean=false,private val snapshot: JSONObject=JSONObject(),private val busyGroup: String="",private val permissions: VehiclePermissionProfile) {
 private val prefs=activity.getSharedPreferences("control_area",Context.MODE_PRIVATE)
 private val ui=UiKit(activity)
 private fun allowed(action: String)=ConfiguredControl.allows(action,platform) && !(pureElectric && (action=="engine" || action=="toggle:ENGINE" || ConfiguredControl.basics[action] in listOf(Action.START,Action.STOP)))
 private fun load(): MutableList<ConfiguredControl> = runCatching {val a=JSONArray(prefs.getString(key,"[]"));require(a.length()<=60);(0 until a.length()).map {ConfiguredControl.parse(a.getJSONObject(it))}.filter {allowed(it.action)}.toMutableList()}.getOrDefault(mutableListOf())
 private fun save(items: List<ConfiguredControl>) {require(items.size<=60 && items.map {it.id}.distinct().size==items.size);items.forEach {ConfiguredControl.validate(it,platform)};check(prefs.edit().putString(key,JSONArray(items.map {it.json()}).toString()).commit());redraw()}
 fun components(): List<ConfiguredControl> = load()
 fun editComponent(id: String) {load().firstOrNull {it.id==id}?.let {configure(it)}}
 fun renderComponent(id: String,parent: LinearLayout,enabled: Boolean) {
  val c=load().firstOrNull {it.id==id}
  if(c==null) {ui.label(parent,"操作已移除或当前车型不支持",13f,ui.secondary);return}
  val group=StatefulControl.group(c.action)
  val card=ui.column().apply {minimumHeight=ui.dp(96);gravity=Gravity.CENTER_VERTICAL}
  ui.label(card,c.title,16f,ui.white,true);ui.space(card,8)
  ui.label(card,group?.let {StatefulControl.state(it,snapshot)} ?: "点按执行 · 发送前核对",12f,ui.secondary)
  ui.interactive(card,enabled && permissions.allows(c)) {execute(c)};parent.addView(card)
 }
 fun render(parent: LinearLayout,enabled: Boolean) {
  val head=ui.row();ui.weighted(head,ui.text("常用操作",16f,ui.white,true));head.addView(ui.iconButton(R.drawable.ic_info,"功能区使用帮助") {activity.startActivity(android.content.Intent(activity,ControlGuideActivity::class.java).putExtra("stsp",platform=="2"))});ui.gap(head,8);head.addView(ui.text("编辑",13f,ui.mint,true).apply {gravity=Gravity.CENTER;background=ui.shape(ui.card,14);setOnClickListener {edit()}},LinearLayout.LayoutParams(ui.dp(68),ui.dp(44)));parent.addView(head)
  val items=load();if(items.isEmpty()) {ui.label(parent,"点“编辑”添加操作，调整排列与样式。",12f,ui.secondary);return}
  val gap=prefs.getInt(key+".spacing",8);val rowHeight=prefs.getInt(key+".rowHeight",26);val free=prefs.getBoolean(key+".free",false)
  val placements=mutableListOf<Triple<Int,Int,ConfiguredControl>>()
  items.forEach {c->var x=if(free)c.column else 0;var y=if(free)c.row else 0
   if(!free) {while(placements.any {(px,py,p)->x<px+p.width && px<x+c.width && y<py+p.height && py<y+c.height}) {x++;if(x+c.width>12) {x=0;y++}}}
   placements.add(Triple(x,y,c))
  }
  var measuredWidth=-1
  val dragMode=prefs.getBoolean(key+".drag",false)
  if(dragMode) ui.label(parent,"长按拖动卡片；点按编辑尺寸与参数。编辑模式不执行车控。",12f,ui.secondary)
  val canvas=FrameLayout(activity);parent.addView(canvas,LinearLayout.LayoutParams(-1,ui.dp((placements.maxOf {it.second+it.third.height})*rowHeight+gap)))
  canvas.addOnLayoutChangeListener {_,l,_,r,_,_,_,_,_->if(measuredWidth==r-l) return@addOnLayoutChangeListener;measuredWidth=r-l;val step=(r-l).toFloat()/12
   placements.forEachIndexed {i,(x,y,c)->val v=canvas.getChildAt(i) ?: return@forEachIndexed;v.layoutParams=FrameLayout.LayoutParams((step*c.width-ui.dp(gap)).toInt().coerceAtLeast(1),ui.dp(c.height*rowHeight-gap).coerceAtLeast(1)).apply {leftMargin=(step*x).toInt();topMargin=ui.dp(y*rowHeight)}}
  }
  canvas.setOnDragListener {_,event->
   val source=event.localState as? ConfiguredControl
   when(event.action) {
    DragEvent.ACTION_DRAG_STARTED->dragMode && source!=null
    DragEvent.ACTION_DROP->{if(source!=null && canvas.width>0) {
     val next=if(free) {
      val initialized=placements.map {(x,y,c)->c.copy(column=x,row=y)}
      ControlAreaLayout.move(initialized,source.id,((event.x/canvas.width)*12).toInt(),(event.y/ui.dp(rowHeight)).toInt())
     } else {
      val target=placements.minByOrNull {(x,y,_)->val dx=event.x-(x*canvas.width/12);val dy=event.y-ui.dp(y*rowHeight);dx*dx+dy*dy}?.third
      val list=items.filter {it.id!=source.id}.toMutableList();list.add((list.indexOfFirst {it.id==target?.id}).coerceAtLeast(0),source);list
     }
     runCatching {save(next)}.onFailure {Toast.makeText(activity,it.message,Toast.LENGTH_LONG).show()}
    };true}
    else->true
   }
  }
  placements.forEach {(_,_,c)->val card=ui.column().apply {gravity=if(prefs.getBoolean(key+".center",false)) Gravity.CENTER else Gravity.CENTER_VERTICAL;setPadding(ui.dp(prefs.getInt(key+".padding",12)),ui.dp(6),ui.dp(prefs.getInt(key+".padding",12)),ui.dp(6));background=ui.shape(if(StatefulControl.group(c.action)?.let {WidgetToggle.next(it,snapshot) in listOf(Action.UNLOCK,Action.AIR_OFF,Action.STOP,Action.CLOSE)}==true) ui.accentSurface else ui.card,prefs.getInt(key+".radius",18));minimumHeight=0}
   if(prefs.getBoolean(key+".icons",true)) card.addView(ui.icon(when {c.action==ConfiguredControl.QQ_CHARGE_PAGE->R.drawable.ic_power;c.action.contains("air",true)->R.drawable.ic_fan;c.action.contains("lock",true)->R.drawable.ic_lock;c.action.contains("engine",true) || c.action in setOf("basic:START","basic:STOP")->R.drawable.ic_power;c.action.contains("find",true)->R.drawable.ic_location;else->R.drawable.ic_car},20))
   val group=StatefulControl.group(c.action)
   card.contentDescription=c.title+(group?.let {"，"+StatefulControl.state(it,snapshot)+"，"+StatefulControl.hint(it,snapshot)} ?: "")
   card.addView(ui.text(c.title,prefs.getInt(key+".font",16).toFloat(),ui.white,true).apply {maxLines=2;ellipsize=android.text.TextUtils.TruncateAt.END})
   if(group!=null) card.addView(ui.text(if(group==busyGroup) "正在处理…" else StatefulControl.state(group,snapshot),12f,if(group==busyGroup) ui.orange else ui.mint,true))
   if(prefs.getBoolean(key+".hints",true) && c.height>=4) card.addView(ui.text(if(dragMode) "长按拖动 · 点按编辑" else group?.let {StatefulControl.hint(it,snapshot)} ?: if(c.action==ConfiguredControl.QQ_CHARGE_PAGE) "点按打开预约设置" else "点按执行 · 长按编辑",10f,ui.secondary))
   ui.interactive(card,dragMode || (enabled && permissions.allows(c))) {if(dragMode) configure(c) else execute(c)}
   card.setOnLongClickListener {if(dragMode) it.startDragAndDrop(android.content.ClipData.newPlainText("control-card",c.id),View.DragShadowBuilder(it),c,0) else configure(c);true};canvas.addView(card)
  }
 }
 fun edit() {
  val items=load();val titles=items.map {it.title}.toMutableList().apply {add("＋ 添加操作");add("外观与排列");add("合并成对开关按钮");add("恢复默认（清空自定义）")}
  AlertDialog.Builder(activity).setTitle("自定义功能区").setItems(titles.toTypedArray()) {_,i->when(i) {items.size->choose();items.size+1->appearance();items.size+2->{val merged=StatefulControl.merge(items,::allowed);if(merged.size==items.size) Toast.makeText(activity,"没有可合并的基础开关按钮；可添加智能开关",Toast.LENGTH_LONG).show() else AlertDialog.Builder(activity).setTitle("合并开关按钮？").setMessage("${items.size} 个按钮将变为 ${merged.size} 个。合并车锁、空调、发动机的基础开/关操作，保留首个按钮的位置与大小，不改参数操作。").setNegativeButton("取消",null).setPositiveButton("合并") {_,_->save(merged)}.show()};items.size+3->save(emptyList());else->configure(items[i])}}.show()
 }
 private fun choose() {
  val catalog=ControlCatalog.all();val options=StatefulControl.configured+ConfiguredControl.basics.mapValues {if(platform=="2" && it.value==Action.START) "启动发动机" else it.value.title}+ConfiguredControl.extras+STSPFeatureOptions.names.mapKeys {STSPFeatureOptions.PREFIX+it.key}+catalog.keys().asSequence().associateWith {catalog.getJSONObject(it).getString("label")}
  val keys=options.keys.filter {allowed(it) && permissions.allows(it)}
  fun category(k: String): String = when {
   STSPFeatureOptions.feature(k) in setOf("charging_flap","charging_port_lock","charge_limit","battery_preheat","vehicle_power","phev_power")->"动力与充电"
   STSPFeatureOptions.feature(k) in setOf("sentinel_mode","defense_mode","welcome_light","low_beam")->"寻车与安防"
   STSPFeatureOptions.feature(k)=="vehicle_inspection"->"车辆维护与其他"
   STSPFeatureOptions.feature(k)!=null->"空调与舒适"
   k==ConfiguredControl.QQ_CHARGE_PAGE->"预约与出行"
   k.startsWith("toggle:")->"智能开关（推荐）"
   listOf("appoint","reservation","booking").any {k.contains(it)} || k=="ota_upgrade_plan"->"预约与出行"
   listOf("air","seat","heat","cool","defrost","fridge","refrigerator","pet_mode").any {k.contains(it,true)}->"空调与舒适"
   listOf("engine","charge","charging","battery","voltage","START","STOP").any {k.contains(it)}->"动力与充电"
   listOf("find","FIND","sentinel","theft","light","eagle").any {k.contains(it)}->"寻车与安防"
   k.startsWith("basic:") || k.startsWith("zhiyun:") || listOf("lock","window","roof","tailgate","trunk","glove").any {k.contains(it)}->"车门与车窗"
   else->"车辆维护与其他"
  }
  val groups=keys.groupBy(::category)
  val categories=listOf("智能开关（推荐）","车门与车窗","空调与舒适","动力与充电","寻车与安防","预约与出行","车辆维护与其他").filter {it in groups}
  val body=ui.column().apply {setBackgroundColor(ui.card);setPadding(ui.dp(16),ui.dp(8),ui.dp(16),ui.dp(8))}
  val search=EditText(activity).apply {hint="搜索车控功能";setSingleLine();setTextColor(ui.white);setHintTextColor(ui.secondary)};body.addView(search)
  val list=ListView(activity);body.addView(list,LinearLayout.LayoutParams(-1,ui.dp(340)));var visible=categories;var searching=false
  fun update() {val query=search.text.toString().trim();searching=query.isNotEmpty();visible=if(searching) keys.filter {(options.getValue(it)+category(it)+it).contains(query,true)} else categories;list.adapter=ui.spinnerAdapter(visible.map {if(searching) options.getValue(it) else it})}
  val dialog=AlertDialog.Builder(activity).setTitle("选择车控功能").setView(body).setNegativeButton("关闭",null).setNeutralButton("常用预设") {_,_->
   val presets=listOf("打开天窗" to "1","关闭天窗" to "0","天窗通风" to "2").map {(title,value)->ConfiguredControl(title=title,action="sunroof",parameters=JSONObject().put("skylightType","0").put("controlType",value))}+listOf(Action.TAIL_OPEN,Action.TAIL_CLOSE).map {ConfiguredControl(title=it.title,action="basic:"+it.name)}
   val available=if(platform=="zhiyun") {
    ConfiguredControl.extras.filterKeys {it.startsWith("zhiyun:") && permissions.allows(it)}
     .map {(action,title)->ConfiguredControl(title=title,action=action)}
   } else presets.filter {allowed(it.action) && permissions.allows(it)}
   if(available.isEmpty()) {Toast.makeText(activity,"当前车辆没有可用的天窗或尾门预设",Toast.LENGTH_SHORT).show();return@setNeutralButton}
   AlertDialog.Builder(activity).setTitle("常用预设").setItems(available.map {it.title}.toTypedArray()) {_,i->configure(available[i].copy(row=load().maxOfOrNull {it.row+it.height} ?: 0))}.setNegativeButton("关闭",null).show()
  }.create()
  list.setOnItemClickListener {_,_,index,_->if(searching) {val key=visible[index];dialog.dismiss();configure(ConfiguredControl(title=options.getValue(key),action=key,row=load().maxOfOrNull {it.row+it.height} ?: 0))} else {val choices=groups.getValue(visible[index]);AlertDialog.Builder(activity).setTitle(visible[index]).setItems(choices.map {options.getValue(it)}.toTypedArray()) {_,i->dialog.dismiss();configure(ConfiguredControl(title=options.getValue(choices[i]),action=choices[i],row=load().maxOfOrNull {it.row+it.height} ?: 0))}.show()}}
  search.addTextChangedListener(object:android.text.TextWatcher {override fun beforeTextChanged(t:CharSequence?,start:Int,count:Int,after:Int){};override fun onTextChanged(t:CharSequence?,start:Int,before:Int,count:Int)=update();override fun afterTextChanged(t:android.text.Editable?) {}});update();dialog.show()

 }
 private fun configure(item: ConfiguredControl) {
  val body=ui.column().apply {setBackgroundColor(ui.card);setPadding(24,8,24,8)}
  fun field(label: String,value: String): EditText {ui.label(body,label,12f,ui.secondary);return EditText(activity).apply {setText(value);body.addView(this)}}
  val title=field("按钮名称",item.title)
  val toggleGroup=StatefulControl.group(item.action) ?: ConfiguredControl.basics[item.action]?.let(WidgetToggle::group)?.takeIf {it.isNotBlank() && allowed("toggle:"+it)}
  val toggle=toggleGroup?.let {g->CheckBox(activity).apply {text="按车况切换开/关（单按钮）";isChecked=StatefulControl.group(item.action)!=null;setTextColor(ui.white);body.addView(this)}}
  if(toggleGroup!=null) ui.label(body,"显示当前状态；点击前刷新核对，未知状态只刷新。",12f,ui.secondary)
  val spec=STSPFeatureOptions.spec(item.action) ?: ControlCatalog.all().optJSONObject(item.action)
  if(STSPFeatureOptions.feature(item.action)!=null)ui.label(body,STSPFeatureOptions.hint(item.action),12f,ui.orange)
  val parameterReaders=linkedMapOf<String,()->Any?>()
  val labels=mapOf("airControlType" to "空调开关（1 开启 / 0 关闭）","temperature" to "温度（℃）","times" to "持续时间（分钟）","controlType" to "控制方式","airType" to "空调类型")
  spec?.getJSONObject("fields")?.let {fields->fields.keys().forEach {k->
   if((item.action=="seat" && (k!="times" && k !in ControlParameterOptions.seatKeys(platform))) || spec.optJSONObject("constants")?.has(k)==true || (platform=="2" && k !in ConfiguredControl.stspFields(item.action))) return@forEach
   val definition=fields.getJSONObject(k);val named=ControlParameterOptions.choices(item.action,k);val options=named?.let {JSONArray(it.map {p->p.first})} ?: definition.optJSONArray("enum")
   ui.label(body,(ControlParameterOptions.label(k) ?: labels[k] ?: mapOf("enabled" to "开关","soc" to "充电上限","mode" to "灯效方案","lockType" to "车锁开关","skylightType" to "天窗类型")[k] ?: k)+(if(definition.optBoolean("required")) " *" else "（选填）"),12f,ui.secondary)
   if(options!=null) {
    val values=listOf("")+(0 until options.length()).map {options.getString(it)}
    val spinner=Spinner(activity).apply {adapter=ui.spinnerAdapter(values.map {v->if(v.isEmpty())"不设置" else named?.find {it.first==v}?.second ?: v});setSelection(values.indexOf(item.parameters.optString(k)).coerceAtLeast(0))};body.addView(spinner)
    parameterReaders[k]={values[spinner.selectedItemPosition].takeIf {it.isNotEmpty()}?.let {if(definition.getString("type")=="integer") it.toLong() else it}}
   } else {
    val input=EditText(activity).apply {setText(item.parameters.opt(k)?.toString().orEmpty());if(definition.getString("type")=="integer") inputType=android.text.InputType.TYPE_CLASS_NUMBER or android.text.InputType.TYPE_NUMBER_FLAG_SIGNED};body.addView(input)
    parameterReaders[k]={input.text.toString().takeIf {it.isNotBlank()}?.let {when(definition.getString("type")) {"integer"->it.toLong();"object"->JSONObject(it);"array"->JSONArray(it);else->it}}}
   }
  }}
  val width=field("宽度 1–12",item.width.toString());val height=field("高度 1–12",item.height.toString());val column=field("自由排列：列 0–11",item.column.toString());val row=field("自由排列：行 0–1000",item.row.toString())
  val items=load();val order=field("排列顺序 1–${items.size+1}",(items.indexOfFirst {it.id==item.id}.takeIf {it>=0}?.plus(1) ?: items.size+1).toString())
  val d=AlertDialog.Builder(activity).setTitle("编辑操作").setView(ScrollView(activity).apply {addView(body)}).setPositiveButton("保存",null).setNegativeButton("取消",null).setNeutralButton("删除") {_,_->save(items.filter {it.id!=item.id})}.create()
  d.setOnShowListener {d.getButton(-1).setOnClickListener {try {val edited=item.copy(title=title.text.toString().trim(),parameters=JSONObject().apply {parameterReaders.forEach {(k,read)->read()?.let {put(k,it)}}},width=width.text.toString().toInt(),height=height.text.toString().toInt(),column=column.text.toString().toInt(),row=row.text.toString().toInt());val c=if(toggle?.isChecked==true) StatefulControl.convert(edited,toggleGroup!!) else if(StatefulControl.group(edited.action)!=null) edited.copy(action="basic:"+when(toggleGroup) {"LOCK"->"LOCK";"AIR"->"AIR_ON";"WINDOW"->"OPEN";else->"START"}) else edited;ConfiguredControl.validate(c,platform)
   check(permissions.allows(c)) {"当前车辆未开放该操作"}
   val next=items.filter {it.id!=item.id}.toMutableList();next.add((order.text.toString().toInt()-1).coerceIn(0,next.size),c)
   if(prefs.getBoolean(key+".free",false)) require(next.indices.all {i->next.indices.all {j->i==j || !overlap(next[i],next[j])}}) {"卡片重叠，请调整位置或大小"}
   save(next);d.dismiss()
  } catch(e: Exception) {Toast.makeText(activity,e.message ?: "配置无效",Toast.LENGTH_LONG).show()}}};d.show()
 }
 private fun overlap(a: ConfiguredControl,b: ConfiguredControl)=a.column<b.column+b.width && b.column<a.column+a.width && a.row<b.row+b.height && b.row<a.row+a.height
 private fun appearance() {
  val body=ui.column().apply {setBackgroundColor(ui.card);setPadding(24,8,24,8)};val edit=prefs.edit();var free=prefs.getBoolean(key+".free",false)
  fun toggle(label: String,k: String,default: Boolean) {body.addView(CheckBox(activity).apply {text=label;isChecked=prefs.getBoolean(key+k,default);setOnCheckedChangeListener {_,v->edit.putBoolean(key+k,v);if(k==".free") free=v}})}
  toggle("拖动编辑模式（暂停执行车控）",".drag",false);toggle("自由位置（关闭后自动补位）",".free",false);toggle("显示图标",".icons",true);toggle("显示操作提示",".hints",true);toggle("内容居中",".center",false)
  fun slider(label: String,k: String,min: Int,max: Int,default: Int) {val t=ui.text("$label ${prefs.getInt(key+k,default)}",14f);body.addView(t);body.addView(SeekBar(activity).apply {this.max=max-min;progress=prefs.getInt(key+k,default)-min;setOnSeekBarChangeListener(object: SeekBar.OnSeekBarChangeListener {override fun onProgressChanged(b: SeekBar?,v: Int,user: Boolean) {t.text="$label ${v+min}";edit.putInt(key+k,v+min)};override fun onStartTrackingTouch(b: SeekBar?) {};override fun onStopTrackingTouch(b: SeekBar?) {}})})}
  slider("间距",".spacing",4,24,8);slider("行高",".rowHeight",20,50,26);slider("圆角",".radius",0,36,18);slider("内边距",".padding",4,24,12);slider("字体",".font",12,24,16)
  AlertDialog.Builder(activity).setTitle("功能区外观").setView(body).setPositiveButton("保存") {_,_->if(free && !prefs.getBoolean(key+".free",false)) edit.putString(key,JSONArray(ControlAreaLayout.packed(load()).map {it.json()}).toString());if(edit.commit()) redraw()}.setNegativeButton("取消",null).show()
 }
}
