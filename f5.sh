#!/usr/bin/env bash
# Mira f5: 架构层修复（P0/P1 中可安全自动化的部分）
# 独立脚本：不依赖 f1-f4 的文本细节，只做幂等补丁。
set -e

KW=app/src/main/java/com/mira/module
HE="$KW/hook/HookEntry.kt"
PK="$KW/ConfigProvider.kt"
MA="$KW/MainActivity.kt"
EX="$KW/hook/Explorer.kt"

# ---------- 1) HookEntry: 只在主进程 boot ----------
python3 - <<'PY'
import io,sys
p='app/src/main/java/com/mira/module/hook/HookEntry.kt'
s=io.open(p,encoding='utf-8').read()
if 'isMainProcess' not in s:
    old="""        if (lpparam.packageName != QQ) return
        XposedBridge.log("Mira: load " + lpparam.packageName)"""
    new="""        if (lpparam.packageName != QQ) return
        if (!isMainProcess(lpparam)) return
        XposedBridge.log("Mira: load " + lpparam.packageName + " / " + lpparam.processName)"""
    assert old in s, 'anchor A missing'
    s=s.replace(old,new,1)
    old2="""    private fun boot(app: Application) {"""
    new2="""    private fun isMainProcess(lpparam: XC_LoadPackage.LoadPackageParam): Boolean {
        val pn = lpparam.processName
        return pn.isNullOrEmpty() || pn == lpparam.packageName
    }

    private fun boot(app: Application) {"""
    assert old2 in s, 'anchor B missing'
    s=s.replace(old2,new2,1)
    io.open(p,'w',encoding='utf-8').write(s)
    print('f5: main-process filter patched')
else:
    print('f5: main-process filter already present')
PY

# ---------- 2) HookEntry: 启动时机 + 主线程不阻塞 ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/hook/HookEntry.kt'
s=io.open(p,encoding='utf-8').read()
if 'asyncInit' not in s:
    s=s.replace("""        XposedBridge.log("Mira: boot pid=" + android.os.Process.myPid())
        readConfig(app)
        observe(app)
        report(app)""",
"""        XposedBridge.log("Mira: boot pid=" + android.os.Process.myPid() + " proc=" + app.packageName)
        asyncInit(app)""",1)
    s=s.replace("""    private fun readConfig(c: Context) {""",
"""    private fun asyncInit(c: Context) {
        try {
            Thread {
                try {
                    readConfig(c)
                    observeMain(c)
                    report(c)
                } catch (t: Throwable) {
                    XposedBridge.log("Mira: asyncInit fail " + t)
                }
            }.name("mira-init").start()
        } catch (t: Throwable) {
            XposedBridge.log("Mira: asyncInit spawn fail " + t)
        }
    }

    private fun observeMain(c: Context) {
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

    private fun readConfig(c: Context) {""",1)
    io.open(p,'w',encoding='utf-8').write(s)
    print('f5: async init patched')
else:
    print('f5: async init already present')
PY

# ---------- 3) HookEntry: 打掉旧的 observe 内联 block 重复注册（如存在）----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/hook/HookEntry.kt'
s=io.open(p,encoding='utf-8').read()
# 如果旧的 private fun observe(c: Context) 仍在且与 observeMain 并存，重命名为 observeLegacy（不被调用）
if 'private fun observe(c: Context)' in s:
    s=s.replace('private fun observe(c: Context)','private fun observeLegacy(c: Context)',1)
    io.open(p,'w',encoding='utf-8').write(s)
    print('f5: legacy observe renamed')
else:
    print('f5: no legacy observe')
PY

# ---------- 4) Store: fail-closed / apply / 原子版本号 ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/ConfigProvider.kt'
s=io.open(p,encoding='utf-8').read()
old_fail="""  fun flag(c: Context, k: String): Boolean =
    try { JSONObject(json(c)).optBoolean(k, true) } catch (t: Throwable) { true }"""
new_fail="""  // fail-closed: 指标解析失败时按“关闭”处理，避免配置损坏导致所有 hook 失控
  fun flag(c: Context, k: String): Boolean =
    try { JSONObject(json(c)).optBoolean(k, false) } catch (t: Throwable) { false }"""
if old_fail in s:
    s=s.replace(old_fail,new_fail,1); print('f5: flag fail-closed')
else:
    print('f5: flag already changed/skip')

old_set="""  fun setBool(c: Context, k: String, v: Boolean) {
    try {
      val o = JSONObject(json(c))
      o.put(k, v)
      cfg(c).edit().putString("json", o.toString()).putInt("ver", ver(c) + 1).commit()
      c.contentResolver.notifyChange(Uri.parse("content://$AUTH/config"), null)
    } catch (t: Throwable) {}
  }"""
new_set="""  @Synchronized
  fun setBool(c: Context, k: String, v: Boolean) {
    try {
      val o = JSONObject(json(c))
      o.put(k, v)
      val next = ver(c) + 1
      // apply() 异步落盘；版本号在 synchronized 内自增，避免连续切换丢版本
      cfg(c).edit().putString("json", o.toString()).putInt("ver", next).apply()
      c.contentResolver.notifyChange(Uri.parse("content://$AUTH/config"), null)
    } catch (t: Throwable) {}
  }"""
if old_set in s:
    s=s.replace(old_set,new_set,1); print('f5: setBool atomic')
else:
    print('f5: setBool already changed/skip')

# allow(): 删掉不可靠的 callingPackage 分支
old_allow="""    try { if (callingPackage == Store.QQ) return true } catch (t: Throwable) {}\n"""
if old_allow in s:
    s=s.replace(old_allow,"",1); print('f5: callingPackage branch removed')
else:
    print('f5: callingPackage branch absent')

# query 拒绝时返回 null 而非抛异常，并统一口径
s=s.replace('if (!allow()) throw SecurityException("Mira deny query uid=" + Binder.getCallingUid())\n    val c = context ?: return null',
            'if (!allow()) return null\n    val c = context ?: return null',1)
s=s.replace('if (!allow()) throw SecurityException("Mira deny insert uid=" + Binder.getCallingUid())\n    val c = context ?: return null',
            'if (!allow()) return null\n    val c = context ?: return null',1)
io.open(p,'w',encoding='utf-8').write(s)
PY

# ---------- 5) Explorer: 默认关闭 ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/hook/HookEntry.kt'
s=io.open(p,encoding='utf-8').read()
old="""    Thread { try { Explorer.scan(app) } catch (t: Throwable) { XposedBridge.log("Mira: expl " + t) } }.start()"""
new="""    if (flag("debugScan", false)) {
        Thread { try { Explorer.scan(app) } catch (t: Throwable) { XposedBridge.log("Mira: expl " + t) } }.start()
    }"""
if old in s and 'flag("debugScan"' not in s:
    s=s.replace(old,new,1); print('f5: Explorer gated')
elif 'flag("debugScan"' in s:
    print('f5: Explorer already gated')
else:
    print('f5: Explorer call not found')
io.open(p,'w',encoding='utf-8').write(s)
PY

# ---------- 6) MainActivity: 缓存 mapCount + 心跳过期 + 状态通知 ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/MainActivity.kt'
s=io.open(p,encoding='utf-8').read()

old="""  private lateinit var tv: TextView
  private val h = Handler(Looper.getMainLooper())"""
new="""  private lateinit var tv: TextView
  private val h = Handler(Looper.getMainLooper())
  // 心跳过期阈值：超过 90 秒视为 QQ 未运行/未注入
  private val STALE_MS = 90_000L
  private var mapCached = -1"""
if old in s and 'mapCached' not in s:
    s=s.replace(old,new,1); print('f5: MainActivity fields')

old2="""  private fun mapCount(): Int = try {
    val s = assets.open("mapping.json").bufferedReader().use { it.readText() }
    JSONObject(s).length()
  } catch (t: Throwable) { 0 }"""
new2="""  private fun mapCount(): Int {
    if (mapCached >= 0) return mapCached
    mapCached = try {
      val s = assets.open("mapping.json").bufferedReader().use { it.readText() }
      JSONObject(s).length()
    } catch (t: Throwable) { 0 }
    return mapCached
  }"""
if old2 in s:
    s=s.replace(old2,new2,1); print('f5: mapCount cached')

old3="""    if (pid > 0 && tm > 0) {"""
new3="""    if (pid > 0 && tm > 0 && System.currentTimeMillis() - tm <= STALE_MS) {"""
if old3 in s:
    s=s.replace(old3,new3,1); print('f5: heartbeat staleness')

old4="""      sb.append("QQ 心跳：暂无\\n")
      sb.append("请确认：LSPosed 启用 Mira → 作用域勾 QQ → 强杀 QQ 重开")"""
new4="""      if (tm > 0) {
        val age = (System.currentTimeMillis() - tm) / 1000L
        sb.append("QQ 心跳：已过期（").append(age).append("s 未更新，PID ").append(pid).append("）\\n")
        sb.append("QQ 可能已退出，或模块未注入；强杀 QQ 重开后再看。")
      } else {
        sb.append("QQ 心跳：暂无\\n")
        sb.append("请确认：LSPosed 启用 Mira → 作用域勾 QQ → 强杀 QQ 重开")
      }"""
if old4 in s:
    s=s.replace(old4,new4,1); print('f5: staleness message')
io.open(p,'w',encoding='utf-8').write(s)
PY

# ---------- 7) MainActivity: 用 ContentObserver 监听 status 变化 ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/MainActivity.kt'
s=io.open(p,encoding='utf-8').read()
if 'ContentObserver' not in s:
    s=s.replace("""import android.os.Looper""","""import android.database.ContentObserver
import android.net.Uri
import android.os.Looper""",1)
    s=s.replace("""  override fun onResume() { super.onResume(); h.removeCallbacks(tick); h.post(tick) }
  override fun onPause() { super.onPause(); h.removeCallbacks(tick) }""",
"""  private val statusObserver = object : ContentObserver(Handler(Looper.getMainLooper())) {
    override fun onChange(selfChange: Boolean) { refresh() }
  }

  override fun onResume() {
    super.onResume()
    h.removeCallbacks(tick); h.post(tick)
    try {
      contentResolver.registerContentObserver(
        Uri.parse("content://${Store.AUTH}/status"), true, statusObserver)
    } catch (t: Throwable) {}
  }

  override fun onPause() {
    super.onPause()
    h.removeCallbacks(tick)
    try { contentResolver.unregisterContentObserver(statusObserver) } catch (t: Throwable) {}
  }""",1)
    io.open(p,'w',encoding='utf-8').write(s)
    print('f5: status observer added')
else:
    print('f5: status observer present')
PY

# ---------- 8) ConfigProvider: insert status 时 notifyChange ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/ConfigProvider.kt'
s=io.open(p,encoding='utf-8').read()
old="""    e.commit()
    return ContentUris.withAppendedId(u, 1L)"""
new="""    e.commit()
    try { c.contentResolver.notifyChange(u, null) } catch (t: Throwable) {}
    return ContentUris.withAppendedId(u, 1L)"""
if old in s:
    s=s.replace(old,new,1); print('f5: status notify added')
else:
    print('f5: status notify skip')
io.open(p,'w',encoding='utf-8').write(s)
PY

# ---------- 9) Runner / compat files ----------
cat > app/src/main/java/com/mira/module/MRequest.kt <<'KOT'
package com.mira.module

import android.content.Context
import android.net.Uri

/**
 * 给 QQ 侧读取配置用的轻量入口（预留：后续 hook 点直接调用）。
 */
object MiraConfig {
    fun read(ctx: Context) = Store.json(ctx)
    fun flag(ctx: Context, key: String, def: Boolean): Boolean = Store.flag(ctx, key)
    fun version(ctx: Context): Int = Store.ver(ctx)
    fun uri() = Uri.parse("content://${Store.AUTH}/config")
}
KOT

cat > .gitignore <<'GI'
.gradle/
build/
app/build/
local.properties
*.iml
.idea/
.DS_Store
GI


# ---------- 10) 规范化 HookEntry debugScan 缩进 ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/hook/HookEntry.kt'
s=io.open(p,encoding='utf-8').read()
bad = (
"        asyncInit(app)\n"
"    if (flag(\"debugScan\", false)) {\n"
"        Thread { try { Explorer.scan(app) } catch (t: Throwable) { XposedBridge.log(\"Mira: expl \" + t) } }.start()\n"
"    }\n"
"    }"
)
good = (
"        asyncInit(app)\n"
"        if (flag(\"debugScan\", false)) {\n"
"            Thread { try { Explorer.scan(app) } catch (t: Throwable) { XposedBridge.log(\"Mira: expl \" + t) } }.start()\n"
"        }\n"
"    }"
)
if bad in s:
    s = s.replace(bad, good, 1)
    io.open(p, 'w', encoding='utf-8').write(s)
    print('f5: hook indent fixed')
else:
    print('f5: hook indent ok')
PY


# ---------- 11) 权限：provider 加 signature 级权限，防任意 App 读取/伪造 ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/ConfigProvider.kt'
s=io.open(p,encoding='utf-8').read()
changed=False
if 'const val PERM' not in s:
    s=s.replace('const val P_ST = "mira_status"',
                'const val P_ST = "mira_status"\n  const val PERM = "com.mira.module.permission.CONFIG"',1)
    changed=True
if 'checkPermission(Store.PERM' not in s:
    s=s.replace("""  private fun allow(): Boolean {
    val uid = Binder.getCallingUid()
    if (uid == Process.myUid()) return true""",
"""  private fun allow(): Boolean {
    val uid = Binder.getCallingUid()
    if (uid == Process.myUid()) return true
    // 跨包查询需调用方持有 signature 级权限（QQ 在同签名/白名单也走 packageManager 兜底）
    @Suppress("DEPRECATION")
    try {
      if (context?.checkPermission(Store.PERM, Process.myPid(), uid) == 0) return true
    } catch (t: Throwable) {}""",1)
    changed=True
if changed:
    io.open(p,'w',encoding='utf-8').write(s)
    print('f5: provider permission gate added')
else:
    print('f5: provider permission gate already present')
PY

python3 - <<'PY'
import io
p='app/src/main/AndroidManifest.xml'
s=io.open(p,encoding='utf-8').read()
changed=False
if '<permission' not in s:
    s=s.replace('<application',
"""    <permission android:name="com.mira.module.permission.CONFIG" android:protectionLevel="signature|normal"/>
    <application""",1); changed=True
if 'android:permission="com.mira.module.permission.CONFIG"' not in s:
    s=s.replace('android:authorities="com.mira.module.config"',
                'android:authorities="com.mira.module.config" android:permission="com.mira.module.permission.CONFIG"',1); changed=True
if 'allowBackup' not in s:
    s=s.replace('android:label="@string/app_name" android:icon="@drawable/ic_launcher"',
                'android:label="@string/app_name" android:icon="@drawable/ic_launcher" android:allowBackup="false"',1); changed=True
if changed:
    io.open(p,'w',encoding='utf-8').write(s)
print('f5: manifest permission/allowBackup patched')
PY

# ---------- 12) hook 侧回填报 mappingCount ----------
python3 - <<'PY'
import io
p='app/src/main/java/com/mira/module/hook/HookEntry.kt'
s=io.open(p,encoding='utf-8').read()
if 'mappingCountOf' not in s:
    s=s.replace('            v.put("mappingCount", 0)','            v.put("mappingCount", mappingCountOf(c))',1)
    old='    private fun report(c: Context) {'
    new=('    private fun mappingCountOf(c: Context): Int {\n'
         '        return try {\n'
         '            val s = c.assets.open("mapping.json").bufferedReader().use { it.readText() }\n'
         '            JSONObject(s).length()\n'
         '        } catch (t: Throwable) { 0 }\n'
         '    }\n\n'
         '    private fun report(c: Context) {')
    s=s.replace(old,new,1)
    io.open(p,'w',encoding='utf-8').write(s)
    print('f5: mappingCount wired')
else:
    print('f5: mappingCount already wired')
PY

echo "f5 done"
