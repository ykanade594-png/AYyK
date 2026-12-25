#!/bin/bash
set -e
mkdir -p app/libs app/src/main/java/com/mira/module app/src/main/java/com/mira/module/hook app/src/main/res/values app/src/main/res/drawable app/src/main/assets

for u in "https://api.xposed.info/de/robv/android/xposed/api/82/api-82.jar" "https://repo1.maven.org/maven2/de/robv/android/xposed/api/82/api-82.jar"; do
  curl -fsSL --retry 2 -o app/libs/api-82.jar "$u" && break || true
done
test -s app/libs/api-82.jar

cat > settings.gradle.kts <<'EOF'
pluginManagement { repositories { google(); mavenCentral(); gradlePluginPortal() } }
dependencyResolutionManagement { repositoriesMode.set(RepositoriesMode.FAIL_ON_PROJECT_REPOS); repositories { google(); mavenCentral() } }
rootProject.name = "Mira"
include(":app")
EOF

cat > build.gradle.kts <<'EOF'
plugins {
  id("com.android.application") version "8.2.2" apply false
  id("org.jetbrains.kotlin.android") version "1.9.22" apply false
}
EOF

cat > gradle.properties <<'EOF'
org.gradle.jvmargs=-Xmx2048m -Dfile.encoding=UTF-8
android.useAndroidX=true
kotlin.code.style=official
EOF

cat > app/build.gradle.kts <<'EOF'
plugins { id("com.android.application"); id("org.jetbrains.kotlin.android") }
android {
  namespace = "com.mira.module"
  compileSdk = 34
  defaultConfig { applicationId = "com.mira.module"; minSdk = 33; targetSdk = 34; versionCode = 1; versionName = "0.1.0" }
  compileOptions { sourceCompatibility = JavaVersion.VERSION_17; targetCompatibility = JavaVersion.VERSION_17 }
  kotlinOptions { jvmTarget = "17" }
}
dependencies { compileOnly(files("libs/api-82.jar")) }
EOF

cat > app/src/main/AndroidManifest.xml <<'EOF'
<?xml version="1.0" encoding="utf-8"?>
<manifest xmlns:android="http://schemas.android.com/apk/res/android">
  <application android:label="@string/app_name" android:icon="@drawable/ic_launcher" android:theme="@android:style/Theme.Material.Light.NoActionBar">
    <activity android:name=".MainActivity" android:exported="true">
      <intent-filter>
        <action android:name="android.intent.action.MAIN"/>
        <category android:name="android.intent.category.LAUNCHER"/>
      </intent-filter>
    </activity>
    <provider android:name=".ConfigProvider" android:authorities="com.mira.module.config" android:exported="true"/>
    <meta-data android:name="xposedmodule" android:value="true"/>
    <meta-data android:name="xposeddescription" android:value="Mira 模块"/>
    <meta-data android:name="xposedminversion" android:value="82"/>
    <meta-data android:name="xposedscope" android:resource="@array/scope"/>
  </application>
</manifest>
EOF

cat > app/src/main/res/values/strings.xml <<'EOF'
<resources>
  <string name="app_name">Mira</string>
  <string-array name="scope"><item>com.tencent.mobileqq</item></string-array>
</resources>
EOF

cat > app/src/main/res/drawable/ic_launcher.xml <<'EOF'
<vector xmlns:android="http://schemas.android.com/apk/res/android" android:width="108dp" android:height="108dp" android:viewportWidth="108" android:viewportHeight="108">
  <path android:fillColor="#4A90D9" android:pathData="M0,0h108v108h-108z"/>
  <path android:fillColor="#FFF" android:pathData="M28,36h52v10h-52zM28,54h52v10h-52zM28,72h34v10h-34z"/>
</vector>
EOF

printf 'com.mira.module.hook.HookEntry\n' > app/src/main/assets/xposed_init
printf '{}\n' > app/src/main/assets/mapping.json
