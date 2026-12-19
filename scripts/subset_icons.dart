import 'dart:convert';
import 'dart:io';

// Windows PowerShell can prepend a BOM to native stdin. The Flutter subsetter
// expects ASCII decimal numbers, including the very first byte.
Future<void> main(List<String> args) async {
  final [tool, output, input, codes] = args;
  if (!RegExp(r'^[0-9]+( [0-9]+)*$').hasMatch(codes)) {
    throw const FormatException('Invalid icon code points');
  }
  final process = await Process.start(tool, [output, input]);
  final logs = Future.wait(
      [stdout.addStream(process.stdout), stderr.addStream(process.stderr)]);
  process.stdin.add(ascii.encode('$codes\n'));
  await process.stdin.close();
  await logs;
  exitCode = await process.exitCode;
}
