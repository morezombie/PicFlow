package local.picflow

import android.graphics.Color
import android.webkit.WebView
import android.widget.TextView
import org.json.JSONArray
import org.json.JSONObject

/** A selection lives in one visible document. Native feedback uses bounded
 * numeric counts. The site never receives a Java or JavaScript interface. */
internal class SelectionPanel(
    private val view: WebView,
    private val script: String,
    private val mint: Int,
    private val dark: Int,
    private val ready: () -> Boolean,
    private val message: (String) -> Unit,
    private val create: (String, () -> Unit) -> TextView
) {
    private var current = "browse"
    private var kind = "link"
    private var version = 0L
    private var lastSerial = 0
    private val controls = linkedMapOf<String, TextView>()
    private val feedback = Runnable { report() }

    init {
        val modes = linkedMapOf(
            "browse" to "浏览", "link" to "选作品", "media" to "选图或视频",
            "exclude" to "排除", "clear" to "清空"
        )
        for ((key, title) in modes) {
            controls[key] = create(title) { switch(key) }
        }
        show("browse")
    }

    private fun show(mode: String) {
        current = mode
        for ((key, button) in controls) {
            val chosen = key == mode
            button.isSelected = chosen
            button.setTextColor(if (chosen) dark else mint)
            button.setBackgroundColor(if (chosen) mint else Color.TRANSPARENT)
        }
    }

    fun reset() {
        ++version
        lastSerial = 0
        kind = "link"
        view.removeCallbacks(feedback)
        show("browse")
    }

    fun browse(clear: Boolean = false) {
        reset()
        if (clear) view.evaluateJavascript("($script)('clear')", null)
        else view.evaluateJavascript("($script)('browse')", null)
    }

    private fun switch(key: String) {
        if (!ready()) {
            message("请等待网页加载或上一步操作完成。")
            return
        }
        val id = ++version
        view.removeCallbacks(feedback)
        val mode = if (key == "clear") "browse" else key
        view.evaluateJavascript("($script)(${JSONObject.quote(key)})") { raw ->
            if (id != version || !ready()) return@evaluateJavascript
            if (raw != JSONObject.quote(mode)) {
                message("当前页面无法标记，可点读取后在应用内选取。")
                return@evaluateJavascript
            }
            if (key == "link" || key == "media") kind = key
            show(mode)
            message(when (mode) {
                "link" -> "点作品链接，绿色表示想要。再点一次取消。"
                "media" -> "点图片或视频，绿色表示想要。再点一次取消。"
                "exclude" -> if (kind == "link") "点不想要的作品链接，红色表示排除。"
                    else "点不想要的图片或视频，红色表示排除。"
                else -> "可正常浏览。点右上角读取，在应用里确认范围。"
            })
        }
    }

    fun afterTouch() {
        if (current == "browse" || !ready()) return
        view.removeCallbacks(feedback)
        view.postDelayed(feedback, 170L)
    }

    private fun report() {
        if (current == "browse" || !ready()) return
        val id = version
        val status = """(function(){
          const s = window[Symbol.for('picflow.selection')];
          if (!s || typeof s.summary !== 'function') return null;
          const items = s.summary();
          if (!Array.isArray(items) || items.length !== 6) return null;
          return items.map(n => Number.isInteger(n) ? n : -1);
        })()"""
        view.evaluateJavascript(status) { raw ->
            if (id != version || !ready() || raw == null || raw.length > 80) return@evaluateJavascript
            val counts = runCatching { JSONArray(raw) }.getOrNull() ?: return@evaluateJavascript
            if (counts.length() != 6) return@evaluateJavascript
            val serial = counts.optInt(0, -1)
            val issue = counts.optInt(1, -1)
            if (serial <= lastSerial || issue !in 0..3) return@evaluateJavascript
            val values = (2..5).map { counts.optInt(it, -1) }
            if (values.any { it !in 0..128 } || values.sum() > 128) return@evaluateJavascript
            lastSerial = serial
            val (works, media, rejected, changed) = values
            val label = "作品 $works · 图片或视频 $media · 排除 $rejected"
            val hint = when {
                changed > 0 -> "$changed 个标记已被网页替换，请清空后重选。"
                issue == 3 -> "样例已满，请先读取或取消部分标记。"
                issue == 2 -> "这里没有可读取的地址，试试点作品标题。"
                issue == 1 && kind == "link" -> "这里没有作品链接，试试选图或视频。"
                issue == 1 -> "这里没有可选的媒体，试试点图片本身。"
                current == "exclude" -> "再次点选可取消排除。"
                works > 0 && media == 0 -> "可点记目录，再进入一件作品。"
                media > 0 -> "点读取后确认正文范围。"
                else -> "再点想看的内容。"
            }
            message("$label\n$hint")
        }
    }
}
