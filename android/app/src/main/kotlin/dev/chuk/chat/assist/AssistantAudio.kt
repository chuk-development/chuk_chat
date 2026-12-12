package dev.chuk.chat.assist

import android.annotation.SuppressLint
import android.media.AudioFormat
import android.media.AudioRecord
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.EventChannel
import java.util.concurrent.Executors

/** One recorder per activity. Only the assist gesture starts it ahead of Dart. */
internal class AssistantAudio : EventChannel.StreamHandler {
  private val main = Handler(Looper.getMainLooper())
  private val worker = Executors.newSingleThreadExecutor()
  private var sink: EventChannel.EventSink? = null
  private var visible = false
  @Volatile private var capture: PendingAudio? = null

  fun show(prebuffer: Boolean) {
    visible = true
    if (prebuffer || sink != null) start()
    if (prebuffer && sink == null) {
      // An engine that fails to subscribe must not leave the mic running.
      val initial = capture
      main.postDelayed({
        if (sink == null && capture === initial) stop()
      }, 10000)
    }
  }

  fun hide() {
    visible = false
    stop()
    sink?.endOfStream()
    sink = null
  }

  fun dispose() {
    hide()
    worker.shutdown()
  }

  override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
    sink = events
    if (!visible) return
    start()
    capture?.let { drain(it) }
  }

  override fun onCancel(arguments: Any?) {
    sink = null
    stop()
  }

  private fun stop() {
    val old = capture
    capture = null
    old?.clear()
  }

  private fun start() {
    if (capture != null || worker.isShutdown) return
    val current = PendingAudio()
    capture = current
    worker.execute { record(current) }
  }

  // Permission is checked by the activity before prebuffering and requested
  // by the Flutter surface before subscribing. Revocation still fails closed.
  @SuppressLint("MissingPermission")
  private fun record(current: PendingAudio) {
    if (capture !== current) return
    var mic: AudioRecord? = null
    try {
      val rate = 16000
      val mono = AudioFormat.CHANNEL_IN_MONO
      val pcm = AudioFormat.ENCODING_PCM_16BIT
      val minimum = AudioRecord.getMinBufferSize(rate, mono, pcm)
      check(minimum > 0)
      mic = AudioRecord(MediaRecorder.AudioSource.VOICE_RECOGNITION, rate, mono, pcm,
        maxOf(minimum, 6400))
      mic.startRecording()
      check(mic.recordingState == AudioRecord.RECORDSTATE_RECORDING)
      while (capture === current) {
        val frame = ByteArray(640) // 20 ms, PCM16 mono
        val read = mic.read(frame, 0, frame.size)
        check(read > 0)
        if (capture !== current) break
        if (current.offer(if (read == frame.size) frame else frame.copyOf(read))) {
          main.post { drain(current) }
        }
      }
    } catch (_: Exception) {
      main.post {
        if (capture === current) {
          stop()
          sink?.error("microphone", "Audio capture failed", null)
        }
      }
    } finally {
      mic?.release()
    }
  }

  private fun drain(current: PendingAudio) {
    if (capture !== current) return
    val target = sink ?: return // onListen drains the cold-start backlog
    for (frame in current.take()) target.success(frame)
  }
}
