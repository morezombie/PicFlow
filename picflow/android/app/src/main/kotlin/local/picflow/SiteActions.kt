package local.picflow

import android.graphics.Color
import android.widget.ImageButton
import android.widget.LinearLayout

/** Native controls stay in place during navigation. A page never receives the saved state. */
internal class SiteActions(bar: LinearLayout, size: Int) {
    private fun button(parent: LinearLayout, size: Int) =
        ImageButton(parent.context, null, android.R.attr.borderlessButtonStyle).apply {
            parent.addView(this, size, size)
        }

    private val saved = button(bar, size)
    private val liked = button(bar, size)

    init { reset() }

    fun reset() {
        saved.setOnClickListener(null)
        liked.setOnClickListener(null)
        update(emptyMap<String, Boolean>())
        enable(false)
    }

    fun enable(enabled: Boolean) {
        for (button in listOf(saved, liked)) {
            button.isEnabled = enabled
            button.alpha = if (enabled) 1f else 0.35f
        }
    }

    fun bind(state: Map<*, *>, change: (String) -> Unit) {
        update(state)
        saved.setOnClickListener { change("saved") }
        liked.setOnClickListener { change("liked") }
        enable(true)
    }

    fun update(state: Map<*, *>) {
        val bookmarked = state["saved"] == true
        val hearted = state["liked"] == true
        saved.contentDescription = if (bookmarked) "取消收藏" else "收藏"
        saved.setImageResource(if (bookmarked) R.drawable.bookmark_on else R.drawable.bookmark_off)
        saved.setColorFilter(if (bookmarked) Color.rgb(128, 231, 201) else Color.WHITE)
        liked.contentDescription = if (hearted) "取消点赞" else "点赞"
        liked.setImageResource(if (hearted) R.drawable.heart_on else R.drawable.heart_off)
        liked.setColorFilter(if (hearted) Color.rgb(255, 132, 160) else Color.WHITE)
    }
}
