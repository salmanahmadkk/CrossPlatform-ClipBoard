import 'dart:convert';
import 'dart:typed_data';

import '../app_ids.dart';
import '../sync/clip.dart';
import '../sync/sync_engine.dart';

/// Thrown when another device sends something that isn't a valid message.
class BadMessage implements Exception {
  const BadMessage(this.reason);

  final String reason;

  @override
  String toString() => 'BadMessage: $reason';
}

/// Reads the fields of a JSON object from another device and checks each one.
/// Unknown fields are ignored, so newer versions can add some.
extension type Fields(Map<String, Object?> _json) {
  /// Parses a message. [what] names it in the error.
  factory Fields.parse(List<int> bytes) {
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(bytes));
    } on FormatException {
      throw const BadMessage('not JSON');
    }
    if (json is! Map<String, Object?>) throw const BadMessage('not an object');
    return Fields(json);
  }

  String string(String key, {required int maxLength}) {
    final value = _json[key];
    if (value is! String || value.length > maxLength) {
      throw BadMessage('$key is not a short enough text');
    }
    return value;
  }

  int integer(String key, {int min = 0, required int max}) {
    final value = _json[key];
    if (value is! int || value < min || value > max) {
      throw BadMessage('$key is not a number in range');
    }
    return value;
  }

  bool boolean(String key) => _json[key] == true;

  /// A value of [length] lowercase hex characters.
  String hex(String key, {required int length}) {
    final value = string(key, maxLength: length);
    if (value.length != length || !RegExp(r'^[0-9a-f]+$').hasMatch(value)) {
      throw BadMessage('$key is not hex');
    }
    return value;
  }

  Uint8List base64(String key, {required int maxLength}) {
    try {
      return base64Decode(string(key, maxLength: maxLength));
    } on FormatException {
      throw BadMessage('$key is not base64');
    }
  }

  Fields object(String key) {
    final value = _json[key];
    if (value is! Map<String, Object?>) {
      throw BadMessage('$key is not an object');
    }
    return Fields(value);
  }

  List<Fields> objects(String key, {required int maxLength}) {
    final value = _json[key];
    if (value is! List<Object?> || value.length > maxLength) {
      throw BadMessage('$key is not a short enough list');
    }
    return [
      for (final item in value)
        if (item is Map<String, Object?>)
          Fields(item)
        else
          throw BadMessage('$key holds something that is not an object'),
    ];
  }

  ClipClock clock(String key) {
    final clock = object(key);
    return ClipClock(
      clock.integer('wall', max: _lastWallClock),
      clock.integer('counter', max: ClipClock.maxCounter),
    );
  }

  /// A device name, safe to show: one line, no invisible characters.
  String deviceName(String key) =>
      cleanDeviceName(string(key, maxLength: 1000));
}

/// The last moment a [DateTime] can hold, in milliseconds since 1970.
const _lastWallClock = 8640000000000000;

/// Makes a device name from another device safe to show. Line breaks and
/// invisible characters could make a name look like something else.
String cleanDeviceName(String name) {
  final visible = name
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'\p{C}', unicode: true), '')
      .trim();
  final short = String.fromCharCodes(visible.runes.take(40)).trim();
  return short.isEmpty ? 'Unnamed device' : short;
}

Map<String, Object?> _clockToJson(ClipClock clock) => {
  'wall': clock.wall,
  'counter': clock.counter,
};

/// Answer to `GET /v1/info`.
final class DeviceInfo {
  const DeviceInfo({
    required this.deviceId,
    required this.pairing,
    this.name,
    this.protocol = AppIds.protocolVersion,
  });

  factory DeviceInfo.fromJson(Fields json) => DeviceInfo(
    protocol: json.integer('protocol', max: 1000),
    deviceId: json.hex('deviceId', length: 64),
    pairing: json.boolean('pairing'),
    name: json._json['name'] == null ? null : json.deviceName('name'),
  );

  final int protocol;
  final String deviceId;

  /// Whether the user has pairing open on that device right now.
  final bool pairing;

  /// Only told to paired devices, and to everyone while [pairing] is open.
  final String? name;

  Map<String, Object?> toJson() => {
    'protocol': protocol,
    'deviceId': deviceId,
    'pairing': pairing,
    if (name != null) 'name': name,
  };
}

/// `POST /v1/clips`: a clip and how long ago it was copied.
final class ClipMessage {
  const ClipMessage({
    required this.id,
    required this.origin,
    required this.clock,
    required this.age,
    required this.text,
  });

  ClipMessage.of(Clip clip, this.age)
    : id = clip.id,
      origin = clip.origin,
      clock = clip.clock,
      text = clip.text;

  factory ClipMessage.fromJson(Fields json) {
    final texts = json
        .objects('items', maxLength: 100)
        .where((item) => item._json['type'] == _textType)
        .where((item) => item._json['inline'] is String);
    return ClipMessage(
      id: json.hex('id', length: 32),
      origin: json.hex('origin', length: 64),
      clock: json.clock('clock'),
      age: Duration(milliseconds: json.integer('ageMs', max: _lastWallClock)),
      text: texts.isEmpty ? null : texts.first._json['inline']! as String,
    );
  }

  static const _textType = 'text/plain';

  final String id;
  final String origin;
  final ClipClock clock;
  final Duration age;

  /// Null if the clip holds nothing this version can use.
  final String? text;

  Map<String, Object?> toJson() => {
    'id': id,
    'origin': origin,
    'clock': _clockToJson(clock),
    'ageMs': age.inMilliseconds,
    'items': [
      if (text != null) {'type': _textType, 'inline': text},
    ],
  };
}

/// Answer to `POST /v1/clips`.
final class ClipReply {
  const ClipReply(this.result);

  /// Results this version doesn't know still mean: it arrived.
  factory ClipReply.fromJson(Fields json) => ClipReply(
    ClipResult.values.asNameMap()[json._json['result']] ??
        ClipResult.unsupported,
  );

  final ClipResult result;

  Map<String, Object?> toJson() => {'result': result.name};
}

/// `POST /v1/hello`: "I'm here, and this is the port I listen on."
final class Hello {
  const Hello({required this.name, required this.port, required this.clock});

  factory Hello.fromJson(Fields json) => Hello(
    name: json.deviceName('name'),
    port: json.integer('port', min: 1, max: 65535),
    clock: json.clock('clock'),
  );

  final String name;
  final int port;
  final ClipClock clock;

  Map<String, Object?> toJson() => {
    'name': name,
    'port': port,
    'clock': _clockToJson(clock),
  };
}

/// Answer to `POST /v1/hello`.
final class HelloReply {
  const HelloReply({
    required this.name,
    required this.clock,
    required this.reachable,
  });

  factory HelloReply.fromJson(Fields json) => HelloReply(
    name: json.deviceName('name'),
    clock: json.clock('clock'),
    reachable: switch (json._json['reachable']) {
      final bool reachable => reachable,
      _ => null,
    },
  );

  final String name;
  final ClipClock clock;

  /// Whether the answering device could connect back to the one that said
  /// hello. If not, a firewall is probably in the way there. Null if the
  /// answering device can't connect to anything itself.
  final bool? reachable;

  Map<String, Object?> toJson() => {
    'name': name,
    'clock': _clockToJson(clock),
    'reachable': ?reachable,
  };
}

/// `POST /v1/pair/start`: asks to pair.
final class PairStart {
  const PairStart({
    required this.certificate,
    required this.name,
    required this.port,
    required this.commitment,
  });

  factory PairStart.fromJson(Fields json) => PairStart(
    certificate: json.base64('certificate', maxLength: 8192),
    name: json.deviceName('name'),
    port: json.integer('port', min: 1, max: 65535),
    commitment: json.hex('commitment', length: 64),
  );

  /// The certificate (DER) of the device that asks.
  final Uint8List certificate;
  final String name;
  final int port;

  /// Hides the nonce until the other device has sent its own.
  final String commitment;

  Map<String, Object?> toJson() => {
    'certificate': base64Encode(certificate),
    'name': name,
    'port': port,
    'commitment': commitment,
  };
}

/// Answer to `POST /v1/pair/start`.
final class PairStarted {
  const PairStarted({
    required this.session,
    required this.name,
    required this.nonce,
  });

  factory PairStarted.fromJson(Fields json) => PairStarted(
    session: json.hex('session', length: 32),
    name: json.deviceName('name'),
    nonce: json.hex('nonce', length: 64),
  );

  final String session;
  final String name;
  final String nonce;

  Map<String, Object?> toJson() => {
    'session': session,
    'name': name,
    'nonce': nonce,
  };
}

/// `POST /v1/pair/reveal`: now both devices can work out the code.
final class PairReveal {
  const PairReveal({required this.session, required this.nonce});

  factory PairReveal.fromJson(Fields json) => PairReveal(
    session: json.hex('session', length: 32),
    nonce: json.hex('nonce', length: 64),
  );

  final String session;
  final String nonce;

  Map<String, Object?> toJson() => {'session': session, 'nonce': nonce};
}

/// What the user said about the code on one device.
enum CodeAnswer { waiting, same, different }

/// `POST /v1/pair/answer`, and the answer to it: each device tells the other
/// what its user said so far.
final class PairAnswer {
  const PairAnswer({required this.answer, this.session});

  factory PairAnswer.fromJson(Fields json, {bool isReply = false}) =>
      PairAnswer(
        session: isReply ? null : json.hex('session', length: 32),
        answer:
            CodeAnswer.values.asNameMap()[json.string(
              'answer',
              maxLength: 20,
            )] ??
            (throw const BadMessage('unknown answer')),
      );

  /// Null in the answer to the request.
  final String? session;
  final CodeAnswer answer;

  Map<String, Object?> toJson() => {
    if (session != null) 'session': session,
    'answer': answer.name,
  };
}
