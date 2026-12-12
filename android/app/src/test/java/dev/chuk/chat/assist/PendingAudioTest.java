package dev.chuk.chat.assist;

import static org.junit.Assert.*;
import java.util.List;
import org.junit.Test;

public class PendingAudioTest {
  @Test public void coldStartDrainsOnceInOrderThenRearms() {
    PendingAudio audio = new PendingAudio();
    byte[] first = {1, 2};
    byte[] second = {3, 4};
    assertTrue(audio.offer(first));
    assertFalse(audio.offer(second));
    List<byte[]> frames = audio.take();
    assertEquals(2, frames.size());
    assertArrayEquals(first, frames.get(0));
    assertArrayEquals(second, frames.get(1));
    assertTrue(audio.take().isEmpty());
    assertTrue(audio.offer(first));
  }

  @Test public void backlogIsBoundedAndClosingDiscardsSpeech() {
    PendingAudio audio = new PendingAudio(2);
    audio.offer(new byte[]{1});
    audio.offer(new byte[]{2});
    audio.offer(new byte[]{3});
    List<byte[]> frames = audio.take();
    assertEquals(2, frames.size());
    assertArrayEquals(new byte[]{2}, frames.get(0));
    assertArrayEquals(new byte[]{3}, frames.get(1));
    audio.offer(new byte[]{4});
    audio.clear();
    assertTrue(audio.take().isEmpty());
  }
}
