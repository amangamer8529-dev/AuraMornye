package com.zarz.mornye

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout

/** Stage an already verified, same-signed APK in PackageInstaller. The system
 * owns the bytes before it shows confirmation, even on devices where a vendor
 * installer loses access to a FileProvider URI. No silent installs.
 */
internal object FroggyUpdateSession {
    private val waiting = ConcurrentHashMap<Int, CompletableDeferred<Intent>>()

    private fun action(context: Context, id: Int) = "${context.packageName}.UPDATE_RESULT.$id"

    /** Call on the UI thread. Invoke launch only while the original UI is active. */
    suspend fun confirm(
        context: Context,
        apk: File,
        launch: (Intent) -> Boolean,
    ): String {
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(PackageInstaller.SessionParams.MODE_FULL_INSTALL).apply {
            setAppPackageName(context.packageName)
            setSize(apk.length())
            if (Build.VERSION.SDK_INT >= 31) {
                setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_REQUIRED)
            }
        }
        val id = installer.createSession(params)
        val pending = CompletableDeferred<Intent>()
        waiting[id] = pending
        var handedOff = false
        try {
            withContext(Dispatchers.IO) {
                installer.openSession(id).use { session ->
                    session.openWrite("base.apk", 0L, apk.length()).use { destination ->
                        apk.inputStream().use { it.copyTo(destination, 128 * 1024) }
                        session.fsync(destination)
                    }
                    // PackageInstaller fills the extras. Only this explicit, private
                    // receiver can handle the result for this particular session.
                    val intent = Intent(context, FroggyInstallStatusReceiver::class.java)
                        .setAction(action(context, id))
                    val flags = if (Build.VERSION.SDK_INT >= 31) PendingIntent.FLAG_MUTABLE else 0
                    val callback = PendingIntent.getBroadcast(context, id, intent, flags)
                    session.commit(callback.intentSender)
                }
            }
            val status = withTimeout(60000L) { pending.await() }
            return when (status.getIntExtra(PackageInstaller.EXTRA_STATUS, PackageInstaller.STATUS_FAILURE)) {
                PackageInstaller.STATUS_PENDING_USER_ACTION -> {
                    @Suppress("DEPRECATION")
                    val prompt = status.getParcelableExtra<Intent>(Intent.EXTRA_INTENT)
                    if (prompt != null && launch(prompt)) {
                        handedOff = true
                        "launched"
                    } else {
                        "retry"
                    }
                }
                PackageInstaller.STATUS_SUCCESS -> {
                    handedOff = true
                    "launched"
                }
                PackageInstaller.STATUS_FAILURE_STORAGE -> "storage"
                PackageInstaller.STATUS_FAILURE_INVALID -> "invalid"
                PackageInstaller.STATUS_FAILURE_BLOCKED -> "permission"
                else -> "unavailable"
            }
        } finally {
            waiting.remove(id)
            if (!handedOff) runCatching { installer.abandonSession(id) }
        }
    }

    fun receive(context: Context, intent: Intent) {
        val id = intent.getIntExtra(PackageInstaller.EXTRA_SESSION_ID, -1)
        if (id >= 0 && intent.action == action(context, id)) {
            waiting[id]?.complete(intent)
        }
    }
}

class FroggyInstallStatusReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        FroggyUpdateSession.receive(context, intent)
    }
}
