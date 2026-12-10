package com.koshtrail.kosh_trail.trail

import android.content.Context
import android.net.Uri
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import com.koshtrail.kosh_trail.engine.KoshEngine

/** Reads a shared GPX file (picker, "Open with", share sheet) into the trail library. */
object TrailFiles {

    private const val MAX_BYTES = 15 * 1024 * 1024

    /**
     * Reads [uri] off the main thread, then imports it on the engine thread.
     * [done] runs on the main thread with the new trail's id and name, or an error.
     */
    fun import(context: Context, engine: KoshEngine, uri: Uri, announce: Boolean, done: (Long?, String?, String?) -> Unit) {
        val app = context.applicationContext
        val main = Handler(Looper.getMainLooper())
        Thread({
            val read = runCatching { read(app, uri) }
            val file = read.getOrNull()
            if (file == null) {
                main.post { done(null, null, "Could not open that file.") }
                return@Thread
            }
            engine.query({ importGpx(file.first, file.second, announce) }) { r, t ->
                if (r != null) done(r.first, r.second, null)
                else done(null, null, (t as? IllegalArgumentException)?.message ?: "Could not read that trail.")
            }
        }, "kt-import").start()
    }

    private fun read(context: Context, uri: Uri): Pair<String, String?> {
        val name = runCatching {
            context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
                if (c.moveToFirst()) c.getString(0) else null
            }
        }.getOrNull() ?: uri.lastPathSegment?.substringAfterLast('/')
        val bytes = context.contentResolver.openInputStream(uri)?.use { input ->
            val buf = java.io.ByteArrayOutputStream()
            val chunk = ByteArray(64 * 1024)
            while (true) {
                val n = input.read(chunk)
                if (n < 0) break
                buf.write(chunk, 0, n)
                if (buf.size() > MAX_BYTES) throw IllegalArgumentException("File too large")
            }
            buf.toByteArray()
        } ?: throw IllegalStateException("No data")
        return String(bytes, Charsets.UTF_8) to name
    }
}
