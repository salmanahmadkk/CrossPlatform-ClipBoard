#
# To learn more about a Podspec see http://guides.cocoapods.org/syntax/podspec.html.
# Run `pod lib lint clip_platform.podspec` to validate before publishing.
#
Pod::Spec.new do |s|
  s.name             = 'clip_platform'
  s.version          = '0.0.1'
  s.summary          = 'Clipboard watching and writing for CrossPlatform ClipBoard (macOS, Windows).'
  s.description      = <<-DESC
Clipboard watching and writing for CrossPlatform ClipBoard (macOS, Windows).
                       DESC
  s.homepage         = 'https://github.com/salmanahmadkk/CrossPlatform-ClipBoard'
  s.license          = { :file => '../LICENSE' }
  s.author           = { 'CrossPlatform ClipBoard' => 'https://github.com/salmanahmadkk/CrossPlatform-ClipBoard' }

  s.source           = { :path => '.' }
  s.source_files = 'clip_platform/Sources/clip_platform/**/*'

  # If your plugin requires a privacy manifest, for example if it collects user
  # data, update the PrivacyInfo.xcprivacy file to describe your plugin's
  # privacy impact, and then uncomment this line. For more information,
  # see https://developer.apple.com/documentation/bundleresources/privacy_manifest_files
  # s.resource_bundles = {'clip_platform_privacy' => ['clip_platform/Sources/clip_platform/PrivacyInfo.xcprivacy']}

  s.dependency 'FlutterMacOS'

  s.platform = :osx, '10.15'
  s.pod_target_xcconfig = { 'DEFINES_MODULE' => 'YES' }
  s.swift_version = '5.0'
end
