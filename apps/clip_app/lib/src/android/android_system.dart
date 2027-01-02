import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Where the phone is right now.
@immutable
class Surroundings {
  const Surroundings({
    required this.isScreenOn,
    required this.hasNetwork,
    required this.addresses,
  });

  Surroundings.fromMap(Map<Object?, Object?> map)
    : isScreenOn = map['isScreenOn']! as bool,
      hasNetwork = map['hasNetwork']! as bool,
      addresses = {...(map['addresses']! as List<Object?>).cast()};

  final bool isScreenOn;

  /// Whether it is on Wi-Fi, or in another network with other devices.
  final bool hasNetwork;

  /// Its own addresses there.
  final Set<String> addresses;
}

/// What the user can do once, so that everything works. In this order.
enum SetupStep { notifications, background, tile }

/// How far the user is with that.
@immutable
class PhoneSetup {
  const PhoneSetup({required this.done, required this.canAddTile});

  final Set<SetupStep> done;

  /// Android 13+ can offer the tile to the user. Before that, they have to add
  /// it by themselves.
  final bool canAddTile;
}

/// What the background service does, and what its notification says.
typedef ServiceStatus = ({
  /// Without a paired device, there is no service.
  bool isPaired,
  bool isPaused,
  String title,
  String text,
});

/// What the app needs from Android. The other end is AndroidSide.kt.
class AndroidSystem {
  const AndroidSystem();

  static const channel = MethodChannel('io.crossp.clipboard/android');

  /// Everything that the app has to know at its start.
  Future<({String name, String folder, Surroundings surroundings})>
  start() async {
    final map = (await channel.invokeMapMethod<Object?, Object?>('start'))!;
    return (
      name: map['name']! as String,
      folder: map['folder']! as String,
      surroundings: Surroundings.fromMap(map),
    );
  }

  /// Passes on what Android has to say from now on, and since [start].
  Future<void> ready(Future<Object?> Function(MethodCall call) onCall) {
    channel.setMethodCallHandler(onCall);
    return channel.invokeMethod('ready');
  }

  Future<void> show(ServiceStatus status) => channel.invokeMethod('show', {
    'isPaired': status.isPaired,
    'isPaused': status.isPaused,
    'title': status.title,
    'text': status.text,
  });

  Future<PhoneSetup> setup() async {
    final map = (await channel.invokeMapMethod<String, bool>('setup'))!;
    return PhoneSetup(
      done: {
        for (final step in SetupStep.values)
          if (map[step.name]!) step,
      },
      canAddTile: map['canAddTile']!,
    );
  }

  /// Opens Android's own question for [step]. Only for the tile, this waits
  /// for the answer. After the others, the app comes back to the screen.
  Future<void> ask(SetupStep step) => channel.invokeMethod(switch (step) {
    .notifications => 'allowNotifications',
    .background => 'allowBackground',
    .tile => 'addTile',
  });
}
