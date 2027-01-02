import 'package:flutter/foundation.dart';
import 'package:moyue_application/services/moyue_storage_service.dart';
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/moyue_code_parse_cache.dart';

/// Platform boundary for destructive storage maintenance operations.
///
/// Clearing application data is intentionally delegated to Android so the
/// OS removes preferences, databases, app-specific external files and cache
/// as one atomic operation, then terminates the process as users expect.
class AppStorageMaintenanceService {
  const AppStorageMaintenanceService._();

  static const _channel = MethodChannel('com.moyue.application/system');

  static Future<bool> clearCache() async {
    moyueCodeParseCache.clear();
    final ios = !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;
    if (!ios && (kIsWeb || defaultTargetPlatform != TargetPlatform.android)) {
      return false;
    }
    try {
      await MoyueStorageService.instance.clearBookCaches();
      // Never recursively remove the iOS temp directory. File providers and
      // ongoing imports can still own files there.
      if (ios) return true;
      return await _channel.invokeMethod<bool>('clearCache') ?? false;
    } on Object {
      return false;
    }
  }

  static Future<bool> clearApplicationData() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return false;
    }
    try {
      return await _channel.invokeMethod<bool>('clearApplicationData') ?? false;
    } on Object {
      return false;
    }
  }
}
