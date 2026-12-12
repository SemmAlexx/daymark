import 'dart:convert';
import 'dart:io';
import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() async {
  final output = Directory(
    Platform.environment['DAYMARK_NATIVE_OUTPUT'] ??
        '.artifacts/android-native',
  );
  await output.create(recursive: true);
  await integrationDriver(
    onScreenshot:
        (String name, List<int> image, [Map<String, Object?>? args]) async {
          await File('${output.path}/$name.png').writeAsBytes(image);
          return true;
        },
    responseDataCallback: (data) async {
      final copy = Map<String, dynamic>.from(data ?? {});
      copy.remove('screenshots');
      await File(
        '${output.path}/result.json',
      ).writeAsString(const JsonEncoder.withIndent('  ').convert(copy));
    },
    writeResponseOnFailure: true,
  );
}
