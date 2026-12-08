package com.example.lettuceguard

import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var audio: AlertAudioPlayer? = null
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        audio = AlertAudioPlayer(this)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lettuceguard/alert_audio")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "play" -> {
                        try {
                            if (audio?.play(call.argument<String>("severity") ?: "warning") == true) {
                                result.success(null)
                            } else result.error("audio_unavailable", "Audio focus unavailable", null)
                        } catch (_: Exception) {
                            audio?.stop()
                            result.error("audio_unavailable", "Audio playback unavailable", null)
                        }
                    }
                    "stop" -> { audio?.stop(); result.success(null) }
                    else -> result.notImplemented()
                }
            }
    }
    override fun onPause() {
        audio?.foreground = false
        audio?.stop()
        super.onPause()
    }
    override fun onResume() {
        super.onResume()
        audio?.foreground = true
    }
    override fun onDestroy() {
        audio?.stop()
        audio = null
        super.onDestroy()
    }
}
