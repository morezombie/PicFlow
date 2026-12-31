package local.picflow

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

class UpdateFiles : FileProvider()

class PackageUpdate(private val activity: Activity) {
    fun register(messenger: BinaryMessenger) {
        MethodChannel(messenger, "local.picflow/update").setMethodCallHandler { call, result ->
            when (call.method) {
                "sdk" -> result.success(Build.VERSION.SDK_INT)
                "install" -> {
                    val code = call.arguments as? Int
                    if (code == null || code <= 0) {
                        result.error("invalid", null, null)
                        return@setMethodCallHandler
                    }
                    val file = File(activity.cacheDir, "updates/$code.apk")
                    Thread {
                        val valid = runCatching { matches(file, code) }.getOrDefault(false)
                        activity.runOnUiThread {
                            if (!valid || activity.isDestroyed) {
                                result.error("invalid", null, null)
                            } else try {
                                result.success(install(file))
                            } catch (_: RuntimeException) {
                                result.error("installer", null, null)
                            }
                        }
                    }.start()
                }
                else -> result.notImplemented()
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun matches(file: File, code: Int): Boolean {
        val pm = activity.packageManager
        // Some Android releases only populate archive certificates when the
        // legacy flag is also present. Compare the same nonempty signer set on both sides.
        val flags = if (Build.VERSION.SDK_INT >= 28) {
            PackageManager.GET_SIGNING_CERTIFICATES or PackageManager.GET_SIGNATURES
        } else PackageManager.GET_SIGNATURES
        val candidate = pm.getPackageArchiveInfo(file.absolutePath, flags) ?: return false
        val installed = pm.getPackageInfo(activity.packageName, flags)
        fun PackageInfo.version() = if (Build.VERSION.SDK_INT >= 28) longVersionCode else versionCode.toLong()
        val useCurrent = Build.VERSION.SDK_INT >= 28 && candidate.signingInfo != null
        fun PackageInfo.signers() = if (Build.VERSION.SDK_INT >= 28 && useCurrent) {
            signingInfo?.apkContentsSigners?.toSet()
        } else signatures?.toSet()
        val trusted = installed.signers()
        return candidate.packageName == activity.packageName &&
            candidate.version() == code.toLong() && candidate.version() > installed.version() &&
            !trusted.isNullOrEmpty() && trusted == candidate.signers()
    }

    private fun install(file: File): Boolean {
        if (Build.VERSION.SDK_INT >= 26 && !activity.packageManager.canRequestPackageInstalls()) {
            activity.startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:" + activity.packageName)))
            return false
        }
        val uri = FileProvider.getUriForFile(activity, activity.packageName + ".updates", file)
        activity.startActivity(Intent(Intent.ACTION_VIEW)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
        return true
    }
}
