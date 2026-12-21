package local.lightdesk.viewer;

import android.app.*;
import android.graphics.Color;
import android.graphics.drawable.GradientDrawable;
import android.os.*;
import android.text.InputType;
import android.view.*;
import android.widget.*;
import java.util.Locale;
import org.json.JSONObject;

public final class Desk extends Activity implements SurfaceHolder.Callback {
  private Session session;
  private FrameLayout stage;
  private SurfaceView video;
  private LinearLayout form, bar;
  private EditText invite;
  private Spinner quality;
  private TextView status;
  private Button connect;
  private View cursor;
  private int seq, w, h;
  private boolean active, drag;
  private float x = .5f, y = .5f, lastX, lastY, zoom = 1;
  private GestureDetector gestures;
  private ScaleGestureDetector scale;
  private static final int[][] MODES = {{1920, 60, 8}, {2560, 60, 12}, {2560, 120, 12},
      {3840, 60, 24}, {5120, 60, 40}, {1920, 60, 8}};

  private int dp(int n) {
    return Math.round(n * getResources().getDisplayMetrics().density);
  }
  private Button button(String title, View.OnClickListener click) {
    Button b = new Button(this);
    b.setText(title);
    b.setAllCaps(false);
    b.setMinWidth(0);
    b.setMinimumWidth(0);
    b.setOnClickListener(click);
    return b;
  }
  @Override
  public void onCreate(Bundle state) {
    super.onCreate(state);
    LinearLayout root = new LinearLayout(this);
    root.setOrientation(LinearLayout.VERTICAL);
    root.setFitsSystemWindows(true);
    stage = new FrameLayout(this);
    root.addView(stage, new LinearLayout.LayoutParams(-1, 0, 1));
    video = new SurfaceView(this);
    video.getHolder().addCallback(this);
    stage.addView(video, new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
    cursor = new View(this);
    GradientDrawable dot = new GradientDrawable();
    dot.setShape(GradientDrawable.OVAL);
    dot.setColor(0xff4079ff);
    dot.setStroke(dp(2), Color.WHITE);
    cursor.setBackground(dot);
    stage.addView(cursor, dp(14), dp(14));
    cursor.setVisibility(View.GONE);
    form = new LinearLayout(this);
    form.setOrientation(LinearLayout.VERTICAL);
    form.setGravity(Gravity.CENTER);
    form.setBackgroundColor(Color.WHITE);
    stage.addView(form, -1, -1);
    TextView title = new TextView(this);
    title.setText("LightDesk");
    title.setTextSize(29);
    title.setTextColor(0xff182336);
    form.addView(title);
    invite = new EditText(this);
    invite.setSingleLine();
    invite.setHint("粘贴 LD2- 连接码");
    invite.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
    invite.setImportantForAutofill(View.IMPORTANT_FOR_AUTOFILL_NO);
    form.addView(invite, dp(292), dp(48));
    quality = new Spinner(this);
    quality.setAdapter(new ArrayAdapter<>(this, android.R.layout.simple_spinner_dropdown_item,
        new String[] {"1080p · 60", "1440p · 60", "1440p · 120", "4K · 60", "5K · 60",
            "1080p · 60 · H.264"}));
    form.addView(quality, dp(292), dp(48));
    connect = button("连接桌面", v -> toggle());
    form.addView(connect, dp(292), dp(48));
    status = new TextView(this);
    status.setText("单指移动 · 轻点单击 · 双指滚动");
    form.addView(status);
    bar = new LinearLayout(this);
    bar.setVisibility(View.GONE);
    for (String name : new String[] {"文字", "退格", "回车", "Esc", "断开"}) {
      bar.addView(button(name, v -> command(name)), new LinearLayout.LayoutParams(0, dp(48), 1));
    }
    root.addView(bar, -1, -2);
    stage.addOnLayoutChangeListener((v, l, t, r, b, ol, ot, or, ob) -> layoutVideo());
    stage.setBackgroundColor(Color.BLACK);
    installGestures();
    setContentView(root);
  }
  private void toggle() {
    if (session != null) {
      session.close();
      return;
    }
    String code = invite.getText().toString().trim();
    if (!code.matches("LD2-[A-Za-z0-9_-]{43}")) {
      status.setText("请输入完整连接码");
      return;
    }
    Surface surface = video.getHolder().getSurface();
    if (!surface.isValid()) {
      status.setText("显示层尚未就绪");
      return;
    }
    invite.setText("");
    invite.setEnabled(false);
    quality.setEnabled(false);
    connect.setText("取消连接");
    status.setText("正在建立直连…");
    int i = quality.getSelectedItemPosition();
    int[] m = MODES[i];
    Session next = new Session(this, surface, m[0], m[1]);
    session = next;
    next.start(code, i != 5, m[2]);
    stage.postDelayed(() -> {
      if (session == next && !active) {
        status.setText("未收到画面");
        next.close();
      }
    }, 20000);
  }
  void playing(Session src, int width, int height, boolean viewOnly) {
    if (session != src)
      return;
    active = true;
    w = width;
    h = height;
    seq = 0;
    x = y = .5f;
    zoom = 1;
    form.setVisibility(View.GONE);
    bar.setVisibility(View.VISIBLE);
    cursor.setVisibility(viewOnly ? View.GONE : View.VISIBLE);
    for (int i = 0; i < bar.getChildCount() - 1; i++)
      bar.getChildAt(i).setVisibility(viewOnly ? View.GONE : View.VISIBLE);
    stage.setKeepScreenOn(true);
    layoutVideo();
  }
  private void layoutVideo() {
    if (!active || w == 0 || h == 0)
      return;
    int a = stage.getWidth(), b = stage.getHeight();
    float s = Math.min((float) a / w, (float) b / h) * zoom;
    int width = Math.round(w * s), height = Math.round(h * s);
    FrameLayout.LayoutParams p = (FrameLayout.LayoutParams) video.getLayoutParams();
    if (p.width != width || p.height != height) {
      p.width = width;
      p.height = height;
      video.setLayoutParams(p);
    }
    float dx = Math.max(0, (width - a) / 2f), dy = Math.max(0, (height - b) / 2f);
    float tx = Math.min(dx, Math.max(-dx, (.5f - x) * width)),
          ty = Math.min(dy, Math.max(-dy, (.5f - y) * height));
    video.setTranslationX(tx);
    video.setTranslationY(ty);
    cursor.setX(a / 2f + tx + (x - .5f) * width - dp(7));
    cursor.setY(b / 2f + ty + (y - .5f) * height - dp(7));
  }
  void finished(Session src, String error) {
    if (src != session)
      return;
    active = false;
    drag = false;
    session = null;
    stage.setKeepScreenOn(false);
    form.setVisibility(View.VISIBLE);
    bar.setVisibility(View.GONE);
    video.setTranslationX(0);
    video.setTranslationY(0);
    video.setLayoutParams(new FrameLayout.LayoutParams(-1, -1, Gravity.CENTER));
    cursor.setVisibility(View.GONE);
    invite.setEnabled(true);
    quality.setEnabled(true);
    connect.setText("连接桌面");
    status.setText(error.isEmpty() ? "连接已结束" : error);
  }
  private void send(String body, boolean motion) {
    if (session != null && active)
      session.input(body, motion);
  }
  private void command(String name) {
    if (name.equals("断开")) {
      if (session != null)
        session.close();
      return;
    }
    if (name.equals("文字")) {
      EditText field = new EditText(this);
      Session current = session;
      new AlertDialog.Builder(this)
          .setTitle("发送文字")
          .setView(field)
          .setNegativeButton("取消", null)
          .setPositiveButton("发送",
              (d, i) -> {
                if (session == current)
                  send("{\"t\":\"text\",\"text\":" + JSONObject.quote(field.getText().toString())
                          + "}",
                      false);
              })
          .show();
      return;
    }
    key(name.equals("回车") ? "Enter" : name.equals("退格") ? "Backspace" : "Escape");
  }
  private void key(String code) {
    for (boolean down : new boolean[] {true, false})
      send("{\"t\":\"key\",\"code\":\"" + code + "\",\"down\":" + down + "}", false);
  }
  private void pointer(String type, String extra) {
    send(String.format(Locale.ROOT, "{\"t\":\"%s\",\"seq\":%d,\"x\":%.6f,\"y\":%.6f%s}", type,
             ++seq, x, y, extra),
        type.equals("move"));
  }
  private void press(int b, boolean down) {
    pointer("button", ",\"button\":" + b + ",\"down\":" + down);
  }
  private void shift(float dx, float dy) {
    x = Math.max(0, Math.min(1, x + dx / Math.max(1, video.getWidth())));
    y = Math.max(0, Math.min(1, y + dy / Math.max(1, video.getHeight())));
    layoutVideo();
    pointer("move", "");
  }
  private void installGestures() {
    scale = new ScaleGestureDetector(this, new ScaleGestureDetector.SimpleOnScaleGestureListener() {
      public boolean onScale(ScaleGestureDetector s) {
        zoom = Math.max(1, Math.min(5, zoom * s.getScaleFactor()));
        layoutVideo();
        return true;
      }
    });
    gestures = new GestureDetector(this, new GestureDetector.SimpleOnGestureListener() {
      public boolean onDown(MotionEvent e) {
        return true;
      }
      public boolean onSingleTapUp(MotionEvent e) {
        press(0, true);
        press(0, false);
        return true;
      }
      public void onLongPress(MotionEvent e) {
        if (active) {
          drag = true;
          press(0, true);
        }
      }
      public boolean onScroll(MotionEvent a, MotionEvent b, float dx, float dy) {
        if (scale.isInProgress())
          return true;
        if (b.getPointerCount() == 1)
          shift(-dx, -dy);
        else
          pointer("wheel", ",\"dx\":" + dx + ",\"dy\":" + dy);
        return true;
      }
    });
    stage.setOnTouchListener((v, e) -> {
      if (!active)
        return false;
      scale.onTouchEvent(e);
      gestures.onTouchEvent(e);
      if (drag && e.getActionMasked() == MotionEvent.ACTION_MOVE)
        shift(e.getX() - lastX, e.getY() - lastY);
      if (drag
          && (e.getActionMasked() == MotionEvent.ACTION_UP
              || e.getActionMasked() == MotionEvent.ACTION_CANCEL)) {
        drag = false;
        press(0, false);
      }
      lastX = e.getX();
      lastY = e.getY();
      return true;
    });
  }
  @Override
  protected void onPause() {
    if (active)
      pointer("reset", "");
    drag = false;
    super.onPause();
  }
  @Override
  protected void onStop() {
    if (session != null)
      session.close();
    super.onStop();
  }
  public void surfaceCreated(SurfaceHolder h) {}
  public void surfaceChanged(SurfaceHolder h, int f, int w, int height) {}
  public void surfaceDestroyed(SurfaceHolder h) {
    if (session != null)
      session.close();
  }
}
