import 'app_ids.dart';

/// Where a device listens: an IP address (or host name) and a port.
final class Endpoint {
  const Endpoint(this.host, this.port);

  /// Parses what a person types: `host`, `host:port`, `[ipv6]` or
  /// `[ipv6]:port`. Throws a [FormatException] if it can't be an address.
  factory Endpoint.parse(String value, {int defaultPort = AppIds.defaultPort}) {
    final input = value.trim();
    final bracketed = RegExp(r'^\[([^\]]+)\](?::(\d+))?$').firstMatch(input);
    final (host, port) = switch (input.split(':')) {
      _ when bracketed != null => (bracketed[1]!, bracketed[2]),
      [final host, final port] => (host, port),
      // A bare host, or an IPv6 address without brackets and port.
      _ => (input, null),
    };
    if (host.isEmpty || host.contains(RegExp(r'[\s/]'))) {
      throw FormatException('Not an address', value);
    }
    final number = port == null ? defaultPort : int.tryParse(port);
    if (number == null || number < 1 || number > 65535) {
      throw FormatException('Not a port number', value);
    }
    return Endpoint(host, number);
  }

  factory Endpoint.fromJson(Map<String, Object?> json) =>
      Endpoint(json['host']! as String, json['port']! as int);

  final String host;
  final int port;

  Map<String, Object?> toJson() => {'host': host, 'port': port};

  @override
  bool operator ==(Object other) =>
      other is Endpoint && other.host == host && other.port == port;

  @override
  int get hashCode => Object.hash(host, port);

  @override
  String toString() => host.contains(':') ? '[$host]:$port' : '$host:$port';
}
