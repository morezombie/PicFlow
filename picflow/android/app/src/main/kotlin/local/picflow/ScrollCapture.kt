package local.picflow

import android.os.SystemClock
import android.view.MotionEvent
import android.view.ViewConfiguration
import android.webkit.WebView
import android.widget.TextView
import kotlin.math.abs

/**
 * Opt-in for the visible page only. Each completed swipe may request one
 * sample. Neither a page's own animations nor network responses trigger it.
 * A trailing swipe replaces the pending one while a snapshot is in flight.
 */
internal class ScrollCapture(
    private val view: WebView,
    private val control: TextView,
    private val available: () -> Boolean,
    private val busy: () -> Boolean,
    private val capture: () -> Unit,
    private val message: (String) -> Unit
) {
    private val threshold = ViewConfiguration.get(view.context).scaledTouchSlop * 2
    private var location: String? = null
    private var down: Float? = null
    private var lastRead = 0L
    private var pending = false
    private var started = 0
    private var deadline = 0L
    private val settled = Runnable { read() }
    private val active get() = location != null
    private fun visible() = view.isShown && view.hasWindowFocus() && available()
    val dirty get() = active && pending

    fun toggle() {
        if (active) {
            pause("已暂停。可继续手动加入，或点完成。")
            return
        }
        val here = view.url
        if (!visible() || here == null || busy()) {
            message("请等到页面加载完成后开启。")
            return
        }
        location = here
        started = 0
        control.text = "暂停随滚动读取"
        message("仅本页开启。向下滑动后停一下，完成时请点右上角。")
        schedule(0L)
    }

    fun touch(event: MotionEvent) {
        if (!active) return
        when (event.actionMasked) {
            MotionEvent.ACTION_DOWN -> {
                val where = IntArray(2)
                view.getLocationOnScreen(where)
                down = if (event.rawY >= where[1] && event.rawY < where[1] + view.height)
                    event.rawY else null
                if (down != null) view.removeCallbacks(settled)
            }
            MotionEvent.ACTION_UP, MotionEvent.ACTION_CANCEL -> {
                val start = down ?: return
                down = null
                if (event.actionMasked == MotionEvent.ACTION_UP &&
                    abs(start - event.rawY) > threshold) schedule(520L)
                else if (pending) schedule(250L)
            }
        }
    }

    private fun schedule(delay: Long) {
        pending = true
        deadline = SystemClock.elapsedRealtime() + 12000L
        view.removeCallbacks(settled)
        view.postDelayed(settled, delay)
    }

    private fun read() {
        if (!dirty) return
        if (!visible() || location != view.url) {
            pause()
            return
        }
        val now = SystemClock.elapsedRealtime()
        if (now >= deadline || started >= 24) {
            pause("已暂停，请先完成本次读取，或再次开启。")
            return
        }
        val throttle = lastRead + 1600L - now
        if (busy() || throttle > 0L) {
            view.postDelayed(settled, maxOf(250L, throttle))
            return
        }
        pending = false
        lastRead = now
        started++
        capture()
    }

    fun pause(reason: String? = null) {
        view.removeCallbacks(settled)
        pending = false
        location = null
        down = null
        control.text = "随滚动读取"
        if (reason != null) message(reason)
    }
}
