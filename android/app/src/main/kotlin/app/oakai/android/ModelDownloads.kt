package app.oakai.android

import android.app.ActivityManager
import android.app.DownloadManager
import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.os.StatFs
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.MessageDigest
import java.util.concurrent.ExecutorService
import java.util.concurrent.Executors

/**
 * Hands model downloads to the system DownloadManager, which keeps them running
 * after Oakai closes. It can only write to external storage, so finished models
 * stay in the app's own folder there instead of needing a second multi-GB copy.
 */
class ModelDownloads(context: Context, messenger: BinaryMessenger) {
    private val app = context.applicationContext
    private val manager = app.getSystemService(DownloadManager::class.java)
    private val jobs = app.getSharedPreferences("model_downloads", Context.MODE_PRIVATE)
    private val main = Handler(Looper.getMainLooper())
    private val queries = Executors.newSingleThreadExecutor()
    // Hashing takes minutes, so it must not hold up progress queries.
    private val hashing = Executors.newSingleThreadExecutor()
    private val channel = MethodChannel(messenger, "app.oakai.android/models")

    init {
        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "info" -> run(queries, result) { info() }
                "enqueue" -> run(queries, result) { enqueue(call) }
                "status" -> run(queries, result) { status(call) }
                "cancel" -> run(queries, result) { cancel(owner(call), id(call)) }
                "finish" -> run(hashing, result) { finish(owner(call), id(call)) }
                else -> result.notImplemented()
            }
        }
    }

    fun close() {
        channel.setMethodCallHandler(null)
        queries.shutdown()
        hashing.shutdownNow()
    }

    private fun run(executor: ExecutorService, result: MethodChannel.Result, action: () -> Any?) {
        executor.execute {
            try {
                val value = action()
                main.post { result.success(value) }
            } catch (_: Exception) {
                main.post { result.error("DOWNLOAD", "The download service is unavailable.", null) }
            }
        }
    }

    private fun owner(call: MethodCall) = call.argument<String>("owner")!!.also {
        require(Regex("[0-9a-f]{64}").matches(it))
    }

    private fun id(call: MethodCall) = call.argument<String>("id")!!.also {
        require(Regex("[0-9a-f]{32}").matches(it))
    }

    private fun root() = checkNotNull(app.getExternalFilesDir(null))
    private fun model(owner: String, id: String) = File(root(), "gguf/$owner/$id.gguf")

    private fun info(): Map<String, Any> {
        val memory = ActivityManager.MemoryInfo()
        app.getSystemService(ActivityManager::class.java).getMemoryInfo(memory)
        return mapOf("memory" to memory.totalMem, "free" to StatFs(root().path).availableBytes)
    }

    private fun enqueue(call: MethodCall): Any? {
        val owner = owner(call)
        val id = id(call)
        val url = Uri.parse(call.argument<String>("url"))
        require(url.scheme == "https" && url.host == "huggingface.co")
        cancel(owner, id)
        File(root(), "gguf/$owner").mkdirs()
        val request = DownloadManager.Request(url)
            .setTitle(call.argument<String>("name"))
            .setDescription("Oakai model")
            .setMimeType("application/octet-stream")
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setDestinationInExternalFilesDir(app, null, "gguf/$owner/$id.part")
        val download = manager.enqueue(request)
        jobs.edit().putLong("$owner/$id", download).commit()
        return null
    }

    private fun status(call: MethodCall): Map<String, Map<String, Any?>> {
        val owner = owner(call)
        return call.argument<List<String>>("ids")!!.associateWith { id ->
            val download = jobs.getLong("$owner/$id", -1)
            val row = if (download < 0) null else read(download)
            // After the rename there is no system row, only the unverified model.
            row ?: mapOf("state" to if (model(owner, id).exists()) "done" else "missing")
        }
    }

    private fun read(download: Long): Map<String, Any?>? =
        manager.query(DownloadManager.Query().setFilterById(download))?.use { row ->
            if (!row.moveToFirst()) return null
            fun long(name: String) = row.getLong(row.getColumnIndexOrThrow(name))
            mapOf(
                "state" to when (long(DownloadManager.COLUMN_STATUS).toInt()) {
                    DownloadManager.STATUS_SUCCESSFUL -> "done"
                    DownloadManager.STATUS_FAILED -> "failed"
                    DownloadManager.STATUS_PAUSED -> "paused"
                    DownloadManager.STATUS_RUNNING -> "running"
                    else -> "pending"
                },
                "bytes" to long(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR),
                "reason" to long(DownloadManager.COLUMN_REASON),
                "file" to row.getString(row.getColumnIndexOrThrow(DownloadManager.COLUMN_LOCAL_URI)),
            )
        }

    private fun cancel(owner: String, id: String): Any? {
        val key = "$owner/$id"
        val download = jobs.getLong(key, -1)
        if (download >= 0) manager.remove(download)
        jobs.edit().remove(key).commit()
        model(owner, id).delete()
        return null
    }

    /** Takes the file from DownloadManager, then reads it once for verification. */
    private fun finish(owner: String, id: String): Map<String, Any> {
        val key = "$owner/$id"
        val target = model(owner, id)
        val download = jobs.getLong(key, -1)
        if (download >= 0) {
            if (!target.exists()) {
                val source = File(checkNotNull(Uri.parse(read(download)?.get("file") as String).path))
                check(source.renameTo(target))
            }
            // The system deletes a row's file with it. The rename put ours out of reach.
            manager.remove(download)
            jobs.edit().remove(key).commit()
        }
        val digest = MessageDigest.getInstance("SHA-256")
        val header = ByteArray(24)
        var size = 0L
        target.inputStream().use { input ->
            val part = ByteArray(1024 * 1024)
            while (true) {
                if (Thread.interrupted()) throw InterruptedException()
                val count = input.read(part)
                if (count < 0) break
                if (size < header.size) {
                    val length = minOf(count, header.size - size.toInt())
                    part.copyInto(header, size.toInt(), 0, length)
                }
                digest.update(part, 0, count)
                size += count
            }
        }
        return mapOf(
            "size" to size,
            "header" to header,
            "sha256" to digest.digest().joinToString("") { "%02x".format(it) },
        )
    }
}
