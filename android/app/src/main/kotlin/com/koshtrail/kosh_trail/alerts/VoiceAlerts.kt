package com.koshtrail.kosh_trail.alerts

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.media.ToneGenerator
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.util.Log
import java.util.Locale
import java.util.concurrent.atomic.AtomicInteger

enum class Chime(val tone: Int, val durationMs: Int) {
    /** Double beep: you left the trail. */
    OFF_TRAIL(ToneGenerator.TONE_PROP_BEEP2, 400),
    /** Short acknowledgement: back on trail. */
    ON_TRAIL(ToneGenerator.TONE_PROP_ACK, 250),
    /** Urgent: group / guide alert. */
    GROUP(ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, 600),
    NONE(-1, 0),
}

/**
 * TextToSpeech + transient audio focus (ducking music) + ToneGenerator chime.
 * Construct on the main thread (TTS binds to its engine there); [announce] is thread-safe.
 */
class VoiceAlerts(context: Context) : TextToSpeech.OnInitListener {

    private val app = context.applicationContext
    private val audio = app.getSystemService(Context.AUDIO_SERVICE) as AudioManager

    private val attrs = AudioAttributes.Builder()
        .setUsage(AudioAttributes.USAGE_ASSISTANCE_NAVIGATION_GUIDANCE)
        .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
        .build()

    private val focusRequest = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN_TRANSIENT_MAY_DUCK)
        .setAudioAttributes(attrs)
        .setOnAudioFocusChangeListener { }
        .build()

    private val tone: ToneGenerator? = try {
        ToneGenerator(AudioManager.STREAM_MUSIC, 90)
    } catch (t: Throwable) {
        Log.w(TAG, "ToneGenerator unavailable", t); null
    }

    private var tts: TextToSpeech? = TextToSpeech(app, this)
    @Volatile var ready = false
        private set
    @Volatile var failed = false
        private set
    @Volatile var muted = false

    private val pending = ArrayList<Pair<String, Chime>>()
    private val inFlight = AtomicInteger(0)
    private val ids = AtomicInteger(0)

    override fun onInit(status: Int) {
        val engine = tts
        if (status != TextToSpeech.SUCCESS || engine == null) {
            failed = true
            Log.w(TAG, "TTS init failed: $status")
            return
        }
        val lang = engine.setLanguage(Locale.getDefault())
        if (lang == TextToSpeech.LANG_MISSING_DATA || lang == TextToSpeech.LANG_NOT_SUPPORTED) {
            engine.setLanguage(Locale.US)
        }
        engine.setAudioAttributes(attrs)
        engine.setSpeechRate(0.95f)
        engine.setOnUtteranceProgressListener(object : UtteranceProgressListener() {
            override fun onStart(utteranceId: String?) = Unit
            override fun onDone(utteranceId: String?) = finished(utteranceId)
            @Deprecated("Deprecated in Java")
            override fun onError(utteranceId: String?) = finished(utteranceId)
            override fun onError(utteranceId: String?, errorCode: Int) = finished(utteranceId)
        })
        ready = true
        val queued = synchronized(pending) { ArrayList(pending).also { pending.clear() } }
        for ((text, chime) in queued) speakNow(text, chime)
    }

    private fun finished(id: String?) {
        if (id == null || !id.startsWith(SPEECH_PREFIX)) return
        if (inFlight.decrementAndGet() <= 0) {
            inFlight.set(0)
            audio.abandonAudioFocusRequest(focusRequest)
        }
    }

    /**
     * Plays [chime] then speaks [text]. Respects [muted] unless [force] (voice test).
     */
    fun announce(text: String, chime: Chime, force: Boolean = false) {
        if (muted && !force) return
        if (!ready) {
            if (failed) { playChime(chime); return }
            synchronized(pending) {
                if (pending.size >= 4) pending.removeAt(0)
                pending.add(text to chime)
            }
            return
        }
        speakNow(text, chime)
    }

    private fun speakNow(text: String, chime: Chime) {
        val engine = tts ?: return
        audio.requestAudioFocus(focusRequest)
        // Drop a backlog instead of reading stale alerts minutes late.
        val mode = if (inFlight.get() >= 3) TextToSpeech.QUEUE_FLUSH else TextToSpeech.QUEUE_ADD
        if (mode == TextToSpeech.QUEUE_FLUSH) inFlight.set(0)
        playChime(chime)
        if (chime != Chime.NONE) {
            engine.playSilentUtterance(chime.durationMs + 150L, mode, "gap-" + ids.incrementAndGet())
        }
        inFlight.incrementAndGet()
        val queueMode = if (chime != Chime.NONE) TextToSpeech.QUEUE_ADD else mode
        val r = engine.speak(text, queueMode, null, SPEECH_PREFIX + ids.incrementAndGet())
        if (r != TextToSpeech.SUCCESS) finished(SPEECH_PREFIX)
    }

    fun playChime(chime: Chime) {
        if (chime == Chime.NONE) return
        try { tone?.startTone(chime.tone, chime.durationMs) } catch (t: Throwable) { Log.w(TAG, "tone", t) }
    }

    fun shutdown() {
        try { tts?.stop(); tts?.shutdown() } catch (_: Throwable) {}
        tts = null
        ready = false
        try { tone?.release() } catch (_: Throwable) {}
        audio.abandonAudioFocusRequest(focusRequest)
    }

    companion object {
        private const val TAG = "KoshTrailVoice"
        private const val SPEECH_PREFIX = "kt-"
    }
}
