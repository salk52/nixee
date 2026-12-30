package com.example.lumen

import android.content.Intent
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.Drawable
import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream

class MainActivity : FlutterActivity() {
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A photo frame should never time out its screen while Nixee is open.
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        registerReceiver(screenOnReceiver, android.content.IntentFilter(Intent.ACTION_SCREEN_ON))
    }

    private var channel: MethodChannel? = null
    private val screenOnReceiver = object : android.content.BroadcastReceiver() {
        // The remote's Power key (or anything else) woke the device: tell Dart to stop "sleeping".
        override fun onReceive(c: android.content.Context?, i: Intent?) {
            channel?.invokeMethod("woke", null)
        }
    }

    // Registered for the activity's whole life: the activity is stopped while the screen is off.
    override fun onDestroy() {
        try { unregisterReceiver(screenOnReceiver) } catch (e: Exception) {}
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lumen/frame")
        channel!!.setMethodCallHandler { call, result ->
                when (call.method) {
                    // value in 0..1, or negative to restore the system brightness
                    "setBrightness" -> {
                        val v = (call.arguments as Number).toFloat()
                        val lp = window.attributes
                        lp.screenBrightness =
                            if (v < 0) WindowManager.LayoutParams.BRIGHTNESS_OVERRIDE_NONE else v
                        window.attributes = lp
                        result.success(null)
                    }
                    // Truly switch the panel backlight off (window brightness 0 still glows
                    // on this hardware). Needs root (the frame is a userdebug build) or
                    // writable sysfs; quietly does nothing if neither is available.
                    "screenOff", "screenOn" -> {
                        val off = call.method == "screenOff"
                        // Real Android sleep (display OFF, not a dim backlight). An app can't
                        // do that itself (DEVICE_POWER is signature-only), so ask the root
                        // helper /system/bin/lumen-ctl.sh, which watches this file.
                        val ok = try {
                            java.io.FileWriter("/dev/lumen_ctl", false).use {
                                it.write((if (off) "sleep " else "wake ") + System.nanoTime())
                            }
                            true
                        } catch (e: Exception) { false }
                        result.success(ok)
                    }
                    // PIR motion sensor: one byte, 1 while movement is detected, 0 otherwise.
                    // Returns -1 if the frame has no sensor or it can't be read.
                    "readMotion" -> {
                        val v = try {
                            java.io.FileInputStream("/dev/motion0").use { it.read() }
                        } catch (e: Exception) {
                            -1
                        }
                        result.success(v)
                    }
                    // Storage, memory and device facts for Settings → Storage & stats.
                    // Runs off the UI thread: walking the cache folder can take a moment.
                    "frameInfo" -> {
                        Thread {
                            val info = try {
                                frameInfo()
                            } catch (e: Exception) {
                                mapOf("error" to (e.message ?: "failed"))
                            }
                            runOnUiThread { result.success(info) }
                        }.start()
                    }
                    // Other launchable apps (Nixee is the home app, so this is the way out).
                    "listApps" -> {
                        val pm = packageManager
                        val query = Intent(Intent.ACTION_MAIN).addCategory(Intent.CATEGORY_LAUNCHER)
                        val apps = pm.queryIntentActivities(query, 0)
                            .filter { it.activityInfo.packageName != packageName }
                            .map { ri ->
                                mapOf(
                                    "package" to ri.activityInfo.packageName,
                                    "activity" to ri.activityInfo.name,
                                    "label" to ri.loadLabel(pm).toString(),
                                    "icon" to iconPng(ri.loadIcon(pm)),
                                )
                            }
                            .sortedBy { (it["label"] as String).lowercase() }
                        result.success(apps)
                    }
                    "launchApp" -> {
                        val args = call.arguments as Map<*, *>
                        try {
                            startActivity(
                                Intent(Intent.ACTION_MAIN)
                                    .addCategory(Intent.CATEGORY_LAUNCHER)
                                    .setClassName(args["package"] as String, args["activity"] as String)
                                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_RESET_TASK_IF_NEEDED)
                            )
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("launch", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun sh(script: String): String? {
        for (cmd in listOf(arrayOf("su", "0", "sh", "-c", script), arrayOf("su", "-c", script), arrayOf("sh", "-c", script))) {
            try {
                val p = ProcessBuilder(*cmd).redirectErrorStream(true).start()
                val out = p.inputStream.bufferedReader().readText()
                if (p.waitFor() == 0) return out
            } catch (e: Exception) {
            }
        }
        return null
    }

    /** off = true: remember each backlight's level, then set it to 0 and power the panel down. */
    private fun backlight(off: Boolean): Boolean {
        val prefs = getSharedPreferences("backlight", MODE_PRIVATE)
        if (off) {
            val out = sh(
                "for d in /sys/class/backlight/*; do " +
                    "echo \"\$d \$(cat \$d/brightness) \$(cat \$d/max_brightness)\"; " +
                    "echo 0 > \$d/brightness; " +
                    "[ -e \$d/bl_power ] && echo 4 > \$d/bl_power; " +
                    "done; true"
            ) ?: return false
            val e = prefs.edit()
            for (line in out.lines()) {
                val t = line.trim().split(" ")
                if (t.size == 3 && t[0].startsWith("/sys/")) {
                    // Never "remember" 0 (e.g. a second off call): fall back to max.
                    val v = t[1].toIntOrNull()?.takeIf { it > 0 } ?: prefs.getInt(t[0], 0).takeIf { it > 0 } ?: t[2].toIntOrNull() ?: 255
                    e.putInt(t[0], v)
                }
            }
            e.apply()
            return true
        }
        val cmds = StringBuilder()
        for ((path, v) in prefs.all) {
            if (v is Int && path.startsWith("/sys/")) {
                cmds.append("[ -e $path/bl_power ] && echo 0 > $path/bl_power; echo $v > $path/brightness; ")
            }
        }
        cmds.append("true")
        return sh(cmds.toString()) != null
    }

    private fun dirSize(f: java.io.File?): Long {
        if (f == null || !f.exists()) return 0
        if (f.isFile) return f.length()
        return f.listFiles()?.sumOf { dirSize(it) } ?: 0
    }

    private fun frameInfo(): Map<String, Any?> {
        val stat = android.os.StatFs(filesDir.absolutePath)
        val am = getSystemService(ACTIVITY_SERVICE) as android.app.ActivityManager
        val mem = android.app.ActivityManager.MemoryInfo().also { am.getMemoryInfo(it) }
        val pkg = packageManager.getPackageInfo(packageName, 0)
        val dataDir = java.io.File(applicationInfo.dataDir)
        return mapOf(
            "storageTotal" to stat.blockCountLong * stat.blockSizeLong,
            "storageFree" to stat.availableBlocksLong * stat.blockSizeLong,
            "cacheBytes" to dirSize(cacheDir),
            "googleBytes" to dirSize(java.io.File(filesDir, "google")),
            "appBytes" to dirSize(dataDir), // everything Nixee keeps (includes the two above)
            "ramTotal" to mem.totalMem,
            "ramAvail" to mem.availMem,
            "uptimeMs" to android.os.SystemClock.elapsedRealtime(),
            "android" to android.os.Build.VERSION.RELEASE,
            "model" to android.os.Build.MODEL,
            "version" to pkg.versionName,
        )
    }

    private fun iconPng(d: Drawable): ByteArray {
        val size = 96
        val bmp = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888)
        d.setBounds(0, 0, size, size)
        d.draw(Canvas(bmp))
        val out = ByteArrayOutputStream()
        bmp.compress(Bitmap.CompressFormat.PNG, 100, out)
        bmp.recycle()
        return out.toByteArray()
    }
}
