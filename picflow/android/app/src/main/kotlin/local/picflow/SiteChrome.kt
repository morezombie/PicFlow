package local.picflow

import android.graphics.Color
import android.os.Handler
import android.os.Looper
import android.os.Message
import android.view.View
import android.view.ViewGroup
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.widget.FrameLayout
import android.widget.ProgressBar
import android.widget.Toast
import io.flutter.plugin.common.MethodChannel

/** Only native toolbar gestures can change the user's library. */
internal class SiteChrome(
    private val view: WebView,
    private val frame: FrameLayout,
    private val actions: SiteActions?,
    private val channel: MethodChannel,
    private val progress: ProgressBar,
    private val allowed: (String?) -> Boolean
) : WebChromeClient() {
    private var custom: View? = null
    private var callback: CustomViewCallback? = null
    private var generation = 0
    private var ready: String? = null

    // Do not create an invisible second browser. For a tapped target=_blank
    // anchor, the focused link URL can be opened in this same visible view.
    // Script popups, form submissions and cross-origin destinations stay closed.
    override fun onCreateWindow(
        source: WebView, isDialog: Boolean, isUserGesture: Boolean, resultMsg: Message
    ): Boolean {
        if (source !== view || !isUserGesture || isDialog || custom != null) return false
        val current = view.url ?: return false
        if (!allowed(current)) return false
        val hit = view.hitTestResult
        if (hit.type != WebView.HitTestResult.SRC_ANCHOR_TYPE &&
            hit.type != WebView.HitTestResult.SRC_IMAGE_ANCHOR_TYPE) return false
        val ticket = generation
        val handler = Handler(Looper.getMainLooper()) { reply ->
            if (generation == ticket && view.isAttachedToWindow && view.url == current) {
                val link = reply.data?.getString("url")
                    ?: if (hit.type == WebView.HitTestResult.SRC_ANCHOR_TYPE) hit.extra else null
                when {
                    link == null || link == current -> Unit
                    allowed(link) -> view.loadUrl(link)
                    else -> Toast.makeText(view.context, "已停止跨站跳转", Toast.LENGTH_SHORT).show()
                }
            }
            true
        }
        source.requestFocusNodeHref(handler.obtainMessage())
        return false
    }

    override fun onShowCustomView(content: View, cb: CustomViewCallback) {
        if (custom != null) {
            cb.onCustomViewHidden()
            return
        }
        custom = content
        callback = cb
        content.setBackgroundColor(Color.BLACK)
        frame.addView(content, FrameLayout.LayoutParams(-1, -1))
    }

    override fun onHideCustomView() { exitVideo() }

    override fun onProgressChanged(view: WebView?, newProgress: Int) {
        progress.visibility = if (newProgress >= 100) View.INVISIBLE else View.VISIBLE
        progress.progress = newProgress
    }

    fun exitVideo(): Boolean {
        val content = custom ?: return false
        custom = null
        (content.parent as? ViewGroup)?.removeView(content)
        val cb = callback
        callback = null
        cb?.onCustomViewHidden()
        return true
    }

    fun reset() {
        generation++
        ready = null
        actions?.reset()
        exitVideo()
    }

    fun loaded(url: String) {
        if (!allowed(url) || ready == url || actions == null) return
        ready = url
        mark(url, "state") { flags ->
            actions.bind(flags) { action ->
                if (view.url == url && ready == url && allowed(url)) {
                    actions.enable(false)
                    mark(url, action) { updated ->
                        actions.update(updated)
                        actions.enable(true)
                    }
                }
            }
        }
    }

    private fun mark(url: String, action: String, apply: (Map<*, *>) -> Unit) {
        val id = generation
        val args = mapOf("url" to url, "action" to action,
            "title" to if (action == "state") null else view.title?.take(120))
        channel.invokeMethod("siteMark", args, object : MethodChannel.Result {
            override fun success(result: Any?) {
                if (generation == id && view.url == url && result is Map<*, *>) apply(result)
            }
            override fun error(code: String, message: String?, details: Any?) {
                if (generation == id && view.url == url && action != "state") {
                    actions?.enable(true)
                    Toast.makeText(view.context, "未保存，请重试", Toast.LENGTH_SHORT).show()
                }
            }
            override fun notImplemented() = Unit
        })
    }
}
