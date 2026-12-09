package com.example.onraasta

import android.app.NotificationChannel
import android.app.NotificationManager
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.RecognitionSupport
import android.speech.RecognitionSupportCallback
import android.speech.RecognizerIntent
import android.speech.SpeechRecognizer
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val updatesChannel = "onraasta_updates"
    private val imageDiagnosis by lazy { LocalImageDiagnosis(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val notifications = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
            notifications.createNotificationChannel(
                NotificationChannel(updatesChannel, "OnRaasta updates", NotificationManager.IMPORTANCE_DEFAULT)
            )
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "onraasta/local_image")
            .setMethodCallHandler(imageDiagnosis::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "onraasta/speech").setMethodCallHandler { call, result ->
            when (call.method) {
                "onDeviceAvailable" -> result.success(
                    Build.VERSION.SDK_INT >= Build.VERSION_CODES.S &&
                        SpeechRecognizer.isOnDeviceRecognitionAvailable(this)
                )
                "installedLanguages" -> installedSpeechLanguages(result)
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "onraasta/push").setMethodCallHandler { call, result ->
            if (call.method == "clearUpdates") {
                val notifications = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    for (notification in notifications.activeNotifications) {
                        if (notification.notification.channelId == updatesChannel) {
                            notifications.cancel(notification.tag, notification.id)
                        }
                    }
                } else {
                    notifications.cancelAll()
                }
                result.success(null)
            } else {
                result.notImplemented()
            }
        }
    }

    @Deprecated("Used by FlutterActivity for Android document picker results")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode == LocalImageDiagnosis.IMPORT_REQUEST) {
            imageDiagnosis.onImportResult(if (resultCode == RESULT_OK) data?.data else null)
        }
    }

    override fun onDestroy() {
        imageDiagnosis.close()
        super.onDestroy()
    }

    private fun installedSpeechLanguages(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU) {
            // Android 12 exposes locale discovery through the plugin's legacy API.
            result.success(null)
            return
        }
        if (!SpeechRecognizer.isOnDeviceRecognitionAvailable(this)) {
            result.success(emptyList<String>())
            return
        }
        val recognizer = try {
            SpeechRecognizer.createOnDeviceSpeechRecognizer(this)
        } catch (_: RuntimeException) {
            result.error("speech_unavailable", "On-device speech recognition is unavailable.", null)
            return
        }
        val intent = Intent(RecognizerIntent.ACTION_RECOGNIZE_SPEECH).apply {
            putExtra(RecognizerIntent.EXTRA_LANGUAGE_MODEL, RecognizerIntent.LANGUAGE_MODEL_FREE_FORM)
        }
        val handler = Handler(Looper.getMainLooper())
        var finished = false
        fun finish(languages: List<String>?) {
            if (finished) return
            finished = true
            recognizer.destroy()
            if (languages == null) {
                result.error("locales_unavailable", "Could not check installed speech languages.", null)
            } else {
                result.success(languages)
            }
        }
        handler.postDelayed({ finish(null) }, 3500)
        try {
            recognizer.checkRecognitionSupport(intent, mainExecutor, object : RecognitionSupportCallback {
                override fun onSupportResult(support: RecognitionSupport) {
                    finish(support.installedOnDeviceLanguages)
                }

                override fun onError(error: Int) {
                    finish(null)
                }
            })
        } catch (_: RuntimeException) {
            finish(null)
        }
    }
}
