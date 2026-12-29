#include "flutter_window.h"

#include <dwmapi.h>
#include <gdiplus.h>
#include <objidl.h>

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr wchar_t kTrayPopupClass[] = L"OPENDECK_TRAY_MINIPLAYER_CLASS";

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  int len = MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(),
                                static_cast<int>(utf8.size()), nullptr, 0);
  if (len <= 0) return std::wstring();
  std::wstring wide(static_cast<size_t>(len), L'\0');
  MultiByteToWideChar(CP_UTF8, 0, utf8.c_str(), static_cast<int>(utf8.size()),
                      &wide[0], len);
  return wide;
}

void AddRoundedRect(Gdiplus::GraphicsPath& path, float x, float y, float w,
                    float h, float r) {
  float d = r * 2.0f;
  if (d > w) d = w;
  if (d > h) d = h;
  path.AddArc(x, y, d, d, 180.0f, 90.0f);
  path.AddArc(x + w - d, y, d, d, 270.0f, 90.0f);
  path.AddArc(x + w - d, y + h - d, d, d, 0.0f, 90.0f);
  path.AddArc(x, y + h - d, d, d, 90.0f, 90.0f);
  path.CloseFigure();
}

bool PtInRectF(const RECT& r, int x, int y) {
  return x >= r.left && x <= r.right && y >= r.top && y <= r.bottom;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  taskbar_created_msg_ = RegisterWindowMessageW(L"TaskbarCreated");

  Gdiplus::GdiplusStartupInput gdiplus_input;
  Gdiplus::GdiplusStartup(&gdiplus_token_, &gdiplus_input, nullptr);

  ApplyWindowIcons();

  RECT frame = GetClientArea();
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  SetupBackgroundChannel();
  RegisterGlobalHotkeys();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  flutter_controller_->ForceRedraw();
  return true;
}

void FlutterWindow::ApplyWindowIcons() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  HINSTANCE hinst = GetModuleHandle(nullptr);
  const int big_cx = (std::max)(48, GetSystemMetrics(SM_CXICON));
  const int big_cy = (std::max)(48, GetSystemMetrics(SM_CYICON));
  const int small_cx = (std::max)(16, GetSystemMetrics(SM_CXSMICON));
  const int small_cy = (std::max)(16, GetSystemMetrics(SM_CYSMICON));
  app_icon_big_ = static_cast<HICON>(LoadImageW(
      hinst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, big_cx, big_cy,
      LR_DEFAULTCOLOR));
  app_icon_small_ = static_cast<HICON>(LoadImageW(
      hinst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, small_cx, small_cy,
      LR_DEFAULTCOLOR));
  if (app_icon_big_) {
    SendMessageW(hwnd, WM_SETICON, ICON_BIG,
                 reinterpret_cast<LPARAM>(app_icon_big_));
  }
  if (app_icon_small_) {
    SendMessageW(hwnd, WM_SETICON, ICON_SMALL,
                 reinterpret_cast<LPARAM>(app_icon_small_));
  }
}

void FlutterWindow::InvokeTrayAction(const char* action) {
  if (!tray_channel_) return;
  tray_channel_->InvokeMethod(
      "onTrayAction",
      std::make_unique<flutter::EncodableValue>(std::string(action)));
}

void FlutterWindow::RegisterGlobalHotkeys() {
  if (hotkeys_registered_ || !global_hotkeys_enabled_) return;
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  RegisterHotKey(hwnd, kHkMediaPlayPause, MOD_NOREPEAT, VK_MEDIA_PLAY_PAUSE);
  RegisterHotKey(hwnd, kHkMediaNext, MOD_NOREPEAT, VK_MEDIA_NEXT_TRACK);
  RegisterHotKey(hwnd, kHkMediaPrev, MOD_NOREPEAT, VK_MEDIA_PREV_TRACK);
  RegisterHotKey(hwnd, kHkMediaStop, MOD_NOREPEAT, VK_MEDIA_STOP);
  RegisterHotKey(hwnd, kHkCtrlAltSpace, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
                 VK_SPACE);
  RegisterHotKey(hwnd, kHkCtrlAltRight, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
                 VK_RIGHT);
  RegisterHotKey(hwnd, kHkCtrlAltLeft, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
                 VK_LEFT);
  RegisterHotKey(hwnd, kHkCtrlAltM, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'M');
  hotkeys_registered_ = true;
}

void FlutterWindow::UnregisterGlobalHotkeys() {
  if (!hotkeys_registered_) return;
  HWND hwnd = GetHandle();
  if (hwnd) {
    UnregisterHotKey(hwnd, kHkMediaPlayPause);
    UnregisterHotKey(hwnd, kHkMediaNext);
    UnregisterHotKey(hwnd, kHkMediaPrev);
    UnregisterHotKey(hwnd, kHkMediaStop);
    UnregisterHotKey(hwnd, kHkCtrlAltSpace);
    UnregisterHotKey(hwnd, kHkCtrlAltRight);
    UnregisterHotKey(hwnd, kHkCtrlAltLeft);
    UnregisterHotKey(hwnd, kHkCtrlAltM);
  }
  hotkeys_registered_ = false;
}

void FlutterWindow::SetupBackgroundChannel() {
  tray_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "opendeck/background_tray",
          &flutter::StandardMethodCodec::GetInstance());

  tray_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        const auto& method = call.method_name();
        if (method == "setBackgroundEnabled") {
          if (const auto* val = std::get_if<bool>(call.arguments())) {
            minimize_to_tray_on_close_ = *val;
            if (minimize_to_tray_on_close_) {
              if (!EnsureTrayIcon()) ScheduleTrayRetry();
            } else {
              HideTrayPopup();
              RemoveTrayIcon();
            }
          }
          result->Success(flutter::EncodableValue(tray_icon_added_));
          return;
        }
        if (method == "setGlobalHotkeysEnabled") {
          if (const auto* val = std::get_if<bool>(call.arguments())) {
            global_hotkeys_enabled_ = *val;
            if (global_hotkeys_enabled_) {
              RegisterGlobalHotkeys();
            } else {
              UnregisterGlobalHotkeys();
            }
          }
          result->Success(flutter::EncodableValue(hotkeys_registered_));
          return;
        }
        if (method == "hideToTray") {
          HideWindowToTray();
          result->Success(flutter::EncodableValue(tray_icon_added_));
          return;
        }
        if (method == "showWindow") {
          RestoreWindowFromTray();
          result->Success();
          return;
        }
        if (method == "updateTooltip") {
          if (const auto* text = std::get_if<std::string>(call.arguments())) {
            UpdateTrayTooltip(*text);
          }
          result->Success();
          return;
        }
        if (method == "updateNowPlaying") {
          if (const auto* map =
                  std::get_if<flutter::EncodableMap>(call.arguments())) {
            auto findStr = [&](const char* key) -> std::optional<std::string> {
              auto it = map->find(flutter::EncodableValue(key));
              if (it != map->end()) {
                if (const auto* s = std::get_if<std::string>(&it->second)) {
                  return *s;
                }
              }
              return std::nullopt;
            };
            if (auto t = findStr("title")) {
              track_title_ = t->empty() ? L"OpenDeck Music" : Utf8ToWide(*t);
            }
            if (auto a = findStr("artist")) {
              track_artist_ =
                  a->empty()
                      ? L"\u041f\u043b\u0435\u0435\u0440 \u043d\u0435 \u0430\u043a\u0442\u0438\u0432\u0435\u043d"
                      : Utf8ToWide(*a);
            }
            if (auto src = findStr("source")) {
              track_source_ = Utf8ToWide(*src);
            }
            auto itPlay = map->find(flutter::EncodableValue("isPlaying"));
            if (itPlay != map->end()) {
              if (const auto* b = std::get_if<bool>(&itPlay->second)) {
                is_playing_ = *b;
              }
            }
            auto itMuted = map->find(flutter::EncodableValue("isMuted"));
            if (itMuted != map->end()) {
              if (const auto* b = std::get_if<bool>(&itMuted->second)) {
                is_muted_ = *b;
              }
            }
            auto itProg = map->find(flutter::EncodableValue("progress"));
            if (itProg != map->end()) {
              if (const auto* d = std::get_if<double>(&itProg->second)) {
                progress_ = std::clamp(*d, 0.0, 1.0);
              }
            }
            if (tray_popup_hwnd_ && IsWindowVisible(tray_popup_hwnd_)) {
              InvalidateRect(tray_popup_hwnd_, nullptr, FALSE);
            }
          }
          result->Success();
          return;
        }
        if (method == "quitApp") {
          force_quit_ = true;
          HideTrayPopup();
          RemoveTrayIcon();
          if (HWND hwnd = GetHandle()) {
            PostMessage(hwnd, WM_CLOSE, 0, 0);
          }
          result->Success();
          return;
        }
        result->NotImplemented();
      });

  if (minimize_to_tray_on_close_) {
    if (!EnsureTrayIcon()) {
      ScheduleTrayRetry();
    }
  }
}

bool FlutterWindow::EnsureTrayIcon() {
  if (tray_icon_added_) return true;
  HWND hwnd = GetHandle();
  if (!hwnd) return false;

  ZeroMemory(&tray_icon_data_, sizeof(tray_icon_data_));
  tray_icon_data_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_icon_data_.hWnd = hwnd;
  tray_icon_data_.uID = kTrayIconId;
  tray_icon_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_icon_data_.uCallbackMessage = kTrayCallbackMsg;

  HICON icon = app_icon_small_;
  if (!icon) {
    icon = LoadIconW(GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  }
  if (!icon) {
    icon = LoadIconW(nullptr, IDI_APPLICATION);
  }
  tray_icon_data_.hIcon = icon;
  wcsncpy_s(tray_icon_data_.szTip, L"OpenDeck Music", _TRUNCATE);

  if (Shell_NotifyIconW(NIM_ADD, &tray_icon_data_)) {
    tray_icon_added_ = true;
    tray_retry_count_ = 0;
    KillTimer(hwnd, kTrayRetryTimerId);
    return true;
  }
  // Recover from stale shell slot (e.g. after fast restart/crash).
  Shell_NotifyIconW(NIM_DELETE, &tray_icon_data_);
  if (Shell_NotifyIconW(NIM_ADD, &tray_icon_data_)) {
    tray_icon_added_ = true;
    tray_retry_count_ = 0;
    KillTimer(hwnd, kTrayRetryTimerId);
    return true;
  }
  return false;
}

void FlutterWindow::ScheduleTrayRetry() {
  HWND hwnd = GetHandle();
  if (!hwnd || tray_icon_added_) return;
  SetTimer(hwnd, kTrayRetryTimerId, 1000, nullptr);
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_icon_added_) return;
  Shell_NotifyIconW(NIM_DELETE, &tray_icon_data_);
  tray_icon_added_ = false;
}

void FlutterWindow::HideWindowToTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (!EnsureTrayIcon()) {
    ScheduleTrayRetry();
  }
  ShowWindow(hwnd, SW_HIDE);

  if (!tray_tip_shown_once_ && tray_icon_added_) {
    tray_tip_shown_once_ = true;
    NOTIFYICONDATAW balloon = tray_icon_data_;
    balloon.uFlags = NIF_INFO;
    balloon.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND;
    wcsncpy_s(balloon.szInfoTitle, L"OpenDeck Music", _TRUNCATE);
    wcsncpy_s(
        balloon.szInfo,
        L"\u0421\u043a\u0440\u044b\u0442\u043e \u0432 \u0442\u0440\u0435\u0439 (\u0441\u0442\u0440\u0435\u043b\u043e\u0447\u043a\u0430 ^). \u041b\u041a\u041c \u2014 \u043c\u0438\u043d\u0438-\u043f\u043b\u0435\u0435\u0440, \u041f\u041a\u041c \u2014 \u043c\u0435\u043d\u044e.",
        _TRUNCATE);
    Shell_NotifyIconW(NIM_MODIFY, &balloon);
  }
}

void FlutterWindow::RestoreWindowFromTray() {
  HideTrayPopup();
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (IsIconic(hwnd)) {
    ShowWindow(hwnd, SW_RESTORE);
  } else {
    ShowWindow(hwnd, SW_SHOW);
  }
  SetForegroundWindow(hwnd);
}

void FlutterWindow::UpdateTrayTooltip(const std::string& utf8_text) {
  if (!tray_icon_added_ && !EnsureTrayIcon()) return;
  std::wstring wide = Utf8ToWide(utf8_text);
  if (wide.empty()) wide = L"OpenDeck Music";
  NOTIFYICONDATAW tip = tray_icon_data_;
  tip.uFlags = NIF_TIP;
  wcsncpy_s(tip.szTip, wide.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &tip);
}

bool FlutterWindow::IsMainWindowVisible() {
  HWND hwnd = GetHandle();
  return hwnd != nullptr && IsWindowVisible(hwnd) && !IsIconic(hwnd);
}

void FlutterWindow::EnsureTrayPopupCreated() {
  if (tray_popup_hwnd_) return;

  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(WNDCLASSEXW);
  wc.style = CS_HREDRAW | CS_VREDRAW | CS_DROPSHADOW;
  wc.lpfnWndProc = TrayPopupWndProc;
  wc.hInstance = GetModuleHandle(nullptr);
  wc.hCursor = LoadCursor(nullptr, IDC_ARROW);
  wc.lpszClassName = kTrayPopupClass;
  RegisterClassExW(&wc);

  tray_popup_hwnd_ = CreateWindowExW(
      WS_EX_TOPMOST | WS_EX_TOOLWINDOW, kTrayPopupClass, L"OpenDeck MiniPlayer",
      WS_POPUP, 0, 0, 380, 152, nullptr, nullptr, GetModuleHandle(nullptr),
      this);

  if (tray_popup_hwnd_) {
    const DWORD round_pref = 2;  // DWMWCP_ROUND (Windows 11)
    DwmSetWindowAttribute(tray_popup_hwnd_, 33, &round_pref,
                          sizeof(round_pref));
    const COLORREF border_color = RGB(72, 60, 128);
    DwmSetWindowAttribute(tray_popup_hwnd_, 34, &border_color,
                          sizeof(border_color));
  }
}

void FlutterWindow::ToggleTrayPopup() {
  EnsureTrayPopupCreated();
  if (!tray_popup_hwnd_) return;

  if (IsWindowVisible(tray_popup_hwnd_)) {
    HideTrayPopup();
    return;
  }

  POINT cursor{};
  GetCursorPos(&cursor);
  HMONITOR mon = MonitorFromPoint(cursor, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  GetMonitorInfoW(mon, &mi);

  UINT dpi = GetDpiForWindow(tray_popup_hwnd_);
  if (dpi == 0) dpi = 96;
  const int w = MulDiv(380, dpi, 96);
  const int h = MulDiv(152, dpi, 96);
  const int margin = MulDiv(12, dpi, 96);

  int x = cursor.x - w / 2;
  const int bottom_offset = (mi.rcWork.bottom == mi.rcMonitor.bottom)
                                ? MulDiv(48, dpi, 96) + margin
                                : margin;
  int y = mi.rcWork.bottom - h - bottom_offset;
  if (x + w > mi.rcWork.right - margin) x = mi.rcWork.right - w - margin;
  if (x < mi.rcWork.left + margin) x = mi.rcWork.left + margin;
  if (y < mi.rcWork.top + margin) y = mi.rcWork.top + margin;

  hovered_btn_ = TrayBtn::kNone;
  popup_shown_at_tick_ = GetTickCount64();
  SetWindowPos(tray_popup_hwnd_, HWND_TOPMOST, x, y, w, h, SWP_SHOWWINDOW);
  SetForegroundWindow(tray_popup_hwnd_);
  PostMessageW(tray_popup_hwnd_, WM_NULL, 0, 0);
  InvalidateRect(tray_popup_hwnd_, nullptr, FALSE);
}

void FlutterWindow::ShowTrayContextMenu() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  HideTrayPopup();

  HMENU menu = CreatePopupMenu();
  if (!menu) return;

  const bool visible = IsMainWindowVisible();
  AppendMenuW(menu, MF_STRING, kMenuToggleWindow,
              visible ? L"\u0421\u043a\u0440\u044b\u0442\u044c \u0432 \u0442\u0440\u0435\u0439"
                      : L"\u041e\u0442\u043a\u0440\u044b\u0442\u044c OpenDeck");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuPlayPause,
              is_playing_ ? L"\u041f\u0430\u0443\u0437\u0430"
                          : L"\u0412\u043e\u0441\u043f\u0440\u043e\u0438\u0437\u0432\u0435\u0441\u0442\u0438");
  AppendMenuW(menu, MF_STRING, kMenuNext,
              L"\u0421\u043b\u0435\u0434\u0443\u044e\u0449\u0438\u0439 \u0442\u0440\u0435\u043a");
  AppendMenuW(menu, MF_STRING, kMenuPrev,
              L"\u041f\u0440\u0435\u0434\u044b\u0434\u0443\u0449\u0438\u0439 \u0442\u0440\u0435\u043a");
  AppendMenuW(menu, MF_STRING, kMenuMute,
              is_muted_ ? L"\u0412\u043a\u043b\u044e\u0447\u0438\u0442\u044c \u0437\u0432\u0443\u043a"
                        : L"\u0411\u0435\u0437 \u0437\u0432\u0443\u043a\u0430");
  AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  AppendMenuW(menu, MF_STRING, kMenuQuit,
              L"\u041f\u043e\u043b\u043d\u043e\u0441\u0442\u044c\u044e \u0432\u044b\u0439\u0442\u0438");

  POINT pt{};
  GetCursorPos(&pt);
  SetForegroundWindow(hwnd);
  UINT cmd = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON,
                            pt.x, pt.y, 0, hwnd, nullptr);
  PostMessageW(hwnd, WM_NULL, 0, 0);
  DestroyMenu(menu);

  switch (cmd) {
    case kMenuToggleWindow:
      if (visible) {
        HideWindowToTray();
      } else {
        RestoreWindowFromTray();
      }
      break;
    case kMenuPlayPause:
      InvokeTrayAction("togglePlayPause");
      break;
    case kMenuNext:
      InvokeTrayAction("skipNext");
      break;
    case kMenuPrev:
      InvokeTrayAction("skipPrevious");
      break;
    case kMenuMute:
      InvokeTrayAction("toggleMute");
      break;
    case kMenuQuit:
      force_quit_ = true;
      RemoveTrayIcon();
      DestroyWindow(hwnd);
      break;
  }
}

void FlutterWindow::HideTrayPopup() {
  if (tray_popup_hwnd_ && IsWindowVisible(tray_popup_hwnd_)) {
    ShowWindow(tray_popup_hwnd_, SW_HIDE);
  }
}

void FlutterWindow::DestroyTrayPopup() {
  if (tray_popup_hwnd_) {
    DestroyWindow(tray_popup_hwnd_);
    tray_popup_hwnd_ = nullptr;
  }
}

FlutterWindow::TrayBtn FlutterWindow::HitTestTrayPopup(int x, int y) const {
  if (PtInRectF(rc_play_, x, y)) return TrayBtn::kPlayPause;
  if (PtInRectF(rc_prev_, x, y)) return TrayBtn::kPrev;
  if (PtInRectF(rc_next_, x, y)) return TrayBtn::kNext;
  if (PtInRectF(rc_mute_, x, y)) return TrayBtn::kMute;
  if (PtInRectF(rc_toggle_, x, y)) return TrayBtn::kToggleWindow;
  if (PtInRectF(rc_dismiss_, x, y)) return TrayBtn::kDismiss;
  if (PtInRectF(rc_exit_, x, y)) return TrayBtn::kExit;
  return TrayBtn::kNone;
}

void FlutterWindow::HandleTrayPopupClick(TrayBtn btn) {
  switch (btn) {
    case TrayBtn::kToggleWindow:
      if (IsMainWindowVisible()) {
        HideTrayPopup();
        HideWindowToTray();
      } else {
        RestoreWindowFromTray();
      }
      break;
    case TrayBtn::kDismiss:
      HideTrayPopup();
      break;
    case TrayBtn::kPrev:
      InvokeTrayAction("skipPrevious");
      break;
    case TrayBtn::kPlayPause:
      is_playing_ = !is_playing_;
      if (tray_popup_hwnd_) InvalidateRect(tray_popup_hwnd_, nullptr, FALSE);
      InvokeTrayAction("togglePlayPause");
      break;
    case TrayBtn::kNext:
      InvokeTrayAction("skipNext");
      break;
    case TrayBtn::kMute:
      is_muted_ = !is_muted_;
      if (tray_popup_hwnd_) InvalidateRect(tray_popup_hwnd_, nullptr, FALSE);
      InvokeTrayAction("toggleMute");
      break;
    case TrayBtn::kExit:
      force_quit_ = true;
      HideTrayPopup();
      RemoveTrayIcon();
      if (HWND hwnd = GetHandle()) {
        DestroyWindow(hwnd);
      }
      break;
    case TrayBtn::kNone:
      break;
  }
}

void FlutterWindow::PaintTrayPopup(HWND hwnd) {
  PAINTSTRUCT ps{};
  HDC hdc = BeginPaint(hwnd, &ps);
  RECT rc{};
  GetClientRect(hwnd, &rc);
  const int W = rc.right - rc.left;
  const int H = rc.bottom - rc.top;

  HDC memdc = CreateCompatibleDC(hdc);
  HBITMAP membmp = CreateCompatibleBitmap(hdc, W, H);
  HGDIOBJ oldbmp = SelectObject(memdc, membmp);

  {
    Gdiplus::Graphics g(memdc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

    const float s = static_cast<float>(W) / 380.0f;

    // 1. Sleek OpenDeck Neon dark glass backdrop with subtle ambient glow
    Gdiplus::LinearGradientBrush bgBrush(
        Gdiplus::PointF(0, 0),
        Gdiplus::PointF(static_cast<float>(W), static_cast<float>(H)),
        Gdiplus::Color(255, 22, 26, 40), Gdiplus::Color(255, 11, 13, 21));
    g.FillRectangle(&bgBrush, 0, 0, W, H);

    // Neon purple/cyan subtle corner aura
    Gdiplus::GraphicsPath glowPath;
    glowPath.AddEllipse(-30.0f * s, -40.0f * s, 210.0f * s, 140.0f * s);
    Gdiplus::PathGradientBrush pgb(&glowPath);
    pgb.SetCenterColor(Gdiplus::Color(55, 139, 92, 246));
    Gdiplus::Color surr[1] = {Gdiplus::Color(0, 139, 92, 246)};
    int cnt = 1;
    pgb.SetSurroundColors(surr, &cnt);
    g.FillPath(&pgb, &glowPath);

    Gdiplus::Pen framePen(Gdiplus::Color(255, 58, 62, 98), 1.2f * s);
    g.DrawRectangle(&framePen, 0.5f, 0.5f, static_cast<float>(W) - 1.0f,
                    static_cast<float>(H) - 1.0f);

    // 2. Top neon progress bar + glowing head dot
    Gdiplus::SolidBrush trackBg(Gdiplus::Color(255, 34, 40, 60));
    g.FillRectangle(&trackBg, 0.0f, 0.0f, static_cast<float>(W), 3.5f * s);
    const float progW = static_cast<float>(W) * static_cast<float>(progress_);
    if (progW > 1.0f) {
      Gdiplus::LinearGradientBrush progBrush(
          Gdiplus::PointF(0, 0), Gdiplus::PointF(static_cast<float>(W), 0),
          Gdiplus::Color(255, 139, 92, 246), Gdiplus::Color(255, 6, 182, 212));
      g.FillRectangle(&progBrush, 0.0f, 0.0f, progW, 3.5f * s);
      Gdiplus::SolidBrush dotGlow(Gdiplus::Color(120, 6, 182, 212));
      g.FillEllipse(&dotGlow, progW - 5.0f * s, -2.5f * s, 9.0f * s, 9.0f * s);
    }

    // 3. Album badge with neon ring
    Gdiplus::GraphicsPath iconBgPath;
    AddRoundedRect(iconBgPath, 16.0f * s, 18.0f * s, 48.0f * s, 48.0f * s,
                   13.0f * s);
    Gdiplus::LinearGradientBrush iconBg(
        Gdiplus::PointF(16.0f * s, 18.0f * s),
        Gdiplus::PointF(64.0f * s, 66.0f * s),
        Gdiplus::Color(255, 42, 36, 72), Gdiplus::Color(255, 22, 30, 50));
    g.FillPath(&iconBg, &iconBgPath);
    Gdiplus::Pen iconRing(is_playing_ ? Gdiplus::Color(180, 139, 92, 246)
                                      : Gdiplus::Color(110, 68, 76, 108),
                          1.4f * s);
    g.DrawPath(&iconRing, &iconBgPath);
    if (app_icon_big_) {
      DrawIconEx(memdc, static_cast<int>(22 * s), static_cast<int>(24 * s),
                 app_icon_big_, static_cast<int>(36 * s),
                 static_cast<int>(36 * s), 0, nullptr, DI_NORMAL);
    }

    // 4. Close popup button (X)
    rc_dismiss_ = {static_cast<LONG>(338 * s), static_cast<LONG>(14 * s),
                   static_cast<LONG>(364 * s), static_cast<LONG>(40 * s)};
    if (hovered_btn_ == TrayBtn::kDismiss) {
      Gdiplus::GraphicsPath dp;
      AddRoundedRect(dp, static_cast<float>(rc_dismiss_.left),
                     static_cast<float>(rc_dismiss_.top), 26.0f * s, 26.0f * s,
                     8.0f * s);
      Gdiplus::SolidBrush db(Gdiplus::Color(255, 46, 54, 78));
      g.FillPath(&db, &dp);
    }
    Gdiplus::Pen xPen(hovered_btn_ == TrayBtn::kDismiss
                          ? Gdiplus::Color(255, 246, 248, 252)
                          : Gdiplus::Color(255, 148, 163, 184),
                      1.8f * s);
    xPen.SetStartCap(Gdiplus::LineCapRound);
    xPen.SetEndCap(Gdiplus::LineCapRound);
    g.DrawLine(&xPen, 346.0f * s, 22.0f * s, 356.0f * s, 32.0f * s);
    g.DrawLine(&xPen, 356.0f * s, 22.0f * s, 346.0f * s, 32.0f * s);

    // 5. Status dot + Title + Artist
    Gdiplus::FontFamily ff(L"Segoe UI");
    Gdiplus::Font labelFont(&ff, 9.2f * s, Gdiplus::FontStyleBold,
                            Gdiplus::UnitPixel);
    Gdiplus::Font titleFont(&ff, 13.0f * s, Gdiplus::FontStyleBold,
                            Gdiplus::UnitPixel);
    Gdiplus::Font artistFont(&ff, 10.6f * s, Gdiplus::FontStyleRegular,
                             Gdiplus::UnitPixel);
    Gdiplus::StringFormat sf;
    sf.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    sf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    Gdiplus::SolidBrush statusDot(is_playing_
                                      ? Gdiplus::Color(255, 6, 182, 212)
                                      : Gdiplus::Color(255, 120, 130, 154));
    g.FillEllipse(&statusDot, 76.0f * s, 20.5f * s, 6.0f * s, 6.0f * s);
    Gdiplus::SolidBrush labelBrush(is_playing_
                                       ? Gdiplus::Color(255, 6, 182, 212)
                                       : Gdiplus::Color(255, 148, 158, 178));
    std::wstring statusText = is_playing_ ? L"OPENDECK \u2022 \u0418\u0413\u0420\u0410\u0415\u0422"
                                          : L"OPENDECK \u2022 \u041f\u0410\u0423\u0417\u0410";
    g.DrawString(statusText.c_str(), -1, &labelFont,
                 Gdiplus::RectF(86.0f * s, 16.5f * s, 240.0f * s, 14.0f * s),
                 &sf, &labelBrush);

    Gdiplus::SolidBrush titleBrush(Gdiplus::Color(255, 246, 248, 252));
    Gdiplus::SolidBrush artistBrush(Gdiplus::Color(255, 160, 170, 192));
    g.DrawString(track_title_.c_str(), -1, &titleFont,
                 Gdiplus::RectF(76.0f * s, 32.0f * s, 254.0f * s, 20.0f * s),
                 &sf, &titleBrush);
    g.DrawString(track_artist_.c_str(), -1, &artistFont,
                 Gdiplus::RectF(76.0f * s, 52.0f * s, 254.0f * s, 16.0f * s),
                 &sf, &artistBrush);

    // 6. Divider
    Gdiplus::Pen divPen(Gdiplus::Color(255, 38, 44, 66), 1.0f * s);
    g.DrawLine(&divPen, 16.0f * s, 80.0f * s, 364.0f * s, 80.0f * s);

    // 7. Transport row: Prev | Play | Next | Mute | Hide/Open | Exit
    rc_prev_ = {static_cast<LONG>(16 * s), static_cast<LONG>(95 * s),
                static_cast<LONG>(54 * s), static_cast<LONG>(133 * s)};
    rc_play_ = {static_cast<LONG>(60 * s), static_cast<LONG>(92 * s),
                static_cast<LONG>(104 * s), static_cast<LONG>(136 * s)};
    rc_next_ = {static_cast<LONG>(110 * s), static_cast<LONG>(95 * s),
                static_cast<LONG>(148 * s), static_cast<LONG>(133 * s)};
    rc_mute_ = {static_cast<LONG>(156 * s), static_cast<LONG>(95 * s),
                static_cast<LONG>(192 * s), static_cast<LONG>(133 * s)};
    rc_toggle_ = {static_cast<LONG>(202 * s), static_cast<LONG>(97 * s),
                  static_cast<LONG>(316 * s), static_cast<LONG>(131 * s)};
    rc_exit_ = {static_cast<LONG>(324 * s), static_cast<LONG>(97 * s),
                static_cast<LONG>(364 * s), static_cast<LONG>(131 * s)};

    auto drawSmallBtn = [&](const RECT& r, TrayBtn id, bool active = false) {
      Gdiplus::GraphicsPath p;
      AddRoundedRect(p, static_cast<float>(r.left), static_cast<float>(r.top),
                     static_cast<float>(r.right - r.left),
                     static_cast<float>(r.bottom - r.top), 11.0f * s);
      Gdiplus::SolidBrush fill(hovered_btn_ == id
                                   ? Gdiplus::Color(255, 50, 56, 84)
                                   : active ? Gdiplus::Color(55, 139, 92, 246)
                                            : Gdiplus::Color(255, 29, 34, 50));
      g.FillPath(&fill, &p);
    };

    drawSmallBtn(rc_prev_, TrayBtn::kPrev);
    drawSmallBtn(rc_next_, TrayBtn::kNext);
    drawSmallBtn(rc_mute_, TrayBtn::kMute, is_muted_);

    Gdiplus::SolidBrush whiteBrush(Gdiplus::Color(255, 242, 245, 252));
    // Prev (|<)
    g.FillRectangle(&whiteBrush, 28.5f * s, 108.0f * s, 2.5f * s, 12.0f * s);
    Gdiplus::PointF prevTri[3] = {{41.0f * s, 108.0f * s},
                                  {32.0f * s, 114.0f * s},
                                  {41.0f * s, 120.0f * s}};
    g.FillPolygon(&whiteBrush, prevTri, 3);

    // Next (>|)
    Gdiplus::PointF nextTri[3] = {{122.5f * s, 108.0f * s},
                                  {131.5f * s, 114.0f * s},
                                  {122.5f * s, 120.0f * s}};
    g.FillPolygon(&whiteBrush, nextTri, 3);
    g.FillRectangle(&whiteBrush, 132.5f * s, 108.0f * s, 2.5f * s, 12.0f * s);

    // Mute speaker glyph
    Gdiplus::PointF spkPoly[6] = {{165.5f * s, 111.0f * s},
                                  {169.5f * s, 111.0f * s},
                                  {174.5f * s, 106.5f * s},
                                  {174.5f * s, 121.5f * s},
                                  {169.5f * s, 117.0f * s},
                                  {165.5f * s, 117.0f * s}};
    g.FillPolygon(&whiteBrush, spkPoly, 6);
    if (is_muted_) {
      Gdiplus::Pen mp(Gdiplus::Color(255, 248, 113, 113), 1.8f * s);
      g.DrawLine(&mp, 177.5f * s, 110.5f * s, 184.0f * s, 117.5f * s);
      g.DrawLine(&mp, 184.0f * s, 110.5f * s, 177.5f * s, 117.5f * s);
    } else {
      Gdiplus::Pen wp(Gdiplus::Color(255, 148, 163, 184), 1.5f * s);
      g.DrawArc(&wp, 174.5f * s, 109.0f * s, 8.0f * s, 10.0f * s, -55.0f, 110.0f);
    }

    // Play/Pause neon circle button
    Gdiplus::LinearGradientBrush playGrad(
        Gdiplus::PointF(static_cast<float>(rc_play_.left),
                        static_cast<float>(rc_play_.top)),
        Gdiplus::PointF(static_cast<float>(rc_play_.right),
                        static_cast<float>(rc_play_.bottom)),
        hovered_btn_ == TrayBtn::kPlayPause
            ? Gdiplus::Color(255, 166, 126, 255)
            : Gdiplus::Color(255, 139, 92, 246),
        Gdiplus::Color(255, 6, 182, 212));
    g.FillEllipse(&playGrad, static_cast<float>(rc_play_.left),
                  static_cast<float>(rc_play_.top),
                  static_cast<float>(rc_play_.right - rc_play_.left),
                  static_cast<float>(rc_play_.bottom - rc_play_.top));

    Gdiplus::SolidBrush darkGlyph(Gdiplus::Color(255, 12, 14, 20));
    if (is_playing_) {
      g.FillRectangle(&darkGlyph, 76.0f * s, 106.5f * s, 4.0f * s, 15.0f * s);
      g.FillRectangle(&darkGlyph, 84.0f * s, 106.5f * s, 4.0f * s, 15.0f * s);
    } else {
      Gdiplus::PointF playTri[3] = {{78.0f * s, 106.0f * s},
                                    {90.5f * s, 114.0f * s},
                                    {78.0f * s, 122.0f * s}};
      g.FillPolygon(&darkGlyph, playTri, 3);
    }

    // Dynamic "Скрыть" / "Открыть" pill button
    const bool mainVisible = IsMainWindowVisible();
    Gdiplus::GraphicsPath togglePath;
    AddRoundedRect(togglePath, static_cast<float>(rc_toggle_.left),
                   static_cast<float>(rc_toggle_.top),
                   static_cast<float>(rc_toggle_.right - rc_toggle_.left),
                   static_cast<float>(rc_toggle_.bottom - rc_toggle_.top),
                   10.0f * s);
    Gdiplus::SolidBrush toggleBg(hovered_btn_ == TrayBtn::kToggleWindow
                                     ? Gdiplus::Color(65, 139, 92, 246)
                                     : Gdiplus::Color(255, 29, 34, 50));
    g.FillPath(&toggleBg, &togglePath);
    Gdiplus::Pen toggleBorder(hovered_btn_ == TrayBtn::kToggleWindow
                                  ? Gdiplus::Color(210, 139, 92, 246)
                                  : Gdiplus::Color(255, 52, 60, 86),
                              1.1f * s);
    g.DrawPath(&toggleBorder, &togglePath);

    Gdiplus::Font btnFont(&ff, 10.6f * s, Gdiplus::FontStyleBold,
                          Gdiplus::UnitPixel);
    Gdiplus::StringFormat centerSf;
    centerSf.SetAlignment(Gdiplus::StringAlignmentCenter);
    centerSf.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    Gdiplus::RectF toggleTextRc(
        static_cast<float>(rc_toggle_.left), static_cast<float>(rc_toggle_.top),
        static_cast<float>(rc_toggle_.right - rc_toggle_.left),
        static_cast<float>(rc_toggle_.bottom - rc_toggle_.top));
    const wchar_t* toggleLabel =
        mainVisible ? L"\u0421\u043a\u0440\u044b\u0442\u044c"
                    : L"\u041e\u0442\u043a\u0440\u044b\u0442\u044c";
    g.DrawString(toggleLabel, -1, &btnFont, toggleTextRc, &centerSf,
                 &whiteBrush);

    // Quit Power button
    Gdiplus::GraphicsPath exitPath;
    AddRoundedRect(exitPath, static_cast<float>(rc_exit_.left),
                   static_cast<float>(rc_exit_.top),
                   static_cast<float>(rc_exit_.right - rc_exit_.left),
                   static_cast<float>(rc_exit_.bottom - rc_exit_.top),
                   10.0f * s);
    Gdiplus::SolidBrush exitBg(hovered_btn_ == TrayBtn::kExit
                                   ? Gdiplus::Color(75, 239, 68, 68)
                                   : Gdiplus::Color(255, 29, 34, 50));
    g.FillPath(&exitBg, &exitPath);
    Gdiplus::Pen exitBorder(hovered_btn_ == TrayBtn::kExit
                                ? Gdiplus::Color(220, 248, 113, 113)
                                : Gdiplus::Color(255, 52, 60, 86),
                            1.1f * s);
    g.DrawPath(&exitBorder, &exitPath);

    Gdiplus::Pen pwrPen(hovered_btn_ == TrayBtn::kExit
                            ? Gdiplus::Color(255, 252, 165, 165)
                            : Gdiplus::Color(255, 203, 213, 225),
                        1.8f * s);
    pwrPen.SetStartCap(Gdiplus::LineCapRound);
    pwrPen.SetEndCap(Gdiplus::LineCapRound);
    const float pcx = 344.0f * s;
    const float pcy = 115.0f * s;
    const float pr = 6.2f * s;
    g.DrawArc(&pwrPen, pcx - pr, pcy - pr, pr * 2.0f, pr * 2.0f, -52.0f,
              284.0f);
    g.DrawLine(&pwrPen, pcx, pcy - pr - 2.2f * s, pcx, pcy - 0.5f * s);
  }

  BitBlt(hdc, 0, 0, W, H, memdc, 0, 0, SRCCOPY);
  SelectObject(memdc, oldbmp);
  DeleteObject(membmp);
  DeleteDC(memdc);
  EndPaint(hwnd, &ps);
}

// static
LRESULT CALLBACK FlutterWindow::TrayPopupWndProc(HWND hwnd, UINT msg, WPARAM wp,
                                                 LPARAM lp) {
  FlutterWindow* self = nullptr;
  if (msg == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lp);
    self = static_cast<FlutterWindow*>(cs->lpCreateParams);
    SetWindowLongPtrW(hwnd, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
  } else {
    self = reinterpret_cast<FlutterWindow*>(
        GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  }
  if (!self) return DefWindowProcW(hwnd, msg, wp, lp);

  switch (msg) {
    case WM_PAINT:
      self->PaintTrayPopup(hwnd);
      return 0;
    case WM_ERASEBKGND:
      return 1;
    case WM_SETCURSOR:
      if (self->hovered_btn_ != TrayBtn::kNone) {
        SetCursor(LoadCursor(nullptr, IDC_HAND));
        return TRUE;
      }
      break;
    case WM_ACTIVATE:
      if (LOWORD(wp) == WA_INACTIVE &&
          GetTickCount64() - self->popup_shown_at_tick_ > 250) {
        self->HideTrayPopup();
      }
      return 0;
    case WM_KEYDOWN:
      if (wp == VK_ESCAPE) {
        self->HideTrayPopup();
      }
      return 0;
    case WM_MOUSEMOVE: {
      TRACKMOUSEEVENT tme{};
      tme.cbSize = sizeof(tme);
      tme.dwFlags = TME_LEAVE;
      tme.hwndTrack = hwnd;
      TrackMouseEvent(&tme);
      int x = static_cast<short>(LOWORD(lp));
      int y = static_cast<short>(HIWORD(lp));
      TrayBtn hit = self->HitTestTrayPopup(x, y);
      if (hit != self->hovered_btn_) {
        self->hovered_btn_ = hit;
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }
    case WM_MOUSELEAVE:
      if (self->hovered_btn_ != TrayBtn::kNone) {
        self->hovered_btn_ = TrayBtn::kNone;
        InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    case WM_LBUTTONUP: {
      int x = static_cast<short>(LOWORD(lp));
      int y = static_cast<short>(HIWORD(lp));
      self->HandleTrayPopupClick(self->HitTestTrayPopup(x, y));
      return 0;
    }
  }
  return DefWindowProcW(hwnd, msg, wp, lp);
}

void FlutterWindow::OnDestroy() {
  if (HWND hwnd = GetHandle()) {
    KillTimer(hwnd, kTrayRetryTimerId);
  }
  UnregisterGlobalHotkeys();
  DestroyTrayPopup();
  RemoveTrayIcon();
  tray_channel_.reset();
  if (app_icon_big_) {
    DestroyIcon(app_icon_big_);
    app_icon_big_ = nullptr;
  }
  if (app_icon_small_) {
    DestroyIcon(app_icon_small_);
    app_icon_small_ = nullptr;
  }
  if (gdiplus_token_) {
    Gdiplus::GdiplusShutdown(gdiplus_token_);
    gdiplus_token_ = 0;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Handle tray, close, Explorer restart & global media hotkeys BEFORE Flutter
  // so no framework handler can accidentally swallow WM_CLOSE or tray events.
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_icon_added_ = false;
    if (minimize_to_tray_on_close_) {
      if (!EnsureTrayIcon()) ScheduleTrayRetry();
    }
    return 0;
  }

  switch (message) {
    case WM_CLOSE:
      if (minimize_to_tray_on_close_ && !force_quit_) {
        HideWindowToTray();
        return 0;
      }
      DestroyTrayPopup();
      RemoveTrayIcon();
      break;

    case WM_TIMER:
      if (wparam == kTrayRetryTimerId) {
        if (tray_icon_added_ || !minimize_to_tray_on_close_ ||
            ++tray_retry_count_ > kMaxTrayRetries) {
          KillTimer(hwnd, kTrayRetryTimerId);
        } else {
          EnsureTrayIcon();
        }
        return 0;
      }
      break;

    case WM_HOTKEY:
      switch (static_cast<int>(wparam)) {
        case kHkMediaPlayPause:
        case kHkCtrlAltSpace:
          InvokeTrayAction("togglePlayPause");
          return 0;
        case kHkMediaNext:
        case kHkCtrlAltRight:
          InvokeTrayAction("skipNext");
          return 0;
        case kHkMediaPrev:
        case kHkCtrlAltLeft:
          InvokeTrayAction("skipPrevious");
          return 0;
        case kHkMediaStop:
          InvokeTrayAction("pause");
          return 0;
        case kHkCtrlAltM:
          InvokeTrayAction("toggleMute");
          return 0;
      }
      break;

    case kActivateExistingMsg:
      RestoreWindowFromTray();
      return 0;

    case kTrayCallbackMsg: {
      const UINT ev = static_cast<UINT>(lparam);
      if (ev == WM_LBUTTONDBLCLK) {
        RestoreWindowFromTray();
        return 0;
      }
      if (ev == WM_LBUTTONUP) {
        ToggleTrayPopup();
        return 0;
      }
      if (ev == WM_RBUTTONUP || ev == WM_CONTEXTMENU) {
        ShowTrayContextMenu();
        return 0;
      }
      break;
    }
  }

  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (message == WM_FONTCHANGE && flutter_controller_) {
    flutter_controller_->engine()->ReloadSystemFonts();
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
