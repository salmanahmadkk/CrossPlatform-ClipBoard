import 'dart:io';

import 'package:clipctl/clipctl.dart';

Future<void> main(List<String> arguments) async {
  final code = await runClipctl(arguments);
  await stdout.flush();
  exit(code);
}
