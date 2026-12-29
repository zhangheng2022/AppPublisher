#include "flutter_window.h"

#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <windowsx.h>

#include <optional>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {
constexpr UINT kTray = WM_APP + 1;
constexpr UINT kRestore = WM_APP + 2;
}  // namespace

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::RestoreRunning(const wchar_t* executable) {
  HWND window = nullptr;
  while ((window = FindWindowExW(nullptr, window, L"FLUTTER_RUNNER_WIN32_WINDOW",
                                 L"AppPublisher")) != nullptr) {
    DWORD pid = 0;
    GetWindowThreadProcessId(window, &pid);
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) continue;
    wchar_t path[MAX_PATH];
    DWORD size = MAX_PATH;
    const bool matches = QueryFullProcessImageNameW(process, 0, path, &size) &&
                         _wcsicmp(path, executable) == 0;
    CloseHandle(process);
    if (matches) {
      AllowSetForegroundWindow(pid);
      return PostMessageW(window, kRestore, 0, 0) != FALSE;
    }
  }
  return false;
}

void FlutterWindow::EnableTray() {
  taskbar_created_ = RegisterWindowMessageW(L"TaskbarCreated");
  tray_.cbSize = sizeof(tray_);
  tray_.hWnd = GetHandle();
  tray_.uID = 1;
  tray_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
  tray_.uCallbackMessage = kTray;
  tray_.hIcon = LoadIcon(GetModuleHandle(nullptr), MAKEINTRESOURCE(IDI_APP_ICON));
  wcscpy_s(tray_.szTip, L"AppPublisher");
  EnsureTrayIcon();
}

bool FlutterWindow::EnsureTrayIcon() {
  if (!tray_.hIcon || !taskbar_created_) return false;
  if (Shell_NotifyIconW(NIM_MODIFY, &tray_)) return true;
  if (!Shell_NotifyIconW(NIM_ADD, &tray_)) return false;
  tray_.uVersion = NOTIFYICON_VERSION_4;
  if (Shell_NotifyIconW(NIM_SETVERSION, &tray_)) return true;
  Shell_NotifyIconW(NIM_DELETE, &tray_);
  return false;
}

void FlutterWindow::Restore() {
  HWND window = GetHandle();
  ShowWindow(window, IsIconic(window) ? SW_RESTORE : SW_SHOW);
  SetForegroundWindow(window);
}

void FlutterWindow::ShowTrayMenu(POINT position) {
  HMENU menu = CreatePopupMenu();
  if (!menu) {
    Restore();
    return;
  }
  AppendMenuW(menu, MF_STRING, 1, L"显示主窗口(&S)");
  AppendMenuW(menu, MF_STRING, 2, L"退出(&X)");
  SetForegroundWindow(GetHandle());
  const int choice =
      TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, position.x,
                     position.y, 0, GetHandle(), nullptr);
  DestroyMenu(menu);
  PostMessage(GetHandle(), WM_NULL, 0, 0);
  if (choice == 1) Restore();
  if (choice == 2) PostMessage(GetHandle(), WM_CLOSE, 0, 0);
}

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
  flutter::MethodChannel<> channel(flutter_controller_->engine()->messenger(),
                                   "app_publisher/window",
                                   &flutter::StandardMethodCodec::GetInstance());
  channel.SetMethodCallHandler([this](const auto& call, auto result) {
    if (call.method_name() != "restore") {
      result->NotImplemented();
      return;
    }
    Restore();
    result->Success();
  });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  if (tray_.hWnd) {
    Shell_NotifyIconW(NIM_DELETE, &tray_);
    tray_ = {};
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
  // Leave WM_CLOSE to Flutter so explicit exit still checks open drafts.
  if (message == WM_SYSCOMMAND && (wparam & 0xfff0) == SC_CLOSE && tray_.hWnd) {
    if (EnsureTrayIcon()) {
      ShowWindow(hwnd, SW_HIDE);
    } else if (MessageBoxW(hwnd, L"无法显示托盘图标。要退出应用吗？",
                           L"AppPublisher",
                           MB_YESNO | MB_DEFBUTTON2 | MB_ICONWARNING) == IDYES) {
      PostMessage(hwnd, WM_CLOSE, 0, 0);
    }
    return 0;
  }
  if (message == kRestore) {
    Restore();
    return 0;
  }
  if (message == kTray && tray_.hWnd) {
    switch (LOWORD(lparam)) {
      case WM_LBUTTONUP:
      case NIN_SELECT:
      case NIN_KEYSELECT:
        Restore();
        break;
      case WM_CONTEXTMENU:
        ShowTrayMenu({GET_X_LPARAM(wparam), GET_Y_LPARAM(wparam)});
        break;
    }
    return 0;
  }
  if (taskbar_created_ && message == taskbar_created_) {
    if (!EnsureTrayIcon() && !IsWindowVisible(hwnd)) Restore();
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

  switch (message) {
    case WM_FONTCHANGE:
      flutter_controller_->engine()->ReloadSystemFonts();
      break;
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
