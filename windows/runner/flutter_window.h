#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>

#include <memory>

#include "win32_window.h"

// A window that does nothing but host a Flutter view.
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
  // 启动白屏自愈：首帧 Show() 之后按固定节奏强制窗口重新合成。
  // 见 flutter_window.cpp 中 ArmStartupRecompose 的说明。
  void ArmStartupRecompose();
  void HandleStartupRecomposeTimer(HWND window);
  void ForceRecompose(HWND window);

  bool startup_recompose_armed_ = false;
  int startup_recompose_step_ = 0;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      system_fonts_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      window_position_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      crash_reporting_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>> director_storage_channel_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
