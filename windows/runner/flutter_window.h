#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <memory>
#include <string>

#include "win32_window.h"

// A window that hosts the Flutter view and provides a native Windows System
// Tray icon with a custom dark GDI+ floating mini-player popup (Previous,
// Play/Pause, Next, Open, Exit, live track title, artist, and progress bar).
class FlutterWindow : public Win32Window {
 public:
  static constexpr UINT kActivateExistingMsg = WM_APP + 402;

  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  static constexpr UINT kTrayCallbackMsg = WM_APP + 101;
  static constexpr UINT kTrayIconId = 1001;

  enum class TrayBtn {
    kNone = 0,
    kPrev,
    kPlayPause,
    kNext,
    kToggleWindow,
    kDismiss,
    kExit
  };

  bool IsMainWindowVisible();

  void SetupBackgroundChannel();
  void ApplyWindowIcons();
  void EnsureTrayIcon();
  void RemoveTrayIcon();
  void HideWindowToTray();
  void RestoreWindowFromTray();
  void UpdateTrayTooltip(const std::string& utf8_text);

  // Dark floating mini-player popup anchored above the taskbar tray
  void EnsureTrayPopupCreated();
  void ToggleTrayPopup();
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
  bool tray_icon_added_ = false;
  bool minimize_to_tray_on_close_ = true;
  bool force_quit_ = false;
  bool tray_tip_shown_once_ = false;

  // Tray mini-player state & window
  ULONG_PTR gdiplus_token_ = 0;
  HWND tray_popup_hwnd_ = nullptr;
  HICON app_icon_big_ = nullptr;
  HICON app_icon_small_ = nullptr;
  std::wstring track_title_ = L"OpenDeck Music";
  std::wstring track_artist_ = L"\u041f\u043b\u0435\u0435\u0440 \u043d\u0435 \u0430\u043a\u0442\u0438\u0432\u0435\u043d";
  bool is_playing_ = false;
  double progress_ = 0.0;
  TrayBtn hovered_btn_ = TrayBtn::kNone;
  RECT rc_prev_{}, rc_play_{}, rc_next_{}, rc_toggle_{}, rc_dismiss_{},
      rc_exit_{};
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
