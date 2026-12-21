package local.lightdesk.viewer;

import android.media.MediaCodec;
import android.media.MediaFormat;
import android.os.Build;
import android.view.Surface;
import java.nio.ByteBuffer;
import java.nio.charset.StandardCharsets;
import org.json.JSONObject;

final class Session {
  static {
    System.loadLibrary("lightdesk");
  }
  private static native long create();
  private native void run(long h, String invite, String settings);
  private static native void send(long h, byte[] data, boolean motion);
  private static native void stop(long h);
  private static native void release(long h);

  private final long handle = create();
  private final Desk desk;
  private final Surface surface;
  private final int width, fps;
  private MediaCodec decoder;
  private Thread drain;
  private volatile boolean closing;
  private volatile String reason = "";
  private boolean viewOnly = true;
  private int failures;

  Session(Desk desk, Surface surface, int width, int fps) {
    this.desk = desk;
    this.surface = surface;
    this.width = width;
    this.fps = fps;
  }
  void start(String invite, boolean hevc, int mbps) {
    String config = "{\"sdp\":\"\",\"width\":" + width + ",\"fps\":" + fps + ",\"mbps\":" + mbps
        + ",\"hevc\":" + hevc + "}";
    new Thread(() -> {
      try {
        run(handle, invite, config);
      } finally {
        closing = true;
        if (drain != null)
          try {
            drain.join();
          } catch (InterruptedException e) {
            Thread.currentThread().interrupt();
          }
        if (decoder != null)
          decoder.release();
        desk.runOnUiThread(() -> {
          desk.finished(this, reason);
          release(handle);
        });
      }
    }, "LightDesk-ICE").start();
  }
  void close() {
    if (!closing) {
      closing = true;
      stop(handle);
    }
  }
  void input(String data, boolean motion) {
    if (!closing && !viewOnly)
      send(handle, data.getBytes(StandardCharsets.UTF_8), motion);
  }
  private void open(JSONObject answer) throws Exception {
    viewOnly = "View".equals(answer.getString("mode"));
    String mime = answer.getBoolean("hevc") ? "video/hevc" : "video/avc";
    MediaFormat fmt = MediaFormat.createVideoFormat(mime, width, width * 9 / 16);
    fmt.setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 4 * 1024 * 1024);
    fmt.setInteger(MediaFormat.KEY_PRIORITY, 0);
    fmt.setInteger(MediaFormat.KEY_FRAME_RATE, fps);
    if (Build.VERSION.SDK_INT >= 30)
      fmt.setInteger(MediaFormat.KEY_LOW_LATENCY, 1);
    decoder = MediaCodec.createDecoderByType(mime);
    decoder.configure(fmt, surface, null, 0);
    decoder.start();
    drain = new Thread(this::display, "LightDesk-Surface");
    drain.start();
  }
  // Drain independently so the last frame after scrolling always appears.
  private void display() {
    MediaCodec.BufferInfo info = new MediaCodec.BufferInfo();
    boolean first = true;
    try {
      while (!closing) {
        int i = decoder.dequeueOutputBuffer(info, 20000);
        if (i < 0)
          continue;
        if (first) {
          MediaFormat f = decoder.getOutputFormat(i);
          int w = f.getInteger(MediaFormat.KEY_WIDTH), h = f.getInteger(MediaFormat.KEY_HEIGHT);
          if (f.containsKey("crop-right") && f.containsKey("crop-left"))
            w = f.getInteger("crop-right") - f.getInteger("crop-left") + 1;
          if (f.containsKey("crop-bottom") && f.containsKey("crop-top"))
            h = f.getInteger("crop-bottom") - f.getInteger("crop-top") + 1;
          final int x = w, y = h;
          desk.runOnUiThread(() -> desk.playing(this, x, y, viewOnly));
          first = false;
        }
        decoder.releaseOutputBuffer(i, true);
      }
    } catch (RuntimeException e) {
      if (!closing) {
        reason = "显示失败，请降低分辨率";
        close();
      }
    }
  }
  private boolean packet(int kind, ByteBuffer data) {
    if (closing)
      return false;
    try {
      if (kind == 0) {
        reason = StandardCharsets.UTF_8.decode(data).toString();
        return false;
      }
      if (kind == 1) {
        open(new JSONObject(StandardCharsets.UTF_8.decode(data).toString()));
        return true;
      }
      if (kind != 2)
        return true;
      int i = decoder.dequeueInputBuffer(2000);
      if (i < 0) {
        if (++failures > 30) {
          reason = "解码跟不上，请降低帧率";
          close();
        }
        return false;
      }
      failures = 0;
      ByteBuffer b = decoder.getInputBuffer(i);
      int n = data.remaining();
      b.clear();
      b.put(data);
      decoder.queueInputBuffer(i, 0, n, System.nanoTime() / 1000, 0);
      return true;
    } catch (Exception e) {
      reason = "无法解码，请尝试 H.264 或降低分辨率";
      close();
      return false;
    }
  }
}
