import 'dart:convert';
import 'dart:io';
import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() async {
  final directory = Directory('build/maps-sdk');
  await directory.create(recursive: true);
  await integrationDriver(
    onScreenshot: (name, bytes, [args]) async {
      await File('${directory.path}/$name.png').writeAsBytes(bytes);
      return true;
    },
    responseDataCallback: (data) async {
      final result = {...?data}..remove('screenshots');
      await File(
        '${directory.path}/result.json',
      ).writeAsString(const JsonEncoder.withIndent('  ').convert(result));
    },
  );
}
