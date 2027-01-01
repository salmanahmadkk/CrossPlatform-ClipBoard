import 'endpoint.dart';
import 'identity.dart';

/// A device the user has paired with this one.
final class PairedDevice {
  PairedDevice({
    required this.name,
    required this.certificatePem,
    this.endpoints = const [],
  }) : id = deviceIdFromCertificatePem(certificatePem);

  factory PairedDevice.fromJson(Map<String, Object?> json) => PairedDevice(
    name: json['name']! as String,
    certificatePem: json['certificatePem']! as String,
    endpoints: [
      for (final endpoint in json['endpoints']! as List<Object?>)
        Endpoint.fromJson(endpoint! as Map<String, Object?>),
    ],
  );

  /// Its device ID. Always worked out from the certificate, so the two can't
  /// disagree.
  final String id;

  final String name;
  final String certificatePem;

  /// Where it answered before, the latest first.
  final List<Endpoint> endpoints;

  PairedDevice copyWith({String? name, List<Endpoint>? endpoints}) =>
      PairedDevice(
        name: name ?? this.name,
        certificatePem: certificatePem,
        endpoints: endpoints ?? this.endpoints,
      );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'certificatePem': certificatePem,
    'endpoints': [for (final endpoint in endpoints) endpoint.toJson()],
  };
}
