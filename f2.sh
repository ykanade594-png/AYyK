#!/usr/bin/env bash
set -e
mkdir -p app/src/main/java/com/mira/module
cat > app/src/main/java/com/mira/module/ConfigProvider.kt <<'EOF'
package com.mira.module
import android.content.ContentProvider
import android.content.ContentUris
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.database.MatrixCursor
import android.net.Uri
import android.os.Binder
import android.os.Process
import org.json.JSONObject

object Store {
  const val AUTH = "com.mira.module.config"
  const val QQ = "com.tencent.mobileqq"
  const val P_CFG = "mira_cfg"
  const val P_ST = "mira_status"
  const val DEF = "{\"quickActions\":true,\"copyMessageText\":true,\"stashToDraft\":true}"
  fun cfg(c: Context) = c.getSharedPreferences(P_CFG, 0)
  fun st(c: Context) = c.getSharedPreferences(P_ST, 0)
  fun json(c: Context): String {
    val s = cfg(c).getString("json", null)
    return if (s.isNullOrEmpty()) DEF else s
  }
  fun ver(c: Context): Int = cfg(c).getInt("ver", 0)
  fun flag(c: Context, k: String): Boolean =
    try { JSONObject(json(c)).optBoolean(k, true) } catch (t: Throwable) { true }
  fun setBool(c: Context, k: String, v: Boolean) {
    try {
      val o = JSONObject(json(c))
      o.put(k, v)
      cfg(c).edit().putString("json", o.toString()).putInt("ver", ver(c) + 1).commit()
      c.contentResolver.notifyChange(Uri.parse("content://$AUTH/config"), null)
    } catch (t: Throwable) {}
  }
}

class ConfigProvider : ContentProvider() {
  private fun allow(): Boolean {
    val uid = Binder.getCallingUid()
    if (uid == Process.myUid()) return true
    try { if (callingPackage == Store.QQ) return true } catch (t: Throwable) {}
    try {
      val pm = context?.packageManager
      if (pm != null) {
        pm.getPackagesForUid(uid)?.forEach { if (it == Store.QQ) return true }
        if (pm.getNameForUid(uid) == Store.QQ) return true
      }
    } catch (t: Throwable) {}
    return false
  }
  override fun onCreate() = true
  override fun query(u: Uri, p: Array<out String>?, s: String?, a: Array<out String>?, o: String?): Cursor? {
    if (!allow()) throw SecurityException("Mira deny query uid=" + Binder.getCallingUid())
    val c = context ?: return null
    when (u.path?.trim('/')) {
      "config" -> {
        val m = MatrixCursor(arrayOf("json", "ver"), 1)
        m.addRow(arrayOf<Any>(Store.json(c), Store.ver(c)))
        return m
      }
      "meta" -> {
        val m = MatrixCursor(arrayOf("authority", "version"), 1)
        m.addRow(arrayOf<Any>(Store.AUTH, 1))
        return m
      }
      "status" -> {
        val p2 = Store.st(c)
        val m = MatrixCursor(arrayOf("pid", "time", "installed", "mappingCount", "quick", "ver"), 1)
        m.addRow(arrayOf<Any>(p2.getInt("pid", 0), p2.getLong("time", 0L),
          p2.getInt("installed", 0), p2.getInt("mappingCount", 0),
          p2.getInt("quick", 0), p2.getInt("ver", 0)))
        return m
      }
    }
    return null
  }
  override fun insert(u: Uri, v: ContentValues?): Uri? {
    if (!allow()) throw SecurityException("Mira deny insert uid=" + Binder.getCallingUid())
    val c = context ?: return null
    if (u.path?.trim('/') != "status") return null
    val vv = v ?: return null
    val e = Store.st(c).edit()
    e.putInt("pid", n(vv, "pid").toInt())
    e.putLong("time", n(vv, "time"))
    e.putInt("installed", n(vv, "installed").toInt())
    e.putInt("mappingCount", n(vv, "mappingCount").toInt())
    e.putInt("quick", n(vv, "quick").toInt())
    e.putInt("ver", n(vv, "ver").toInt())
    e.commit()
    return ContentUris.withAppendedId(u, 1L)
  }
  override fun delete(u: Uri, s: String?, a: Array<out String>?) = 0
  override fun update(u: Uri, v: ContentValues?, s: String?, a: Array<out String>?) = 0
  override fun getType(u: Uri): String? = null
  private fun n(v: ContentValues, k: String): Long =
    try { v.get(k)?.toString()?.trim()?.toLongOrNull() ?: 0L } catch (t: Throwable) { 0L }
}
EOF
echo "f2 ok"
