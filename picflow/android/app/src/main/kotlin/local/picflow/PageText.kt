package local.picflow

import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.nio.charset.Charset

/** Only explicitly declared document encodings are accepted. Decoding runs
 * on the engine's background task queue, off the WebView and Flutter UI. */
internal class PageText(messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "local.picflow/text",
        StandardMethodCodec.INSTANCE, messenger.makeBackgroundTaskQueue())

    init {
        channel.setMethodCallHandler { call, result ->
            if (call.method != "decode") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.argument<ByteArray>("bytes")
            val encoding = when (call.argument<String>("charset")?.lowercase()) {
                "gb_2312-80", "gb2312", "gbk", "gb18030", "cp936", "x-gbk" -> "GB18030"
                "big5", "big-5", "x-big5", "cp950" -> "Big5"
                "euc-jp", "x-euc-jp" -> "EUC-JP"
                "windows-31j", "shift_jis", "shift-jis", "sjis" -> "Shift_JIS"
                "euc-kr", "ks_c_5601-1987" -> "EUC-KR"
                "windows-1251", "cp1251" -> "windows-1251"
                "windows-1250", "cp1250" -> "windows-1250"
                "windows-1254", "cp1254" -> "windows-1254"
                "windows-1256", "cp1256" -> "windows-1256"
                "iso-8859-2" -> "ISO-8859-2"
                "iso-8859-5" -> "ISO-8859-5"
                "iso-8859-7" -> "ISO-8859-7"
                "koi8-r" -> "KOI8-R"
                "windows-874", "tis-620" -> "TIS-620"
                else -> null
            }
            if (bytes == null || bytes.size > 8388608 || encoding == null) {
                result.success(null)
            } else {
                result.success(runCatching { String(bytes, Charset.forName(encoding)) }.getOrNull())
            }
        }
    }

    fun dispose() { channel.setMethodCallHandler(null) }
}
