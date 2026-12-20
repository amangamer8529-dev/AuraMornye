package com.zarz.mornye

import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.result.contract.ActivityResultContracts
import androidx.core.content.pm.PackageInfoCompat
import androidx.lifecycle.Lifecycle
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

/** Only the APK in Froggy's private update directory may go to the system installer. */
internal class FroggyUpdateInstaller(private val activity: MainActivity) {
    private data class Request(
        val file: File,
        val version: String,
        val result: MethodChannel.Result,
    )

    private val updateDirectory get() = File(activity.cacheDir, "froggy-updates")
    private var channel: MethodChannel? = null
    private var pending: Request? = null

    private val permission = activity.registerForActivityResult(
        ActivityResultContracts.StartActivityForResult(),
    ) {
        // Settings often returns RESULT_CANCELED even after the switch was enabled.
        val request = pending ?: return@registerForActivityResult
        if (allowed()) checkAndLaunch(request, ask = false) else finish(request, "permission")
    }

    fun attach(messenger: BinaryMessenger) {
        channel = MethodChannel(messenger, "com.amangamer.froggy/updates").also { bridge ->
            bridge.setMethodCallHandler { call, result ->
                if (call.method == "directory") {
                    result.success(updateDirectory.absolutePath)
                    return@setMethodCallHandler
                }
                if (call.method != "install") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                if (pending != null) {
                    result.success("busy")
                    return@setMethodCallHandler
                }
                val path = call.argument<String>("path")
                val version = call.argument<String>("version")
                if (path.isNullOrBlank() || version.isNullOrBlank()) {
                    result.success("invalid")
                    return@setMethodCallHandler
                }
                val request = Request(File(path), version, result)
                pending = request
                checkAndLaunch(request, ask = true)
            }
        }
    }

    fun detach() {
        channel?.setMethodCallHandler(null)
        channel = null
        pending?.let { finish(it, "retry") }
    }

    private fun finish(request: Request, status: String) {
        if (request !== pending) return
        pending = null
        request.result.success(status)
    }

    private fun allowed(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            activity.packageManager.canRequestPackageInstalls()

    private fun checkAndLaunch(request: Request, ask: Boolean) {
        activity.scope.launch {
            try {
                val failure = withContext(Dispatchers.IO) { inspect(request) }
                if (pending !== request) return@launch
                if (failure != null) {
                    finish(request, failure)
                    return@launch
                }
                if (activity.isFinishing || activity.isDestroyed ||
                    !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
                    finish(request, "retry")
                    return@launch
                }
                if (!allowed()) {
                    if (!ask) {
                        finish(request, "permission")
                        return@launch
                    }
                    permission.launch(Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.fromParts("package", activity.packageName, null),
                    ))
                    return@launch
                }
                val status = FroggyUpdateSession.confirm(activity, request.file) { intent ->
                    if (pending !== request || activity.isFinishing || activity.isDestroyed ||
                        !activity.lifecycle.currentState.isAtLeast(Lifecycle.State.STARTED)) {
                        false
                    } else {
                        activity.startActivity(intent)
                        true
                    }
                }
                finish(request, status)
            } catch (error: Exception) {
                android.util.Log.w("Froggy", "Could not open update installer", error)
                finish(request, "unavailable")
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun inspect(request: Request): String? {
        val file = request.file.canonicalFile
        val dir = updateDirectory.canonicalFile
        if (file.parentFile != dir || !file.name.startsWith("Froggy-") ||
            !file.name.endsWith(".apk") || !file.isFile) return "invalid"

        val pm = activity.packageManager
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val apk = pm.getPackageArchiveInfo(file.path, flags) ?: return "invalid"
        val installed = pm.getPackageInfo(activity.packageName, flags)
        return updateRejection(
            installed.packageName, apk.packageName,
            request.version, apk.versionName,
            PackageInfoCompat.getLongVersionCode(installed),
            PackageInfoCompat.getLongVersionCode(apk),
            signer(installed), signer(apk),
        )
    }

    @Suppress("DEPRECATION")
    private fun signer(info: PackageInfo): String? {
        val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners
        } else {
            info.signatures
        }
        return signers?.singleOrNull()?.toCharsString()
    }
}
