package dev.chuk.chat.assist

/** Up to ten seconds before Flutter subscribes. At most one outstanding
 * wakeup on the UI thread, even while the engine is still starting. */
internal class PendingAudio(private val capacity: Int = 500) {
  private val frames = ArrayDeque<ByteArray>()

  @Synchronized fun offer(frame: ByteArray): Boolean {
    if (frames.size == capacity) frames.removeFirst()
    frames.addLast(frame)
    return frames.size == 1
  }

  @Synchronized fun take(): List<ByteArray> = frames.toList().also { frames.clear() }

  @Synchronized fun clear() = frames.clear()
}
