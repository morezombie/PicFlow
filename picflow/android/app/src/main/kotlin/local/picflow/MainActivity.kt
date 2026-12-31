package local.picflow

import android.content.Intent
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var textDecoder: PageText? = null
    private var domains: DomainDocuments? = null
    private var browser: PageBrowser? = null
    private var playback: MethodChannel.Result? = null
    private val playbackRequest = 4813
    private var channel: MethodChannel? = null

    private var share: MethodChannel? = null
    private var pendingText: String? = null

    // A share may arrive before Dart has finished loading the subscriber list.
    // Only expose plain text once. The user reviews the URL before any request.
    private fun receiveText(source: Intent?) {
        if (source?.action != Intent.ACTION_SEND || source.type != "text/plain" ||
            source.flags and Intent.FLAG_ACTIVITY_LAUNCHED_FROM_HISTORY != 0) return
        pendingText = runCatching {
            source.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()?.takeIf { it.length <= 8192 }
        }.getOrNull().orEmpty()
        source.removeExtra(Intent.EXTRA_TEXT)
        source.action = Intent.ACTION_MAIN
        share?.invokeMethod("ready", null)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        receiveText(intent)
    }

    override fun configureFlutterEngine(engine: FlutterEngine) {
        super.configureFlutterEngine(engine)
        receiveText(intent)
        PackageUpdate(this).register(engine.dartExecutor.binaryMessenger)
        textDecoder = PageText(engine.dartExecutor.binaryMessenger)
        domains = DomainDocuments(this,engine.dartExecutor.binaryMessenger)
        share = MethodChannel(engine.dartExecutor.binaryMessenger, "local.picflow/share").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "take") {
                    result.success(pendingText)
                    pendingText = null
                } else result.notImplemented()
            }
        }
        val segments = MethodChannel(engine.dartExecutor.binaryMessenger, "local.picflow/segments")
        channel = MethodChannel(engine.dartExecutor.binaryMessenger, "local.picflow/browser").also {
            it.setMethodCallHandler { call, result ->
                if (call.method == "clearSiteData") {
                    val session = browser ?: PageBrowser(this).also { browser = it }
                    session.clearSiteData(result)
                } else if (call.method == "play") {
                    if (playback != null) {
                        result.error("busy", "播放器正在使用", null)
                        return@setMethodCallHandler
                    }
                    val intent = Intent(this, PlaybackActivity::class.java)
                        .putStringArrayListExtra("streams", ArrayList(call.argument<List<String>>("streams").orEmpty()))
                        .putStringArrayListExtra("types", ArrayList(call.argument<List<String>>("types").orEmpty()))
                        .putStringArrayListExtra("labels", ArrayList(call.argument<List<String>>("labels").orEmpty()))
                        .putExtra("ref", call.argument<String>("ref"))
                        .putExtra("title", call.argument<String>("title"))
                    playback = result
                    try {
                        startActivityForResult(intent, playbackRequest)
                    } catch (_: RuntimeException) {
                        playback = null
                        result.error("start", "无法启动播放器", null)
                    }
                } else if (call.method in setOf("open", "sections", "teach", "collect", "original", "readSite", "pickSite", "bookmark")) {
                    val session = browser ?: PageBrowser(this).also { browser = it }
                    val start = if (call.method == "bookmark") {
                        call.argument<String>("target") ?: call.argument<String>("url")
                    } else call.arguments as? String
                    session.open(start, result, call.method, it, segments)
                } else {
                    result.notImplemented()
                }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (domains?.accept(requestCode,resultCode,data) == true) return
        if (requestCode != playbackRequest) {
            super.onActivityResult(requestCode, resultCode, data)
            return
        }
        val result = playback
        playback = null
        if (resultCode == RESULT_FIRST_USER) {
            result?.error("playback", data?.getStringExtra("failure") ?: "播放失败", null)
        } else {
            result?.success(resultCode == RESULT_OK)
        }
    }

    override fun onTrimMemory(level: Int) {
        super.onTrimMemory(level)
        if (level >= android.content.ComponentCallbacks2.TRIM_MEMORY_RUNNING_LOW) browser?.releaseIdle()
    }

    override fun onPause() {
        browser?.pausePlayback()
        super.onPause()
    }

    override fun onStop() {
        browser?.pause()
        super.onStop()
    }

    override fun onStart() {
        super.onStart()
        browser?.resume()
    }

    override fun cleanUpFlutterEngine(engine: FlutterEngine) {
        textDecoder?.dispose()
        textDecoder = null
        domains?.dispose()
        domains = null
        share?.setMethodCallHandler(null)
        share = null
        channel?.setMethodCallHandler(null)
        channel = null
        browser?.dispose()
        browser = null
        super.cleanUpFlutterEngine(engine)
    }
}
