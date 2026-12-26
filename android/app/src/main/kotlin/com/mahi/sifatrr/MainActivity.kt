package com.mahi.sifatrr

import android.content.Intent
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import kotlin.concurrent.thread

class MainActivity : FlutterActivity() {
    private var networks: NetworkChanges? = null

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        networks?.onCancel(null)
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        networks = NetworkChanges(this)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "trakrr/network")
            .setStreamHandler(networks)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "trakrr/widget")
            .setMethodCallHandler { call, result ->
                if (call.method != "refresh") return@setMethodCallHandler result.notImplemented()
                UpcomingWidget.refresh(this)
                result.success(null)
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "trakrr/update")
            .setMethodCallHandler { call, result ->
                if (call.method == "sha256") {
                    return@setMethodCallHandler sha256(File(call.arguments as String), result)
                }
                if (call.method != "install") return@setMethodCallHandler result.notImplemented()
                // Android's installer asks the user to confirm.
                val uri = FileProvider.getUriForFile(
                    this, "$packageName.updates", File(call.arguments as String))
                startActivity(
                    Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK))
                result.success(null)
            }
    }

    /** Off the UI thread: an APK takes a moment to read. */
    private fun sha256(file: File, result: MethodChannel.Result) {
        thread {
            try {
                val digest = MessageDigest.getInstance("SHA-256")
                file.inputStream().use { input ->
                    val buffer = ByteArray(1 shl 16)
                    while (true) {
                        val read = input.read(buffer)
                        if (read < 0) break
                        digest.update(buffer, 0, read)
                    }
                }
                val hex = digest.digest().joinToString("") { "%02x".format(it) }
                runOnUiThread { result.success(hex) }
            } catch (e: Exception) {
                runOnUiThread { result.error("sha256", e.message, null) }
            }
        }
    }
}
