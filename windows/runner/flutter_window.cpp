#include "flutter_window.h"

#include <windows.h>

#include <algorithm>
#include <cmath>
#include <cstddef>
#include <cstdint>
#include <optional>
#include <set>
#include <string>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "crash_handler.h"
#include "utils.h"

namespace {

// 启动白屏自愈的重合成节奏（毫秒）。
// 第一次 300ms 覆盖「窗口刚 Show、合成器还没把首帧贴上去」的常见竞态；
// 第二次 800ms 兜底慢的 GPU 驱动 / DWM 路径。跑完即撤定时器，不常驻。
constexpr UINT_PTR kStartupRecomposeTimerId = 0x5245;
constexpr UINT kStartupRecomposeDelaysMs[] = {300, 800};
constexpr std::size_t kStartupRecomposeDelayCount =
    sizeof(kStartupRecomposeDelaysMs) / sizeof(kStartupRecomposeDelaysMs[0]);

int CALLBACK CollectFontFamily(
    const LOGFONTW* log_font,
    const TEXTMETRICW* text_metric,
    DWORD font_type,
    LPARAM lparam) {
  auto* fonts = reinterpret_cast<std::set<std::wstring>*>(lparam);
  const std::wstring family(log_font->lfFaceName);
  if (!family.empty() && family[0] != L'@') {
    fonts->insert(family);
  }
  return 1;
}

std::string WideStringToUtf8(const std::wstring& value) {
  if (value.empty()) {
    return {};
  }

  int size = WideCharToMultiByte(CP_UTF8, 0, value.c_str(), -1, nullptr, 0,
                                nullptr, nullptr);
  if (size <= 0) {
    return {};
  }

  std::string result(size - 1, '\0');
  WideCharToMultiByte(CP_UTF8, 0, value.c_str(), -1, result.data(), size,
                      nullptr, nullptr);
  return result;
}

std::vector<flutter::EncodableValue> ListSystemFontFamilies() {
  std::set<std::wstring> font_names;
  HDC hdc = GetDC(nullptr);
  if (!hdc) {
    return {};
  }

  LOGFONTW log_font = {};
  log_font.lfCharSet = DEFAULT_CHARSET;
  EnumFontFamiliesExW(
      hdc, &log_font, CollectFontFamily,
      reinterpret_cast<LPARAM>(&font_names), 0);
  ReleaseDC(nullptr, hdc);

  std::vector<flutter::EncodableValue> fonts;
  fonts.reserve(font_names.size());
  for (const auto& font_name : font_names) {
    const std::string utf8_font_name = WideStringToUtf8(font_name);
    if (!utf8_font_name.empty()) {
      fonts.emplace_back(utf8_font_name);
    }
  }
  return fonts;
}

const flutter::EncodableValue* FindArgument(
    const flutter::EncodableMap& arguments,
    const std::string& name) {
  const auto iterator = arguments.find(flutter::EncodableValue(name));
  return iterator == arguments.end() ? nullptr : &iterator->second;
}

std::optional<int64_t> GetInt64Argument(
    const flutter::EncodableMap& arguments,
    const std::string& name) {
  const auto* value = FindArgument(arguments, name);
  if (!value) {
    return std::nullopt;
  }
  if (const auto* int64_value = std::get_if<int64_t>(value)) {
    return *int64_value;
  }
  if (const auto* int32_value = std::get_if<int32_t>(value)) {
    return static_cast<int64_t>(*int32_value);
  }
  return std::nullopt;
}

std::optional<double> GetDoubleArgument(
    const flutter::EncodableMap& arguments,
    const std::string& name) {
  const auto* value = FindArgument(arguments, name);
  if (!value) {
    return std::nullopt;
  }
  if (const auto* double_value = std::get_if<double>(value)) {
    return *double_value;
  }
  if (const auto* int64_value = std::get_if<int64_t>(value)) {
    return static_cast<double>(*int64_value);
  }
  if (const auto* int32_value = std::get_if<int32_t>(value)) {
    return static_cast<double>(*int32_value);
  }
  return std::nullopt;
}

std::optional<POINT> ClampWindowPositionToVisibleWorkArea(
    HWND window,
    double requested_x,
    double requested_y) {
  RECT window_rect;
  if (!GetWindowRect(window, &window_rect)) {
    return std::nullopt;
  }

  const LONG width = window_rect.right - window_rect.left;
  const LONG height = window_rect.bottom - window_rect.top;
  const LONG requested_left = static_cast<LONG>(std::lround(requested_x));
  const LONG requested_top = static_cast<LONG>(std::lround(requested_y));
  RECT requested_rect = {
      requested_left,
      requested_top,
      requested_left + width,
      requested_top + height,
  };
  const HMONITOR monitor =
      MonitorFromRect(&requested_rect, MONITOR_DEFAULTTONEAREST);
  MONITORINFO monitor_info = {};
  monitor_info.cbSize = sizeof(monitor_info);
  if (!monitor || !GetMonitorInfo(monitor, &monitor_info)) {
    return std::nullopt;
  }

  const RECT& work_area = monitor_info.rcWork;
  const LONG maximum_left =
      std::max(work_area.left, work_area.right - width);
  const LONG maximum_top =
      std::max(work_area.top, work_area.bottom - height);
  return POINT{
      std::clamp(requested_left, work_area.left, maximum_left),
      std::clamp(requested_top, work_area.top, maximum_top),
  };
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
  director_storage_channel_ = std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(flutter_controller_->engine()->messenger(), "ai.reveric.director/storage", &flutter::StandardMethodCodec::GetInstance());
  director_storage_channel_->SetMethodCallHandler([](const flutter::MethodCall<flutter::EncodableValue>& call, std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
    if (call.method_name() != "availableBytes") { result->NotImplemented(); return; }
    const auto* args = std::get_if<flutter::EncodableMap>(call.arguments());
    if (!args) { result->Error("storage_probe_failed"); return; }
    const auto* value = FindArgument(*args, "path");
    if (!value || !std::holds_alternative<std::string>(*value)) { result->Error("storage_probe_failed"); return; }
    const auto wide = Utf16FromUtf8(std::get<std::string>(*value));
    ULARGE_INTEGER bytes;
    if (!GetDiskFreeSpaceExW(wide.c_str(), &bytes, nullptr, nullptr)) { result->Error("storage_probe_failed"); return; }
    result->Success(flutter::EncodableValue(static_cast<int64_t>(bytes.QuadPart)));
  });
  system_fonts_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(), "reveric/system_fonts",
          &flutter::StandardMethodCodec::GetInstance());
  system_fonts_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() != "listFontFamilies") {
          result->NotImplemented();
          return;
        }
        result->Success(flutter::EncodableValue(ListSystemFontFamilies()));
      });
  window_position_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "reveric/window_position",
          &flutter::StandardMethodCodec::GetInstance());
  window_position_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        const auto* arguments =
            std::get_if<flutter::EncodableMap>(call.arguments());
        if (!arguments) {
          result->Error("bad_args", "Missing native window arguments.");
          return;
        }
        const auto handle = GetInt64Argument(*arguments, "windowHandle");
        if (!handle) {
          result->Error("bad_args", "Missing native window handle.");
          return;
        }
        const HWND window =
            reinterpret_cast<HWND>(static_cast<intptr_t>(*handle));
        if (!IsWindow(window)) {
          result->Error("invalid_window", "Native window handle is invalid.");
          return;
        }

        if (call.method_name() == "getPosition") {
          RECT window_rect;
          if (!GetWindowRect(window, &window_rect)) {
            result->Error("get_position_failed",
                          "Failed to read native window position.");
            return;
          }
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("x"),
               flutter::EncodableValue(static_cast<double>(window_rect.left))},
              {flutter::EncodableValue("y"),
               flutter::EncodableValue(static_cast<double>(window_rect.top))},
          }));
          return;
        }

        if (call.method_name() == "setPosition") {
          const auto x = GetDoubleArgument(*arguments, "x");
          const auto y = GetDoubleArgument(*arguments, "y");
          if (!x || !y) {
            result->Error("bad_args", "Missing native window position.");
            return;
          }
          const auto position =
              ClampWindowPositionToVisibleWorkArea(window, *x, *y);
          if (!position ||
              !SetWindowPos(window, nullptr, position->x, position->y, 0, 0,
                            SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE)) {
            result->Error("set_position_failed",
                          "Failed to restore native window position.");
            return;
          }
          result->Success();
          return;
        }

        if (call.method_name() == "setAlwaysOnTop") {
          const auto* raw_value = FindArgument(*arguments, "value");
          const bool* value =
              raw_value ? std::get_if<bool>(raw_value) : nullptr;
          if (!value) {
            result->Error("bad_args", "Missing always-on-top value.");
            return;
          }
          if (!SetWindowPos(window, *value ? HWND_TOPMOST : HWND_NOTOPMOST, 0,
                            0, 0, 0,
                            SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE)) {
            result->Error("set_always_on_top_failed",
                          "Failed to change native window z-order.");
            return;
          }
          result->Success();
          return;
        }

        result->NotImplemented();
      });
  crash_reporting_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          flutter_controller_->engine()->messenger(),
          "reveric/crash_reporting",
          &flutter::StandardMethodCodec::GetInstance());
  crash_reporting_channel_->SetMethodCallHandler(
      [](const flutter::MethodCall<flutter::EncodableValue>& call,
         std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
             result) {
        if (call.method_name() == "configure") {
          // Dart 侧传入会话哨兵文件路径；正常退出（消息循环结束）时原生侧删除它，
          // 残留即表示上次会话异常终止。
          const auto* arguments =
              std::get_if<flutter::EncodableMap>(call.arguments());
          if (arguments) {
            const auto* value = FindArgument(*arguments, "sessionMarkerPath");
            if (value) {
              if (const auto* path = std::get_if<std::string>(value)) {
                const auto* token_value = FindArgument(*arguments, "sessionToken");
                if (token_value) {
                  if (const auto* token = std::get_if<std::string>(token_value)) {
                    crash_handler::SetSessionMarkerPath(Utf16FromUtf8(*path), *token);
                  }
                }
              }
            }
          }
          result->Success(flutter::EncodableValue(flutter::EncodableMap{
              {flutter::EncodableValue("crashDumpDir"),
               flutter::EncodableValue(
                   Utf8FromUtf16(crash_handler::GetCrashDumpDirectory()
                                     .c_str()))},
          }));
          return;
        }
        if (call.method_name() == "getCrashDumpDir") {
          result->Success(flutter::EncodableValue(
              Utf8FromUtf16(crash_handler::GetCrashDumpDirectory().c_str())));
          return;
        }
        result->NotImplemented();
      });
  SetChildContent(flutter_controller_->view()->GetNativeWindow());

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
    // 首帧已经光栅化，但 Windows 上偶发「窗口确实显示了、这一帧却没被合成上屏」，
    // 表现为整屏白色不渲染，最小化再恢复即恢复正常（那对操作会强制重算窗口框架
    // 并重绘）。这里在 Show 之后补两次同样的重合成，把这个时序竞态自愈掉。
    this->ArmStartupRecompose();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  // 窗口销毁前撤销自愈定时器，避免句柄失效后还有 WM_TIMER 投递进来。
  const HWND window = GetHandle();
  if (window) {
    ::KillTimer(window, kStartupRecomposeTimerId);
  }
  startup_recompose_armed_ = false;
  startup_recompose_step_ = 0;

  director_storage_channel_.reset();
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

// 启动白屏自愈：只在整个进程启动时挂一次，两次补完就撤表。
void FlutterWindow::ArmStartupRecompose() {
  if (startup_recompose_armed_) {
    return;
  }
  const HWND window = GetHandle();
  if (!window) {
    return;
  }
  startup_recompose_armed_ = true;
  startup_recompose_step_ = 0;
  // 用 SetTimer + WM_TIMER 而不是新线程：窗口框架重算和重绘必须落在窗口所属的
  // UI 线程消息循环里，而主消息循环（main.cpp）此时已经在跑。
  ::SetTimer(window, kStartupRecomposeTimerId, kStartupRecomposeDelaysMs[0],
             nullptr);
}

void FlutterWindow::HandleStartupRecomposeTimer(HWND window) {
  const std::size_t step = static_cast<std::size_t>(
      startup_recompose_step_ < 0 ? 0 : startup_recompose_step_);
  startup_recompose_step_ = static_cast<int>(step + 1);

  if (window && ::IsWindow(window)) {
    ForceRecompose(window);
  }

  if (step + 1 < kStartupRecomposeDelayCount && window &&
      ::IsWindow(window)) {
    // 剩余延时从「上一次触发」起算，不是从 Show 起算，第二次实际更靠后。
    ::SetTimer(window, kStartupRecomposeTimerId,
               kStartupRecomposeDelaysMs[step + 1], nullptr);
    return;
  }
  if (window) {
    ::KillTimer(window, kStartupRecomposeTimerId);
  }
  startup_recompose_armed_ = false;
}

// 等价于「最小化再恢复」里真正起作用的那部分，但不改变窗口的位置、尺寸和层级。
void FlutterWindow::ForceRecompose(HWND window) {
  // SWP_FRAMECHANGED 让系统重发 WM_NCCALCSIZE 重算窗口框架；位置/尺寸/Z 序都带
  // NO* 标志，因此客户区尺寸不变（window_manager 的隐藏标题栏分支也是幂等的）。
  // SWP_NOACTIVATE 避免用户在启动这几秒切走后又被抢回焦点。
  ::SetWindowPos(window, nullptr, 0, 0, 0, 0,
                 SWP_NOMOVE | SWP_NOSIZE | SWP_NOZORDER | SWP_FRAMECHANGED |
                     SWP_NOACTIVATE);
  // 窗口类的 hbrBackground 为 NULL，擦除不会画出白底，只是把区域标记为无效。
  ::InvalidateRect(window, nullptr, TRUE);

  // Flutter 内容在引擎创建的子窗口里，父窗口失效不会连带它重绘，必须单独弄脏；
  // 再让引擎补一帧，确保无效区域被真正重新提交而不是只擦成空背景。
  if (flutter_controller_ && flutter_controller_->view()) {
    const HWND content = flutter_controller_->view()->GetNativeWindow();
    if (content && ::IsWindow(content)) {
      ::InvalidateRect(content, nullptr, TRUE);
    }
  }
  if (flutter_controller_) {
    flutter_controller_->ForceRedraw();
  }
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // 查询关机不等于退出已发生；系统取消时撤销诊断状态。
  if (message == WM_QUERYENDSESSION) {
    crash_handler::RecordExitRequested("system");
  } else if (message == WM_ENDSESSION) {
    if (wparam) {
      crash_handler::RecordExitRequested("system");
      crash_handler::DeleteSessionMarker();
    } else {
      crash_handler::CancelSystemExit();
    }
  } else if (message == WM_DESTROY) {
    crash_handler::RecordExitRequested("window");
  }
  // 启动白屏自愈定时器：自有定时器，先于引擎和插件处理，避免被顶层窗口过程
  // 代理提前吞掉导致补帧不执行。
  if (message == WM_TIMER && wparam == kStartupRecomposeTimerId) {
    HandleStartupRecomposeTimer(hwnd);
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
