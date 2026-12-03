import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';

void logMoyueFailure(String operation, Object error, StackTrace stack) {
  if (kDebugMode) {
    developer.log(operation, name: 'moyue', error: error, stackTrace: stack);
  }
}
