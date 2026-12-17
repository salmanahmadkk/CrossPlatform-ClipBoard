#include <flutter/method_call.h>
#include <flutter/method_result_functions.h>
#include <flutter/standard_method_codec.h>
#include <gtest/gtest.h>
#include <windows.h>

#include <memory>
#include <string>
#include <variant>

#include "clip_platform_plugin.h"

namespace clip_platform {
namespace test {

namespace {

using flutter::EncodableMap;
using flutter::EncodableValue;
using flutter::MethodCall;
using flutter::MethodResultFunctions;

}  // namespace

TEST(ClipPlatformPlugin, UnknownMethodIsNotImplemented) {
  ClipPlatformPlugin plugin;
  bool not_implemented = false;
  plugin.HandleMethodCall(
      MethodCall("noSuchMethod", std::make_unique<EncodableValue>()),
      std::make_unique<MethodResultFunctions<>>(
          nullptr, nullptr, [&not_implemented]() { not_implemented = true; }));
  EXPECT_TRUE(not_implemented);
}

TEST(ClipPlatformPlugin, WriteTextWithoutArgumentsIsAnError) {
  ClipPlatformPlugin plugin;
  std::string error_code;
  plugin.HandleMethodCall(
      MethodCall("writeText", std::make_unique<EncodableValue>(EncodableMap{})),
      std::make_unique<MethodResultFunctions<>>(
          nullptr,
          [&error_code](const std::string& code, const std::string& message,
                        const EncodableValue* details) { error_code = code; },
          nullptr));
  EXPECT_EQ(error_code, "bad_args");
}

TEST(ClipPlatformPlugin, SnapshotWithoutMarkerIsAnError) {
  ClipPlatformPlugin plugin;
  std::string error_code;
  plugin.HandleMethodCall(
      MethodCall("snapshot", std::make_unique<EncodableValue>(EncodableMap{})),
      std::make_unique<MethodResultFunctions<>>(
          nullptr,
          [&error_code](const std::string& code, const std::string& message,
                        const EncodableValue* details) { error_code = code; },
          nullptr));
  EXPECT_EQ(error_code, "bad_args");
}

}  // namespace test
}  // namespace clip_platform
