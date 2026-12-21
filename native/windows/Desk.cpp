#define UNICODE
#define _UNICODE
#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <d3d9.h>
#include <initguid.h>
#include <stdint.h>
#include <stdio.h>
#include <windows.h>
#include <windowsx.h>

#include <utility>

#include "Decoder.h"
extern "C" {
#include "Bridge.h"
}

constexpr UINT Finished = WM_APP + 1, Picture = WM_APP + 2;
constexpr int Connect = 100;
static HWND window, entry, quality, button;
static LDClient* client;
static int seq;
static const int widths[] = {1920, 2560, 2560, 3840};
static const int rates[] = {60, 60, 120, 60};
static const int budgets[] = {8, 12, 12, 24};

static RECT fit(UINT w, UINT h) {
  RECT r;
  GetClientRect(window, &r);
  int a = r.right, b = r.bottom - 48;
  if (a <= 0 || b <= 0 || !h || !w) return RECT{};
  int x = MulDiv(b, w, h);
  if (x > a) x = a;
  int y = MulDiv(x, h, w);
  return RECT{(a - x) / 2, 48 + (b - y) / 2, (a - x) / 2 + x,
              48 + (b - y) / 2 + y};
}

// The network thread writes at most one pending NV12 surface. Presentation
// and the window always belong to the same UI thread.
struct Video {
  SRWLOCK lock = SRWLOCK_INIT;
  struct Frame {
    BYTE* data = nullptr;
    UINT w = 0, h = 0;
  } next, current;
  bool queued = false, painting = false;
  ComPtr<IDirect3DDevice9> gpu;
  ComPtr<IDirect3DSurface9> surface;

  void put(const BYTE* pixels, UINT w, UINT h, UINT pitch) {
    AcquireSRWLockExclusive(&lock);
    if (!next.data || w != next.w || h != next.h) {
      free(next.data);
      next = {(BYTE*)malloc(w * h * 3 / 2), w, h};
    }
    if (next.data) {
      for (UINT i = 0; i < h * 3 / 2; i++)
        memcpy(next.data + i * w, pixels + i * pitch, w);
      if (!queued) queued = PostMessage(window, Picture, 0, 0) != FALSE;
    }
    ReleaseSRWLockExclusive(&lock);
  }

  // Device creation can dispatch window messages. Never hold a lock across it.
  bool present() {
    if (painting) return true;
    bool first = !current.data;
    AcquireSRWLockExclusive(&lock);
    if (queued) std::swap(current, next);
    queued = false;
    ReleaseSRWLockExclusive(&lock);
    if (!current.data) return true;
    painting = true;
    bool ok = paint();
    if (first && ok) {
      KillTimer(window, 1);
      SetWindowText(window, L"LightDesk · H.264");
    }
    painting = false;
    return ok;
  }

  bool setup(UINT w, UINT h) {
    ComPtr<IDirect3D9> d3d;
    d3d.Attach(Direct3DCreate9(D3D_SDK_VERSION));
    if (!d3d) return false;
    D3DPRESENT_PARAMETERS pp{};
    pp.Windowed = TRUE;
    pp.SwapEffect = D3DSWAPEFFECT_DISCARD;
    pp.BackBufferWidth = w;
    pp.BackBufferHeight = h;
    pp.hDeviceWindow = window;
    pp.PresentationInterval = D3DPRESENT_INTERVAL_IMMEDIATE;
    REQUIRE_OK(d3d->CreateDevice(0, D3DDEVTYPE_HAL, window,
                                 D3DCREATE_SOFTWARE_VERTEXPROCESSING, &pp,
                                 &gpu));
    REQUIRE_OK(gpu->CreateOffscreenPlainSurface(
        w, h, (D3DFORMAT)MAKEFOURCC('N', 'V', '1', '2'), D3DPOOL_DEFAULT,
        &surface, nullptr));
    return true;
  }
  bool paint() {
    auto [pixels, w, h] = current;
    D3DSURFACE_DESC desc{};
    if (surface) surface->GetDesc(&desc);
    if (desc.Width != w || desc.Height != h) {
      surface.Reset();
      gpu.Reset();
      if (!setup(w, h)) return false;
    }
    ComPtr<IDirect3DSurface9> back;
    REQUIRE_OK(gpu->GetBackBuffer(0, 0, D3DBACKBUFFER_TYPE_MONO, &back));
    D3DLOCKED_RECT rect{};
    REQUIRE_OK(surface->LockRect(&rect, nullptr, 0));
    for (UINT i = 0; i < h * 3 / 2; i++)
      memcpy((BYTE*)rect.pBits + i * rect.Pitch, pixels + i * w, w);
    surface->UnlockRect();
    REQUIRE_OK(gpu->StretchRect(surface.Get(), nullptr, back.Get(), nullptr,
                                D3DTEXF_NONE));
    RECT target = fit(w, h);
    if (target.right > target.left)
      REQUIRE_OK(gpu->Present(nullptr, &target, nullptr, nullptr));
    return true;
  }
  void clear() {
    free(current.data);
    free(next.data);
    current = next = {};
    queued = false;
    surface.Reset();
    gpu.Reset();
  }
};
static Video video;

struct Session {
  char invite[64]{};
  int mode = 0;
  Decoder decoder;
  wchar_t error[256]{};
  int failures = 0;
  static bool packet(void* ctx, uint8_t kind, const uint8_t* data, size_t n) {
    auto& s = *(Session*)ctx;
    if (kind == 0)
      MultiByteToWideChar(CP_UTF8, 0, (LPCSTR)data, int(n < 255 ? n : 255),
                          s.error, 255);
    if (kind != 2) return true;
    if (s.decoder.decode(data, (DWORD)n, rates[s.mode],
                         [](const BYTE* frame, UINT w, UINT h, UINT pitch) {
                           video.put(frame, w, h, pitch);
                         })) {
      s.failures = 0;
      return true;
    }
    if (++s.failures >= 6) ld_stop(client);
    return false;
  }
};
static wchar_t lastError[256];
static DWORD WINAPI network(void* opaque) {
  auto* session = (Session*)opaque;
  CoInitializeEx(nullptr, COINIT_MULTITHREADED);
  int i = session->mode;
  char settings[160];
  snprintf(settings, sizeof(settings),
           "{\"sdp\":\"\",\"width\":%d,\"fps\":%d,\"mbps\":%d,\"hevc\":false}",
           widths[i], rates[i], budgets[i]);
  if (session->decoder.start(widths[i], widths[i] * 9 / 16, rates[i]))
    ld_run(client, session->invite, settings, session, Session::packet);
  else
    wcscpy(session->error, L"Windows H.264 decoder unavailable");
  if (session->failures >= 6) wcscpy(session->error, L"Video decoding failed");
  wcscpy(lastError, session->error);
  SecureZeroMemory(session->invite, sizeof(session->invite));
  delete session;
  CoUninitialize();
  PostMessage(window, Finished, 0, 0);
  return 0;
}
static void input(const char* msg, bool move = false) {
  if (client) ld_input(client, (const uint8_t*)msg, strlen(msg), move);
}
static void reset() {
  char msg[80];
  snprintf(msg, sizeof(msg), "{\"t\":\"reset\",\"seq\":%d}", ++seq);
  input(msg);
}
static void pointer(UINT type, WPARAM wp, LPARAM lp) {
  POINT p = {GET_X_LPARAM(lp), GET_Y_LPARAM(lp)};
  bool wheel = type == WM_MOUSEWHEEL;
  if (wheel) ScreenToClient(window, &p);
  RECT r = fit(video.current.w, video.current.h);
  if (r.right <= r.left || (!PtInRect(&r, p) && GetCapture() != window)) return;
  char extra[80] = "", msg[200];
  bool move = type == WM_MOUSEMOVE;
  if (wheel)
    snprintf(extra, sizeof(extra), ",\"dy\":%d", -GET_WHEEL_DELTA_WPARAM(wp));
  else if (!move) {
    bool down = type == WM_LBUTTONDOWN || type == WM_RBUTTONDOWN;
    if (down) {
      SetFocus(window);
      SetCapture(window);
    } else
      ReleaseCapture();
    snprintf(extra, sizeof(extra), ",\"button\":%d,\"down\":%s",
             type == WM_RBUTTONDOWN || type == WM_RBUTTONUP ? 2 : 0,
             down ? "true" : "false");
  }
  snprintf(msg, sizeof(msg),
           "{\"t\":\"%s\",\"seq\":%d,\"x\":%.6f,\"y\":%.6f%s}",
           move    ? "move"
           : wheel ? "wheel"
                   : "button",
           ++seq, double(p.x - r.left) / (r.right - r.left),
           double(p.y - r.top) / (r.bottom - r.top), extra);
  input(msg, move);
}
static void key(WPARAM vk, bool down) {
  static const struct {
    int vk;
    const char* name;
  } map[] = {{VK_RETURN, "Enter"},
             {VK_SPACE, "Space"},
             {VK_TAB, "Tab"},
             {VK_ESCAPE, "Escape"},
             {VK_BACK, "Backspace"},
             {VK_DELETE, "Delete"},
             {VK_LEFT, "ArrowLeft"},
             {VK_RIGHT, "ArrowRight"},
             {VK_UP, "ArrowUp"},
             {VK_DOWN, "ArrowDown"},
             {VK_SHIFT, "ShiftLeft"},
             {VK_CONTROL, "ControlLeft"},
             {VK_MENU, "AltLeft"},
             {VK_HOME, "Home"},
             {VK_END, "End"},
             {VK_PRIOR, "PageUp"},
             {VK_NEXT, "PageDown"},
             {VK_OEM_COMMA, "Comma"},
             {VK_OEM_PERIOD, "Period"},
             {VK_OEM_MINUS, "Minus"},
             {VK_OEM_PLUS, "Equal"},
             {VK_OEM_1, "Semicolon"},
             {VK_OEM_2, "Slash"},
             {VK_OEM_3, "Backquote"},
             {VK_OEM_4, "BracketLeft"},
             {VK_OEM_5, "Backslash"},
             {VK_OEM_6, "BracketRight"},
             {VK_OEM_7, "Quote"}};
  char name[24] = "", msg[100];
  if (vk >= 'A' && vk <= 'Z')
    snprintf(name, sizeof(name), "Key%c", (int)vk);
  else if (vk >= '0' && vk <= '9')
    snprintf(name, sizeof(name), "Digit%c", (int)vk);
  else if (vk >= VK_F1 && vk <= VK_F12)
    snprintf(name, sizeof(name), "F%d", int(vk - VK_F1 + 1));
  else
    for (auto pair : map)
      if (vk == (WPARAM)pair.vk) strcpy(name, pair.name);
  if (!*name) return;
  snprintf(msg, sizeof(msg), "{\"t\":\"key\",\"code\":\"%s\",\"down\":%s}",
           name, down ? "true" : "false");
  input(msg);
}
static LRESULT CALLBACK events(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
  switch (msg) {
    case WM_COMMAND:
      if (LOWORD(wp) != Connect) break;
      if (client) {
        ld_stop(client);
        return 0;
      }
      {
        auto* s = new Session;
        GetWindowTextA(entry, s->invite, sizeof(s->invite));
        if (strlen(s->invite) != 47 || strncmp(s->invite, "LD2-", 4)) {
          delete s;
          SetWindowText(hwnd, L"LightDesk · 请粘贴完整的 LD2- 连接码");
          return 0;
        }
        s->mode = (int)SendMessage(quality, CB_GETCURSEL, 0, 0);
        if (s->mode < 0 || s->mode > 3) {
          delete s;
          return 0;
        }
        client = ld_client();
        seq = 0;
        HANDLE t = CreateThread(nullptr, 0, network, s, 0, nullptr);
        if (!t) {
          delete s;
          ld_release(client);
          client = nullptr;
          return 0;
        }
        CloseHandle(t);
        SetWindowText(entry, L"");
        EnableWindow(entry, FALSE);
        EnableWindow(quality, FALSE);
        SetWindowText(hwnd, L"LightDesk · 连接中…");
        SetWindowText(button, L"断开");
        SetFocus(hwnd);
        SetTimer(hwnd, 1, 20000, nullptr);
      }
      return 0;
    case WM_TIMER:
      if (client) ld_stop(client);
      KillTimer(hwnd, 1);
      return 0;
    case Picture:
    case WM_PAINT: {
      if (msg == WM_PAINT) {
        PAINTSTRUCT p;
        BeginPaint(hwnd, &p);
        EndPaint(hwnd, &p);
      }
      if (!client) break;
      if (!video.present()) {
        SetWindowText(hwnd, L"LightDesk · GPU 不支持 NV12");
        ld_stop(client);
      }
      return 0;
    }
    case Finished:
      KillTimer(hwnd, 1);
      ld_release(client);
      client = nullptr;
      video.clear();
      SetWindowText(hwnd, lastError[0] ? lastError : L"LightDesk");
      SetWindowText(button, L"连接");
      EnableWindow(entry, TRUE);
      EnableWindow(quality, TRUE);
      InvalidateRect(hwnd, nullptr, TRUE);
      SetFocus(entry);
      return 0;
    case WM_LBUTTONDOWN:
    case WM_LBUTTONUP:
    case WM_RBUTTONDOWN:
    case WM_RBUTTONUP:
    case WM_MOUSEMOVE:
    case WM_MOUSEWHEEL:
      if (client) pointer(msg, wp, lp);
      return 0;
    case WM_KEYDOWN:
    case WM_KEYUP:
    case WM_SYSKEYDOWN:
    case WM_SYSKEYUP:
      if (client && wp != VK_F4) {
        key(wp, msg == WM_KEYDOWN || msg == WM_SYSKEYDOWN);
        return 0;
      }
      break;
    case WM_KILLFOCUS:
      reset();
      break;
    case WM_DESTROY:
      if (client) ld_stop(client);
      PostQuitMessage(0);
      return 0;
  }
  return DefWindowProc(hwnd, msg, wp, lp);
}

int WINAPI WinMain(HINSTANCE instance, HINSTANCE, LPSTR, int show) {
  SetProcessDPIAware();
  if (FAILED(MFStartup(MF_VERSION))) return 1;
  WNDCLASS cls{};
  cls.hInstance = instance;
  cls.lpszClassName = L"LightDesk";
  cls.hCursor = LoadCursor(nullptr, IDC_ARROW);
  cls.lpfnWndProc = events;
  cls.hbrBackground = (HBRUSH)GetStockObject(BLACK_BRUSH);
  cls.style = CS_HREDRAW | CS_VREDRAW;
  RegisterClass(&cls);
  window = CreateWindow(cls.lpszClassName, L"LightDesk",
                        WS_OVERLAPPEDWINDOW | WS_CLIPCHILDREN, CW_USEDEFAULT,
                        CW_USEDEFAULT, 1000, 660, nullptr, nullptr, instance,
                        nullptr);
  entry = CreateWindowEx(WS_EX_CLIENTEDGE, L"EDIT", nullptr,
                         WS_CHILD | WS_VISIBLE | ES_PASSWORD | ES_AUTOHSCROLL,
                         10, 8, 300, 30, window, nullptr, instance, nullptr);
  SendMessage(entry, 0x1501, TRUE, (LPARAM)L"LD2- 连接码");
  quality = CreateWindow(L"COMBOBOX", nullptr,
                         WS_CHILD | WS_VISIBLE | CBS_DROPDOWNLIST, 320, 8, 164,
                         220, window, nullptr, instance, nullptr);
  const wchar_t* modes[] = {L"1080p · 60", L"1440p · 60", L"1440p · 120",
                            L"4K · 60"};
  for (auto label : modes) SendMessage(quality, CB_ADDSTRING, 0, (LPARAM)label);
  SendMessage(quality, CB_SETCURSEL, 1, 0);
  button = CreateWindow(L"BUTTON", L"连接", WS_CHILD | WS_VISIBLE, 494, 8, 88,
                        30, window, (HMENU)Connect, instance, nullptr);
  ShowWindow(window, show);
  SetFocus(entry);
  MSG msg;
  while (GetMessage(&msg, nullptr, 0, 0) > 0) {
    TranslateMessage(&msg);
    DispatchMessage(&msg);
  }
  if (!client) MFShutdown();
  return 0;
}
