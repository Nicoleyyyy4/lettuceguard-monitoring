package com.example.lettuceguard

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.MediaPlayer
import android.os.Build
import android.os.Handler
import android.os.Looper

/** Short bursts only. Flutter owns selection and repetition; no background loop. */
class AlertAudioPlayer(private val context: Context) {
    var foreground = true
    private val manager = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    private val handler = Handler(Looper.getMainLooper())
    private var player: MediaPlayer? = null
    private var focus: AudioFocusRequest? = null
    private val listener = AudioManager.OnAudioFocusChangeListener { change ->
        if (change <= AudioManager.AUDIOFOCUS_LOSS) stop()
    }
    private val attributes = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ALARM)
        .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION).build()

    @Suppress("DEPRECATION")
    fun play(severity: String): Boolean {
        stop()
        if (!foreground) return false
        val resource = when (severity) {
            "warning" -> R.raw.lg_warning
            "critical" -> R.raw.lg_critical
            "emergency" -> R.raw.lg_emergency
            else -> return false
        }
        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val request = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
                .setAudioAttributes(attributes).setOnAudioFocusChangeListener(listener)
                .setAcceptsDelayedFocusGain(false).build()
            focus = request
            manager.requestAudioFocus(request)
        } else {
            manager.requestAudioFocus(listener, AudioManager.STREAM_ALARM,
                AudioManager.AUDIOFOCUS_GAIN_TRANSIENT)
        }
        if (granted != AudioManager.AUDIOFOCUS_REQUEST_GRANTED) { stop(); return false }
        val instance = MediaPlayer()
        player = instance
        instance.setAudioAttributes(attributes)
        context.resources.openRawResourceFd(resource).use { descriptor ->
            instance.setDataSource(descriptor.fileDescriptor, descriptor.startOffset, descriptor.length)
        }
        instance.setOnCompletionListener { stop() }
        instance.setOnErrorListener { _, _, _ -> stop(); true }
        instance.prepare()
        instance.start()
        handler.postDelayed({ if (player === instance) stop() }, 3000)
        return true
    }

    @Suppress("DEPRECATION")
    fun stop() {
        handler.removeCallbacksAndMessages(null)
        player?.release()
        player = null
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            focus?.let { manager.abandonAudioFocusRequest(it) }
        } else manager.abandonAudioFocus(listener)
        focus = null
    }
}
