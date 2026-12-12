import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

bool _registered = false;
void registerFontLicence() {
  if (_registered) return;
  _registered = true;
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('assets/fonts/Roboto_LICENSE.txt');
    yield LicenseEntryWithLineBreaks(['Roboto'], text);
    final android = await rootBundle.loadString(
      'docs/ANDROID_THIRD_PARTY_NOTICES.txt',
    );
    yield LicenseEntryWithLineBreaks(['Android runtime dependencies'], android);
  });
}
