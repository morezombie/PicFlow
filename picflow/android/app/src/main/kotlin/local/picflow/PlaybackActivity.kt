package local.picflow

import android.app.Activity
import android.app.AlertDialog
import android.widget.Toast
import android.content.Intent
import android.content.pm.ActivityInfo
import android.graphics.Color
import android.net.Uri
import android.os.Bundle
import android.view.Gravity
import android.view.View
import android.widget.Button
import android.widget.FrameLayout
import android.widget.LinearLayout
import android.widget.TextView
import com.google.android.exoplayer2.ExoPlayer
import com.google.android.exoplayer2.MediaItem
import com.google.android.exoplayer2.PlaybackException
import com.google.android.exoplayer2.Player
import com.google.android.exoplayer2.audio.AudioAttributes
import com.google.android.exoplayer2.source.DefaultMediaSourceFactory
import com.google.android.exoplayer2.ui.StyledPlayerView
import com.google.android.exoplayer2.upstream.DataSource
import com.google.android.exoplayer2.upstream.HttpDataSource
import com.google.android.exoplayer2.upstream.DefaultHttpDataSource
import com.google.android.exoplayer2.upstream.ResolvingDataSource
import java.io.IOException

/** Keep temporary playlist URLs in this non-exported activity, never in the library. */
class PlaybackActivity : Activity() {
    private lateinit var surface: StyledPlayerView
    private data class Source(val uri: Uri, val mime: String?, val label: String)
    private lateinit var sources: List<Source>
    private lateinit var quality: Button
    private var selected = 0
    private var generation = 0
    private var rendered = false
    private val failed = mutableSetOf<Int>()
    private var chooser: AlertDialog? = null
    private lateinit var ref: Uri
    private var engine: ExoPlayer? = null
    private var position = 0L
    private var play = true

    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        ref = Uri.parse(intent.getStringExtra("ref").orEmpty())
        val urls = intent.getStringArrayListExtra("streams").orEmpty()
        val types = intent.getStringArrayListExtra("types").orEmpty()
        val labels = intent.getStringArrayListExtra("labels").orEmpty()
        sources = urls.take(12).mapIndexedNotNull { index, url ->
            val uri = Uri.parse(url)
            if (!secure(uri)) null else Source(
                uri, types.getOrNull(index)?.takeUnless { it.isBlank() },
                labels.getOrNull(index) ?: "原站视频"
            )
        }.distinctBy { it.uri }
        if (sources.isEmpty() || !secure(ref)) return fail("播放地址无效")
        selected = (state?.getInt("source") ?: 0).coerceIn(sources.indices)
        position = state?.getLong("position") ?: 0L
        play = state?.getBoolean("play") ?: true
        surface = StyledPlayerView(this).apply {
            setShowBuffering(StyledPlayerView.SHOW_BUFFERING_ALWAYS)
            setShowNextButton(false)
            setShowPreviousButton(false)
            setFullscreenButtonClickListener { landscape ->
                requestedOrientation = if (landscape) ActivityInfo.SCREEN_ORIENTATION_SENSOR_LANDSCAPE
                    else ActivityInfo.SCREEN_ORIENTATION_UNSPECIFIED
            }
        }
        val top = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            setBackgroundColor(0x88000000.toInt())
        }
        top.addView(Button(this, null, android.R.attr.borderlessButtonStyle).apply {
            text = "返回"
            setTextColor(Color.WHITE)
            setOnClickListener { finish() }
        })
        top.addView(TextView(this).apply {
            text = intent.getStringExtra("title")
            maxLines = 1
            ellipsize = android.text.TextUtils.TruncateAt.END
            setTextColor(Color.WHITE)
        }, LinearLayout.LayoutParams(0, -2, 1f))
        quality = Button(this, null, android.R.attr.borderlessButtonStyle).apply {
            setTextColor(Color.WHITE)
            visibility = if (sources.size > 1) View.VISIBLE else View.GONE
            setOnClickListener { choose() }
        }
        top.addView(quality)
        surface.setControllerVisibilityListener(StyledPlayerView.ControllerVisibilityListener {
            top.visibility = it
        })
        setContentView(FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(surface, FrameLayout.LayoutParams(-1, -1))
            addView(top, FrameLayout.LayoutParams(-1, -2, Gravity.TOP))
        })
    }

    private fun secure(uri: Uri) = uri.scheme == "https" && !uri.host.isNullOrEmpty() && uri.userInfo == null

    private fun source(): DataSource.Factory {
        val http = DefaultHttpDataSource.Factory()
            .setUserAgent("Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 Chrome/120.0 Mobile Safari/537.36")
            .setDefaultRequestProperties(mapOf("Referer" to "https://${ref.encodedAuthority}/"))
            .setConnectTimeoutMs(12000).setReadTimeoutMs(16000)
        return ResolvingDataSource.Factory(http) { request ->
            if (!secure(request.uri)) throw IOException("HTTPS required")
            request
        }
    }

    private fun choose() {
        val player = engine ?: return
        val titles = sources.mapIndexed { n, option -> "${n + 1} · ${option.label}" }.toTypedArray()
        chooser = AlertDialog.Builder(this)
            .setTitle("切换播放源")
            .setSingleChoiceItems(titles, selected) { dialog, index ->
                dialog.dismiss()
                if (engine !== player || index == selected) return@setSingleChoiceItems
                failed.clear()
                switchTo(player, index, player.currentPosition, player.playWhenReady)
            }.setNegativeButton("取消", null).show()
    }

    private fun switchTo(player: ExoPlayer, index: Int, start: Long, resume: Boolean) {
        generation++
        rendered = false
        selected = index
        val selectedSource = sources[index]
        quality.text = selectedSource.label
        val item = MediaItem.Builder().setUri(selectedSource.uri)
        selectedSource.mime?.let { item.setMimeType(it) }
        player.setMediaItem(item.build(), start.coerceAtLeast(0L))
        player.playWhenReady = resume
        player.prepare()
    }

    private fun onFailure(player: ExoPlayer, error: PlaybackException) {
        if (engine !== player || isFinishing) return
        val status = generateSequence<Throwable>(error) { it.cause }.take(8)
            .filterIsInstance<HttpDataSource.InvalidResponseCodeException>()
            .firstOrNull()?.responseCode
        if (status == 429) return fail("原站请求过多，请稍后再试")
        if (status == 401 || status == 403) return fail("原站未允许直接播放，可返回原网页")
        if (error.errorCode == PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_FAILED) {
            return fail("连接中断，请检查网络")
        }
        failed.add(selected)
        val next = sources.indices.firstOrNull { it !in failed }
        if (next != null && failed.size < 3) {
            val current = generation
            val position = player.currentPosition
            val resume = player.playWhenReady
            surface.post {
                if (current == generation && engine === player && !isFinishing) {
                    Toast.makeText(this, "当前源不可用，切换到 ${sources[next].label}", Toast.LENGTH_SHORT).show()
                    switchTo(player, next, position, resume)
                }
            }
            return
        }
        fail(when (error.errorCode) {
            PlaybackException.ERROR_CODE_IO_BAD_HTTP_STATUS -> "视频地址失效或原站拒绝播放"
            PlaybackException.ERROR_CODE_IO_NETWORK_CONNECTION_TIMEOUT -> "连接视频超时"
            else -> "无法播放这个视频（${error.errorCode}）"
        })
    }

    override fun onStart() {
        super.onStart()
        if (isFinishing) return
        val player = ExoPlayer.Builder(this).setMediaSourceFactory(DefaultMediaSourceFactory(source()))
            .setSeekBackIncrementMs(10000).setSeekForwardIncrementMs(10000).build()
        engine = player
        surface.player = player
        player.setAudioAttributes(AudioAttributes.DEFAULT, true)
        player.setHandleAudioBecomingNoisy(true)
        player.addListener(object : Player.Listener {
            private fun confirm() {
                val id = ++generation
                if (!rendered || !player.isPlaying) return
                val start = player.currentPosition
                surface.postDelayed({
                    if (id == generation && engine === player && player.isPlaying &&
                        player.currentPosition - start >= 500L) setResult(RESULT_OK)
                }, 850L)
            }
            override fun onRenderedFirstFrame() {
                rendered = true
                confirm()
            }
            override fun onIsPlayingChanged(isPlaying: Boolean) {
                surface.keepScreenOn = isPlaying
                confirm()
            }
            override fun onPositionDiscontinuity(oldPosition: Player.PositionInfo,
                newPosition: Player.PositionInfo, reason: Int) {
                confirm()
            }
            override fun onPlayerError(error: PlaybackException) {
                onFailure(player, error)
            }
        })
        switchTo(player, selected, position, play)
    }

    private fun fail(message: String) {
        setResult(RESULT_FIRST_USER, Intent().putExtra("failure", message))
        finish()
    }

    override fun onSaveInstanceState(out: Bundle) {
        out.putInt("source", selected)
        out.putLong("position", engine?.currentPosition ?: position)
        out.putBoolean("play", engine?.playWhenReady ?: play)
        super.onSaveInstanceState(out)
    }

    override fun onStop() {
        generation++
        chooser?.dismiss()
        chooser = null
        engine?.let {
            engine = null
            play = it.playWhenReady
            position = it.currentPosition
            surface.player = null
            it.release()
        }
        super.onStop()
    }
}
