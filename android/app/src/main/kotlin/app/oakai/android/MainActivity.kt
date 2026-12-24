package app.oakai.android

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.InputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val requestFile = 4651
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var models: ModelDownloads? = null
    // Only the serial worker touches these fields. Dart never supplies a URI.
    private var selected: Uri? = null
    private var input: InputStream? = null

    private fun closeFile() {
        runCatching { input?.close() }
        input = null
        selected = null
    }

    private fun io(result: MethodChannel.Result, action: () -> Any?) {
        worker.execute {
            try {
                val value = action()
                runOnUiThread { result.success(value) }
            } catch (_: Exception) {
                closeFile()
                runOnUiThread { result.error("READ", "Unable to read the selected file.", null) }
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        models = ModelDownloads(this, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.oakai.android/screen")
            .setMethodCallHandler { call, result ->
                if (call.method == "keepAwake") {
                    val flag = WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
                    if (call.arguments == true) window.addFlags(flag) else window.clearFlags(flag)
                    result.success(null)
                } else {
                    result.notImplemented()
                }
            }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "app.oakai.android/document")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "choose" -> {
                        if (pending != null) {
                            result.error("BUSY", "Finish selecting the current file.", null)
                            return@setMethodCallHandler
                        }
                        pending = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                        }
                        try {
                            startActivityForResult(intent, requestFile)
                        } catch (_: Exception) {
                            pending = null
                            result.error("PICKER", "Cannot open the document picker.", null)
                        }
                    }
                    "read" -> io(result) {
                        val stream = input ?: checkNotNull(contentResolver.openInputStream(checkNotNull(selected))).also { input = it }
                        val part = ByteArray(256 * 1024)
                        val count = stream.read(part)
                        when {
                            count < 0 -> { closeFile(); null }
                            count == part.size -> part
                            else -> part.copyOf(count)
                        }
                    }
                    "close" -> io(result) { closeFile(); null }
                    else -> result.notImplemented()
                }
            }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode != requestFile) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = pending ?: return
        pending = null
        val uri = data?.data
        if (resultCode != Activity.RESULT_OK || uri == null) {
            result.success(null)
            return
        }
        io(result) {
            closeFile()
            require(uri.scheme == "content")
            val columns = arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE)
            checkNotNull(contentResolver.query(uri, columns, null, null, null)).use { cursor ->
                check(cursor.moveToFirst())
                val name = cursor.getString(cursor.getColumnIndexOrThrow(columns[0]))
                val size = cursor.getLong(cursor.getColumnIndexOrThrow(columns[1]))
                selected = uri
                mapOf("name" to name, "size" to size)
            }
        }
    }

    override fun onDestroy() {
        worker.execute { closeFile() }
        worker.shutdown()
        models?.close()
        super.onDestroy()
    }
}
