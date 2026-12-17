#include "include/clip_platform/clip_platform_plugin_c_api.h"

#include <flutter/plugin_registrar_windows.h>

#include "clip_platform_plugin.h"

void ClipPlatformPluginCApiRegisterWithRegistrar(
    FlutterDesktopPluginRegistrarRef registrar) {
  clip_platform::ClipPlatformPlugin::RegisterWithRegistrar(
      flutter::PluginRegistrarManager::GetInstance()
          ->GetRegistrar<flutter::PluginRegistrarWindows>(registrar));
}
