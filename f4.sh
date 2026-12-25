#!/usr/bin/env bash
set -e
cat > app/src/main/java/com/mira/module/MainActivity.kt <<'EOF'
package com.mira.module
import android.app.Activity
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.widget.Button
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.Switch
import android.widget.TextView
import org.json.JSONObject
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

class MainActivity : Activity() {
  private lateinit var tv: TextView
  private val h = Handler(Looper.getMainLooper())
  private var loading = false
  private val tick = object : Runnable {
    override fun run() { refresh(); h.postDelayed(this, 2000L) }
  }
  override fun onCreate(b: Bundle?) {
    super.onCreate(b)
    val sc = ScrollView(this)
    val root = LinearLayout(this)
    root.orientation = LinearLayout.VERTICAL
    val p = dp(20)
    root.setPadding(p, p, p, p)
    sc.addView(root)
    val t = TextView(this)
    t.text = "Mira"
    t.textSize = 26f
    root.addView(t)
    loading = true
    addSw(root, "快捷操作菜单", "quickActions")
    addSw(root, "复制消息文本", "copyMessageText")
    addSw(root, "暂存为草稿", "stashToDraft")
    loading = false
    val btn = Button(this)
    btn.text = "刷新自检"
    btn.setOnClickListener { refresh() }
    root.addView(btn)
    tv = TextView(this)
    tv.textSize = 14f
    tv.setPadding(0, dp(12), 0, 0)
    root.addView(tv)
    setContentView(sc)
    refresh()
  }
  override fun onResume() { super.onResume(); h.removeCallbacks(tick); h.post(tick) }
  override fun onPause() { super.onPause(); h.removeCallbacks(tick) }
  private fun addSw(parent: LinearLayout, label: String, key: String) {
    val sw = Switch(this)
    sw.text = label
    sw.textSize = 16f
    sw.isChecked = Store.flag(this, key)
    sw.setOnCheckedChangeListener { _, v -> if (!loading) { Store.setBool(this, key, v); refresh() } }
    parent.addView(sw)
  }
  private fun refresh() {
    if (!::tv.isInitialized) return
    val ver = Store.ver(this)
    val p = Store.st(this)
    val pid = p.getInt("pid", 0)
    val tm = p.getLong("time", 0L)
    val sb = StringBuilder()
    sb.append("配置版本：v").append(ver).append('\n')
    sb.append("映射表条目：").append(mapCount()).append('\n')
    if (pid > 0 && tm > 0) {
      val f = SimpleDateFormat("MM-dd HH:mm:ss", Locale.getDefault()).format(Date(tm))
      sb.append("QQ 心跳：PID ").append(pid).append(" · ").append(f)
      sb.append(" · quick=").append(p.getInt("quick", 0))
      sb.append(" · 读到版本 v").append(p.getInt("ver", 0))
    } else {
      sb.append("QQ 心跳：暂无\n")
      sb.append("请确认：LSPosed 启用 Mira → 作用域勾 QQ → 强杀 QQ 重开")
    }
    tv.text = sb.toString()
  }
  private fun mapCount(): Int = try {
    val s = assets.open("mapping.json").bufferedReader().use { it.readText() }
    JSONObject(s).length()
  } catch (t: Throwable) { 0 }
  private fun dp(v: Int) = (v * resources.displayMetrics.density + 0.5f).toInt()
}
EOF
python3 - <<'PY'
p = 'app/src/main/AndroidManifest.xml'
s = open(p).read()
if '<queries' not in s and '<application' in s:
  s = s.replace('<application', '    <queries>\n        <package android:name="com.tencent.mobileqq" />\n    </queries>\n\n    <application', 1)
  open(p, 'w').write(s)
  print('queries added')
else:
  print('queries skipped')
PY
echo "f4 ok"
