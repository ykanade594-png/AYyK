cat > app/src/main/java/com/mira/module/ConfigProvider.kt <<'EOF'
package com.mira.module

import android.content.*
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Binder
import android.os.Process
import org.json.JSONObject
import java.util.concurrent.atomic.AtomicLong

object Store {
  private const val P = "mira_cfg"
  private const val J = "json"
  private const val V = "ver"
  private val gen = AtomicLong(-1)
  private const val DEF = "{\"quickActions\":true,\"copyMessageText\":true,\"stashToDraft\":true}"

  private fun sp(c: Context) = c.applicationContext.getSharedPreferences(P, Context.MODE_PRIVATE)

  fun json(c: Context): String = sp(c).getString(J, DEF) ?: DEF
  fun ver(c: Context): Long { val v = sp(c).getLong(V, 0); gen.set(v); return v }
  fun getBool(c: Context, k: String, d: Boolean): Boolean =
    try { JSONObject(json(c)).optBoolean(k, d) } catch (_: Throwable) { d }
  fun putBool(c: Context, k: String, v: Boolean) {
    val o = try { JSONObject(json(c)) } catch (_: Throwable) { JSONObject() }
    o.put(k, v)
    val nv = gen.incrementAndGet()
    sp(c).edit().putString(J, o.toString()).putLong(V, nv).apply()
    try { c.applicationContext.contentResolver.notifyChange(Uri.parse("content://com.mira.module.config/config"), null) } catch (_: Throwable) {}
  }
}

class ConfigProvider : ContentProvider() {
  private fun isQQ(c: Context): Boolean {
    val uid = Binder.getCallingUid()
    if (uid == Process.myUid()) return true
    val pkgs = c.packageManager.getPackagesForUid(uid) ?: return false
    return pkgs.any { it == "com.tencent.mobileqq" }
  }
  override fun onCreate() = true
  override fun query(uri: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?): Cursor? {
    val c = context?.applicationContext ?: return null
    if (!isQQ(c)) return null
    return when (uri.path) {
      "/config" -> MatrixCursor(arrayOf("json")).apply { addRow(arrayOf<Any>(Store.json(c))) }
      "/meta" -> MatrixCursor(arrayOf("version")).apply { addRow(arrayOf<Any>(Store.ver(c))) }
      "/status" -> MatrixCursor(arrayOf("json","ts")).apply {
        val sp = c.getSharedPreferences("mira_st", Context.MODE_PRIVATE)
        addRow(arrayOf<Any>(sp.getString("j","") ?: "", sp.getLong("t",0L)))
      }
      else -> null
    }
  }
  override fun insert(uri: Uri, v: ContentValues?): Uri? {
    if (uri.path != "/status") return null
    val c = context?.applicationContext ?: return null
    if (!isQQ(c)) return null
    val j = v?.getAsString("json") ?: return null
    c.getSharedPreferences("mira_st", Context.MODE_PRIVATE).edit().putString("j", j).putLong("t", System.currentTimeMillis()).apply()
    return uri
  }
  override fun getType(uri: Uri): String = "application/json"
  override fun delete(uri: Uri, s: String?, a: Array<out String>?) = 0
  override fun update(uri: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
}
EOF

cat > app/src/main/java/com/mira/module/MainActivity.kt <<'EOF'
package com.mira.module

import android.app.Activity
import android.net.Uri
import android.os.Bundle
import android.view.ViewGroup
import android.widget.*
import org.json.JSONObject

class MainActivity : Activity() {
  private lateinit var info: TextView

  override fun onCreate(b: Bundle?) {
    super.onCreate(b)
    val root = LinearLayout(this).apply { orientation = LinearLayout.VERTICAL; setPadding(32, 48, 32, 32) }
    root.addView(TextView(this).apply { text = "Mira 模块"; textSize = 22f })
    listOf("quickActions" to "快捷操作总开关", "copyMessageText" to "复制消息全文", "stashToDraft" to "暂存到草稿栏").forEach { (k, label) ->
      val row = LinearLayout(this).apply { orientation = LinearLayout.HORIZONTAL }
      row.addView(TextView(this).apply { text = label }, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
      row.addView(Switch(this).apply {
        isChecked = Store.getBool(this@MainActivity, k, true)
        setOnCheckedChangeListener { _, v -> Store.putBool(this@MainActivity, k, v); refresh() }
      })
      root.addView(row)
    }
    root.addView(Button(this).apply { text = "刷新自检"; setOnClickListener { refresh() } })
    info = TextView(this).apply { textSize = 12f; setPadding(0, 24, 0, 24) }
    root.addView(info)
    setContentView(root)
    refresh()
  }

  override fun onResume() { super.onResume(); refresh() }

  private fun refresh() {
    val sb = StringBuilder()
    sb.append("配置版本: ${Store.ver(this)}\n")
    val mj = try { assets.open("mapping.json").bufferedReader().use { it.readText() } } catch (_: Throwable) { "{}" }
    val mo = try { JSONObject(mj) } catch (_: Throwable) { JSONObject() }
    sb.append("映射表条目: ${mo.length()}（0 为正常）\n\n")
    try {
      contentResolver.query(Uri.parse("content://com.mira.module.config/status"), null, null, null, null)?.use { c ->
        if (c.moveToFirst()) {
          val j = c.getString(0); val t = c.getLong(1)
          if (t > 0) sb.append("QQ 心跳: ${(System.currentTimeMillis() - t)/1000}s 前\n$j\n")
          else sb.append("QQ 心跳: 未收到\n")
        }
      }
    } catch (_: Throwable) { sb.append("读取心跳失败\n") }
    info.text = sb.toString()
  }
}
EOF
