#include "flutter_window.h"

#include <dwmapi.h>
#include <objidl.h>
#include <gdiplus.h>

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
  app_icon_big_ = static_cast<HICON>(LoadImageW(
      hinst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, 48, 48, LR_DEFAULTCOLOR));
  app_icon_small_ = static_cast<HICON>(LoadImageW(
      hinst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, 16, 16, LR_DEFAULTCOLOR));
  if (app_icon_big_) {
    SendMessageW(hwnd, WM_SETICON, ICON_BIG,
                 reinterpret_cast<LPARAM>(app_icon_big_));
  }
  if (app_icon_small_) {
    SendMessageW(hwnd, WM_SETICON, ICON_SMALL,
                 reinterpret_cast<LPARAM>(app_icon_small_));
  }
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
              EnsureTrayIcon();
            } else {
              HideTrayPopup();
              RemoveTrayIcon();
            }
          }
          result->Success();
          return;
        }
        if (method == "hideToTray") {
          HideWindowToTray();
          result->Success();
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
            auto itPlay = map->find(flutter::EncodableValue("isPlaying"));
            if (itPlay != map->end()) {
              if (const auto* b = std::get_if<bool>(&itPlay->second)) {
                is_playing_ = *b;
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
    EnsureTrayIcon();
  }
}

void FlutterWindow::EnsureTrayIcon() {
  if (tray_icon_added_) return;
  HWND hwnd = GetHandle();
  if (!hwnd) return;

  ZeroMemory(&tray_icon_data_, sizeof(tray_icon_data_));
  tray_icon_data_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_icon_data_.hWnd = hwnd;
  tray_icon_data_.uID = kTrayIconId;
  tray_icon_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  tray_icon_data_.uCallbackMessage = kTrayCallbackMsg;
  tray_icon_data_.hIcon =
      app_icon_small_
          ? app_icon_small_
          : LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcsncpy_s(tray_icon_data_.szTip, L"OpenDeck Music", _TRUNCATE);

  if (Shell_NotifyIconW(NIM_ADD, &tray_icon_data_)) {
    tray_icon_added_ = true;
  }
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_icon_added_) return;
  Shell_NotifyIconW(NIM_DELETE, &tray_icon_data_);
  tray_icon_added_ = false;
}

void FlutterWindow::HideWindowToTray() {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  EnsureTrayIcon();
  ShowWindow(hwnd, SW_HIDE);

  if (!tray_tip_shown_once_ && tray_icon_added_) {
    tray_tip_shown_once_ = true;
    NOTIFYICONDATAW balloon = tray_icon_data_;
    balloon.uFlags = NIF_INFO;
    balloon.dwInfoFlags = NIIF_INFO;
    wcsncpy_s(balloon.szInfoTitle, L"OpenDeck Music", _TRUNCATE);
    wcsncpy_s(
        balloon.szInfo,
        L"\u0421\u0432\u0451\u0440\u043d\u0443\u0442\u043e \u0432 \u0442\u0440\u0435\u0439. \u041d\u0430\u0436\u043c\u0438\u0442\u0435 \u043d\u0430 \u0438\u043a\u043e\u043d\u043a\u0443 \u0434\u043b\u044f \u043c\u0438\u043d\u0438-\u043f\u043b\u0435\u0435\u0440\u0430.",
        _TRUNCATE);
    Shell_NotifyIconW(NIM_MODIFY, &balloon);
  }
}

void FlutterWindow::RestoreWindowFromTray() {
  HideTrayPopup();
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  ShowWindow(hwnd, SW_RESTORE);
  SetForegroundWindow(hwnd);
}

void FlutterWindow::UpdateTrayTooltip(const std::string& utf8_text) {
  if (!tray_icon_added_) return;
  std::wstring wide = Utf8ToWide(utf8_text);
  if (wide.empty()) wide = L"OpenDeck Music";
  tray_icon_data_.uFlags = NIF_TIP;
  wcsncpy_s(tray_icon_data_.szTip, wide.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &tray_icon_data_);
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
      WS_POPUP, 0, 0, 320, 136, nullptr, nullptr, GetModuleHandle(nullptr),
      this);

  if (tray_popup_hwnd_) {
    // Enable crisp Windows 11 rounded corners + dark border natively
    const DWORD round_pref = 2;  // DWMWCP_ROUND
    DwmSetWindowAttribute(tray_popup_hwnd_, 33, &round_pref,
                          sizeof(round_pref));
    const COLORREF border_color = RGB(45, 52, 74);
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
  const int w = MulDiv(348, dpi, 96);
  const int h = MulDiv(140, dpi, 96);
  const int margin = MulDiv(12, dpi, 96);

  int x = cursor.x - w / 2;
  int y = mi.rcWork.bottom - h - margin;
  if (x + w > mi.rcWork.right - margin) x = mi.rcWork.right - w - margin;
  if (x < mi.rcWork.left + margin) x = mi.rcWork.left + margin;
  if (y < mi.rcWork.top + margin) y = mi.rcWork.top + margin;

  hovered_btn_ = TrayBtn::kNone;
  SetWindowPos(tray_popup_hwnd_, HWND_TOPMOST, x, y, w, h,
               SWP_SHOWWINDOW);
  SetForegroundWindow(tray_popup_hwnd_);
  InvalidateRect(tray_popup_hwnd_, nullptr, FALSE);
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
      if (tray_channel_) {
        tray_channel_->InvokeMethod(
            "onTrayAction",
            std::make_unique<flutter::EncodableValue>("skipPrevious"));
      }
      break;
    case TrayBtn::kPlayPause:
      is_playing_ = !is_playing_;
      if (tray_popup_hwnd_) InvalidateRect(tray_popup_hwnd_, nullptr, FALSE);
      if (tray_channel_) {
        tray_channel_->InvokeMethod(
            "onTrayAction",
            std::make_unique<flutter::EncodableValue>("togglePlayPause"));
      }
      break;
    case TrayBtn::kNext:
      if (tray_channel_) {
        tray_channel_->InvokeMethod(
            "onTrayAction",
            std::make_unique<flutter::EncodableValue>("skipNext"));
      }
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

  // Double-buffer for flicker-free rendering
  HDC memdc = CreateCompatibleDC(hdc);
  HBITMAP membmp = CreateCompatibleBitmap(hdc, W, H);
  HGDIOBJ oldbmp = SelectObject(memdc, membmp);

  {
    Gdiplus::Graphics g(memdc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

    const float s = static_cast<float>(W) / 348.0f;

    // 1. Sleek dark surface background with subtle top glow
    Gdiplus::LinearGradientBrush bgBrush(
        Gdiplus::PointF(0, 0), Gdiplus::PointF(static_cast<float>(W), static_cast<float>(H)),
        Gdiplus::Color(255, 20, 23, 34), Gdiplus::Color(255, 13, 15, 22));
    g.FillRectangle(&bgBrush, 0, 0, W, H);

    // Subtle accent border
    Gdiplus::Pen framePen(Gdiplus::Color(255, 44, 50, 72), 1.2f * s);
    g.DrawRectangle(&framePen, 0.5f, 0.5f, static_cast<float>(W) - 1.0f,
                    static_cast<float>(H) - 1.0f);

    // 2. Top progress bar
    Gdiplus::SolidBrush trackBg(Gdiplus::Color(255, 34, 39, 56));
    g.FillRectangle(&trackBg, 0.0f, 0.0f, static_cast<float>(W), 3.0f * s);
    const float progW = static_cast<float>(W) * static_cast<float>(progress_);
    if (progW > 1.0f) {
      Gdiplus::LinearGradientBrush progBrush(
          Gdiplus::PointF(0, 0), Gdiplus::PointF(static_cast<float>(W), 0),
          Gdiplus::Color(255, 139, 92, 246), Gdiplus::Color(255, 6, 182, 212));
      g.FillRectangle(&progBrush, 0.0f, 0.0f, progW, 3.0f * s);
    }

    // 3. Top-left OpenDeck app icon badge
    Gdiplus::GraphicsPath iconBgPath;
    AddRoundedRect(iconBgPath, 14.0f * s, 16.0f * s, 40.0f * s, 40.0f * s, 10.0f * s);
    Gdiplus::SolidBrush iconBg(Gdiplus::Color(255, 28, 32, 48));
    g.FillPath(&iconBg, &iconBgPath);
    if (app_icon_big_) {
      DrawIconEx(memdc, static_cast<int>(18 * s), static_cast<int>(20 * s),
                 app_icon_big_, static_cast<int>(32 * s),
                 static_cast<int>(32 * s), 0, nullptr, DI_NORMAL);
    }

    // 4. Top-right Close Popup button (X) — ONLY hides this mini-player popup!
    rc_dismiss_ = {static_cast<LONG>(308 * s), static_cast<LONG>(14 * s),
                   static_cast<LONG>(334 * s), static_cast<LONG>(40 * s)};
    if (hovered_btn_ == TrayBtn::kDismiss) {
      Gdiplus::GraphicsPath dp;
      AddRoundedRect(dp, static_cast<float>(rc_dismiss_.left),
                     static_cast<float>(rc_dismiss_.top), 26.0f * s, 26.0f * s,
                     7.0f * s);
      Gdiplus::SolidBrush db(Gdiplus::Color(255, 44, 51, 74));
      g.FillPath(&db, &dp);
    }
    Gdiplus::Pen xPen(hovered_btn_ == TrayBtn::kDismiss
                          ? Gdiplus::Color(255, 244, 246, 250)
                          : Gdiplus::Color(255, 148, 163, 184),
                      1.8f * s);
    xPen.SetStartCap(Gdiplus::LineCapRound);
    xPen.SetEndCap(Gdiplus::LineCapRound);
    g.DrawLine(&xPen, 316.0f * s, 22.0f * s, 326.0f * s, 32.0f * s);
    g.DrawLine(&xPen, 326.0f * s, 22.0f * s, 316.0f * s, 32.0f * s);

    // 5. Track Title & Artist
    Gdiplus::FontFamily ff(L"Segoe UI");
    Gdiplus::Font titleFont(&ff, 11.5f * s, Gdiplus::FontStyleBold,
                            Gdiplus::UnitPixel);
    Gdiplus::Font artistFont(&ff, 9.8f * s, Gdiplus::FontStyleRegular,
                             Gdiplus::UnitPixel);
    Gdiplus::StringFormat sf;
    sf.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    sf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    Gdiplus::SolidBrush titleBrush(Gdiplus::Color(255, 244, 246, 250));
    Gdiplus::SolidBrush artistBrush(Gdiplus::Color(255, 148, 158, 178));

    Gdiplus::RectF titleRect(64.0f * s, 18.0f * s, 236.0f * s, 19.0f * s);
    Gdiplus::RectF artistRect(64.0f * s, 38.0f * s, 236.0f * s, 17.0f * s);
    g.DrawString(track_title_.c_str(), -1, &titleFont, titleRect, &sf,
                 &titleBrush);
    g.DrawString(track_artist_.c_str(), -1, &artistFont, artistRect, &sf,
                 &artistBrush);

    // 6. Divider
    Gdiplus::Pen divPen(Gdiplus::Color(255, 34, 40, 56), 1.0f * s);
    g.DrawLine(&divPen, 14.0f * s, 68.0f * s, 334.0f * s, 68.0f * s);

    // 7. Transport & Window Controls: Prev | Play | Next | Скрыть/Открыть | Выход (Power)
    rc_prev_ = {static_cast<LONG>(14 * s), static_cast<LONG>(82 * s),
                static_cast<LONG>(52 * s), static_cast<LONG>(120 * s)};
    rc_play_ = {static_cast<LONG>(58 * s), static_cast<LONG>(79 * s),
                static_cast<LONG>(102 * s), static_cast<LONG>(123 * s)};
    rc_next_ = {static_cast<LONG>(108 * s), static_cast<LONG>(82 * s),
                static_cast<LONG>(146 * s), static_cast<LONG>(120 * s)};
    rc_toggle_ = {static_cast<LONG>(162 * s), static_cast<LONG>(84 * s),
                  static_cast<LONG>(286 * s), static_cast<LONG>(118 * s)};
    rc_exit_ = {static_cast<LONG>(294 * s), static_cast<LONG>(84 * s),
                static_cast<LONG>(334 * s), static_cast<LONG>(118 * s)};

    auto drawSmallBtn = [&](const RECT& r, TrayBtn id) {
      Gdiplus::GraphicsPath p;
      AddRoundedRect(p, static_cast<float>(r.left), static_cast<float>(r.top),
                     static_cast<float>(r.right - r.left),
                     static_cast<float>(r.bottom - r.top), 10.0f * s);
      Gdiplus::SolidBrush fill(hovered_btn_ == id
                                   ? Gdiplus::Color(255, 44, 51, 74)
                                   : Gdiplus::Color(255, 28, 32, 46));
      g.FillPath(&fill, &p);
    };

    drawSmallBtn(rc_prev_, TrayBtn::kPrev);
    drawSmallBtn(rc_next_, TrayBtn::kNext);

    // Prev icon (|<)
    Gdiplus::SolidBrush whiteBrush(Gdiplus::Color(255, 240, 244, 250));
    g.FillRectangle(&whiteBrush, 26.5f * s, 95.0f * s, 2.5f * s, 12.0f * s);
    Gdiplus::PointF prevTri[3] = {{39.0f * s, 95.0f * s},
                                  {30.0f * s, 101.0f * s},
                                  {39.0f * s, 107.0f * s}};
    g.FillPolygon(&whiteBrush, prevTri, 3);

    // Next icon (>|)
    Gdiplus::PointF nextTri[3] = {{120.5f * s, 95.0f * s},
                                  {129.5f * s, 101.0f * s},
                                  {120.5f * s, 107.0f * s}};
    g.FillPolygon(&whiteBrush, nextTri, 3);
    g.FillRectangle(&whiteBrush, 130.5f * s, 95.0f * s, 2.5f * s, 12.0f * s);

    // Play/Pause Accent Circle Button
    Gdiplus::LinearGradientBrush playGrad(
        Gdiplus::PointF(static_cast<float>(rc_play_.left),
                        static_cast<float>(rc_play_.top)),
        Gdiplus::PointF(static_cast<float>(rc_play_.right),
                        static_cast<float>(rc_play_.bottom)),
        hovered_btn_ == TrayBtn::kPlayPause
            ? Gdiplus::Color(255, 160, 118, 255)
            : Gdiplus::Color(255, 139, 92, 246),
        Gdiplus::Color(255, 6, 182, 212));
    g.FillEllipse(&playGrad, static_cast<float>(rc_play_.left),
                  static_cast<float>(rc_play_.top),
                  static_cast<float>(rc_play_.right - rc_play_.left),
                  static_cast<float>(rc_play_.bottom - rc_play_.top));

    Gdiplus::SolidBrush darkGlyph(Gdiplus::Color(255, 12, 14, 20));
    if (is_playing_) {
      g.FillRectangle(&darkGlyph, 74.0f * s, 93.5f * s, 4.0f * s, 15.0f * s);
      g.FillRectangle(&darkGlyph, 82.0f * s, 93.5f * s, 4.0f * s, 15.0f * s);
    } else {
      Gdiplus::PointF playTri[3] = {{76.0f * s, 93.0f * s},
                                    {88.5f * s, 101.0f * s},
                                    {76.0f * s, 109.0f * s}};
      g.FillPolygon(&darkGlyph, playTri, 3);
    }

    // Dynamic "Скрыть" / "Открыть" Pill Button
    const bool mainVisible = IsMainWindowVisible();
    Gdiplus::GraphicsPath togglePath;
    AddRoundedRect(togglePath, static_cast<float>(rc_toggle_.left),
                   static_cast<float>(rc_toggle_.top),
                   static_cast<float>(rc_toggle_.right - rc_toggle_.left),
                   static_cast<float>(rc_toggle_.bottom - rc_toggle_.top),
                   10.0f * s);
    Gdiplus::SolidBrush toggleBg(hovered_btn_ == TrayBtn::kToggleWindow
                                     ? Gdiplus::Color(55, 139, 92, 246)
                                     : Gdiplus::Color(255, 28, 32, 46));
    g.FillPath(&toggleBg, &togglePath);
    Gdiplus::Pen toggleBorder(hovered_btn_ == TrayBtn::kToggleWindow
                                  ? Gdiplus::Color(200, 139, 92, 246)
                                  : Gdiplus::Color(255, 48, 56, 80),
                              1.1f * s);
    g.DrawPath(&toggleBorder, &togglePath);

    Gdiplus::Font btnFont(&ff, 10.2f * s, Gdiplus::FontStyleBold,
                          Gdiplus::UnitPixel);
    Gdiplus::StringFormat centerSf;
    centerSf.SetAlignment(Gdiplus::StringAlignmentCenter);
    centerSf.SetLineAlignment(Gdiplus::StringAlignmentCenter);
    Gdiplus::RectF toggleTextRc(
        static_cast<float>(rc_toggle_.left), static_cast<float>(rc_toggle_.top),
        static_cast<float>(rc_toggle_.right - rc_toggle_.left),
        static_cast<float>(rc_toggle_.bottom - rc_toggle_.top));
    // "Скрыть" when visible, "Открыть" when minimized/hidden in tray
    const wchar_t* toggleLabel =
        mainVisible ? L"\u0421\u043a\u0440\u044b\u0442\u044c"
                    : L"\u041e\u0442\u043a\u0440\u044b\u0442\u044c";
    g.DrawString(toggleLabel, -1, &btnFont, toggleTextRc, &centerSf,
                 &whiteBrush);

    // Explicit Quit App Power Button (Red-tinted on hover — never accidental!)
    Gdiplus::GraphicsPath exitPath;
    AddRoundedRect(exitPath, static_cast<float>(rc_exit_.left),
                   static_cast<float>(rc_exit_.top),
                   static_cast<float>(rc_exit_.right - rc_exit_.left),
                   static_cast<float>(rc_exit_.bottom - rc_exit_.top),
                   10.0f * s);
    Gdiplus::SolidBrush exitBg(hovered_btn_ == TrayBtn::kExit
                                   ? Gdiplus::Color(70, 239, 68, 68)
                                   : Gdiplus::Color(255, 28, 32, 46));
    g.FillPath(&exitBg, &exitPath);
    Gdiplus::Pen exitBorder(hovered_btn_ == TrayBtn::kExit
                                ? Gdiplus::Color(220, 248, 113, 113)
                                : Gdiplus::Color(255, 48, 56, 80),
                            1.1f * s);
    g.DrawPath(&exitBorder, &exitPath);

    // Power glyph inside exit button
    Gdiplus::Pen pwrPen(hovered_btn_ == TrayBtn::kExit
                            ? Gdiplus::Color(255, 252, 165, 165)
                            : Gdiplus::Color(255, 203, 213, 225),
                        1.8f * s);
    pwrPen.SetStartCap(Gdiplus::LineCapRound);
    pwrPen.SetEndCap(Gdiplus::LineCapRound);
    const float pcx = 314.0f * s;
    const float pcy = 102.0f * s;
    const float pr = 6.2f * s;
    g.DrawArc(&pwrPen, pcx - pr, pcy - pr, pr * 2.0f, pr * 2.0f, -52.0f, 284.0f);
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
    case WM_ACTIVATE:
      if (LOWORD(wp) == WA_INACTIVE) {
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
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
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

    case kActivateExistingMsg:
      RestoreWindowFromTray();
      return 0;

    case kTrayCallbackMsg:
      if (lparam == WM_LBUTTONDBLCLK) {
        RestoreWindowFromTray();
        return 0;
      }
      if (lparam == WM_LBUTTONUP || lparam == WM_RBUTTONUP ||
          lparam == WM_CONTEXTMENU) {
        ToggleTrayPopup();
        return 0;
      }
      break;

    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
