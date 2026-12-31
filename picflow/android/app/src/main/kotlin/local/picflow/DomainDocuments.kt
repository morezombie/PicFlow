package local.picflow

import android.app.Activity
import android.content.Intent
import android.content.ContentResolver
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/** Access is limited to the single document chosen in the system picker. */
internal class DomainDocuments(private val owner: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "local.picflow/domains")
    private val worker = Executors.newSingleThreadExecutor()
    private val request = 4814
    private val limit = 1024 * 1024
    private var pending: MethodChannel.Result? = null
    private var export: String? = null
    private val label = Regex("[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?")

    init {
        channel.setMethodCallHandler { call, reply ->
            when {
                call.method != "open" && call.method != "save" -> reply.notImplemented()
                pending != null -> reply.error("busy", "正在选择文件", null)
                else -> {
                    val save = call.method == "save"
                    val text = if (save) call.arguments as? String else null
                    if (save && (text.isNullOrBlank() || text.length > limit ||
                        text.trimEnd('\n').lineSequence().any { host ->
                            host.length > 253 || !host.split('.').all { label.matches(it) }
                        })) {
                        reply.error("invalid", "域名清单无效", null)
                        return@setMethodCallHandler
                    }
                    val picker = Intent(if (save) Intent.ACTION_CREATE_DOCUMENT else Intent.ACTION_OPEN_DOCUMENT)
                        .addCategory(Intent.CATEGORY_OPENABLE)
                        .setType("text/plain")
                    if (save) picker.putExtra(Intent.EXTRA_TITLE, "picflow-domains.txt")
                    export = text
                    pending = reply
                    try {
                        owner.startActivityForResult(picker, request)
                    } catch (_: RuntimeException) {
                        pending = null
                        export = null
                        reply.error("picker", "无法打开系统文件选择器", null)
                    }
                }
            }
        }
    }

    fun accept(code: Int, status: Int, intent: Intent?): Boolean {
        if (code != request) return false
        val reply = pending ?: return true
        val text = export
        export = null
        val uri = intent?.data
        if (status != Activity.RESULT_OK || uri == null) {
            pending = null
            reply.success(null)
            return true
        }
        worker.execute {
            val result = runCatching {
                require(uri.scheme == ContentResolver.SCHEME_CONTENT)
                val resolver = owner.contentResolver
                if (text == null) {
                    requireNotNull(resolver.openInputStream(uri)).use { input ->
                        val output = ByteArrayOutputStream()
                        val buffer = ByteArray(8192)
                        while (true) {
                            val count = input.read(buffer)
                            if (count < 0) break
                            require(output.size() + count <= limit)
                            output.write(buffer, 0, count)
                        }
                        output.toString("UTF-8")
                    }
                } else {
                    requireNotNull(resolver.openOutputStream(uri, "wt")).use {
                        it.write(text.toByteArray(Charsets.UTF_8))
                    }
                    true
                }
            }
            owner.runOnUiThread {
                if (pending === reply) {
                    pending = null
                    result.fold({ reply.success(it) }, { reply.error("io", "无法读写所选文件", null) })
                }
            }
        }
        return true
    }

    fun dispose() {
        channel.setMethodCallHandler(null)
        pending = null
        export = null
        worker.shutdown()
    }
}
