package com.zarz.mornye

import android.app.SearchManager
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/** Use the Android play request only after in-app sources have been exhausted.
 * The receiving app owns its sign-in, playback, selection and quality settings.
 * Never dispatch an extension-provided URL, package name or arbitrary intent. */
internal object FroggyMusicApps {
    fun attach(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        MethodChannel(messenger, "froggy/music-apps").setMethodCallHandler { call, result ->
            if (call.method != "requestPlayback") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val name = call.argument<String>("title")?.trim().orEmpty()
            val artist = call.argument<String>("artist")?.trim().orEmpty()
            val providers = call.argument<List<String>>("providers").orEmpty()
            if (name.isBlank() || artist.isBlank() || name.length > 512 || artist.length > 512) {
                result.success(false)
                return@setMethodCallHandler
            }
            val sent = providers.distinct().any { provider ->
                val target = when (provider) {
                    "amazon" -> "com.amazon.mp3"
                    "ytmusic-spotiflac" -> "com.google.android.apps.youtube.music"
                    else -> return@any false
                }
                val intent = Intent(MediaStore.INTENT_ACTION_MEDIA_PLAY_FROM_SEARCH)
                    .setPackage(target)
                    .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                    .putExtra(MediaStore.EXTRA_MEDIA_FOCUS, "vnd.android.cursor.item/audio")
                    .putExtra(MediaStore.EXTRA_MEDIA_TITLE, name)
                    .putExtra(MediaStore.EXTRA_MEDIA_ARTIST, artist)
                    .putExtra(SearchManager.QUERY, "$name $artist")
                try {
                    app.startActivity(intent)
                    true
                } catch (_: ActivityNotFoundException) {
                    false
                } catch (_: SecurityException) {
                    false
                }
            }
            // Dispatch can be confirmed here. The external player owns playback.
            result.success(sent)
        }
    }
}
