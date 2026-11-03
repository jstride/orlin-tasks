#include "flutter_window.h"

#include <optional>

#include "flutter/generated_plugin_registrant.h"

namespace {

constexpr COLORREF kStartupCoverColor = RGB(15, 21, 18);
constexpr UINT_PTR kRemoveStartupCoverTimer = 2;
constexpr UINT_PTR kStartupCoverFallbackTimer = 3;
constexpr UINT_PTR kStartupRedrawBurstTimer = 4;
constexpr UINT kRemoveCoverAfterFirstFrameMs = 1250;
constexpr UINT kStartupCoverFallbackMs = 6000;
constexpr UINT kStartupRedrawBurstIntervalMs = 100;
constexpr int kStartupRedrawBurstTicks = 12;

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
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  startup_cover_brush_ = CreateSolidBrush(kStartupCoverColor);
  RECT cover_frame = GetClientArea();
  startup_cover_ = CreateWindowEx(0, L"STATIC", L"", WS_CHILD | WS_VISIBLE,
                                  cover_frame.left, cover_frame.top,
                                  cover_frame.right - cover_frame.left,
                                  cover_frame.bottom - cover_frame.top,
                                  GetHandle(), nullptr, GetModuleHandle(nullptr),
                                  nullptr);
  SetWindowPos(startup_cover_, HWND_TOP, cover_frame.left, cover_frame.top,
               cover_frame.right - cover_frame.left,
               cover_frame.bottom - cover_frame.top, SWP_SHOWWINDOW);
  this->Show();

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    flutter_controller_->ForceRedraw();
    SetTimer(GetHandle(), kRemoveStartupCoverTimer,
             kRemoveCoverAfterFirstFrameMs, nullptr);
    this->Show();
  });
  SetTimer(GetHandle(), kStartupCoverFallbackTimer, kStartupCoverFallbackMs,
           nullptr);

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  RemoveStartupCover(false);

  if (startup_cover_brush_) {
    DeleteObject(startup_cover_brush_);
    startup_cover_brush_ = nullptr;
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
  if (message == WM_TIMER && wparam == kRemoveStartupCoverTimer) {
    RemoveStartupCover();
    return 0;
  }

  if (message == WM_TIMER && wparam == kStartupCoverFallbackTimer) {
    RemoveStartupCover();
    return 0;
  }

  if (message == WM_TIMER && wparam == kStartupRedrawBurstTimer) {
    RedrawFlutterContent();
    return 0;
  }

  if (message == WM_CTLCOLORSTATIC &&
      reinterpret_cast<HWND>(lparam) == startup_cover_) {
    SetBkColor(reinterpret_cast<HDC>(wparam), kStartupCoverColor);
    return reinterpret_cast<LRESULT>(startup_cover_brush_);
  }

  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      if (message == WM_SIZE) {
        Win32Window::MessageHandler(hwnd, message, wparam, lparam);
        ResizeStartupCover();
      }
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

void FlutterWindow::ResizeStartupCover() {
  if (!startup_cover_) {
    return;
  }

  RECT frame = GetClientArea();
  SetWindowPos(startup_cover_, HWND_TOP, frame.left, frame.top,
               frame.right - frame.left, frame.bottom - frame.top,
               SWP_SHOWWINDOW);
}

void FlutterWindow::RemoveStartupCover(bool start_redraw_burst) {
  KillTimer(GetHandle(), kRemoveStartupCoverTimer);
  KillTimer(GetHandle(), kStartupCoverFallbackTimer);

  if (startup_cover_) {
    DestroyWindow(startup_cover_);
    startup_cover_ = nullptr;
  }

  RedrawFlutterContent();
  if (start_redraw_burst) {
    StartFlutterRedrawBurst();
  }
}

void FlutterWindow::RedrawFlutterContent() {
  if (flutter_controller_ && flutter_controller_->view()) {
    RECT frame = GetClientArea();
    HWND flutter_window = flutter_controller_->view()->GetNativeWindow();
    SetWindowPos(flutter_window, HWND_TOP, frame.left, frame.top,
                 frame.right - frame.left, frame.bottom - frame.top,
                 SWP_SHOWWINDOW);
    InvalidateRect(flutter_window, nullptr, TRUE);
    UpdateWindow(flutter_window);
    flutter_controller_->ForceRedraw();
  }

  if (startup_redraw_ticks_remaining_ > 0) {
    startup_redraw_ticks_remaining_--;
    return;
  }

  KillTimer(GetHandle(), kStartupRedrawBurstTimer);
}

void FlutterWindow::StartFlutterRedrawBurst() {
  startup_redraw_ticks_remaining_ = kStartupRedrawBurstTicks;
  SetTimer(GetHandle(), kStartupRedrawBurstTimer, kStartupRedrawBurstIntervalMs,
           nullptr);
}
