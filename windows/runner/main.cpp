#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <windows.h>
#include <algorithm>
#include <filesystem>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  auto arguments = GetCommandLineArguments();
  const bool probe = std::find(arguments.begin(), arguments.end(),
                               "--verify-update") != arguments.end();

  // Only installed copies participate in Setup's current-session interlock.
  wchar_t path[MAX_PATH];
  auto length = GetModuleFileNameW(nullptr, path, MAX_PATH);
  if (length && length < MAX_PATH &&
      GetFileAttributesW((std::filesystem::path(path).parent_path() /
                          L"version.txt").c_str()) != INVALID_FILE_ATTRIBUTES) {
    // Keep this handle until process exit, including during Flutter teardown.
    // Keep debug acceptance bundles separate from a running installation.
#ifdef _DEBUG
    constexpr auto mutexName = L"Local\\AppPublisher.Debug.Installed";
#else
    constexpr auto mutexName = L"Local\\AppPublisher.Installed";
#endif
    HANDLE running = CreateMutexW(nullptr, FALSE, mutexName);
    if (!running) return EXIT_FAILURE;
    if (GetLastError() == ERROR_ALREADY_EXISTS) {
      return !probe && FlutterWindow::RestoreRunning(path) ? EXIT_SUCCESS
                                                           : EXIT_FAILURE;
    }
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  project.set_dart_entrypoint_arguments(std::move(arguments));

  FlutterWindow window(project);
  Win32Window::Point origin(10, 10);
  Win32Window::Size size(1280, 720);
  if (!window.Create(kWindowTitle, origin, size)) {
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);
  if (!probe) window.EnableTray();

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
