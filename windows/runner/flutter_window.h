#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>

#include <memory>
#include <string>

#include "drop_target.h"
#include "win32_window.h"

// Hosts the Flutter view and keeps the app reachable from the system tray.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  void HandleCall(const flutter::MethodCall<>& call,
                  std::unique_ptr<flutter::MethodResult<>> result);

  // Shows the window in front of others, also when it was minimized.
  void BringToFront();

  void AddTrayIcon();
  void RemoveTrayIcon();
  void ShowTrayMenu();

  // Asks Dart to finish its work; Dart then calls "destroy".
  void RequestQuit();

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Talks to lib/platform/window.dart.
  std::unique_ptr<flutter::MethodChannel<>> channel_;

  // Registered on the Flutter view; released through COM.
  DropTarget* drop_target_ = nullptr;

  bool keep_in_tray_ = true;
  bool tray_added_ = false;
  std::wstring open_label_ = L"LanDrop";
  std::wstring quit_label_ = L"Quit";

  // Explorer sends this after a restart, when all tray icons are gone.
  UINT taskbar_created_ = 0;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
