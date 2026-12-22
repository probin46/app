package com.lumachat.app

import android.media.MediaRecorder
import android.content.Intent
import android.content.ComponentName
import android.media.RingtoneManager
import android.net.Uri
import android.os.Build
import android.app.PictureInPictureParams
import android.util.Rational
import android.view.WindowManager
import io.flutter.embedding.android.FlutterFragmentActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterFragmentActivity() {

    private val CHANNEL = "com.lumachat.app/recorder"
    private var recorder: MediaRecorder? = null
    private var currentPath: String? = null
    private var ringtonePickerResult: MethodChannel.Result? = null
    private val ringtonePickerRequestCode = 7301

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // Add inside your existing MainActivity.configureFlutterEngine(...)
// imports: android.view.WindowManager, io.flutter.plugin.common.MethodChannel
MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lumachat.app/secure")
    .setMethodCallHandler { call, result ->
        if (call.method == "setSecure") {
            val on = call.argument<Boolean>("enabled") ?: false
            runOnUiThread {
                if (on) window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
                else window.clearFlags(WindowManager.LayoutParams.FLAG_SECURE)
            }
            result.success(null)
        } else result.notImplemented()
    }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lumachat.app/icon")
            .setMethodCallHandler { call, result ->
                if (call.method != "setAppIcon") {
                    result.notImplemented()
                    return@setMethodCallHandler
                }
                val selected = call.argument<String>("icon")?.lowercase() ?: "default"
                val aliases = mapOf(
                    "default" to "$packageName.MainActivityDefault",
                    "gold" to "$packageName.MainActivityGold",
                    "neon" to "$packageName.MainActivityNeon"
                )
                if (!aliases.containsKey(selected)) {
                    result.error("INVALID_ICON", "Unknown Luma app icon", null)
                    return@setMethodCallHandler
                }
                try {
                    aliases.forEach { (key, className) ->
                        val state = if (key == selected)
                            android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_ENABLED
                        else
                            android.content.pm.PackageManager.COMPONENT_ENABLED_STATE_DISABLED
                        packageManager.setComponentEnabledSetting(
                            ComponentName(this, className),
                            state,
                            android.content.pm.PackageManager.DONT_KILL_APP
                        )
                    }
                    result.success(true)
                } catch (e: Exception) {
                    result.error("ICON_SWITCH_FAILED", e.message, null)
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lumachat.app/pip")
            .setMethodCallHandler { call, result ->
                if (call.method == "enterPictureInPicture") {
                    if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) {
                        result.success(false)
                    } else {
                        try {
                            val params = PictureInPictureParams.Builder()
                                .setAspectRatio(Rational(9, 16))
                                .build()
                            result.success(enterPictureInPictureMode(params))
                        } catch (e: Exception) {
                            result.error("PIP_FAILED", e.message, null)
                        }
                    }
                } else {
                    result.notImplemented()
                }
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "com.lumachat.app/system_ringtone")
            .setMethodCallHandler { call, result ->
                if (call.method == "openNotificationSettings") {
                    try {
                        val intent = Intent(android.provider.Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                            putExtra(android.provider.Settings.EXTRA_APP_PACKAGE, packageName)
                        }
                        startActivity(intent)
                        result.success(null)
                    } catch (e: Exception) {
                        result.error("NOTIFICATION_SETTINGS_FAILED", e.message, null)
                    }
                } else if (call.method == "pickCallRingtone") {
                    try {
                        val intent = Intent(RingtoneManager.ACTION_RINGTONE_PICKER).apply {
                            putExtra(RingtoneManager.EXTRA_RINGTONE_TYPE, RingtoneManager.TYPE_RINGTONE)
                            putExtra(RingtoneManager.EXTRA_RINGTONE_TITLE, "Choose call ringtone")
                            putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_DEFAULT, true)
                            putExtra(RingtoneManager.EXTRA_RINGTONE_SHOW_SILENT, false)
                            val current = call.argument<String>("uri")
                            putExtra(RingtoneManager.EXTRA_RINGTONE_EXISTING_URI,
                                current?.let { Uri.parse(it) } ?: RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE))
                        }
                        ringtonePickerResult = result
                        startActivityForResult(intent, ringtonePickerRequestCode)
                    } catch (e: Exception) {
                        ringtonePickerResult = null
                        result.error("RINGTONE_PICKER_FAILED", e.message, null)
                    }
                } else result.notImplemented()
            }

        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "start" -> {
                        val path = call.argument<String>("path")
                        if (path == null) {
                            result.error("NO_PATH", "path is null", null)
                            return@setMethodCallHandler
                        }
                        try {
                            startRecording(path)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("START_FAILED", e.message, null)
                        }
                    }
                    "stop" -> {
                        try {
                            val path = stopRecording()
                            result.success(path)
                        } catch (e: Exception) {
                            result.error("STOP_FAILED", e.message, null)
                        }
                    }
                    "cancel" -> {
                        try {
                            cancelRecording()
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("CANCEL_FAILED", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun startRecording(path: String) {
        // Release any existing recorder
        try {
            recorder?.release()
        } catch (_: Exception) {}
        recorder = null

        val file = File(path)
        file.parentFile?.mkdirs()

        recorder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
            MediaRecorder(this)
        } else {
            @Suppress("DEPRECATION")
            MediaRecorder()
        }.apply {
            setAudioSource(MediaRecorder.AudioSource.MIC)
            setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
            setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
            setAudioEncodingBitRate(128000)
            setAudioSamplingRate(44100)
            setOutputFile(path)
            prepare()
            start()
        }
        currentPath = path
    }

    private fun stopRecording(): String? {
        val path = currentPath
        try {
            recorder?.stop()
        } catch (_: Exception) {
            // stop() throws when no data was recorded — ignore, still return path
        } finally {
            try {
                recorder?.release()
            } catch (_: Exception) {}
            recorder = null
            currentPath = null
        }
        return path
    }

    private fun cancelRecording() {
        try {
            recorder?.stop()
        } catch (_: Exception) {
        } finally {
            try {
                recorder?.release()
            } catch (_: Exception) {}
            recorder = null
        }
        currentPath?.let {
            val f = File(it)
            if (f.exists()) f.delete()
        }
        currentPath = null
    }

    @Deprecated("Deprecated in Android API")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == ringtonePickerRequestCode) {
            val pending = ringtonePickerResult
            ringtonePickerResult = null
            if (resultCode == RESULT_OK) {
                val uri = data?.getParcelableExtra<Uri>(RingtoneManager.EXTRA_RINGTONE_PICKED_URI)
                pending?.success(uri?.toString())
            } else pending?.success(null)
        }
    }

    override fun onDestroy() {
        try {
            recorder?.release()
        } catch (_: Exception) {}
        recorder = null
        super.onDestroy()
    }
}
