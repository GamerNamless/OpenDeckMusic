#include "flutter_window.h"

#include <dwmapi.h>
#include <gdiplus.h>
#include <objidl.h>

#include <algorithm>
#include <cmath>
#include <cstdarg>
#include <cstdio>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr wchar_t kTrayPopupClass[] = L"OPENDECK_TRAY_MINIPLAYER_CLASS";

// Stable GUID for Windows 11 Notification Area identity.
// {6D8A4E21-5B73-4F0E-9A14-3C7E2D9B80F1}
constexpr GUID kOpenDeckTrayGuid = {
    0x6d8a4e21, 0x5b73, 0x4f0e,
    {0x9a, 0x14, 0x3c, 0x7e, 0x2d, 0x9b, 0x80, 0xf1}};

void WriteTrayDiag(const char* fmt, ...) {
  static int s_diag_writes = 0;
  if (s_diag_writes >= 3) return;
  ++s_diag_writes;
  wchar_t appdata[MAX_PATH]{};
  DWORD n = GetEnvironmentVariableW(L"APPDATA", appdata, MAX_PATH);
  if (n == 0 || n >= MAX_PATH) return;
  std::wstring dir = std::wstring(appdata) + L"\\org.opendeck\\opendeck_music";
  CreateDirectoryW((std::wstring(appdata) + L"\\org.opendeck").c_str(), nullptr);
  CreateDirectoryW(dir.c_str(), nullptr);
  std::wstring path = dir + L"\\tray_diag.log";
  FILE* f = nullptr;
  if (_wfopen_s(&f, path.c_str(), L"a") != 0 || !f) return;
  SYSTEMTIME st{};
  GetLocalTime(&st);
  fprintf(f, "[%02d:%02d:%02d.%03d pid=%lu] ", st.wHour, st.wMinute, st.wSecond,
          st.wMilliseconds, GetCurrentProcessId());
  va_list ap;
  va_start(ap, fmt);
  vfprintf(f, fmt, ap);
  va_end(ap);
  fprintf(f, "\n");
  fclose(f);
}

UINT QueryMonitorDpi(HMONITOR mon, HWND fallback_hwnd) {
  using GetDpiForMonitorFn = HRESULT(WINAPI*)(HMONITOR, int, UINT*, UINT*);
  static GetDpiForMonitorFn fn = []() -> GetDpiForMonitorFn {
    HMODULE shcore = LoadLibraryW(L"shcore.dll");
    if (!shcore) return nullptr;
    return reinterpret_cast<GetDpiForMonitorFn>(
        GetProcAddress(shcore, "GetDpiForMonitor"));
  }();
  if (fn && mon) {
    UINT dpi_x = 0, dpi_y = 0;
    if (SUCCEEDED(fn(mon, 0 /* MDT_EFFECTIVE_DPI */, &dpi_x, &dpi_y)) &&
        dpi_x > 0) {
      return dpi_x;
    }
  }
  if (fallback_hwnd) {
    UINT dpi = GetDpiForWindow(fallback_hwnd);
    if (dpi > 0) return dpi;
  }
  return 96;
}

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

std::wstring FormatTimeMs(int64_t ms) {
  if (ms < 0) ms = 0;
  int64_t total_sec = ms / 1000;
  int64_t mins = total_sec / 60;
  int64_t secs = total_sec % 60;
  wchar_t buf[32]{};
  swprintf_s(buf, L"%lld:%02lld", static_cast<long long>(mins),
             static_cast<long long>(secs));
  return buf;
}

std::wstring SourceDisplayLabel(const std::wstring& src) {
  if (src == L"yandex") return L"\u042f\u041d\u0414\u0415\u041a\u0421";
  if (src == L"spotify") return L"SPOTIFY";
  if (src == L"youtube") return L"YOUTUBE";
  if (src == L"local") return L"\u041b\u041e\u041a\u0410\u041b\u042c\u041d\u041e";
  if (src == L"radio") return L"\u0420\u0410\u0414\u0418\u041e";
  return L"";
}

Gdiplus::Color SourceBadgeColor(const std::wstring& src) {
  if (src == L"yandex") return Gdiplus::Color(255, 255, 214, 70);
  if (src == L"spotify") return Gdiplus::Color(255, 30, 215, 96);
  if (src == L"youtube") return Gdiplus::Color(255, 255, 78, 69);
  if (src == L"local") return Gdiplus::Color(255, 56, 189, 248);
  if (src == L"radio") return Gdiplus::Color(255, 6, 182, 212);
  return Gdiplus::Color(255, 139, 92, 246);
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

int64_t ReadInt64(const flutter::EncodableMap* map, const char* key) {
  auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) return 0;
  if (const auto* i32 = std::get_if<int32_t>(&it->second)) return *i32;
  if (const auto* i64 = std::get_if<int64_t>(&it->second)) return *i64;
  if (const auto* d = std::get_if<double>(&it->second)) {
    return static_cast<int64_t>(*d);
  }
  return 0;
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
  UINT dpi = GetDpiForWindow(hwnd);
  if (dpi == 0) dpi = 96;

  const int big_size = (std::max)(48, MulDiv(48, dpi, 96));
  app_icon_big_ = static_cast<HICON>(LoadImageW(
      hinst, MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON, big_size, big_size,
      LR_DEFAULTCOLOR));
  if (app_icon_big_) {
    SendMessageW(hwnd, WM_SETICON, ICON_BIG,
                 reinterpret_cast<LPARAM>(app_icon_big_));
  }
  ReloadSmallTrayIcon(dpi);
}

void FlutterWindow::ReloadSmallTrayIcon(UINT dpi) {
  HWND hwnd = GetHandle();
  if (!hwnd) return;
  if (dpi == 0) dpi = 96;
  const int small_size = (std::max)(16, MulDiv(16, dpi, 96));
  bool new_owned = true;
  HICON new_small = static_cast<HICON>(LoadImageW(
      GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      small_size, small_size, LR_DEFAULTCOLOR));
  if (!new_small) {
    new_small = LoadIconW(nullptr, IDI_APPLICATION);
    new_owned = false;
  }
  HICON old_small = app_icon_small_;
  const bool old_owned = app_icon_small_owned_;
  app_icon_small_ = new_small;
  app_icon_small_owned_ = new_owned;

  if (app_icon_small_) {
    SendMessageW(hwnd, WM_SETICON, ICON_SMALL,
                 reinterpret_cast<LPARAM>(app_icon_small_));
  }
  // Use crisp 32x32/48x48 mip for the Windows 11 tray icon (avoids 20px blur).
  if (tray_icon_added_) {
    tray_icon_data_.hIcon = app_icon_big_ ? app_icon_big_ : app_icon_small_;
    NOTIFYICONDATAW mod = tray_icon_data_;
    mod.uFlags = NIF_ICON | (tray_uses_guid_ ? NIF_GUID : 0);
    Shell_NotifyIconW(NIM_MODIFY, &mod);
  }
  if (old_small && old_owned && old_small != app_icon_small_) {
    DestroyIcon(old_small);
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

  struct HotkeyDef {
    int id;
    UINT mods;
    UINT vk;
  };
  static constexpr HotkeyDef kDefs[8] = {
      {kHkMediaPlayPause, MOD_NOREPEAT, VK_MEDIA_PLAY_PAUSE},
      {kHkMediaNext, MOD_NOREPEAT, VK_MEDIA_NEXT_TRACK},
      {kHkMediaPrev, MOD_NOREPEAT, VK_MEDIA_PREV_TRACK},
      {kHkMediaStop, MOD_NOREPEAT, VK_MEDIA_STOP},
      {kHkCtrlAltSpace, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, VK_SPACE},
      {kHkCtrlAltRight, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, VK_RIGHT},
      {kHkCtrlAltLeft, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, VK_LEFT},
      {kHkCtrlAltM, MOD_CONTROL | MOD_ALT | MOD_NOREPEAT, 'M'},
  };
  bool any_ok = false;
  for (int i = 0; i < 8; ++i) {
    registered_hotkey_flags_[i] =
        RegisterHotKey(hwnd, kDefs[i].id, kDefs[i].mods, kDefs[i].vk) != FALSE;
    if (registered_hotkey_flags_[i]) any_ok = true;
  }
  hotkeys_registered_ = any_ok;
}

void FlutterWindow::UnregisterGlobalHotkeys() {
  if (!hotkeys_registered_) return;
  static constexpr int kIds[8] = {
      kHkMediaPlayPause, kHkMediaNext,     kHkMediaPrev,   kHkMediaStop,
      kHkCtrlAltSpace,   kHkCtrlAltRight,  kHkCtrlAltLeft, kHkCtrlAltM,
  };
  HWND hwnd = GetHandle();
  for (int i = 0; i < 8; ++i) {
    if (registered_hotkey_flags_[i]) {
      if (hwnd) {
        UnregisterHotKey(hwnd, kIds[i]);
      }
      registered_hotkey_flags_[i] = false;
    }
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
        if (method == "getTrayStatus") {
          RECT rc{};
          const bool got_rect = QueryTrayIconRect(&rc);
          flutter::EncodableMap status;
          status[flutter::EncodableValue("iconAdded")] =
              flutter::EncodableValue(tray_icon_added_);
          status[flutter::EncodableValue("usesGuid")] =
              flutter::EncodableValue(tray_uses_guid_);
          status[flutter::EncodableValue("version4")] =
              flutter::EncodableValue(tray_v4_);
          status[flutter::EncodableValue("hasRect")] =
              flutter::EncodableValue(got_rect);
          status[flutter::EncodableValue("lastError")] =
              flutter::EncodableValue(static_cast<int32_t>(tray_last_error_));
          result->Success(flutter::EncodableValue(status));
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
            position_ms_ = (std::max)(int64_t{0}, ReadInt64(map, "positionMs"));
            duration_ms_ = (std::max)(int64_t{0}, ReadInt64(map, "durationMs"));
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
  if (HWND hwnd = GetHandle()) {
    SetTimer(hwnd, kTrayHealthTimerId, 5000, nullptr);
  }
}

bool FlutterWindow::TryAddTrayIcon(HWND hwnd, bool use_guid) {
  ZeroMemory(&tray_icon_data_, sizeof(tray_icon_data_));
  tray_icon_data_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_icon_data_.hWnd = hwnd;
  tray_icon_data_.uID = kTrayIconId;
  tray_icon_data_.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP | NIF_SHOWTIP;
  if (use_guid) {
    tray_icon_data_.uFlags |= NIF_GUID;
    tray_icon_data_.guidItem = kOpenDeckTrayGuid;
  }
  tray_icon_data_.uCallbackMessage = kTrayCallbackMsg;

  HICON icon = app_icon_big_ ? app_icon_big_ : app_icon_small_;
  if (!icon) {
    icon = LoadIconW(GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON));
  }
  if (!icon) {
    icon = LoadIconW(nullptr, IDI_APPLICATION);
  }
  tray_icon_data_.hIcon = icon;
  wcsncpy_s(tray_icon_data_.szTip, tray_tip_.c_str(), _TRUNCATE);

  SetLastError(ERROR_SUCCESS);
  BOOL ok = Shell_NotifyIconW(NIM_ADD, &tray_icon_data_);
  if (!ok) {
    DWORD err1 = GetLastError();
    // Clear stale slot after a fast restart or Explorer crash and retry once.
    Shell_NotifyIconW(NIM_DELETE, &tray_icon_data_);
    SetLastError(ERROR_SUCCESS);
    ok = Shell_NotifyIconW(NIM_ADD, &tray_icon_data_);
    if (!ok) {
      tray_last_error_ = GetLastError();
      WriteTrayDiag("NIM_ADD failed guid=%d err1=%lu err2=%lu",
                    use_guid ? 1 : 0, err1, tray_last_error_);
      return false;
    }
  }

  tray_uses_guid_ = use_guid;
  tray_icon_added_ = true;
  tray_last_error_ = ERROR_SUCCESS;

  tray_icon_data_.uVersion = NOTIFYICON_VERSION_4;
  tray_v4_ = Shell_NotifyIconW(NIM_SETVERSION, &tray_icon_data_) != FALSE;
  // Re-send tooltip after NIM_SETVERSION so Windows 11 persists it immediately.
  NOTIFYICONDATAW tip = tray_icon_data_;
  tip.uFlags = NIF_TIP | NIF_SHOWTIP | (tray_uses_guid_ ? NIF_GUID : 0);
  wcsncpy_s(tip.szTip, tray_tip_.c_str(), _TRUNCATE);
  Shell_NotifyIconW(NIM_MODIFY, &tip);
  return true;
}

bool FlutterWindow::IsTrayIconRegisteredInShell() const {
  if (!tray_icon_added_) return false;
  NOTIFYICONDATAW probe = tray_icon_data_;
  probe.uFlags = tray_uses_guid_ ? NIF_GUID : 0;
  return Shell_NotifyIconW(NIM_MODIFY, &probe) != FALSE;
}

bool FlutterWindow::EnsureTrayIcon() {
  if (tray_icon_added_) {
    // Verify Explorer still owns the tray slot via lightweight NIM_MODIFY probe
    // (Shell_NotifyIconGetRect fails when taskbar is auto-hidden/fullscreen).
    if (IsTrayIconRegisteredInShell()) {
      return true;
    }
    tray_icon_added_ = false;
    tray_uses_guid_ = false;
    tray_v4_ = false;
  }
  HWND hwnd = GetHandle();
  if (!hwnd) return false;

  // Prefer stable NIF_GUID identity on Windows 11; automatically fall back to
  // (hWnd, uID) if the portable exe was moved to a different path and Windows
  // rejected the old GUID path binding.
  if (TryAddTrayIcon(hwnd, true) || TryAddTrayIcon(hwnd, false)) {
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
  NOTIFYICONDATAW del = tray_icon_data_;
  del.uFlags = tray_uses_guid_ ? NIF_GUID : 0;
  Shell_NotifyIconW(NIM_DELETE, &del);
  tray_icon_added_ = false;
  tray_uses_guid_ = false;
  tray_v4_ = false;
}

bool FlutterWindow::QueryTrayIconRect(RECT* out_rect) const {
  if (!tray_icon_added_ || !out_rect) return false;
  NOTIFYICONIDENTIFIER id{};
  id.cbSize = sizeof(NOTIFYICONIDENTIFIER);
  if (tray_uses_guid_) {
    id.guidItem = kOpenDeckTrayGuid;
  } else {
    id.hWnd = tray_icon_data_.hWnd;
    id.uID = tray_icon_data_.uID;
  }
  return SUCCEEDED(Shell_NotifyIconGetRect(&id, out_rect)) &&
         out_rect->right > out_rect->left;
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
    balloon.uFlags = NIF_INFO | (tray_uses_guid_ ? NIF_GUID : 0);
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
  std::wstring wide = Utf8ToWide(utf8_text);
  if (wide.empty()) wide = L"OpenDeck Music";
  tray_tip_ = wide;
  if (!tray_icon_added_) return;
  NOTIFYICONDATAW tip = tray_icon_data_;
  tip.uFlags = NIF_TIP | NIF_SHOWTIP | (tray_uses_guid_ ? NIF_GUID : 0);
  wcsncpy_s(tip.szTip, tray_tip_.c_str(), _TRUNCATE);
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
      WS_POPUP, 0, 0, kPopupBaseW, kPopupBaseH, nullptr, nullptr,
      GetModuleHandle(nullptr), this);

  if (tray_popup_hwnd_) {
    const DWORD round_pref = 2;  // DWMWCP_ROUND (Windows 11)
    DwmSetWindowAttribute(tray_popup_hwnd_, 33, &round_pref,
                          sizeof(round_pref));
    const COLORREF border_color = RGB(96, 76, 178);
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

  POINT anchor{};
  RECT icon_rc{};
  const bool has_icon_rc = QueryTrayIconRect(&icon_rc);
  if (has_icon_rc) {
    anchor.x = (icon_rc.left + icon_rc.right) / 2;
    anchor.y = icon_rc.top;
  } else {
    GetCursorPos(&anchor);
  }

  HMONITOR mon = MonitorFromPoint(anchor, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  GetMonitorInfoW(mon, &mi);

  UINT dpi = QueryMonitorDpi(mon, tray_popup_hwnd_);
  const int w = MulDiv(kPopupBaseW, dpi, 96);
  const int h = MulDiv(kPopupBaseH, dpi, 96);
  const int margin = MulDiv(12, dpi, 96);

  int x = anchor.x - w / 2;
  int y = 0;
  if (has_icon_rc && icon_rc.top < mi.rcMonitor.bottom - MulDiv(10, dpi, 96)) {
    y = icon_rc.top - h - margin;
  } else {
    const int bottom_offset = (mi.rcWork.bottom == mi.rcMonitor.bottom)
                                  ? MulDiv(52, dpi, 96) + margin
                                  : margin;
    y = mi.rcWork.bottom - h - bottom_offset;
  }

  if (x + w > mi.rcWork.right - margin) x = mi.rcWork.right - w - margin;
  if (x < mi.rcWork.left + margin) x = mi.rcWork.left + margin;
  if (y + h > mi.rcWork.bottom - margin) y = mi.rcWork.bottom - h - margin;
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
      HideTrayPopup();
      RemoveTrayIcon();
      PostMessageW(hwnd, WM_CLOSE, 0, 0);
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
      InvokeTrayAction("togglePlayPause");
      break;
    case TrayBtn::kNext:
      InvokeTrayAction("skipNext");
      break;
    case TrayBtn::kMute:
      InvokeTrayAction("toggleMute");
      break;
    case TrayBtn::kExit:
      force_quit_ = true;
      HideTrayPopup();
      RemoveTrayIcon();
      if (HWND hwnd = GetHandle()) {
        PostMessageW(hwnd, WM_CLOSE, 0, 0);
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
  if (W <= 0 || H <= 0) {
    EndPaint(hwnd, &ps);
    return;
  }

  HDC memdc = CreateCompatibleDC(hdc);
  HBITMAP membmp = memdc ? CreateCompatibleBitmap(hdc, W, H) : nullptr;
  if (!memdc || !membmp) {
    if (membmp) DeleteObject(membmp);
    if (memdc) DeleteDC(memdc);
    EndPaint(hwnd, &ps);
    return;
  }
  HGDIOBJ oldbmp = SelectObject(memdc, membmp);

  {
    Gdiplus::Graphics g(memdc);
    g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
    g.SetTextRenderingHint(Gdiplus::TextRenderingHintClearTypeGridFit);

    const float s = static_cast<float>(W) / static_cast<float>(kPopupBaseW);

    // 1. Deep velvet-obsidian OpenDeck Neon glass backdrop
    Gdiplus::LinearGradientBrush bgBrush(
        Gdiplus::PointF(0, 0),
        Gdiplus::PointF(static_cast<float>(W), static_cast<float>(H)),
        Gdiplus::Color(255, 19, 23, 38), Gdiplus::Color(255, 8, 10, 18));
    g.FillRectangle(&bgBrush, 0, 0, W, H);

    // Top-left violet neon aura
    Gdiplus::GraphicsPath glowViolet;
    glowViolet.AddEllipse(-50.0f * s, -55.0f * s, 260.0f * s, 180.0f * s);
    Gdiplus::PathGradientBrush pgbV(&glowViolet);
    pgbV.SetCenterColor(Gdiplus::Color(72, 139, 92, 246));
    Gdiplus::Color surrV[1] = {Gdiplus::Color(0, 139, 92, 246)};
    int cntV = 1;
    pgbV.SetSurroundColors(surrV, &cntV);
    g.FillPath(&pgbV, &glowViolet);

    // Bottom-right cyan neon aura
    Gdiplus::GraphicsPath glowCyan;
    glowCyan.AddEllipse(210.0f * s, 50.0f * s, 240.0f * s, 175.0f * s);
    Gdiplus::PathGradientBrush pgbC(&glowCyan);
    pgbC.SetCenterColor(Gdiplus::Color(48, 6, 182, 212));
    Gdiplus::Color surrC[1] = {Gdiplus::Color(0, 6, 182, 212)};
    int cntC = 1;
    pgbC.SetSurroundColors(surrC, &cntC);
    g.FillPath(&pgbC, &glowCyan);

    // Subtle specular frame border
    Gdiplus::Pen framePen(Gdiplus::Color(255, 62, 68, 110), 1.2f * s);
    g.DrawRectangle(&framePen, 0.5f, 0.5f, static_cast<float>(W) - 1.0f,
                    static_cast<float>(H) - 1.0f);

    // 2. Top neon progress bar + glowing tip dot
    Gdiplus::SolidBrush trackBg(Gdiplus::Color(255, 30, 36, 56));
    g.FillRectangle(&trackBg, 0.0f, 0.0f, static_cast<float>(W), 4.0f * s);
    const float progW = static_cast<float>(W) * static_cast<float>(progress_);
    if (progW > 1.0f) {
      Gdiplus::LinearGradientBrush progBrush(
          Gdiplus::PointF(0, 0), Gdiplus::PointF(static_cast<float>(W), 0),
          Gdiplus::Color(255, 139, 92, 246), Gdiplus::Color(255, 6, 182, 212));
      g.FillRectangle(&progBrush, 0.0f, 0.0f, progW, 4.0f * s);
      Gdiplus::SolidBrush dotGlow(Gdiplus::Color(150, 6, 182, 212));
      g.FillEllipse(&dotGlow, progW - 5.5f * s, -2.5f * s, 10.0f * s, 10.0f * s);
    }

    // 3. Album badge with outer neon glow ring when playing
    if (is_playing_) {
      Gdiplus::GraphicsPath aura;
      AddRoundedRect(aura, 13.0f * s, 15.0f * s, 58.0f * s, 58.0f * s,
                     16.0f * s);
      Gdiplus::Pen auraPen(Gdiplus::Color(65, 139, 92, 246), 3.0f * s);
      g.DrawPath(&auraPen, &aura);
    }
    Gdiplus::GraphicsPath iconBgPath;
    AddRoundedRect(iconBgPath, 16.0f * s, 18.0f * s, 52.0f * s, 52.0f * s,
                   14.0f * s);
    Gdiplus::LinearGradientBrush iconBg(
        Gdiplus::PointF(16.0f * s, 18.0f * s),
        Gdiplus::PointF(68.0f * s, 70.0f * s),
        Gdiplus::Color(255, 44, 34, 80), Gdiplus::Color(255, 18, 28, 48));
    g.FillPath(&iconBg, &iconBgPath);
    Gdiplus::Pen iconRing(is_playing_ ? Gdiplus::Color(220, 139, 92, 246)
                                      : Gdiplus::Color(125, 72, 82, 120),
                          1.4f * s);
    g.DrawPath(&iconRing, &iconBgPath);
    if (app_icon_big_) {
      DrawIconEx(memdc, static_cast<int>(24 * s), static_cast<int>(26 * s),
                 app_icon_big_, static_cast<int>(36 * s),
                 static_cast<int>(36 * s), 0, nullptr, DI_NORMAL);
    }

    // 4. Dismiss popup button (X)
    rc_dismiss_ = {static_cast<LONG>(362 * s), static_cast<LONG>(14 * s),
                   static_cast<LONG>(388 * s), static_cast<LONG>(40 * s)};
    if (hovered_btn_ == TrayBtn::kDismiss) {
      Gdiplus::GraphicsPath dp;
      AddRoundedRect(dp, static_cast<float>(rc_dismiss_.left),
                     static_cast<float>(rc_dismiss_.top), 26.0f * s, 26.0f * s,
                     8.0f * s);
      Gdiplus::SolidBrush db(Gdiplus::Color(255, 48, 56, 86));
      g.FillPath(&db, &dp);
    }
    Gdiplus::Pen xPen(hovered_btn_ == TrayBtn::kDismiss
                          ? Gdiplus::Color(255, 248, 250, 252)
                          : Gdiplus::Color(255, 148, 163, 184),
                      1.8f * s);
    xPen.SetStartCap(Gdiplus::LineCapRound);
    xPen.SetEndCap(Gdiplus::LineCapRound);
    g.DrawLine(&xPen, 370.0f * s, 22.0f * s, 380.0f * s, 32.0f * s);
    g.DrawLine(&xPen, 380.0f * s, 22.0f * s, 370.0f * s, 32.0f * s);

    // 5. Status dot + Source badge + Title + Artist + Time readout
    Gdiplus::FontFamily ff(L"Segoe UI");
    Gdiplus::Font labelFont(&ff, 9.0f * s, Gdiplus::FontStyleBold,
                            Gdiplus::UnitPixel);
    Gdiplus::Font titleFont(&ff, 13.5f * s, Gdiplus::FontStyleBold,
                            Gdiplus::UnitPixel);
    Gdiplus::Font artistFont(&ff, 10.8f * s, Gdiplus::FontStyleRegular,
                             Gdiplus::UnitPixel);
    Gdiplus::Font timeFont(&ff, 9.5f * s, Gdiplus::FontStyleRegular,
                           Gdiplus::UnitPixel);
    Gdiplus::StringFormat sf;
    sf.SetTrimming(Gdiplus::StringTrimmingEllipsisCharacter);
    sf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);

    Gdiplus::SolidBrush statusDot(is_playing_
                                      ? Gdiplus::Color(255, 6, 182, 212)
                                      : Gdiplus::Color(255, 128, 138, 166));
    g.FillEllipse(&statusDot, 80.0f * s, 20.5f * s, 6.0f * s, 6.0f * s);
    Gdiplus::SolidBrush labelBrush(is_playing_
                                       ? Gdiplus::Color(255, 6, 182, 212)
                                       : Gdiplus::Color(255, 152, 162, 186));
    std::wstring statusText = is_playing_
                                  ? L"\u0418\u0413\u0420\u0410\u0415\u0422"
                                  : L"\u041f\u0410\u0423\u0417\u0410";
    g.DrawString(statusText.c_str(), -1, &labelFont,
                 Gdiplus::RectF(90.0f * s, 16.5f * s, 70.0f * s, 14.0f * s),
                 &sf, &labelBrush);

    std::wstring srcLabel = SourceDisplayLabel(track_source_);
    if (!srcLabel.empty()) {
      Gdiplus::Color sc = SourceBadgeColor(track_source_);
      Gdiplus::GraphicsPath bp;
      AddRoundedRect(bp, 148.0f * s, 15.5f * s, 68.0f * s, 15.5f * s, 7.0f * s);
      Gdiplus::SolidBrush badgeBg(
          Gdiplus::Color(44, sc.GetR(), sc.GetG(), sc.GetB()));
      g.FillPath(&badgeBg, &bp);
      Gdiplus::Pen badgeBorder(
          Gdiplus::Color(115, sc.GetR(), sc.GetG(), sc.GetB()), 1.0f * s);
      g.DrawPath(&badgeBorder, &bp);
      Gdiplus::SolidBrush badgeText(sc);
      Gdiplus::StringFormat bsf;
      bsf.SetAlignment(Gdiplus::StringAlignmentCenter);
      bsf.SetLineAlignment(Gdiplus::StringAlignmentCenter);
      bsf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
      g.DrawString(srcLabel.c_str(), -1, &labelFont,
                   Gdiplus::RectF(148.0f * s, 15.0f * s, 68.0f * s, 16.0f * s),
                   &bsf, &badgeText);
    }

    Gdiplus::SolidBrush titleBrush(Gdiplus::Color(255, 248, 250, 252));
    Gdiplus::SolidBrush artistBrush(Gdiplus::Color(255, 168, 178, 204));
    g.DrawString(track_title_.c_str(), -1, &titleFont,
                 Gdiplus::RectF(80.0f * s, 34.0f * s, 274.0f * s, 21.0f * s),
                 &sf, &titleBrush);
    g.DrawString(track_artist_.c_str(), -1, &artistFont,
                 Gdiplus::RectF(80.0f * s, 54.0f * s, 274.0f * s, 17.0f * s),
                 &sf, &artistBrush);

    // 6. Mini time readout bar
    Gdiplus::SolidBrush timeBrush(Gdiplus::Color(255, 132, 144, 174));
    if (duration_ms_ > 0) {
      std::wstring leftT = FormatTimeMs(position_ms_);
      std::wstring rightT = FormatTimeMs(duration_ms_);
      g.DrawString(leftT.c_str(), -1, &timeFont,
                   Gdiplus::RectF(16.0f * s, 77.0f * s, 60.0f * s, 14.0f * s),
                   &sf, &timeBrush);
      Gdiplus::StringFormat rightSf;
      rightSf.SetAlignment(Gdiplus::StringAlignmentFar);
      rightSf.SetFormatFlags(Gdiplus::StringFormatFlagsNoWrap);
      g.DrawString(rightT.c_str(), -1, &timeFont,
                   Gdiplus::RectF(328.0f * s, 77.0f * s, 60.0f * s, 14.0f * s),
                   &rightSf, &timeBrush);
      Gdiplus::SolidBrush mTrack(Gdiplus::Color(255, 36, 42, 66));
      g.FillRectangle(&mTrack, 58.0f * s, 83.0f * s, 286.0f * s, 3.0f * s);
      if (progress_ > 0.002) {
        Gdiplus::LinearGradientBrush mp(
            Gdiplus::PointF(58.0f * s, 83.0f * s),
            Gdiplus::PointF(344.0f * s, 83.0f * s),
            Gdiplus::Color(255, 139, 92, 246),
            Gdiplus::Color(255, 6, 182, 212));
        g.FillRectangle(&mp, 58.0f * s, 83.0f * s,
                        286.0f * s * static_cast<float>(progress_), 3.0f * s);
      }
    } else {
      Gdiplus::Pen divPen(Gdiplus::Color(255, 40, 46, 72), 1.0f * s);
      g.DrawLine(&divPen, 16.0f * s, 86.0f * s, 388.0f * s, 86.0f * s);
    }

    // 7. Transport row: Prev | Play | Next | Mute | Hide/Open | Exit
    rc_prev_ = {static_cast<LONG>(16 * s), static_cast<LONG>(108 * s),
                static_cast<LONG>(56 * s), static_cast<LONG>(148 * s)};
    rc_play_ = {static_cast<LONG>(62 * s), static_cast<LONG>(104 * s),
                static_cast<LONG>(110 * s), static_cast<LONG>(152 * s)};
    rc_next_ = {static_cast<LONG>(116 * s), static_cast<LONG>(108 * s),
                static_cast<LONG>(156 * s), static_cast<LONG>(148 * s)};
    rc_mute_ = {static_cast<LONG>(164 * s), static_cast<LONG>(108 * s),
                static_cast<LONG>(202 * s), static_cast<LONG>(148 * s)};
    rc_toggle_ = {static_cast<LONG>(212 * s), static_cast<LONG>(110 * s),
                  static_cast<LONG>(338 * s), static_cast<LONG>(146 * s)};
    rc_exit_ = {static_cast<LONG>(346 * s), static_cast<LONG>(110 * s),
                static_cast<LONG>(388 * s), static_cast<LONG>(146 * s)};

    auto drawSmallBtn = [&](const RECT& r, TrayBtn id, bool active = false) {
      Gdiplus::GraphicsPath p;
      AddRoundedRect(p, static_cast<float>(r.left), static_cast<float>(r.top),
                     static_cast<float>(r.right - r.left),
                     static_cast<float>(r.bottom - r.top), 12.0f * s);
      Gdiplus::SolidBrush fill(hovered_btn_ == id
                                   ? Gdiplus::Color(255, 52, 58, 92)
                                   : active ? Gdiplus::Color(68, 139, 92, 246)
                                            : Gdiplus::Color(255, 26, 31, 49));
      g.FillPath(&fill, &p);
      if (hovered_btn_ == id || active) {
        Gdiplus::Pen bp(active ? Gdiplus::Color(180, 139, 92, 246)
                               : Gdiplus::Color(115, 139, 92, 246),
                        1.0f * s);
        g.DrawPath(&bp, &p);
      }
    };

    drawSmallBtn(rc_prev_, TrayBtn::kPrev);
    drawSmallBtn(rc_next_, TrayBtn::kNext);
    drawSmallBtn(rc_mute_, TrayBtn::kMute, is_muted_);

    Gdiplus::SolidBrush whiteBrush(Gdiplus::Color(255, 244, 246, 252));
    // Prev (|<)
    g.FillRectangle(&whiteBrush, 29.5f * s, 122.0f * s, 2.5f * s, 12.0f * s);
    Gdiplus::PointF prevTri[3] = {{42.0f * s, 122.0f * s},
                                  {33.0f * s, 128.0f * s},
                                  {42.0f * s, 134.0f * s}};
    g.FillPolygon(&whiteBrush, prevTri, 3);

    // Next (>|)
    Gdiplus::PointF nextTri[3] = {{129.5f * s, 122.0f * s},
                                  {138.5f * s, 128.0f * s},
                                  {129.5f * s, 134.0f * s}};
    g.FillPolygon(&whiteBrush, nextTri, 3);
    g.FillRectangle(&whiteBrush, 139.5f * s, 122.0f * s, 2.5f * s, 12.0f * s);

    // Mute speaker glyph
    Gdiplus::PointF spkPoly[6] = {{174.5f * s, 125.0f * s},
                                  {178.5f * s, 125.0f * s},
                                  {183.5f * s, 120.5f * s},
                                  {183.5f * s, 135.5f * s},
                                  {178.5f * s, 131.0f * s},
                                  {174.5f * s, 131.0f * s}};
    g.FillPolygon(&whiteBrush, spkPoly, 6);
    if (is_muted_) {
      Gdiplus::Pen mp(Gdiplus::Color(255, 248, 113, 113), 1.8f * s);
      g.DrawLine(&mp, 186.5f * s, 124.5f * s, 193.0f * s, 131.5f * s);
      g.DrawLine(&mp, 193.0f * s, 124.5f * s, 186.5f * s, 131.5f * s);
    } else {
      Gdiplus::Pen wp(Gdiplus::Color(255, 160, 174, 204), 1.5f * s);
      g.DrawArc(&wp, 183.5f * s, 123.0f * s, 8.0f * s, 10.0f * s, -55.0f,
                110.0f);
    }

    // Play/Pause neon circle with soft outer halo
    if (is_playing_ || hovered_btn_ == TrayBtn::kPlayPause) {
      Gdiplus::SolidBrush pHalo(Gdiplus::Color(55, 139, 92, 246));
      g.FillEllipse(&pHalo, static_cast<float>(rc_play_.left) - 3.0f * s,
                    static_cast<float>(rc_play_.top) - 3.0f * s,
                    static_cast<float>(rc_play_.right - rc_play_.left) +
                        6.0f * s,
                    static_cast<float>(rc_play_.bottom - rc_play_.top) +
                        6.0f * s);
    }
    Gdiplus::LinearGradientBrush playGrad(
        Gdiplus::PointF(static_cast<float>(rc_play_.left),
                        static_cast<float>(rc_play_.top)),
        Gdiplus::PointF(static_cast<float>(rc_play_.right),
                        static_cast<float>(rc_play_.bottom)),
        hovered_btn_ == TrayBtn::kPlayPause
            ? Gdiplus::Color(255, 170, 132, 255)
            : Gdiplus::Color(255, 139, 92, 246),
        Gdiplus::Color(255, 6, 182, 212));
    g.FillEllipse(&playGrad, static_cast<float>(rc_play_.left),
                  static_cast<float>(rc_play_.top),
                  static_cast<float>(rc_play_.right - rc_play_.left),
                  static_cast<float>(rc_play_.bottom - rc_play_.top));

    Gdiplus::SolidBrush darkGlyph(Gdiplus::Color(255, 10, 12, 20));
    if (is_playing_) {
      g.FillRectangle(&darkGlyph, 79.5f * s, 120.5f * s, 4.2f * s, 15.0f * s);
      g.FillRectangle(&darkGlyph, 88.0f * s, 120.5f * s, 4.2f * s, 15.0f * s);
    } else {
      Gdiplus::PointF playTri[3] = {{81.5f * s, 120.0f * s},
                                    {94.5f * s, 128.0f * s},
                                    {81.5f * s, 136.0f * s}};
      g.FillPolygon(&darkGlyph, playTri, 3);
    }

    // Dynamic "Скрыть" / "Открыть" neon pill button
    const bool mainVisible = IsMainWindowVisible();
    Gdiplus::GraphicsPath togglePath;
    AddRoundedRect(togglePath, static_cast<float>(rc_toggle_.left),
                   static_cast<float>(rc_toggle_.top),
                   static_cast<float>(rc_toggle_.right - rc_toggle_.left),
                   static_cast<float>(rc_toggle_.bottom - rc_toggle_.top),
                   11.0f * s);
    Gdiplus::SolidBrush toggleBg(hovered_btn_ == TrayBtn::kToggleWindow
                                     ? Gdiplus::Color(82, 139, 92, 246)
                                     : Gdiplus::Color(255, 26, 31, 49));
    g.FillPath(&toggleBg, &togglePath);
    Gdiplus::Pen toggleBorder(hovered_btn_ == TrayBtn::kToggleWindow
                                  ? Gdiplus::Color(225, 139, 92, 246)
                                  : Gdiplus::Color(255, 58, 66, 98),
                              1.1f * s);
    g.DrawPath(&toggleBorder, &togglePath);

    Gdiplus::Font btnFont(&ff, 10.8f * s, Gdiplus::FontStyleBold,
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
                   11.0f * s);
    Gdiplus::SolidBrush exitBg(hovered_btn_ == TrayBtn::kExit
                                   ? Gdiplus::Color(86, 239, 68, 68)
                                   : Gdiplus::Color(255, 26, 31, 49));
    g.FillPath(&exitBg, &exitPath);
    Gdiplus::Pen exitBorder(hovered_btn_ == TrayBtn::kExit
                                ? Gdiplus::Color(225, 248, 113, 113)
                                : Gdiplus::Color(255, 58, 66, 98),
                            1.1f * s);
    g.DrawPath(&exitBorder, &exitPath);

    Gdiplus::Pen pwrPen(hovered_btn_ == TrayBtn::kExit
                            ? Gdiplus::Color(255, 252, 165, 165)
                            : Gdiplus::Color(255, 203, 213, 225),
                        1.8f * s);
    pwrPen.SetStartCap(Gdiplus::LineCapRound);
    pwrPen.SetEndCap(Gdiplus::LineCapRound);
    const float pcx = 367.0f * s;
    const float pcy = 128.5f * s;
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
      if (LOWORD(wp) == WA_INACTIVE) {
        const ULONGLONG elapsed = GetTickCount64() - self->popup_shown_at_tick_;
        if (elapsed > 250) {
          KillTimer(hwnd, kPopupDeactivateTimerId);
          self->HideTrayPopup();
        } else {
          SetTimer(hwnd, kPopupDeactivateTimerId,
                   static_cast<UINT>(260 - elapsed), nullptr);
        }
      } else {
        KillTimer(hwnd, kPopupDeactivateTimerId);
      }
      return 0;
    case WM_TIMER:
      if (wp == kPopupDeactivateTimerId) {
        KillTimer(hwnd, kPopupDeactivateTimerId);
        if (GetForegroundWindow() != hwnd) {
          self->HideTrayPopup();
        }
        return 0;
      }
      break;
    case WM_NCDESTROY:
      KillTimer(hwnd, kPopupDeactivateTimerId);
      if (self->tray_popup_hwnd_ == hwnd) {
        self->tray_popup_hwnd_ = nullptr;
      }
      SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
      return DefWindowProcW(hwnd, msg, wp, lp);
    case WM_KEYDOWN:
      if (wp == VK_ESCAPE) {
        self->HideTrayPopup();
      } else if (wp == VK_SPACE) {
        self->HandleTrayPopupClick(TrayBtn::kPlayPause);
      } else if (wp == VK_RIGHT) {
        self->HandleTrayPopupClick(TrayBtn::kNext);
      } else if (wp == VK_LEFT) {
        self->HandleTrayPopupClick(TrayBtn::kPrev);
      } else if (wp == 'M') {
        self->HandleTrayPopupClick(TrayBtn::kMute);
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
    KillTimer(hwnd, kTrayHealthTimerId);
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
    if (app_icon_small_owned_) {
      DestroyIcon(app_icon_small_);
    }
    app_icon_small_ = nullptr;
    app_icon_small_owned_ = false;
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
  // Handle tray, close, Explorer restart, DPI & global media hotkeys BEFORE
  // Flutter so nothing can swallow WM_CLOSE or tray notifications.
  if (taskbar_created_msg_ != 0 && message == taskbar_created_msg_) {
    tray_icon_added_ = false;
    tray_uses_guid_ = false;
    tray_v4_ = false;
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

    case WM_DESTROY:
      KillTimer(hwnd, kTrayRetryTimerId);
      KillTimer(hwnd, kTrayHealthTimerId);
      UnregisterGlobalHotkeys();
      break;

    case WM_DPICHANGED:
      ReloadSmallTrayIcon(HIWORD(wparam));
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
      if (wparam == kTrayHealthTimerId) {
        if (minimize_to_tray_on_close_ && !force_quit_) {
          if (!EnsureTrayIcon()) {
            ScheduleTrayRetry();
          }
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
      const UINT ev = LOWORD(lparam);
      if (ev == WM_LBUTTONDBLCLK) {
        RestoreWindowFromTray();
        return 0;
      }
      // NOTIFYICON_VERSION_4 emits both WM_LBUTTONUP and NIN_SELECT; toggle
      // on NIN_SELECT/NIN_KEYSELECT only so the popup never double-closes.
      if (tray_v4_) {
        if (ev == NIN_SELECT || ev == NIN_KEYSELECT) {
          ToggleTrayPopup();
          return 0;
        }
      } else {
        if (ev == WM_LBUTTONUP) {
          ToggleTrayPopup();
          return 0;
        }
      }
      // NOTIFYICON_VERSION_4 emits both WM_RBUTTONUP and WM_CONTEXTMENU; open
      // the context menu once on WM_CONTEXTMENU in v4 mode to prevent doubles.
      if (tray_v4_ ? (ev == WM_CONTEXTMENU) : (ev == WM_RBUTTONUP)) {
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
