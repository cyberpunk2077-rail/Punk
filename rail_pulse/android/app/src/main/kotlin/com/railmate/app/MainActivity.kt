package com.railmate.app

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest

/**
 * Rail Mate's own updates (see lib/services/app_update.dart): downloads the
 * new APK from Rail Mate's website into the app's cache, checks it against the
 * SHA-256 the website gives, and hands it to Android's installer. Android only
 * installs it over this app when it is signed with the same key.
 */
class MainActivity : FlutterActivity() {
    private val main = Handler(Looper.getMainLooper())

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "rail_mate/update")
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                // Phones that cannot run 64-bit apps take the "older phones" APK.
                "is64" -> result.success(Build.SUPPORTED_64_BIT_ABIS.isNotEmpty())
                "canInstall" -> result.success(Build.VERSION.SDK_INT < 26 || packageManager.canRequestPackageInstalls())
                "allowInstall" -> {
                    if (Build.VERSION.SDK_INT >= 26) {
                        startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
                    }
                    result.success(null)
                }
                "download" -> {
                    val url = call.argument<String>("url")
                    val sha256 = call.argument<String>("sha256")
                    if (url == null || !url.startsWith("https://") && !url.startsWith("http://")) {
                        result.error("bad_url", null, null)
                    } else {
                        download(channel, url, sha256, result)
                    }
                }
                "install" -> {
                    val path = call.argument<String>("path")
                    if (path == null || !File(path).exists()) result.error("missing", null, null)
                    else {
                        install(File(path))
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
    }

    /**
     * Downloads [url] to the cache, reporting progress, and answers with its
     * path. A connection that drops part-way is picked up where it stopped,
     * up to five times, so a shaky signal does not mean starting again.
     */
    private fun download(channel: MethodChannel, url: String, sha256: String?, result: MethodChannel.Result) {
        Thread {
            val dir = File(cacheDir, "updates").apply { mkdirs() }
            val file = File(dir, "rail-mate-update.apk")
            try {
                dir.listFiles()?.forEach { it.delete() }
                var digest = MessageDigest.getInstance("SHA-256")
                var done = 0L
                var total = -1L
                var shown = -1
                var tries = 0
                while (total < 0 || done < total) {
                    if (++tries > 5) throw Exception("incomplete")
                    val conn = URL(url).openConnection() as HttpURLConnection
                    conn.connectTimeout = 20000
                    conn.readTimeout = 30000
                    conn.instanceFollowRedirects = true
                    if (done > 0) conn.setRequestProperty("Range", "bytes=$done-")
                    val code = conn.responseCode
                    if (code !in 200..299) throw Exception("HTTP $code")
                    if (done > 0 && code != 206) {
                        // The server sent the whole file again: start over.
                        done = 0
                        digest = MessageDigest.getInstance("SHA-256")
                    }
                    if (total < 0) total = conn.contentLengthLong.let { if (it > 0) done + it else Long.MAX_VALUE }
                    try {
                        conn.inputStream.use { input ->
                            java.io.FileOutputStream(file, done > 0).use { output ->
                                val buffer = ByteArray(64 * 1024)
                                while (true) {
                                    val n = input.read(buffer)
                                    if (n < 0) break
                                    output.write(buffer, 0, n)
                                    digest.update(buffer, 0, n)
                                    done += n
                                    if (total != Long.MAX_VALUE) {
                                        val percent = (done * 100 / total).toInt()
                                        if (percent != shown) {
                                            shown = percent
                                            main.post { channel.invokeMethod("progress", percent / 100.0) }
                                        }
                                    }
                                }
                            }
                        }
                    } catch (e: java.io.IOException) {
                        // Dropped part-way: try again from here.
                    } finally {
                        conn.disconnect()
                    }
                    // Without a length, one full read is the whole file.
                    if (total == Long.MAX_VALUE) total = done
                }
                val got = digest.digest().joinToString("") { "%02x".format(it) }
                if (sha256 != null && !got.equals(sha256, ignoreCase = true)) {
                    file.delete()
                    main.post { result.error("bad_file", null, null) }
                } else {
                    main.post { result.success(file.absolutePath) }
                }
            } catch (e: Exception) {
                file.delete()
                main.post { result.error("failed", e.message, null) }
            }
        }.start()
    }

    /** Opens Android's installer for [apk]. */
    private fun install(apk: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.updates", apk)
        val intent = Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        startActivity(intent)
    }
}
