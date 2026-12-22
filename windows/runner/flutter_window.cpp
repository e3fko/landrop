#include "flutter_window.h"

#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr UINT kTrayMessage = WM_APP + 1;
constexpr UINT kDestroyMessage = WM_APP + 2;
constexpr UINT kTrayIconId = 1;
constexpr UINT kMenuOpen = 1;
constexpr UINT kMenuQuit = 2;

std::wstring ToWide(const std::string& text) {
  if (text.empty()) {
    return std::wstring();
  }
  const int length = static_cast<int>(text.size());
  const int size =
      ::MultiByteToWideChar(CP_UTF8, 0, text.data(), length, nullptr, 0);
  std::wstring wide(size, L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, text.data(), length, wide.data(), size);
  return wide;
}

std::string ToUtf8(const std::wstring& text) {
  if (text.empty()) {
    return std::string();
  }
  const int length = static_cast<int>(text.size());
  const int size = ::WideCharToMultiByte(CP_UTF8, 0, text.data(), length,
                                         nullptr, 0, nullptr, nullptr);
  std::string utf8(size, '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, text.data(), length, utf8.data(), size,
                        nullptr, nullptr);
  return utf8;
}

NOTIFYICONDATAW TrayIconData(HWND window) {
  NOTIFYICONDATAW data = {};
  data.cbSize = sizeof(data);
  data.hWnd = window;
  data.uID = kTrayIconId;
  return data;
}

}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  channel_ = std::make_unique<flutter::MethodChannel<>>(
      flutter_controller_->engine()->messenger(), "landrop/window",
      &flutter::StandardMethodCodec::GetInstance());
  channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<>& call,
             std::unique_ptr<flutter::MethodResult<>> result) {
        HandleCall(call, std::move(result));
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  drop_target_ = new DropTarget(
      [this](bool hovering) {
        channel_->InvokeMethod(
            "hover", std::make_unique<flutter::EncodableValue>(hovering));
      },
      [this](std::vector<std::wstring> paths) {
        flutter::EncodableList list;
        for (const auto& path : paths) {
          list.push_back(flutter::EncodableValue(ToUtf8(path)));
        }
        channel_->InvokeMethod(
            "drop", std::make_unique<flutter::EncodableValue>(list));
      });
  ::RegisterDragDrop(flutter_controller_->view()->GetNativeWindow(),
                     drop_target_);
  taskbar_created_ = ::RegisterWindowMessageW(L"TaskbarCreated");

  // The window stays hidden until Dart asks for it, so that a start with
  // Windows and a second instance show nothing.
  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveTrayIcon();
  if (drop_target_) {
    ::RevokeDragDrop(flutter_controller_->view()->GetNativeWindow());
    drop_target_->Release();
    drop_target_ = nullptr;
  }
  channel_ = nullptr;
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::HandleCall(
    const flutter::MethodCall<>& call,
    std::unique_ptr<flutter::MethodResult<>> result) {
  if (call.method_name() == "show") {
    BringToFront();
    result->Success();
  } else if (call.method_name() == "configure") {
    const auto* arguments =
        std::get_if<flutter::EncodableMap>(call.arguments());
    if (!arguments) {
      result->Error("arguments", "expected a map");
      return;
    }
    keep_in_tray_ = std::get<bool>(
        arguments->at(flutter::EncodableValue("keepInTray")));
    open_label_ = ToWide(std::get<std::string>(
        arguments->at(flutter::EncodableValue("open"))));
    quit_label_ = ToWide(std::get<std::string>(
        arguments->at(flutter::EncodableValue("quit"))));
    AddTrayIcon();
    result->Success();
  } else if (call.method_name() == "destroy") {
    result->Success();
    // The engine must not be destroyed inside one of its own callbacks.
    ::PostMessage(GetHandle(), kDestroyMessage, 0, 0);
  } else {
    result->NotImplemented();
  }
}

void FlutterWindow::BringToFront() {
  HWND window = GetHandle();
  ::ShowWindow(window, ::IsIconic(window) ? SW_RESTORE : SW_SHOW);
  ::SetForegroundWindow(window);
  // Flutter renders nothing while the window is hidden.
  flutter_controller_->ForceRedraw();
}

void FlutterWindow::AddTrayIcon() {
  if (tray_added_) {
    return;
  }
  NOTIFYICONDATAW data = TrayIconData(GetHandle());
  data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
  data.uCallbackMessage = kTrayMessage;
  data.hIcon = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandle(nullptr), MAKEINTRESOURCEW(IDI_APP_ICON), IMAGE_ICON,
      ::GetSystemMetrics(SM_CXSMICON), ::GetSystemMetrics(SM_CYSMICON),
      LR_SHARED));
  ::wcscpy_s(data.szTip, L"LanDrop");
  tray_added_ = ::Shell_NotifyIconW(NIM_ADD, &data) == TRUE;
}

void FlutterWindow::RemoveTrayIcon() {
  if (!tray_added_) {
    return;
  }
  NOTIFYICONDATAW data = TrayIconData(GetHandle());
  ::Shell_NotifyIconW(NIM_DELETE, &data);
  tray_added_ = false;
}

void FlutterWindow::ShowTrayMenu() {
  HMENU menu = ::CreatePopupMenu();
  ::AppendMenuW(menu, MF_STRING, kMenuOpen, open_label_.c_str());
  ::AppendMenuW(menu, MF_STRING, kMenuQuit, quit_label_.c_str());
  ::SetMenuDefaultItem(menu, kMenuOpen, FALSE);
  POINT cursor;
  ::GetCursorPos(&cursor);
  // Without this the menu would not close after a click elsewhere.
  ::SetForegroundWindow(GetHandle());
  const UINT choice = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN, cursor.x,
      cursor.y, 0, GetHandle(), nullptr);
  ::DestroyMenu(menu);
  if (choice == kMenuOpen) {
    BringToFront();
  } else if (choice == kMenuQuit) {
    RequestQuit();
  }
}

void FlutterWindow::RequestQuit() {
  channel_->InvokeMethod("quit", nullptr);
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Closing is decided here, before Flutter sees the message.
  if (message == WM_CLOSE && channel_) {
    // Without a tray icon a hidden window could not be opened again.
    if (keep_in_tray_ && tray_added_) {
      ::ShowWindow(hwnd, SW_HIDE);
    } else {
      RequestQuit();
    }
    return 0;
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  if (message == taskbar_created_ && taskbar_created_ != 0 && tray_added_) {
    tray_added_ = false;
    AddTrayIcon();
    return 0;
  }

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
    case kTrayMessage:
      if (lparam == WM_LBUTTONUP) {
        BringToFront();
      } else if (lparam == WM_RBUTTONUP) {
        ShowTrayMenu();
      }
      return 0;
    case kDestroyMessage:
      // The icon is tied to the window handle, so it has to go first.
      RemoveTrayIcon();
      ::DestroyWindow(hwnd);
      return 0;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
