#!/usr/bin/env bash
set -e
mkdir -p app/src/main/java/com/mira/module/hook
cat > app/src/main/java/com/mira/module/hook/HookEntry.kt <<'KOTLIN_EOF'
package com.mira.module.hook

import android.app.AndroidAppHelper
import android.app.Application
import android.content.ContentValues
import android.content.Context
import android.database.ContentObserver
import android.net.Uri
import android.os.Handler
import android.os.Looper
import de.robv.android.xposed.IXposedHookLoadPackage
import de.robv.android.xposed.XC_MethodHook
import de.robv.android.xposed.XC_MethodHook.MethodHookParam
import de.robv.android.xposed.XposedBridge
import de.robv.android.xposed.callbacks.XC_LoadPackage
import org.json.JSONObject

class HookEntry : IXposedHookLoadPackage {

    private val QQ = "com.tencent.mobileqq"
    private val AUTH = "com.mira.module.config"

    @Volatile private var started = false
    @Volatile private var cfgJson = "{}"
    @Volatile private var cfgVer = 0

    override fun handleLoadPackage(lpparam: XC_LoadPackage.LoadPackageParam) {
        if (lpparam.packageName != QQ) return
        XposedBridge.log("Mira: load " + lpparam.packageName)
        try {
            val hook = object : XC_MethodHook() {
                override fun afterHookedMethod(param: MethodHookParam) {
                    val o = param.thisObject
                    if (o is Application) boot(o)
                }
            }
            XposedBridge.hookAllMethods(Application::class.java, "attachBaseContext", hook)
        } catch (t: Throwable) {
            XposedBridge.log("Mira: hook attach fail " + t)
        }
        try {
            val h = Handler(Looper.getMainLooper())
            var n = 0
            val r = object : Runnable {
                override fun run() {
                    if (started) return
                    val a = AndroidAppHelper.currentApplication()
                    if (a != null) boot(a)
                    else if (++n < 30) h.postDelayed(this, 300)
                }
            }
            h.postDelayed(r, 300)
        } catch (t: Throwable) {
            XposedBridge.log("Mira: fallback fail " + t)
        }
    }

    private fun boot(app: Application) {
        synchronized(this) {
            if (started) return
            started = true
        }
        XposedBridge.log("Mira: boot pid=" + android.os.Process.myPid())
        readConfig(app)
        observe(app)
        report(app)
    }

    private fun readConfig(c: Context) {
        try {
            val cur = c.contentResolver.query(
                Uri.parse("content://$AUTH/config"), null, null, null, null
            )
            if (cur != null) {
                try {
                    if (cur.moveToFirst()) {
                        val ij = cur.getColumnIndex("json")
                        val iv = cur.getColumnIndex("ver")
                        val j = if (ij >= 0) cur.getString(ij)
                        else if (cur.columnCount > 0) cur.getString(0) else null
                        if (j != null && j.length > 0) cfgJson = j
                        if (iv >= 0) cfgVer = cur.getInt(iv)
                    }
                } finally {
                    cur.close()
                }
            }
        } catch (t: Throwable) {
            XposedBridge.log("Mira: readConfig fail " + t)
        }
        XposedBridge.log(
            "Mira: config ver=" + cfgVer +
            " quick=" + flag("quickActions", true) +
            " copy=" + flag("copyMessageText", true)
        )
    }

    private fun flag(k: String, d: Boolean): Boolean {
        return try {
            JSONObject(cfgJson).optBoolean(k, d)
        } catch (t: Throwable) {
            d
        }
    }

    private fun observe(c: Context) {
        try {
            c.contentResolver.registerContentObserver(
                Uri.parse("content://$AUTH/config"), true,
                object : ContentObserver(Handler(Looper.getMainLooper())) {
                    override fun onChange(selfChange: Boolean) {
                        XposedBridge.log("Mira: config changed")
                        readConfig(c)
                        report(c)
                    }
                }
            )
        } catch (t: Throwable) {
            XposedBridge.log("Mira: observe fail " + t)
        }
    }

    private fun report(c: Context) {
        try {
            val v = ContentValues()
            v.put("pid", android.os.Process.myPid())
            v.put("time", System.currentTimeMillis())
            v.put("installed", 1)
            v.put("mappingCount", 0)
            v.put("quick", if (flag("quickActions", true)) 1 else 0)
            v.put("ver", cfgVer)
            c.contentResolver.insert(Uri.parse("content://$AUTH/status"), v)
            XposedBridge.log("Mira: status sent")
        } catch (t: Throwable) {
            XposedBridge.log("Mira: report fail " + t)
        }
    }
}
KOTLIN_EOF
echo "f3 ok"
cat > app/src/main/java/com/mira/module/hook/Explorer.kt <<'EOF'
package com.mira.module.hook
import android.content.Context
import android.database.sqlite.SQLiteDatabase
import de.robv.android.xposed.XposedBridge
import java.io.File

object Explorer {
  fun scan(c: Context) {
    try {
      val base = c.filesDir.parentFile ?: return
      XposedBridge.log("Mira: base=" + base.absolutePath)
      val top = base.listFiles() ?: return
      for (f in top) XposedBridge.log("Mira: " + (if (f.isDirectory) "D" else "F") + " " + f.name)
      val dbs = ArrayList<File>()
      collect(base, dbs, 0)
      XposedBridge.log("Mira: dbs=" + dbs.size)
      var n = 0
      for (f in dbs) {
        if (n++ >= 12) break
        XposedBridge.log("Mira: db " + f.absolutePath.substring(base.absolutePath.length) + " " + f.length())
        dump(f)
      }
    } catch (t: Throwable) {
      XposedBridge.log("Mira: scan fail " + t)
    }
  }
  private fun collect(dir: File, out: MutableList<File>, depth: Int) {
    if (depth > 4) return
    try {
      val list = dir.listFiles() ?: return
      for (f in list) {
        if (f.isDirectory) collect(f, out, depth + 1)
        else {
          val n = f.name.lowercase()
          if (n.endsWith(".db") || n.endsWith(".sqlite")) out.add(f)
        }
      }
    } catch (t: Throwable) {}
  }
  private fun dump(f: File) {
    var db: SQLiteDatabase? = null
    try {
      db = SQLiteDatabase.openDatabase(f.absolutePath, null, SQLiteDatabase.OPEN_READONLY)
      val cur = db.rawQuery("SELECT name FROM sqlite_master WHERE type='table'", null)
      val sb = StringBuilder()
      var k = 0
      while (cur.moveToNext() && k < 20) {
        if (sb.isNotEmpty()) sb.append(',')
        sb.append(cur.getString(0))
        k++
      }
      cur.close()
      XposedBridge.log("Mira: tb[" + f.name + "]=" + sb)
    } catch (t: Throwable) {
      XposedBridge.log("Mira: fail " + f.name + " " + t.message)
    } finally {
      try { db?.close() } catch (t: Throwable) {}
    }
  }
}
EOF
python3 - <<'PY'
p = 'app/src/main/java/com/mira/module/hook/HookEntry.kt'
s = open(p).read()
if 'Explorer.scan' not in s:
  s = s.replace('report(app)', 'report(app)\n    Thread { try { Explorer.scan(app) } catch (t: Throwable) { XposedBridge.log("Mira: expl " + t) } }.start()', 1)
  open(p, 'w').write(s)
  print('patched')
else:
  print('already')
PY
echo "f5 ok"
