cat > app/src/main/java/com/mira/module/hook/HookEntry.kt <<'EOF'
package com.mira.module.hook

import android.app.AlertDialog
import android.app.Application
import android.content.*
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.util.Log as ALog
import android.view.View
import android.widget.Toast
import de.robv.android.xposed.*
import de.robv.android.xposed.XC_MethodHook.MethodHookParam
import de.robv.android.xposed.callbacks.XC_LoadPackage
import org.json.JSONObject
import java.io.File
import java.util.zip.ZipFile

object MLog {
  private const val T = "Mira"
  @Volatile private var dir: File? = null
  fun init(d: File) { dir = d; d.mkdirs() }
  fun i(tag: String, m: String) { ALog.i("$T/$tag", m); f("I", tag, m) }
  fun w(tag: String, m: String) { ALog.w("$T/$tag", m); f("W", tag, m) }
  fun e(tag: String, m: String, t: Throwable? = null) { ALog.e("$T/$tag", "$m ${t?.message ?: ""}"); f("E", tag, m) }
  private fun f(l: String, tag: String, m: String) {
    try { dir?.let { File(it, "mira.log").appendText("$l/$tag: $m\n") } } catch (_: Throwable) {}
  }
}

object CB {
  private val CU = Uri.parse("content://com.mira.module.config/config")
  @Volatile var quick = true
  fun load(c: Context) {
    try {
      c.contentResolver.query(CU, null, null, null, null)?.use { cur ->
        if (cur.moveToFirst()) {
          val o = JSONObject(cur.getString(0) ?: "{}")
          quick = o.optBoolean("quickActions", true)
          MLog.i("CB", "config loaded quick=$quick")
        }
      }
    } catch (t: Throwable) { MLog.w("CB", "load fail ${t.message}") }
  }
  fun watch(c: Context) {
    try {
      c.contentResolver.registerContentObserver(CU, true, object : ContentObserver(Handler(Looper.getMainLooper())) {
        override fun onChange(s: Boolean, u: Uri?) {
          load(c)
          MLog.i("CB", "config changed quick=$quick")
        }
      })
    } catch (_: Throwable) {}
  }
}

class HookEntry : IXposedHookLoadPackage {
  override fun handleLoadPackage(lpp: XC_LoadPackage.LoadPackageParam) {
    if (lpp.packageName != "com.tencent.mobileqq" || !lpp.isFirstApplication) return
    try {
      XposedHelpers.findAndHookMethod(Application::class.java, "attachBaseContext", Context::class.java, object : XC_MethodHook() {
        override fun afterHookedMethod(p: MethodHookParam) {
          try {
            val app = p.thisObject as Application
            val ctx = p.args[0] as Context
            boot(app, ctx, lpp)
          } catch (t: Throwable) { ALog.e("Mira", "boot fail", t) }
        }
      })
    } catch (t: Throwable) { ALog.e("Mira", "hook fail", t) }
  }

  private fun boot(app: Application, ctx: Context, lpp: XC_LoadPackage.LoadPackageParam) {
    MLog.init(File(ctx.filesDir, "mira_logs"))
    MLog.i("Entry", "Mira 启动 pid=${Process.myPid()}")
    val mapping = readAsset(lpp, app, "mapping.json")?.let { try { JSONObject(it) } catch (_: Throwable) { null } } ?: JSONObject()
    MLog.i("Entry", "mapping entries=${mapping.length()}")
    CB.load(ctx)
    var installed = 0
    if (CB.quick && mapping.length() > 0) {
      listOf("entry.conversation.longPress", "entry.chat.message.longPress").forEach { k ->
        if (hookFrom(mapping, k, lpp.classLoader)) installed++
      }
    } else {
      MLog.w("Entry", "映射为空或关闭，静默停用")
    }
    report(ctx, installed, mapping.length())
    CB.watch(ctx)
  }

  private fun readAsset(lpp: XC_LoadPackage.LoadPackageParam, app: Application, name: String): String? {
    try {
      val path = lpp.modulePath
      if (!path.isNullOrEmpty()) {
        ZipFile(path).use { z ->
          val e = z.getEntry("assets/$name") ?: return@use null
          z.getInputStream(e).bufferedReader().use { it.readText() }
        }?.let { return it }
      }
    } catch (_: Throwable) {}
    return try {
      app.createPackageContext("com.mira.module", Context.CONTEXT_IGNORE_SECURITY).assets.open(name).bufferedReader().use { it.readText() }
    } catch (_: Throwable) { null }
  }

  private fun hookFrom(m: JSONObject, key: String, cl: ClassLoader): Boolean {
    return try {
      val arr = m.optJSONArray(key) ?: return false
      val o = arr.optJSONObject(0) ?: return false
      val clsName = o.optString("class").removePrefix("L").removeSuffix(";").replace('/', '.')
      val mn = o.optString("method")
      val clazz = Class.forName(clsName, false, cl)
      val method = clazz.declaredMethods.firstOrNull { it.name == mn } ?: return false
      XposedBridge.hookMethod(method, object : XC_MethodHook() {
        override fun afterHookedMethod(p: MethodHookParam) {
          try {
            if (!CB.quick) return
            val v = (p.args.orEmpty() + listOfNotNull(p.thisObject)).firstOrNull { it is View } as? View ?: return
            val txt = p.args.orEmpty().firstOrNull { it is String && it.length > 2 } as? String
            showMenu(v, txt)
          } catch (t: Throwable) { MLog.e("Hook", "cb error", t) }
        }
      })
      MLog.i("Hook", "hooked $clsName#$mn")
      true
    } catch (t: Throwable) { MLog.e("Hook", "hook error", t); false }
  }

  private fun showMenu(v: View, txt: String?) {
    val ctx = v.context
    val items = mutableListOf<Pair<String, () -> Unit>>()
    if (!txt.isNullOrEmpty()) {
      items += "复制消息全文" to {
        (ctx.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager).setPrimaryClip(ClipData.newPlainText("mira", txt))
      }
      items += "暂存到草稿箱" to {
        Toast.makeText(ctx, "已暂存: ${txt.take(10)}", Toast.LENGTH_SHORT).show()
      }
    }
    if (items.isEmpty()) return
    AlertDialog.Builder(ctx).setTitle("快捷操作").setItems(items.map { it.first }.toTypedArray()) { _, i -> items[i].second() }.show()
  }

  private fun report(ctx: Context, installed: Int, mappingCount: Int) {
    try {
      val o = JSONObject().put("pid", Process.myPid()).put("installed", installed).put("mappingCount", mappingCount).put("quick", CB.quick)
      ctx.contentResolver.insert(Uri.parse("content://com.mira.module.config/status"), ContentValues().apply { put("json", o.toString()) })
    } catch (t: Throwable) { MLog.w("Entry", "report fail ${t.message}") }
  }
}
EOF
