package com.jalplay.jalplay

import android.app.Activity
import android.app.RecoverableSecurityException
import android.content.ContentUris
import android.content.ContentValues
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.MediaStore
import android.provider.OpenableColumns
import android.provider.Settings
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : AudioServiceActivity() {
    companion object {
        private const val REQ_DELETE_AUDIO = 4101
        private const val REQ_WRITE_AUDIO = 4102
        private const val REQ_DELETE_AUDIO_Q = 4103
        private const val REQ_WRITE_AUDIO_Q = 4104
    }

    private val intentChannelName = "com.jalplay/intent"
    private val updaterChannelName = "com.jalplay/updater"
    private val mediaFilesChannelName = "com.jalplay/media_files"

    private var intentMethodChannel: MethodChannel? = null
    private var pendingAudioPayload: Map<String, String>? = null

    private var pendingMediaResult: MethodChannel.Result? = null
    private var pendingMediaUri: Uri? = null
    private var pendingRenameTitle: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        extractAudioPayload(intent)?.let { pendingAudioPayload = it }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        intentMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            intentChannelName
        )
        intentMethodChannel?.setMethodCallHandler { call, result ->
            when (call.method) {
                "getInitialAudioUri" -> {
                    val payload = pendingAudioPayload
                    pendingAudioPayload = null
                    result.success(payload)
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            updaterChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getAppVersion" -> {
                    try {
                        val pkgInfo = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                            packageManager.getPackageInfo(
                                packageName,
                                PackageManager.PackageInfoFlags.of(0)
                            )
                        } else {
                            @Suppress("DEPRECATION")
                            packageManager.getPackageInfo(packageName, 0)
                        }
                        val versionCode = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
                            pkgInfo.longVersionCode
                        } else {
                            @Suppress("DEPRECATION")
                            pkgInfo.versionCode.toLong()
                        }
                        result.success(
                            mapOf(
                                "versionName" to (pkgInfo.versionName ?: "1.0.0"),
                                "versionCode" to versionCode
                            )
                        )
                    } catch (e: Exception) {
                        result.error("VERSION_ERROR", e.message, null)
                    }
                }
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path.isNullOrBlank()) {
                        result.error("INVALID_PATH", "APK path is empty", null)
                        return@setMethodCallHandler
                    }
                    result.success(installApk(path))
                }
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            mediaFilesChannelName
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "deleteSong" -> {
                    val id = (call.argument<Number>("id"))?.toLong()
                    if (id == null || id < 0) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    handleDeleteSong(id, result)
                }
                "renameSong" -> {
                    val id = (call.argument<Number>("id"))?.toLong()
                    val newTitle = call.argument<String>("newTitle")?.trim()
                    if (id == null || id < 0 || newTitle.isNullOrEmpty()) {
                        result.success(false)
                        return@setMethodCallHandler
                    }
                    handleRenameSong(id, newTitle, result)
                }
                else -> result.notImplemented()
            }
        }
    }

    private fun handleDeleteSong(songId: Long, result: MethodChannel.Result) {
        val uri = ContentUris.withAppendedId(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            songId
        )
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val pendingIntent = MediaStore.createDeleteRequest(
                    contentResolver,
                    listOf(uri)
                )
                pendingMediaResult = result
                pendingMediaUri = uri
                startIntentSenderForResult(
                    pendingIntent.intentSender,
                    REQ_DELETE_AUDIO,
                    null,
                    0,
                    0,
                    0
                )
            } else {
                val deleted = contentResolver.delete(uri, null, null) > 0
                result.success(deleted)
            }
        } catch (e: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                e is RecoverableSecurityException
            ) {
                pendingMediaResult = result
                pendingMediaUri = uri
                startIntentSenderForResult(
                    e.userAction.actionIntent.intentSender,
                    REQ_DELETE_AUDIO_Q,
                    null,
                    0,
                    0,
                    0
                )
            } else {
                result.success(false)
            }
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun handleRenameSong(
        songId: Long,
        newTitle: String,
        result: MethodChannel.Result
    ) {
        val uri = ContentUris.withAppendedId(
            MediaStore.Audio.Media.EXTERNAL_CONTENT_URI,
            songId
        )
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                val pendingIntent = MediaStore.createWriteRequest(
                    contentResolver,
                    listOf(uri)
                )
                pendingMediaResult = result
                pendingMediaUri = uri
                pendingRenameTitle = newTitle
                startIntentSenderForResult(
                    pendingIntent.intentSender,
                    REQ_WRITE_AUDIO,
                    null,
                    0,
                    0,
                    0
                )
            } else {
                result.success(applyMediaStoreRename(uri, newTitle))
            }
        } catch (e: SecurityException) {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                e is RecoverableSecurityException
            ) {
                pendingMediaResult = result
                pendingMediaUri = uri
                pendingRenameTitle = newTitle
                startIntentSenderForResult(
                    e.userAction.actionIntent.intentSender,
                    REQ_WRITE_AUDIO_Q,
                    null,
                    0,
                    0,
                    0
                )
            } else {
                result.success(false)
            }
        } catch (_: Exception) {
            result.success(false)
        }
    }

    private fun applyMediaStoreRename(uri: Uri, rawTitle: String): Boolean {
        val sanitizedTitle = rawTitle.replace(Regex("[/\\\\:*?\"<>|]"), "_").trim()
        if (sanitizedTitle.isEmpty()) return false

        var extension = ""
        try {
            contentResolver.query(
                uri,
                arrayOf(MediaStore.Audio.Media.DISPLAY_NAME),
                null,
                null,
                null
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idx = cursor.getColumnIndex(MediaStore.Audio.Media.DISPLAY_NAME)
                    if (idx >= 0) {
                        val currentName = cursor.getString(idx) ?: ""
                        val dot = currentName.lastIndexOf('.')
                        if (dot > 0 && dot < currentName.length - 1) {
                            extension = currentName.substring(dot)
                        }
                    }
                }
            }
        } catch (_: Exception) {
            // Proceed without extension if query fails
        }

        val newDisplayName = if (extension.isNotEmpty() &&
            !sanitizedTitle.endsWith(extension, ignoreCase = true)
        ) {
            "$sanitizedTitle$extension"
        } else {
            sanitizedTitle
        }

        val values = ContentValues().apply {
            put(MediaStore.Audio.Media.DISPLAY_NAME, newDisplayName)
            put(MediaStore.Audio.Media.TITLE, sanitizedTitle)
        }
        return try {
            contentResolver.update(uri, values, null, null) > 0
        } catch (_: Exception) {
            false
        }
    }

    @Suppress("DEPRECATION")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        when (requestCode) {
            REQ_DELETE_AUDIO -> {
                val res = pendingMediaResult
                clearPendingMediaOp()
                res?.success(resultCode == Activity.RESULT_OK)
                return
            }
            REQ_DELETE_AUDIO_Q -> {
                val res = pendingMediaResult
                val uri = pendingMediaUri
                clearPendingMediaOp()
                if (resultCode == Activity.RESULT_OK && uri != null) {
                    val ok = try {
                        contentResolver.delete(uri, null, null) > 0
                    } catch (_: Exception) {
                        false
                    }
                    res?.success(ok)
                } else {
                    res?.success(false)
                }
                return
            }
            REQ_WRITE_AUDIO, REQ_WRITE_AUDIO_Q -> {
                val res = pendingMediaResult
                val uri = pendingMediaUri
                val title = pendingRenameTitle
                clearPendingMediaOp()
                if (resultCode == Activity.RESULT_OK && uri != null && !title.isNullOrEmpty()) {
                    res?.success(applyMediaStoreRename(uri, title))
                } else {
                    res?.success(false)
                }
                return
            }
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun clearPendingMediaOp() {
        pendingMediaResult = null
        pendingMediaUri = null
        pendingRenameTitle = null
    }

    private fun installApk(filePath: String): String {
        val file = File(filePath)
        if (!file.exists()) {
            return "file_not_found"
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            val settingsIntent = Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            startActivity(settingsIntent)
            return "permission_required"
        }

        val apkUri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file
        )
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(installIntent)
        return "launched"
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val payload = extractAudioPayload(intent) ?: return
        val channel = intentMethodChannel
        if (channel != null) {
            channel.invokeMethod("onAudioUri", payload)
        } else {
            pendingAudioPayload = payload
        }
    }

    private fun extractAudioPayload(intent: Intent?): Map<String, String>? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        val uri: Uri = intent.data ?: return null
        val title = resolveDisplayName(uri)
        return buildMap {
            put("uri", uri.toString())
            if (!title.isNullOrBlank()) {
                put("title", title)
            }
        }
    }

    private fun resolveDisplayName(uri: Uri): String? {
        if (uri.scheme == "content") {
            try {
                contentResolver.query(
                    uri,
                    arrayOf(OpenableColumns.DISPLAY_NAME),
                    null,
                    null,
                    null
                )?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val idx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (idx >= 0) {
                            return cursor.getString(idx)?.substringBeforeLast('.')
                        }
                    }
                }
            } catch (_: Exception) {
                // Fall back to URI path segment
            }
        }
        return uri.lastPathSegment?.substringAfterLast('/')?.substringBeforeLast('.')
    }
}
