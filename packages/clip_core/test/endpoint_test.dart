import 'package:clip_core/clip_core.dart';
import 'package:test/test.dart';

void main() {
  for (final (input, host, port) in [
    ('192.0.2.5', '192.0.2.5', AppIds.defaultPort),
    (' 192.0.2.5:5000 ', '192.0.2.5', 5000),
    ('pc.local:5000', 'pc.local', 5000),
    ('[fe80::1]:6000', 'fe80::1', 6000),
    ('[fe80::1]', 'fe80::1', AppIds.defaultPort),
    ('fe80::1', 'fe80::1', AppIds.defaultPort),
  ]) {
    test('"$input" is an address', () {
      expect(Endpoint.parse(input), Endpoint(host, port));
    });
  }

  for (final input in [
    '',
    ':5000',
    'pc:',
    'pc:0',
    'pc:99999',
    'pc:abc',
    'my pc',
    'https://pc',
  ]) {
    test('"$input" is not an address', () {
      expect(() => Endpoint.parse(input), throwsFormatException);
    });
  }

  test('prints like it is typed', () {
    for (final text in ['192.0.2.5:5000', '[fe80::1]:6000']) {
      expect('${Endpoint.parse(text)}', text);
    }
  });
}
