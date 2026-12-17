#include "clip_platform_plugin.h"

#include <flutter/event_stream_handler_functions.h>
#include <flutter/standard_method_codec.h>

#include <cstring>
#include <memory>
#include <optional>
#include <string>
#include <variant>

namespace clip_platform {

namespace {

constexpr wchar_t kWindowClassName[] = L"CrossPlatformClipBoardListener";

using Map = flutter::EncodableMap;
using Value = flutter::EncodableValue;

std::wstring Utf8ToWide(const std::string& utf8) {
  if (utf8.empty()) return std::wstring();
  const int length = ::MultiByteToWideChar(
      CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()), nullptr, 0);
  std::wstring wide(static_cast<size_t>(length), L'\0');
  ::MultiByteToWideChar(CP_UTF8, 0, utf8.data(), static_cast<int>(utf8.size()),
                        wide.data(), length);
  return wide;
}

std::string WideToUtf8(const std::wstring& wide) {
  if (wide.empty()) return std::string();
  const int length =
      ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                            nullptr, 0, nullptr, nullptr);
  std::string utf8(static_cast<size_t>(length), '\0');
  ::WideCharToMultiByte(CP_UTF8, 0, wide.data(), static_cast<int>(wide.size()),
                        utf8.data(), length, nullptr, nullptr);
  return utf8;
}

std::optional<std::string> GetString(const Value* arguments, const char* key) {
  if (arguments == nullptr) return std::nullopt;
  const auto* map = std::get_if<Map>(arguments);
  if (map == nullptr) return std::nullopt;
  const auto it = map->find(Value(key));
  if (it == map->end()) return std::nullopt;
  if (const auto* value = std::get_if<std::string>(&it->second)) return *value;
  return std::nullopt;
}

UINT RegisterFormat(const std::string& name) {
  return ::RegisterClipboardFormatW(Utf8ToWide(name).c_str());
}

// OpenClipboard fails while another app has the clipboard open, so retry
// briefly. Closes the clipboard when it goes out of scope.
class ClipboardSession {
 public:
  explicit ClipboardSession(HWND owner) {
    for (int attempt = 0; attempt < 10 && !open_; ++attempt) {
      open_ = ::OpenClipboard(owner) != 0;
      if (!open_) ::Sleep(10);
    }
  }
  ~ClipboardSession() {
    if (open_) ::CloseClipboard();
  }
  ClipboardSession(const ClipboardSession&) = delete;
  ClipboardSession& operator=(const ClipboardSession&) = delete;

  bool is_open() const { return open_; }

 private:
  bool open_ = false;
};

// Raw bytes of a clipboard format. The clipboard must be open.
std::optional<std::string> ReadBytes(UINT format) {
  HANDLE handle = ::GetClipboardData(format);
  if (handle == nullptr) return std::nullopt;
  const void* data = ::GlobalLock(handle);
  if (data == nullptr) return std::nullopt;
  std::string bytes(static_cast<const char*>(data), ::GlobalSize(handle));
  ::GlobalUnlock(handle);
  return bytes;
}

// A NUL-terminated UTF-8 string stored in a custom format.
std::optional<std::string> ReadUtf8String(UINT format) {
  auto bytes = ReadBytes(format);
  if (!bytes) return std::nullopt;
  // GlobalSize can be larger than what was stored: cut at the first NUL.
  const size_t end = bytes->find('\0');
  if (end != std::string::npos) bytes->resize(end);
  return bytes;
}

std::optional<std::string> ReadUnicodeText() {
  HANDLE handle = ::GetClipboardData(CF_UNICODETEXT);
  if (handle == nullptr) return std::nullopt;
  const auto* text = static_cast<const wchar_t*>(::GlobalLock(handle));
  if (text == nullptr) return std::nullopt;
  const size_t max_chars = ::GlobalSize(handle) / sizeof(wchar_t);
  size_t length = 0;
  while (length < max_chars && text[length] != L'\0') ++length;
  std::wstring wide(text, length);
  ::GlobalUnlock(handle);
  return WideToUtf8(wide);
}

bool SetBytes(UINT format, const void* data, size_t size) {
  HGLOBAL handle = ::GlobalAlloc(GMEM_MOVEABLE, size);
  if (handle == nullptr) return false;
  void* target = ::GlobalLock(handle);
  if (target == nullptr) {
    ::GlobalFree(handle);
    return false;
  }
  std::memcpy(target, data, size);
  ::GlobalUnlock(handle);
  if (::SetClipboardData(format, handle) == nullptr) {
    ::GlobalFree(handle);
    return false;
  }
  return true;  // The clipboard owns the memory now.
}

bool SetUnicodeText(const std::string& utf8) {
  const std::wstring wide = Utf8ToWide(utf8);
  return SetBytes(CF_UNICODETEXT, wide.c_str(),
                  (wide.size() + 1) * sizeof(wchar_t));
}

std::string FormatName(UINT format) {
  switch (format) {
    case CF_TEXT: return "CF_TEXT";
    case CF_BITMAP: return "CF_BITMAP";
    case CF_METAFILEPICT: return "CF_METAFILEPICT";
    case CF_TIFF: return "CF_TIFF";
    case CF_OEMTEXT: return "CF_OEMTEXT";
    case CF_DIB: return "CF_DIB";
    case CF_PALETTE: return "CF_PALETTE";
    case CF_UNICODETEXT: return "CF_UNICODETEXT";
    case CF_ENHMETAFILE: return "CF_ENHMETAFILE";
    case CF_HDROP: return "CF_HDROP";
    case CF_LOCALE: return "CF_LOCALE";
    case CF_DIBV5: return "CF_DIBV5";
    default: break;
  }
  wchar_t name[256];
  const int length = ::GetClipboardFormatNameW(format, name, 256);
  if (length > 0) return WideToUtf8(std::wstring(name, static_cast<size_t>(length)));
  return "#" + std::to_string(format);
}

// True if the copying app asked clipboard tools not to record the content
// (password managers do this). The clipboard must be open.
bool IsSensitive() {
  static const UINT exclude =
      ::RegisterClipboardFormatW(L"ExcludeClipboardContentFromMonitorProcessing");
  static const UINT viewer_ignore =
      ::RegisterClipboardFormatW(L"Clipboard Viewer Ignore");
  static const UINT can_include_in_history =
      ::RegisterClipboardFormatW(L"CanIncludeInClipboardHistory");
  static const UINT can_upload_to_cloud =
      ::RegisterClipboardFormatW(L"CanUploadToCloudClipboard");

  if (::IsClipboardFormatAvailable(exclude) ||
      ::IsClipboardFormatAvailable(viewer_ignore)) {
    return true;
  }
  // These two hold a DWORD; 0 means "keep this out of history/cloud".
  for (const UINT format : {can_include_in_history, can_upload_to_cloud}) {
    if (!::IsClipboardFormatAvailable(format)) continue;
    const auto bytes = ReadBytes(format);
    if (bytes && bytes->size() >= sizeof(DWORD)) {
      DWORD value = 1;
      std::memcpy(&value, bytes->data(), sizeof(DWORD));
      if (value == 0) return true;
    }
  }
  return false;
}

// Name of the .exe that owns the clipboard (usually the app that copied).
std::optional<std::string> OwnerProcessName() {
  HWND owner = ::GetClipboardOwner();
  if (owner == nullptr) return std::nullopt;
  DWORD process_id = 0;
  ::GetWindowThreadProcessId(owner, &process_id);
  if (process_id == 0) return std::nullopt;
  HANDLE process =
      ::OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, process_id);
  if (process == nullptr) return std::nullopt;
  std::optional<std::string> name;
  wchar_t path[MAX_PATH];
  DWORD size = MAX_PATH;
  if (::QueryFullProcessImageNameW(process, 0, path, &size)) {
    const std::wstring full(path, size);
    const size_t slash = full.find_last_of(L"\\/");
    name = WideToUtf8(slash == std::wstring::npos ? full : full.substr(slash + 1));
  }
  ::CloseHandle(process);
  return name;
}

std::unique_ptr<flutter::StreamHandlerError<Value>> StreamError(
    const std::string& code, const std::string& message) {
  return std::make_unique<flutter::StreamHandlerError<Value>>(code, message,
                                                              nullptr);
}

}  // namespace

// static
void ClipPlatformPlugin::RegisterWithRegistrar(
    flutter::PluginRegistrarWindows* registrar) {
  auto plugin = std::make_unique<ClipPlatformPlugin>();
  ClipPlatformPlugin* plugin_pointer = plugin.get();

  auto methods = std::make_unique<flutter::MethodChannel<Value>>(
      registrar->messenger(), "clip_platform/methods",
      &flutter::StandardMethodCodec::GetInstance());
  methods->SetMethodCallHandler(
      [plugin_pointer](const auto& call, auto result) {
        plugin_pointer->HandleMethodCall(call, std::move(result));
      });

  auto events = std::make_unique<flutter::EventChannel<Value>>(
      registrar->messenger(), "clip_platform/events",
      &flutter::StandardMethodCodec::GetInstance());
  events->SetStreamHandler(
      std::make_unique<flutter::StreamHandlerFunctions<Value>>(
          [plugin_pointer](
              const Value* arguments,
              std::unique_ptr<flutter::EventSink<Value>>&& sink) {
            return plugin_pointer->OnListen(arguments, std::move(sink));
          },
          [plugin_pointer](const Value* arguments) {
            return plugin_pointer->OnCancel(arguments);
          }));

  registrar->AddPlugin(std::move(plugin));
}

ClipPlatformPlugin::ClipPlatformPlugin() {}

ClipPlatformPlugin::~ClipPlatformPlugin() {
  if (window_ != nullptr) {
    if (listening_) ::RemoveClipboardFormatListener(window_);
    ::DestroyWindow(window_);
  }
}

void ClipPlatformPlugin::HandleMethodCall(
    const flutter::MethodCall<Value>& method_call,
    std::unique_ptr<flutter::MethodResult<Value>> result) {
  const Value* arguments = method_call.arguments();
  const std::string& method = method_call.method_name();

  if (method == "snapshot") {
    const auto marker = GetString(arguments, "markerFormat");
    if (!marker) {
      result->Error("bad_args", "markerFormat is required");
      return;
    }
    if (!EnsureWindow()) {
      result->Error("no_window", "Could not create the clipboard window");
      return;
    }
    result->Success(Value(ReadEvent(RegisterFormat(*marker))));
  } else if (method == "writeText") {
    const auto text = GetString(arguments, "text");
    const auto marker = GetString(arguments, "markerFormat");
    const auto clip_id = GetString(arguments, "clipId");
    if (!text || !marker || !clip_id) {
      result->Error("bad_args", "text, markerFormat and clipId are required");
      return;
    }
    if (WriteClipboard(text, {{*marker, *clip_id}})) {
      result->Success();
    } else {
      result->Error("write_failed", "Could not write to the clipboard");
    }
  } else if (method == "writeFormats") {
    const Map* formats = nullptr;
    if (const auto* map = arguments ? std::get_if<Map>(arguments) : nullptr) {
      const auto it = map->find(Value("formats"));
      if (it != map->end()) formats = std::get_if<Map>(&it->second);
    }
    if (formats == nullptr) {
      result->Error("bad_args", "formats is required");
      return;
    }
    std::optional<std::string> text;
    std::vector<std::pair<std::string, std::string>> custom;
    for (const auto& [key, value] : *formats) {
      const auto* name = std::get_if<std::string>(&key);
      const auto* data = std::get_if<std::string>(&value);
      if (name == nullptr || data == nullptr) {
        result->Error("bad_args", "formats must map strings to strings");
        return;
      }
      if (*name == "text") {
        text = *data;
      } else {
        custom.emplace_back(*name, *data);
      }
    }
    if (WriteClipboard(text, custom)) {
      result->Success();
    } else {
      result->Error("write_failed", "Could not write to the clipboard");
    }
  } else {
    result->NotImplemented();
  }
}

std::unique_ptr<flutter::StreamHandlerError<Value>> ClipPlatformPlugin::OnListen(
    const Value* arguments, std::unique_ptr<flutter::EventSink<Value>>&& events) {
  const auto marker = GetString(arguments, "markerFormat");
  if (!marker) return StreamError("bad_args", "markerFormat is required");
  if (!EnsureWindow()) {
    return StreamError("no_window", "Could not create the clipboard window");
  }
  marker_format_ = RegisterFormat(*marker);
  sink_ = std::move(events);
  last_sequence_ = ::GetClipboardSequenceNumber();  // Report changes from now on.
  if (!listening_) {
    if (!::AddClipboardFormatListener(window_)) {
      sink_.reset();
      return StreamError("listen_failed", "AddClipboardFormatListener failed");
    }
    listening_ = true;
  }
  return nullptr;
}

std::unique_ptr<flutter::StreamHandlerError<Value>> ClipPlatformPlugin::OnCancel(
    const Value* arguments) {
  if (listening_ && window_ != nullptr) {
    ::RemoveClipboardFormatListener(window_);
  }
  listening_ = false;
  sink_.reset();
  return nullptr;
}

// static
LRESULT CALLBACK ClipPlatformPlugin::WindowProc(HWND window, UINT message,
                                                WPARAM wparam, LPARAM lparam) {
  if (message == WM_NCCREATE) {
    const auto* create = reinterpret_cast<const CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(window, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(create->lpCreateParams));
  } else if (message == WM_CLIPBOARDUPDATE) {
    auto* self = reinterpret_cast<ClipPlatformPlugin*>(
        ::GetWindowLongPtrW(window, GWLP_USERDATA));
    if (self != nullptr) self->OnClipboardUpdate();
    return 0;
  }
  return ::DefWindowProcW(window, message, wparam, lparam);
}

bool ClipPlatformPlugin::EnsureWindow() {
  if (window_ != nullptr) return true;
  const HINSTANCE instance = ::GetModuleHandleW(nullptr);
  WNDCLASSEXW window_class{};
  window_class.cbSize = sizeof(window_class);
  window_class.lpfnWndProc = &ClipPlatformPlugin::WindowProc;
  window_class.hInstance = instance;
  window_class.lpszClassName = kWindowClassName;
  if (::RegisterClassExW(&window_class) == 0 &&
      ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  window_ = ::CreateWindowExW(0, kWindowClassName, L"", 0, 0, 0, 0, 0,
                              HWND_MESSAGE, nullptr, instance, this);
  return window_ != nullptr;
}

void ClipPlatformPlugin::OnClipboardUpdate() {
  if (!sink_) return;
  // Some apps put formats on the clipboard one by one; one event per change.
  const DWORD sequence = ::GetClipboardSequenceNumber();
  if (sequence == last_sequence_) return;
  last_sequence_ = sequence;
  sink_->Success(Value(ReadEvent(marker_format_)));
}

flutter::EncodableMap ClipPlatformPlugin::ReadEvent(UINT marker_format) {
  Map event;
  event[Value("changeCount")] =
      Value(static_cast<int64_t>(::GetClipboardSequenceNumber()));

  ClipboardSession session(window_);
  if (!session.is_open()) {
    event[Value("formats")] = Value(flutter::EncodableList());
    event[Value("fromSync")] = Value(false);
    event[Value("concealed")] = Value(false);
    event[Value("error")] = Value("clipboard_busy");
    return event;
  }

  flutter::EncodableList formats;
  UINT format = 0;
  while ((format = ::EnumClipboardFormats(format)) != 0) {
    formats.push_back(Value(FormatName(format)));
  }
  event[Value("formats")] = Value(formats);

  const bool from_sync =
      marker_format != 0 && ::IsClipboardFormatAvailable(marker_format);
  event[Value("fromSync")] = Value(from_sync);
  if (from_sync) {
    if (const auto clip_id = ReadUtf8String(marker_format)) {
      event[Value("clipId")] = Value(*clip_id);
    }
  }

  const bool concealed = IsSensitive();
  event[Value("concealed")] = Value(concealed);
  if (!concealed && ::IsClipboardFormatAvailable(CF_UNICODETEXT)) {
    if (const auto text = ReadUnicodeText()) event[Value("text")] = Value(*text);
  }

  if (const auto owner = OwnerProcessName()) {
    event[Value("sourceApp")] = Value(*owner);
  }
  return event;
}

bool ClipPlatformPlugin::WriteClipboard(
    const std::optional<std::string>& text,
    const std::vector<std::pair<std::string, std::string>>& custom_formats) {
  if (!EnsureWindow()) return false;
  // Opening with our window makes it the clipboard owner after EmptyClipboard;
  // with a null owner, SetClipboardData would fail.
  ClipboardSession session(window_);
  if (!session.is_open() || !::EmptyClipboard()) return false;

  bool ok = true;
  if (text && !SetUnicodeText(*text)) ok = false;
  for (const auto& [name, value] : custom_formats) {
    const UINT custom = RegisterFormat(name);
    const std::string data = value + '\0';
    if (custom == 0 || !SetBytes(custom, data.data(), data.size())) ok = false;
  }
  return ok;
}

}  // namespace clip_platform
