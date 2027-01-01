#ifndef FLUTTER_PLUGIN_CLIP_PLATFORM_PLUGIN_H_
#define FLUTTER_PLUGIN_CLIP_PLATFORM_PLUGIN_H_

#include <flutter/encodable_value.h>
#include <flutter/event_channel.h>
#include <flutter/event_sink.h>
#include <flutter/event_stream_handler.h>
#include <flutter/method_channel.h>
#include <flutter/plugin_registrar_windows.h>
#include <windows.h>

#include <memory>
#include <optional>
#include <string>
#include <utility>
#include <vector>

namespace clip_platform {

// Watches and writes the Windows clipboard for CrossPlatform ClipBoard.
//
// A hidden message-only window is registered with AddClipboardFormatListener,
// so every clipboard change arrives as a WM_CLIPBOARDUPDATE message on the
// platform thread. No polling.
class ClipPlatformPlugin : public flutter::Plugin {
 public:
  static void RegisterWithRegistrar(flutter::PluginRegistrarWindows* registrar);

  ClipPlatformPlugin();
  virtual ~ClipPlatformPlugin();

  // Disallow copy and assign.
  ClipPlatformPlugin(const ClipPlatformPlugin&) = delete;
  ClipPlatformPlugin& operator=(const ClipPlatformPlugin&) = delete;

  // Called when a method is called on this plugin's channel from Dart.
  void HandleMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& method_call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);

  // Event channel: Dart started or stopped listening for clipboard changes.
  std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>>
  OnListen(const flutter::EncodableValue* arguments,
           std::unique_ptr<flutter::EventSink<flutter::EncodableValue>>&&
               events);
  std::unique_ptr<flutter::StreamHandlerError<flutter::EncodableValue>>
  OnCancel(const flutter::EncodableValue* arguments);

 private:
  static LRESULT CALLBACK WindowProc(HWND window, UINT message, WPARAM wparam,
                                     LPARAM lparam);

  // Creates the hidden listener window if needed.
  bool EnsureWindow();

  void OnClipboardUpdate();

  // Reads the current clipboard into the map sent to Dart.
  flutter::EncodableMap ReadEvent(UINT marker_format);

  // Replaces the clipboard with [text] (if any) plus custom formats, each
  // stored as NUL-terminated UTF-8 under a registered format name.
  bool WriteClipboard(
      const std::optional<std::string>& text,
      const std::vector<std::pair<std::string, std::string>>& custom_formats);

  HWND window_ = nullptr;
  bool listening_ = false;
  UINT marker_format_ = 0;
  DWORD last_sequence_ = 0;
  std::unique_ptr<flutter::EventSink<flutter::EncodableValue>> sink_;
};

}  // namespace clip_platform

#endif  // FLUTTER_PLUGIN_CLIP_PLATFORM_PLUGIN_H_
