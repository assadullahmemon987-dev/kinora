import 'package:flutter/foundation.dart';

/// Platform checks that also work in the web browser version.
bool get isWeb => kIsWeb;
bool get isAndroidApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
bool get isWindowsApp => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

/// Phones and tablets in a browser cannot share their screen.
bool get canShareScreen =>
    !kIsWeb || !(defaultTargetPlatform == TargetPlatform.android || defaultTargetPlatform == TargetPlatform.iOS);
