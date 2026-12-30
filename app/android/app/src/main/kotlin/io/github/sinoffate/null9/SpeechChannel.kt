package io.github.sinoffate.null9

import android.content.Context
import android.media.AudioFormat
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.speech.tts.TextToSpeech
import android.speech.tts.UtteranceProgressListener
import android.speech.tts.Voice
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.util.Locale

/**
 * Turns text into sound with the voices of the phone. Only voices that say they need no network
 * are listed or used. The Dart code plays the sound.
 */
class SpeechChannel(private val context: Context, messenger: BinaryMessenger) {
    private val main = Handler(Looper.getMainLooper())
    private var speech: TextToSpeech? = null

    /** What waits for the phone's speech service. Null once it has answered. */
    private var waiting: MutableList<() -> Unit>? = null
    private val texts = HashMap<String, Text>()
    private var count = 0

    private class Text(val result: MethodChannel.Result) {
        val sound = ByteArrayOutputStream()
        var rate = 0
        var isUsable = false
    }

    init {
        MethodChannel(messenger, "null9/speech").setMethodCallHandler(::onCall)
    }

    private fun onCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "voices" -> whenReady { answer(result) { result.success(voices().map(::describe)) } }
            "speak" -> whenReady { answer(result) { speak(call, result) } }
            else -> result.notImplemented()
        }
    }

    /** What went wrong could quote the text, so it goes nowhere. */
    private fun answer(result: MethodChannel.Result, work: () -> Unit) {
        try {
            work()
        } catch (error: RuntimeException) {
            result.error("failed", null, null)
        } catch (error: IOException) {
            result.error("failed", null, null)
        }
    }

    private fun whenReady(work: () -> Unit) {
        waiting?.let {
            it.add(work)
            return
        }
        if (speech != null) {
            work()
            return
        }
        waiting = mutableListOf(work)
        speech = TextToSpeech(context) { status -> main.post { onReady(status) } }
    }

    private fun onReady(status: Int) {
        val work = waiting ?: return
        waiting = null
        if (status == TextToSpeech.SUCCESS) {
            speech?.setOnUtteranceProgressListener(Listener())
        } else {
            // The phone has no speech service now. The next call looks again.
            speech?.shutdown()
            speech = null
        }
        work.forEach { it() }
    }

    private fun voices(): List<Voice> = try {
        speech?.voices.orEmpty().filter(::worksOffline).sortedBy { it.name }
    } catch (error: RuntimeException) {
        // Some speech services fail here when they have no voices.
        emptyList()
    }

    private fun worksOffline(voice: Voice) = !voice.isNetworkConnectionRequired &&
        TextToSpeech.Engine.KEY_FEATURE_NOT_INSTALLED !in voice.features.orEmpty()

    private fun describe(voice: Voice) = mapOf(
        "id" to voice.name,
        "name" to voice.locale.displayName,
        "language" to voice.locale.toLanguageTag(),
    )

    private fun choose(wanted: String?): Voice? {
        val voices = voices()
        val usual = speech?.defaultVoice?.name
        val language = Locale.getDefault().language
        return voices.find { it.name == wanted }
            ?: voices.find { it.name == usual }
            ?: voices.find { it.locale.language == language }
            ?: voices.firstOrNull()
    }

    private fun speak(call: MethodCall, result: MethodChannel.Result) {
        val voice = choose(call.argument("voice"))
        val speech = speech
        if (voice == null || speech == null) {
            result.error("no_voice", null, null)
            return
        }
        // Without this, the voice from before would speak, and that could be one that needs a
        // network.
        check(speech.setVoice(voice) == TextToSpeech.SUCCESS)
        speech.setSpeechRate(call.argument<Double>("speed")!!.toFloat())

        val id = (++count).toString()
        // The phone wants a file. The sound comes to the listener too, so the name of the file
        // goes away at once, and the rest when the phone is done with it.
        val file = File.createTempFile("speech", null, context.cacheDir)
        texts[id] = Text(result)
        val status = try {
            speech.synthesizeToFile(call.argument<String>("text")!!, Bundle(), file, id)
        } catch (error: RuntimeException) {
            texts.remove(id)
            throw error
        } finally {
            file.delete()
        }
        if (status != TextToSpeech.SUCCESS) finish(id, false)
    }

    private fun finish(id: String, isFine: Boolean) {
        val text = texts.remove(id) ?: return
        if (isFine && text.isUsable) {
            text.result.success(mapOf("rate" to text.rate, "sound" to text.sound.toByteArray()))
        } else {
            text.result.error("failed", null, null)
        }
    }

    /** The phone calls this on threads of its own, but in order. */
    private inner class Listener : UtteranceProgressListener() {
        override fun onStart(id: String) = Unit

        override fun onBeginSynthesis(id: String, rate: Int, format: Int, channels: Int) {
            main.post {
                val text = texts[id] ?: return@post
                text.rate = rate
                text.isUsable = format == AudioFormat.ENCODING_PCM_16BIT && channels == 1
            }
        }

        override fun onAudioAvailable(id: String, audio: ByteArray) {
            main.post { texts[id]?.sound?.write(audio, 0, audio.size) }
        }

        override fun onDone(id: String) {
            main.post { finish(id, true) }
        }

        @Deprecated("Older phones call this one")
        override fun onError(id: String) {
            main.post { finish(id, false) }
        }

        override fun onError(id: String, errorCode: Int) {
            main.post { finish(id, false) }
        }

        override fun onStop(id: String, interrupted: Boolean) {
            main.post { finish(id, false) }
        }
    }

    fun close() {
        speech?.shutdown()
        speech = null
    }
}
