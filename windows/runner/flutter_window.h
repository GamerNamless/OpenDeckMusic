#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <cstdint>
#include <memory>
#include <string>

#include "win32_window.h"

// Hosts the Flutter view and provides a resilient Windows System Tray icon
// (NIF_GUID + fallback + NOTIFYICON_VERSION_4 + Explorer recovery), custom
// GDI+ OpenDeck Neon floating mini-player popup (Prev, Play/Pause, Next, Mute,
// live source badge & elapsed/total time, Hide/Open, Exit), native right-click
// context menu, and global media hotkeys.
class FlutterWindow : public Win32Window {
 public:
  static constexpr UINT kActivateExistingMsg = WM_APP + 402;
  static constexpr UINT kTrayCallbackMsg = WM_APP + 101;

  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  static constexpr UINT kTrayIconId = 1001;
  static constexpr UINT_PTR kTrayRetryTimerId = 2001;
  static constexpr UINT_PTR kTrayHealthTimerId = 2002;
  static constexpr UINT_PTR kPopupDeactivateTimerId = 2003;
  static constexpr int kMaxTrayRetries = 45;
  static constexpr int kPopupBaseW = 404;
  static constexpr int kPopupBaseH = 168;

  enum HotkeyId : int {
    kHkMediaPlayPause = 3001,
    kHkMediaNext = 3002,
    kHkMediaPrev = 3003,
    kHkMediaStop = 3004,
    kHkCtrlAltSpace = 3005,
    kHkCtrlAltRight = 3006,
    kHkCtrlAltLeft = 3007,
    kHkCtrlAltM = 3008,
  };

  enum MenuCmd : UINT {
    kMenuToggleWindow = 4001,
    kMenuPlayPause = 4002,
    kMenuNext = 4003,
    kMenuPrev = 4004,
    kMenuMute = 4005,
    kMenuQuit = 4006,
  };

  enum class TrayBtn {
    kNone = 0,
    kPrev,
    kPlayPause,
    kNext,
    kMute,
    kToggleWindow,
    kDismiss,
    kExit
  };

  bool IsMainWindowVisible();

  void SetupBackgroundChannel();
  void ApplyWindowIcons();
  void ReloadSmallTrayIcon(UINT dpi);
  bool TryAddTrayIcon(HWND hwnd, bool use_guid);
  bool EnsureTrayIcon();
  void RemoveTrayIcon();
  void ScheduleTrayRetry();
  void HideWindowToTray();
  void RestoreWindowFromTray();
  void UpdateTrayTooltip(const std::string& utf8_text);
  bool IsTrayIconRegisteredInShell() const;
  bool QueryTrayIconRect(RECT* out_rect) const;
  void RegisterGlobalHotkeys();
  void UnregisterGlobalHotkeys();
  void InvokeTrayAction(const char* action);

  // OpenDeck Neon floating mini-player popup anchored above the tray
  void EnsureTrayPopupCreated();
  void ToggleTrayPopup();
  void ShowTrayContextMenu();
  void HideTrayPopup();
  void DestroyTrayPopup();
  void PaintTrayPopup(HWND hwnd);
  TrayBtn HitTestTrayPopup(int x, int y) const;
  void HandleTrayPopupClick(TrayBtn btn);
  static LRESULT CALLBACK TrayPopupWndProc(HWND hwnd, UINT msg, WPARAM wp,
                                           LPARAM lp);

  flutter::DartProject project_;
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      tray_channel_;

  NOTIFYICONDATAW tray_icon_data_{};
  UINT taskbar_created_msg_ = 0;
  bool tray_icon_added_ = false;
  bool tray_uses_guid_ = false;
  bool tray_v4_ = false;
  DWORD tray_last_error_ = 0;
  int tray_retry_count_ = 0;
  bool minimize_to_tray_on_close_ = true;
  bool global_hotkeys_enabled_ = true;
  bool hotkeys_registered_ = false;
  bool registered_hotkey_flags_[8]{};
  bool force_quit_ = false;
  bool tray_tip_shown_once_ = false;
  bool is_muted_ = false;
  ULONGLONG popup_shown_at_tick_ = 0;

  // Tray mini-player state & window
  ULONG_PTR gdiplus_token_ = 0;
  HWND tray_popup_hwnd_ = nullptr;
  HICON app_icon_big_ = nullptr;
  HICON app_icon_small_ = nullptr;
  bool app_icon_small_owned_ = false;
  std::wstring tray_tip_ = L"OpenDeck Music";
  std::wstring track_title_ = L"OpenDeck Music";
  std::wstring track_artist_ =
      L"\u041f\u043b\u0435\u0435\u0440 \u043d\u0435 \u0430\u043a\u0442\u0438\u0432\u0435\u043d";
  std::wstring track_source_ = L"";
  bool is_playing_ = false;
  double progress_ = 0.0;
  int64_t position_ms_ = 0;
  int64_t duration_ms_ = 0;
  TrayBtn hovered_btn_ = TrayBtn::kNone;
  RECT rc_prev_{}, rc_play_{}, rc_next_{}, rc_mute_{}, rc_toggle_{},
      rc_dismiss_{}, rc_exit_{};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
