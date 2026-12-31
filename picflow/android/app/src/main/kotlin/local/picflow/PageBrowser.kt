package local.picflow

import android.annotation.SuppressLint
import android.app.Activity
import android.app.Dialog
import android.graphics.Bitmap
import android.graphics.Color
import android.view.Gravity
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import android.widget.HorizontalScrollView
import android.widget.LinearLayout
import android.widget.ProgressBar
import android.widget.TextView
import android.widget.Toast
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import org.json.JSONTokener
import java.net.URI
import java.util.concurrent.Executors
import kotlin.math.roundToInt

/** A visible browser is an optional document source. It never runs in the
 * background to populate subscriptions or exports browser session state. */
internal class PageBrowser(private val activity: Activity) {
    private val snapshot by lazy { asset("snapshot.js") }
    private val selection by lazy { asset("selection.js") }
    private val worker = Executors.newSingleThreadExecutor()
    private var browser: WebView? = null
    private var scrolling: ScrollCapture? = null
    private var dialog: Dialog? = null

    private fun asset(name: String) = activity.assets.open(name).bufferedReader().use { it.readText() }
    private fun dp(n: Int) = (activity.resources.displayMetrics.density * n).roundToInt()
    private fun toast(text: String) = Toast.makeText(activity, text, Toast.LENGTH_SHORT).show()
    private fun originOf(raw: String?): String? {
        if (raw == null || raw.length > 8192) return null
        val uri = try { URI(raw) } catch (_: Exception) { return null }
        if (uri.scheme != "https" || uri.host == null || uri.rawUserInfo != null) return null
        return uri.host.lowercase() + if (uri.port == -1 || uri.port == 443) "" else ":${uri.port}"
    }

    @SuppressLint("SetJavaScriptEnabled")
    private fun createView() = WebView(activity).apply {
        settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setGeolocationEnabled(false)
            setSupportMultipleWindows(true)
            javaScriptCanOpenWindowsAutomatically = false
            mediaPlaybackRequiresUserGesture = true
            builtInZoomControls = true
            displayZoomControls = false
        }
        CookieManager.getInstance().setAcceptThirdPartyCookies(this, false)
        setDownloadListener { _, _, _, _, _ -> }
    }

    private var clearing = false

    fun clearSiteData(result: MethodChannel.Result) {
        if (dialog != null || clearing) {
            result.error("busy", "请先关闭网页或等待清理完成", null)
            return
        }
        clearing = true
        try {
            val temporary = WebView(activity)
            try {
                temporary.clearCache(true)
                android.webkit.WebStorage.getInstance().deleteAllData()
            } finally {
                temporary.destroy()
            }
            CookieManager.getInstance().removeAllCookies {
                clearing = false
                result.success(null)
            }
        } catch (_: RuntimeException) {
            clearing = false
            result.error("cleanup", "部分网页数据可能未清理，请稍后重试", null)
        }
    }

    fun open(url: String?, result: MethodChannel.Result, mode: String, channel: MethodChannel, segments: MethodChannel) {
        val host = originOf(url)
        if (url == null || host == null) return result.error("url", "仅支持 HTTPS 页面", null)
        if (dialog != null || clearing) return result.error("busy", "请先关闭当前页面", null)
        val view = try { createView() } catch (_: RuntimeException) {
            result.error("webview", "系统 WebView 无法启动", null)
            return
        }
        browser = view
        val capture = mode in setOf("open", "sections", "teach", "collect")
        val collecting = mode == "collect"
        var staged = 0
        val teaching = mode == "teach"
        val live = mode in setOf("readSite", "bookmark", "pickSite")
        val subscribe = mode in setOf("readSite", "pickSite")
        val mint = Color.rgb(147, 237, 211)
        val dark = Color.rgb(18, 26, 31)
        val muted = Color.rgb(183, 195, 207)
        val frame = FrameLayout(activity).apply { setBackgroundColor(dark) }
        val column = LinearLayout(activity).apply { orientation = LinearLayout.VERTICAL }
        val top = LinearLayout(activity).apply { gravity = Gravity.CENTER_VERTICAL }
        val progress = ProgressBar(activity, null, android.R.attr.progressBarStyleHorizontal)
        val address = TextView(activity).apply {
            text = host
            setTextColor(Color.WHITE)
            textSize = 14f
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            gravity = Gravity.CENTER_VERTICAL
        }
        fun button(row: LinearLayout, label: String, action: () -> Unit): TextView {
            return TextView(activity).apply {
                text = label
                textSize = 15f
                minWidth = dp(46)
                setTextColor(mint)
                gravity = Gravity.CENTER
                setPadding(dp(9), 0, dp(9), 0)
                setOnClickListener { action() }
                isFocusable = true
                row.addView(this, -2, dp(46))
            }
        }
        var closed = false
        var loading = true
        var generation = 0
        var reading = false
        var payload: Map<String, String>? = null
        var rendererGone = false
        var location: String? = null
        fun allowed(target: String?) = originOf(target) == host
        val actionsBar = LinearLayout(activity).apply { gravity = Gravity.CENTER }
        val marks = if (live && mode != "pickSite") SiteActions(actionsBar, dp(46)) else null
        val chrome = SiteChrome(view, frame, marks, channel, progress, ::allowed)
        var panel: SelectionPanel? = null
        val window = object : Dialog(activity, android.R.style.Theme_Material_NoActionBar) {
            override fun dispatchTouchEvent(event: MotionEvent): Boolean {
                if (!closed) scrolling?.touch(event)
                val handled = super.dispatchTouchEvent(event)
                if (!closed && event.actionMasked == MotionEvent.ACTION_UP) panel?.afterTouch()
                return handled
            }

            @Deprecated("Platform back navigation")
            override fun onBackPressed() = navigateBack()

            fun navigateBack() {
                when {
                    chrome.exitVideo() -> Unit
                    !rendererGone && view.canGoBack() -> view.goBack()
                    else -> dismiss()
                }
            }
        }
        dialog = window
        val tip = TextView(activity).apply {
            setTextColor(muted)
            textSize = 12f
            setPadding(dp(14), dp(6), dp(14), dp(6))
            text = "多层网站可先记目录，再点进作品。到正文后点读取。"
            visibility = if (teaching) View.VISIBLE else View.GONE
        }
        fun message(value: String) {
            tip.text = value
            tip.visibility = View.VISIBLE
        }
        if (collecting) message("点加入本段，或开启随滚动读取。点完成带回列表，关闭则放弃。")
        val tools = LinearLayout(activity)
        var kept = 0
        var preparing = false
        var committing = false
        fun invalidatePage() {
            generation++
            if (preparing) segments.invokeMethod("discard", null)
            preparing = false
            reading = committing
        }

        // Never acknowledge after document replacement. During the small
        // acknowledgement window, keep later toolbar actions serialized.
        fun submit(method: String, args: Map<String,String>?, finish: Boolean = false) {
            val id = generation
            val expected = view.url
            preparing = true
            reading = true
            address.text = "正在整理…"
            segments.invokeMethod(method, args, object : MethodChannel.Result {
                override fun success(result: Any?) {
                    if (closed || id != generation) return
                    preparing = false
                    val ticket = result as? Number
                    if (ticket == null || expected != view.url || !allowed(view.url)) {
                        segments.invokeMethod("discard", null)
                        error("changed", "网页已变化，请重新读取。", null)
                        return
                    }
                    committing = true
                    segments.invokeMethod("commit", ticket, object : MethodChannel.Result {
                        override fun success(result: Any?) {
                            if (closed) return
                            val count = (result as? Number)?.toInt()
                                ?: return error("count", "未能确认刚才的读取，请重试。", null)
                            reading = false
                            committing = false
                            address.text = host
                            val added = count - staged
                            if (method == "stage") staged = count
                            else if (method != "finish") kept = count
                            when {
                                method == "finish" || finish -> {
                                    payload = mapOf("accepted" to "yes")
                                    window.dismiss()
                                }
                                method == "stage" ->
                                    message("本段新增 $added 项，已暂存 $staged 项。可继续滚动或点完成。")
                                method == "directory" -> {
                                    if (id == generation) panel?.browse()
                                    message("已记录 $kept 层。点一部作品，若还有目录再点记目录。到正文点读取。")
                                }
                                else -> message("已撤销。保留 $kept 层目录。")
                            }
                        }
                        override fun error(code: String, reason: String?, details: Any?) {
                            if (closed) return
                            committing = false
                            reading = false
                            address.text = host
                            scrolling?.pause()
                            message(reason ?: "读取未生效，请重试。")
                        }
                        override fun notImplemented() = error("unsupported", "当前平台不支持网页选取", null)
                    })
                }
                override fun error(code: String, reason: String?, details: Any?) {
                    if (closed || id != generation) return
                    preparing = false
                    reading = false
                    address.text = host
                    scrolling?.pause()
                    message(reason ?: "此页无法读取，请稍后重试。")
                }
                override fun notImplemented() = error("unsupported", "当前平台不支持网页选取", null)
            })
        }
        fun capturePage(finish: Boolean = false, directory: Boolean = false) {
            val here = view.url
            if (closed || reading) return
            if (loading || here == null || !allowed(here)) {
                toast("网页加载中，请稍候")
                return
            }
            val id = generation
            reading = true
            address.text = "正在读取…"
            view.evaluateJavascript(snapshot) { raw ->
                if (closed || id != generation) return@evaluateJavascript
                worker.execute {
                    val packet = runCatching {
                        if (raw == null || raw.length > 16000000) null
                        else JSONTokener(raw).nextValue()
                    }.getOrNull()
                    val parsed = packet as? JSONObject
                    val captured = parsed?.optString("page")
                    val html = parsed?.optString("html")
                    val large = packet == "tooLarge" || (raw?.length ?: 0) > 16000000 ||
                        (html != null && html.toByteArray().size > 5000000)
                    activity.runOnUiThread {
                        if (closed || id != generation) return@runOnUiThread
                        reading = false
                        address.text = host
                        if (here != view.url || captured != null && captured != here ||
                            large || html.isNullOrBlank()) scrolling?.pause()
                        when {
                            here != view.url || !allowed(view.url) ||
                                captured != null && captured != here -> message("页面位置已改变，请重新读取。")
                            packet == "changedMarks" -> message("标记内容已被网页替换或移出当前列表。请点清空后在当前屏重新选取。")
                            large -> message("网页过大，请从具体栏目或作品页选取。")
                            html.isNullOrBlank() -> message("暂未读到网页内容，请等待页面加载或刷新。")
                            teaching -> submit(if (directory) "directory" else "finish",
                                mapOf("url" to here, "html" to html))
                            collecting -> submit("stage", mapOf("url" to here, "html" to html), finish)
                            else -> {
                                payload = mapOf("url" to here, "html" to html)
                                window.dismiss()
                            }
                        }
                    }
                }
            }
        }

        button(top, "关闭") { window.dismiss() }
        top.addView(address, LinearLayout.LayoutParams(0, dp(48), 1f))
        button(top, "刷新") { if (!rendererGone) view.reload() }
        if (teaching) button(top, "记目录") { capturePage(directory = true) }
        if (collecting) {
            val toggle = button(tools, "随滚动读取") { scrolling?.toggle() }
            scrolling = ScrollCapture(view, toggle,
                { !closed && !rendererGone && !loading && allowed(view.url) },
                { reading }, { capturePage() }, ::message)
            button(tools, "加入本段") {
                if (!reading) {
                    scrolling?.pause()
                    capturePage()
                } else toast("正在整理本段，请稍候")
            }
            button(top, "完成") {
                when {
                    reading -> toast("正在整理本段，请稍候")
                    staged == 0 || scrolling?.dirty == true -> {
                        scrolling?.pause()
                        capturePage(finish = true)
                    }
                    else -> {
                        payload = mapOf("accepted" to "yes")
                        window.dismiss()
                    }
                }
            }
        } else if (capture) button(top, if (mode == "sections") "读取栏目" else "读取") { capturePage() }
        if (subscribe) button(actionsBar, "订阅此页") {
            val where = view.url
            if (!loading && where != null && allowed(where)) {
                payload = mapOf("url" to where, "title" to view.title.orEmpty().take(120))
                window.dismiss()
            } else toast("请在本站打开要订阅的页面")
        }
        button(actionsBar, "后退") { window.navigateBack() }
        button(actionsBar, "前进") { if (view.canGoForward()) view.goForward() }

        if (teaching) {
            panel = SelectionPanel(view, selection, mint, dark,
                { !closed && !loading && !reading && !rendererGone && allowed(view.url) },
                ::message) { title, action -> button(tools, title, action) }
            button(tools, "撤销目录") {
                if (reading) toast("请等待上一步完成")
                else if (kept == 0) toast("没有已记录的目录")
                else submit("undo", null)
            }
        }
        frame.addView(column, -1, -1)
        column.addView(top, -1, dp(48))
        column.addView(progress, -1, dp(3))
        column.addView(tip, -1, -2)
        column.addView(view, LinearLayout.LayoutParams(-1, 0, 1f))
        if (teaching || collecting) {
            val strip = HorizontalScrollView(activity)
            strip.addView(tools)
            column.addView(strip, -1, dp(48))
        }
        if (!capture) column.addView(actionsBar, -1, dp(48))
        window.setContentView(frame)
        window.setOnDismissListener {
            if (closed) return@setOnDismissListener
            closed = true
            scrolling?.pause()
            scrolling = null
            panel?.reset()
            panel = null
            generation++
            if (!rendererGone) {
                chrome.reset()
                view.stopLoading()
                view.webChromeClient = null
                view.webViewClient = WebViewClient()
            }
            (view.parent as? ViewGroup)?.removeView(view)
            view.destroy()
            if (browser === view) browser = null
            if (dialog === window) dialog = null
            if (rendererGone) result.error("renderer", "网页进程已退出，请重试", null)
            else result.success(payload)
        }
        view.webChromeClient = chrome
        view.webViewClient = object : WebViewClient() {
            private fun block(target: String?): Boolean {
                if (allowed(target)) return false
                message("已停止跨站跳转。请单独添加目标站点。")
                return true
            }
            @Deprecated("Compatibility with Android 6")
            override fun shouldOverrideUrlLoading(v: WebView, target: String): Boolean = block(target)
            override fun shouldOverrideUrlLoading(v: WebView, request: WebResourceRequest): Boolean =
                request.isForMainFrame && block(request.url.toString())

            override fun onPageStarted(v: WebView, target: String, icon: Bitmap?) {
                scrolling?.pause()
                invalidatePage()
                location = target
                loading = true
                chrome.reset()
                panel?.reset()
                address.text = host
                if (teaching) message(if (kept == 0) "多层网站可先记目录，再点进作品。到正文后点读取。"
                    else "已记录 $kept 层。到正文后点读取，若还有目录请点记目录。")
                else if (!collecting) tip.visibility = View.GONE
                if (block(target)) v.stopLoading()
            }
            override fun onPageCommitVisible(v: WebView, target: String) {
                if (allowed(target) && v.url == target) loading = false
            }
            override fun onPageFinished(v: WebView, target: String) {
                if (closed || v.url != target || !allowed(target)) return
                loading = false
                location = target
                chrome.loaded(target)
            }
            override fun doUpdateVisitedHistory(v: WebView, target: String, reload: Boolean) {
                if (location != target && !loading && allowed(target)) {
                    scrolling?.pause()
                    invalidatePage()
                    location = target
                    address.text = host
                    chrome.reset()
                    chrome.loaded(target)
                    if (teaching) {
                        panel?.browse(clear = true)
                    }
                }
            }
            override fun onReceivedError(v: WebView, req: WebResourceRequest, error: WebResourceError) {
                if (req.isForMainFrame && v.url == req.url.toString()) {
                    scrolling?.pause()
                    invalidatePage()
                    loading = false
                    address.text = host
                    panel?.reset()
                    message("无法连接网页，可刷新或关闭后修改网址。")
                }
            }
            override fun onRenderProcessGone(v: WebView, detail: RenderProcessGoneDetail): Boolean {
                rendererGone = true
                window.dismiss()
                return true
            }
        }
        window.show()
        window.window?.setLayout(-1, -1)
        view.loadUrl(url)
    }

    fun pausePlayback() {
        browser?.evaluateJavascript("document.querySelectorAll('video,audio').forEach(function(m){m.pause()})", null)
    }
    fun pause() {
        scrolling?.pause()
        browser?.onPause()
    }
    fun resume() { browser?.onResume() }
    fun releaseIdle() {
        if (dialog == null) browser?.destroy()
    }
    fun dispose() {
        dialog?.dismiss()
        worker.shutdown()
    }
}
