# clip_app

The CrossPlatform ClipBoard app (Flutter: macOS, Windows, Android, iOS).

**Phase 0:** a diagnostics screen showing this device's identity, devices found nearby over
Bonjour/mDNS (Spike D), and live clipboard events on Mac and Windows (Spikes A and B).

```bash
flutter run -d macos      # or -d windows / an Android or iOS device
flutter test              # widget tests
flutter test integration_test -d macos   # discovery test (needs Local Network permission)
```

App IDs: `io.crossp.clipboard` (macOS/iOS bundle ID, Android application ID). The macOS app is not
sandboxed: it's distributed directly, and later phases need to read files copied in Finder.
