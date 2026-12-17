package io.github.cherycontrol

import android.app.Activity
import android.app.AlertDialog
import android.app.Dialog
import android.graphics.Color
import android.text.Editable
import android.text.TextWatcher
import android.view.*
import android.widget.*

/** Fixed preview + one inline inspector; edits stay local until Done. */
class HomeTagEditor(private val a: Activity,private val block: HomeBlock,private val sources: Map<String,String>,private val value: (String)->String,private val build: (LinearLayout)->Unit,private val apply: (List<HomeTag>)->Unit) {
 private val ui=UiKit(a)
 private val state=HomeTagDraft(block.tags)
 private val dialog=object: Dialog(a) {@Deprecated("Platform back callback") override fun onBackPressed() {exit()}}
 private lateinit var overlay: FrameLayout
 private lateinit var chips: LinearLayout
 private lateinit var inspector: LinearLayout
 private lateinit var tabs: LinearLayout
 private lateinit var undo: TextView
 private lateinit var redo: TextView
 private var section=0
 private fun small(title: String,enabled: Boolean=true,action: ()->Unit)=ui.action(title,false,enabled,action).apply {textSize=13f;setPadding(ui.dp(10),ui.dp(8),ui.dp(10),ui.dp(8));minHeight=ui.dp(48);layoutParams=LinearLayout.LayoutParams(-2,-2)}
 fun show() {
  dialog.requestWindowFeature(Window.FEATURE_NO_TITLE)
  val shell=ui.column().apply {setBackgroundColor(ui.bg)}
  val header=ui.row().apply {setPadding(ui.dp(16),ui.dp(8),ui.dp(16),ui.dp(8))}
  header.addView(ui.iconButton(R.drawable.ic_back,"退出标签编辑") {exit()});ui.gap(header,10);ui.weighted(header,ui.text("标签编辑",19f,ui.white,true));header.addView(small("完成") {dialog.dismiss();apply(state.tags);Toast.makeText(a,"标签已更新，保存主页后生效",Toast.LENGTH_SHORT).show()});shell.addView(header)
  val toolbar=ui.row().apply {setPadding(ui.dp(16),0,ui.dp(16),ui.dp(8))}
  ui.weighted(toolbar,small("添加标签") {chooseSource()});ui.gap(toolbar,8);undo=small("撤销",state.canUndo) {state.undo();refresh()};toolbar.addView(undo);ui.gap(toolbar,6);redo=small("重做",state.canRedo) {state.redo();refresh()};toolbar.addView(redo);shell.addView(toolbar)
  val paint=block.style().resolved(value)
  val span=if(block.kind in setOf("overview","custom","legacy_custom","window_status","tyres")) 12 else if(a.resources.configuration.screenWidthDp<360 || a.resources.configuration.fontScale>1.15f) maxOf(6,block.span) else block.span
  val canvasWidth=(a.resources.displayMetrics.widthPixels-ui.dp(32)).coerceAtLeast(ui.dp(120))
  val cardWidth=if(span>=12) canvasWidth else ((canvasWidth-ui.dp(10))*span/12f).toInt().coerceAtLeast(ui.dp(80))
  val maxPreviewHeight=(a.resources.configuration.screenHeightDp*(if(a.resources.configuration.screenHeightDp<750 || a.resources.configuration.fontScale>1.15f) .24f else .32f)).toInt().coerceIn(130,280)
  val cardShell=ui.column().apply {
   minimumHeight=ui.dp(block.height)
   setPadding(ui.dp(block.padding),ui.dp(block.padding),ui.dp(block.padding),ui.dp(block.padding))
   val color=if(paint.color.isBlank()) ui.card else Color.parseColor(paint.color)
   background=ui.shape(Color.argb(paint.opacity*255/100,Color.red(color),Color.green(color),Color.blue(color)),block.radius,if(paint.border.isBlank())Color.TRANSPARENT else Color.parseColor(paint.border))
   clipChildren=true;clipToOutline=true
  }
  val content=ui.column()
  if(block.title.isNotBlank()) {ui.label(content,block.title,14f,ui.white,true);ui.space(content,8)}
  build(content)
  if(block.kind !in setOf("custom","legacy_custom","window_status","tyres")) for(i in 0 until content.childCount) {val child=content.getChildAt(i);if(child is ViewGroup) child.background=null}
  fun appearance(v: View) {
   if(paint.foreground.isNotBlank()) {if(v is TextView)v.setTextColor(Color.parseColor(paint.foreground));if(v is ImageView && v.contentDescription.isNullOrBlank())v.imageTintList=android.content.res.ColorStateList.valueOf(Color.parseColor(paint.foreground))}
   if(v is ViewGroup) {if(paint.color.isNotBlank() || paint.opacity!=100)v.background=null;for(i in 0 until v.childCount)appearance(v.getChildAt(i))}
  };appearance(content)
  fun scale(v: View) {if(v is TextView)v.setTextSize(android.util.TypedValue.COMPLEX_UNIT_PX,v.textSize*block.font/100f);if(v is ViewGroup) for(i in 0 until v.childCount)scale(v.getChildAt(i))}
  scale(content)
  fun disable(v: View) {v.isEnabled=false;v.isFocusable=false;v.importantForAccessibility=View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS;if(v is ViewGroup)for(i in 0 until v.childCount)disable(v.getChildAt(i))};disable(content)
  overlay=FrameLayout(a).apply {minimumHeight=ui.dp((block.height-block.padding*2).coerceAtLeast(0));clipChildren=true}
  overlay.addView(content,FrameLayout.LayoutParams(-1,-2))
  cardShell.addView(overlay,LinearLayout.LayoutParams(-1,-2))
  val centerWrap=FrameLayout(a).apply {addView(cardShell,FrameLayout.LayoutParams(cardWidth,-2,Gravity.CENTER_HORIZONTAL))}
  var previewCapPx=ui.dp(maxPreviewHeight)
  val frame=object: ScrollView(a) {
   override fun onMeasure(widthMeasureSpec: Int,heightMeasureSpec: Int) {
    val capped=MeasureSpec.makeMeasureSpec(previewCapPx,MeasureSpec.AT_MOST)
    super.onMeasure(widthMeasureSpec,capped)
   }
  }.apply {isVerticalScrollBarEnabled=true;addView(centerWrap,FrameLayout.LayoutParams(-1,-2))}
  shell.addView(frame,LinearLayout.LayoutParams(-1,-2).apply {setMargins(ui.dp(16),0,ui.dp(16),0)})
  val hint=ui.text("预览显示全部标签 · 拖动定位，点按选中",11f,ui.secondary).apply {setPadding(ui.dp(16),ui.dp(8),ui.dp(16),ui.dp(8))};shell.addView(hint)
  chips=ui.row();val chipScroll=HorizontalScrollView(a).apply {isHorizontalScrollBarEnabled=false;addView(chips);setPadding(ui.dp(16),0,ui.dp(16),0)};shell.addView(chipScroll,LinearLayout.LayoutParams(-1,ui.dp(48)))
  tabs=ui.row().apply {setPadding(ui.dp(16),ui.dp(8),ui.dp(16),ui.dp(8))};shell.addView(tabs)
  inspector=ui.column().apply {setPadding(ui.dp(20),ui.dp(8),ui.dp(20),ui.dp(24))}
  shell.addView(ScrollView(a).apply {addView(inspector);isVerticalScrollBarEnabled=false},LinearLayout.LayoutParams(-1,0,1f))
  dialog.setContentView(shell);dialog.setCanceledOnTouchOutside(false)
  val callbacks=object: android.app.Application.ActivityLifecycleCallbacks {
   override fun onActivityDestroyed(activity: Activity) {if(activity===a)dialog.dismiss()}
   override fun onActivityCreated(activity: Activity,state: android.os.Bundle?) {}
   override fun onActivityStarted(activity: Activity) {}
   override fun onActivityResumed(activity: Activity) {}
   override fun onActivityPaused(activity: Activity) {}
   override fun onActivityStopped(activity: Activity) {}
   override fun onActivitySaveInstanceState(activity: Activity,state: android.os.Bundle) {}
  }
  a.application.registerActivityLifecycleCallbacks(callbacks);dialog.setOnDismissListener {a.application.unregisterActivityLifecycleCallbacks(callbacks)}
  dialog.window?.apply {setBackgroundDrawableResource(android.R.color.transparent);setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_ADJUST_RESIZE);if(android.os.Build.VERSION.SDK_INT>=30)setDecorFitsSystemWindows(false)}
  var compact=false;var imeVisible=false
  fun compactMode(next: Boolean) {if(next==compact)return;compact=next;shell.post {previewCapPx=ui.dp(if(compact)96 else maxPreviewHeight);frame.requestLayout();listOf(toolbar,hint,chipScroll,tabs).forEach {it.visibility=if(compact)View.GONE else View.VISIBLE}}}
  shell.addOnLayoutChangeListener {_,_,top,_,bottom,_,_,_,_->compactMode(imeVisible || bottom-top<ui.dp(maxPreviewHeight+320))}
  ui.fitSystemBars(a,shell)
  if(android.os.Build.VERSION.SDK_INT>=30) shell.setOnApplyWindowInsetsListener {v,insets->
   val bars=insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout());val ime=insets.getInsets(WindowInsets.Type.ime());imeVisible=insets.isVisible(WindowInsets.Type.ime());v.setPadding(bars.left,bars.top,bars.right,maxOf(bars.bottom,ime.bottom));compactMode(imeVisible || shell.height<ui.dp(maxPreviewHeight+320));insets
  }
  dialog.show();dialog.window?.setLayout(-1,-1);shell.requestApplyInsets();refresh()
 }
 private fun exit() {if(state.tags==block.tags) {dialog.dismiss();return};AlertDialog.Builder(a).setTitle("放弃标签修改？").setMessage("这次尚未完成的标签调整将被撤销。").setNegativeButton("继续编辑",null).setPositiveButton("放弃修改") {_,_->dialog.dismiss()}.show()}
 private fun available(tag: HomeTag)=LinkedHashMap(sources).apply {listOf(tag.source,tag.condition).filter {it.isNotBlank() && it !in this}.forEach {put(it,it+"（未上报）")}}
 private fun refreshPreview() {
  while(overlay.childCount>1) overlay.removeViewAt(overlay.childCount-1)
  HomeTagLayers.add(a,overlay,state.tags,value,selectedId=state.selected,edit={state.selected=it.id;refresh()},moved={state.replace(it);state.selected=it.id;refresh()})
  undo.isEnabled=state.canUndo;undo.alpha=if(state.canUndo)1f else .4f;redo.isEnabled=state.canRedo;redo.alpha=if(state.canRedo)1f else .4f
 }
 private fun refresh() {
  refreshPreview();chips.removeAllViews()
  state.tags.forEachIndexed {i,t->chips.addView(small("${i+1} ${sources[t.source] ?: t.source}${if(t.locked) " · 锁定" else ""}") {state.selected=t.id;refresh()}.apply {if(t.id==state.selected)background=ui.shape(ui.accentSurface,10,ui.mint);contentDescription="选择标签${i+1}"});ui.gap(chips,6)}
  tabs.removeAllViews();listOf("内容","样式","位置","条件").forEachIndexed {i,title->ui.weighted(tabs,small(title) {section=i;refresh()}.apply {if(section==i)background=ui.shape(ui.accentSurface,10);isSelected=section==i})}
  inspector.removeAllViews();val tag=state.current
  if(tag==null) {ui.label(inspector,"先添加一个标签",18f,ui.white,true);ui.space(inspector,10);ui.label(inspector,"选数据、拖位置，修改会立即显示在上方预览。",13f,ui.secondary);ui.space(inspector,16);val row=ui.row();listOf("model" to "车型","fuel" to "油量","odometer" to "里程").filter {it.first in sources}.forEach {(key,title)->ui.weighted(row,small(title) {add(key)})};inspector.addView(row);return}
  val actions=ui.row();ui.weighted(actions,small("复制",state.tags.size<12) {val copy=tag.copy(id=java.util.UUID.randomUUID().toString(),x=(tag.x+.04).coerceAtMost(1.0),y=(tag.y+.04).coerceAtMost(1.0));state.set(state.tags+copy);state.selected=copy.id;refresh()});ui.gap(actions,6);ui.weighted(actions,small(if(tag.locked) "解锁位置" else "锁定位置") {state.replace(tag.copy(locked=!tag.locked));refresh()});ui.gap(actions,6);ui.weighted(actions,small("删除") {state.set(state.tags.filter {it.id!=tag.id});refresh()});inspector.addView(actions);ui.space(inspector,14)
  when(section) {0->content(tag);1->style(tag);2->position(tag);else->condition(tag)}
 }
 private fun update(transform: (HomeTag)->HomeTag,record: Boolean=true) {state.current?.let {state.replace(transform(it),record);refreshPreview()}}
 private fun chooseSource() {
  if(state.tags.size>=12) {Toast.makeText(a,"每个组件最多12个标签",Toast.LENGTH_SHORT).show();return}
  val keys=sources.keys.toList();AlertDialog.Builder(a).setTitle("添加车况标签").setItems(keys.map {sources[it]+" · "+value(it).take(35)}.toTypedArray()) {_,i->add(keys[i])}.setNegativeButton("取消",null).show()
 }
 private fun add(key: String) {if(state.tags.size>=12)return;val tag=HomeTag(source=key,prefix=(sources[key] ?: "").take(39)+" ",x=.08,y=(.1+state.tags.size*.1).coerceAtMost(.85));state.set(state.tags+tag);state.selected=tag.id;section=0;refresh()}
 private fun textField(title: String,initial: String,max: Int,change: (String)->Unit): EditText {
  ui.label(inspector,title,12f,ui.secondary);return EditText(a).apply {setText(initial);textSize=15f;setTextColor(ui.white);setHintTextColor(ui.secondary);setSingleLine();filters=arrayOf(android.text.InputFilter.LengthFilter(max));inspector.addView(this);addTextChangedListener(object: TextWatcher {override fun beforeTextChanged(s: CharSequence?,start: Int,count: Int,after: Int){};override fun onTextChanged(s: CharSequence?,start: Int,before: Int,count: Int){change(s.toString())};override fun afterTextChanged(s: Editable?) {}})}
 }
 private fun slider(title: String,min: Int,max: Int,initial: Int,change: (Int)->Unit) {
  val label=ui.text("$title $initial",13f);inspector.addView(label);inspector.addView(SeekBar(a).apply {this.max=max-min;progress=initial-min;contentDescription=title;setOnSeekBarChangeListener(object: SeekBar.OnSeekBarChangeListener {override fun onStartTrackingTouch(s: SeekBar?) {state.checkpoint()};override fun onStopTrackingTouch(s: SeekBar?) {};override fun onProgressChanged(s: SeekBar?,p: Int,user: Boolean) {label.text="$title ${p+min}";if(user)change(p+min)}})})
 }
 private fun content(tag: HomeTag) {
  val available=available(tag);val keys=available.keys.toList();ui.label(inspector,"数据来源",12f,ui.secondary)
  inspector.addView(Spinner(a).apply {adapter=ArrayAdapter(a,android.R.layout.simple_spinner_dropdown_item,available.values.toList());setSelection(keys.indexOf(tag.source));onItemSelectedListener=object: AdapterView.OnItemSelectedListener {override fun onNothingSelected(p: AdapterView<*>?){};override fun onItemSelected(p: AdapterView<*>?,v: View?,i: Int,id: Long) {if(state.selected==tag.id && state.current?.source!=keys[i]) {update({it.copy(source=keys[i])});refresh()}}}})
  textField("标签前缀（留空只显示数值）",tag.prefix,40) {text->update({it.copy(prefix=text)})};ui.space(inspector,12);ui.label(inspector,"数据随车况刷新。缺失字段显示“未上报”。",12f,ui.secondary)
 }
 private fun style(tag: HomeTag) {
  slider("字号",8,48,tag.size) {n->update({it.copy(size=n)},false)};slider("标签宽度 %",10,100,tag.width) {n->update({it.copy(width=n)},false)};slider("文字与底色不透明度 %",0,100,tag.alpha) {n->update({it.copy(alpha=n)},false)}
  ui.space(inspector,8);val colors=ui.row();listOf("白" to "#F5F7F6","薄荷" to "#9EF0B5","橙" to "#FFBF77").forEach {(name,c)->ui.weighted(colors,small(name) {update({it.copy(color=c)});refresh()}.apply {setTextColor(Color.parseColor(c))})};inspector.addView(colors)
  inspector.addView(small("自定义文字颜色") {WidgetColorPicker.show(a,Color.parseColor(state.current!!.color),{}, {c->update({it.copy(color=c)});refresh()},{})})
  slider("底色不透明度 %",0,100,tag.opacity) {n->update({it.copy(opacity=n)},false)};inspector.addView(small("自定义标签底色") {WidgetColorPicker.show(a,Color.parseColor(state.current!!.background),{}, {c->update({it.copy(background=c)});refresh()},{})})
 }
 private fun position(tag: HomeTag) {
  ui.label(inspector,if(tag.locked) "已锁定拖动，可用下面的按钮微调" else "直接拖动上方选中标签，或一键对齐",12f,ui.secondary);ui.space(inspector,12)
  listOf(listOf("左" to 0.0,"水平居中" to .5,"右" to 1.0),listOf("上" to 0.0,"垂直居中" to .5,"下" to 1.0)).forEachIndexed {axis,items->val row=ui.row();items.forEach {(label,n)->ui.weighted(row,small(label) {update({if(axis==0)it.copy(x=n) else it.copy(y=n)});refresh()})};inspector.addView(row);ui.space(inspector,8)}
  val order=ui.row();listOf(-1 to "下移一层",1 to "上移一层").forEach {(delta,label)->ui.weighted(order,small(label) {val next=state.tags.toMutableList();val i=next.indexOfFirst {it.id==tag.id};val j=(i+delta).coerceIn(0,next.lastIndex);java.util.Collections.swap(next,i,j);state.set(next);refresh()})};inspector.addView(order)
  val precise=ui.column();inspector.addView(CheckBox(a).apply {text="精确调整坐标";setTextColor(ui.white);setOnCheckedChangeListener {_,checked->precise.visibility=if(checked)View.VISIBLE else View.GONE}})
  // These optional controls share the inspector and stay below the simple align actions.
  val start=inspector.childCount;slider("横向位置 %",0,100,(tag.x*100).toInt()) {n->update({it.copy(x=n/100.0)},false)};slider("纵向位置 %",0,100,(tag.y*100).toInt()) {n->update({it.copy(y=n/100.0)},false)}
  while(inspector.childCount>start) {val child=inspector.getChildAt(start);inspector.removeViewAt(start);precise.addView(child)};precise.visibility=View.GONE;inspector.addView(precise)
 }
 private fun condition(tag: HomeTag) {
  inspector.addView(small("条件配色与底色 · ${tag.rules.size}条规则") {
   HomeStyleEditor(a,tag.style(),available(tag),value,title="标签条件样式",build={host->host.addView(ui.text(tag.prefix+value(tag.source),tag.size.toFloat(),Color.parseColor(tag.color),true))}) {style->
    update({it.copy(background=style.base.color.ifBlank {"#1C2122"},opacity=style.base.opacity,color=style.base.foreground.ifBlank {"#F5F7F6"},hidden=style.base.hidden,rules=style.rules,border=style.base.border)});refresh()
   }.show()
  });ui.space(inspector,12)

  val available=available(tag);val keys=available.keys.toList()
  inspector.addView(Switch(a).apply {text="按车况条件显示";setTextColor(ui.white);isChecked=tag.condition.isNotEmpty();setOnCheckedChangeListener {_,on->update({it.copy(condition=if(on)it.source else "",expected=if(on)value(it.source).take(80) else "")});refresh()}})
  if(tag.condition.isBlank()) {ui.space(inspector,12);ui.label(inspector,"没有额外显示条件。可见性仍取决于条件配色中的隐藏设置；预览保留全部标签。",13f,ui.secondary);return}
  ui.space(inspector,12);ui.label(inspector,"当以下字段",12f,ui.secondary)
  inspector.addView(Spinner(a).apply {adapter=ArrayAdapter(a,android.R.layout.simple_spinner_dropdown_item,available.values.toList());setSelection(keys.indexOf(tag.condition));onItemSelectedListener=object: AdapterView.OnItemSelectedListener {override fun onNothingSelected(p: AdapterView<*>?){};override fun onItemSelected(p: AdapterView<*>?,v: View?,i: Int,id: Long) {if(state.selected==tag.id && state.current?.condition!=keys[i]) {update({it.copy(condition=keys[i])});refresh()}}}})
  val expected=textField("等于这个值时显示",tag.expected,80) {text->update({it.copy(expected=text)})}
  inspector.addView(small("填入当前车况值") {expected.setText(value(state.current!!.condition).take(80))});ui.space(inspector,12);ui.label(inspector,"原始字段按服务端文本比较，未确认的状态枚举不自动解释。",12f,ui.secondary)
 }
}
