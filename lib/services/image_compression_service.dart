import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/services.dart';
import 'package:moyue_application/core/display/display_preferences.dart';

typedef NativeImageCompressor =
    Future<Uint8List?> Function({
      required Uint8List bytes,
      required int quality,
      required int maxDimension,
    });

class CompressedImageResult {
  const CompressedImageResult({
    required this.bytes,
    required this.extension,
    this.compressionQuality,
  });

  final Uint8List bytes;
  final String extension;
  bool get compressed => compressionQuality != null;

  /// 实际执行有损压缩时使用的质量档位（90 / 75 / 60）；未压缩或原样回退时为 null。
  final int? compressionQuality;
}

/// 图片压缩服务：按用户在设置中选择的固定档位，将高分辨率静态位图通过平台
/// 原生编码器转为 WebP。
///
/// 安全规则：
/// - 档位为 [MoyueImageCompressionPreset.original] 时原样返回；
/// - SVG、GIF（可能为动图）与动图 WebP 原样保留；
/// - 体积小于 [minCompressBytes]（80 KB）的小图原样保留；
/// - 若压缩后体积不小于原图（防膨胀），自动回退保留原图；
/// - 非支持平台（如 Windows/Web/测试环境未注入压缩器）平滑回退保留原图。
class ImageCompressionService {
  ImageCompressionService({NativeImageCompressor? compressor})
    // ignore: prefer_initializing_formals
    : _compressor = compressor;

  ImageCompressionService._singleton() : _compressor = null {
    MoyueDisplayPreferences.registerImageCompressionSync(updatePreset);
  }

  static final ImageCompressionService instance =
      ImageCompressionService._singleton();

  static bool get supported =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static const _channel = MethodChannel('com.moyue.application/system');

  /// 小于 80 KB 的图片继续有损压缩收益极小，直接原样保留。
  static const int minCompressBytes = 80 * 1024;

  static const Set<String> _compressibleExtensions = {
    'jpg',
    'jpeg',
    'png',
    'webp',
    'bmp',
    'heic',
    'heif',
    'avif',
  };

  final NativeImageCompressor? _compressor;

  MoyueImageCompressionPreset _preset = MoyueImageCompressionPreset.balanced;

  MoyueImageCompressionPreset get preset => _preset;

  void updatePreset(MoyueImageCompressionPreset preset) {
    _preset = preset;
  }

  /// 按当前档位压缩单张图片。
  Future<CompressedImageResult> compress({
    required Uint8List bytes,
    required String extension,
  }) async {
    final normalizedExt = _normalizeExtension(extension);
    final activePreset = _preset;
    final passthrough = CompressedImageResult(
      bytes: bytes,
      extension: normalizedExt,
    );

    if (!activePreset.enabled ||
        bytes.isEmpty ||
        bytes.length < minCompressBytes) {
      return passthrough;
    }

    if (!_shouldCompress(bytes, normalizedExt)) {
      return passthrough;
    }

    Uint8List? encoded;
    try {
      encoded = await _encodeWebp(
        bytes: bytes,
        quality: activePreset.quality,
        maxDimension: activePreset.maxDimension,
      );
    } on Object {
      return passthrough;
    }

    if (encoded == null ||
        encoded.isEmpty ||
        encoded.length >= bytes.length) {
      return passthrough;
    }

    return CompressedImageResult(
      bytes: encoded,
      extension: 'webp',
      compressionQuality: activePreset.quality,
    );
  }

  /// Disposable preview only. Keep the original CAS cover and exports intact.
  Future<Uint8List?> coverPreview(Uint8List bytes, String extension) async {
    if (bytes.length < minCompressBytes ||
        !_shouldCompress(bytes, _normalizeExtension(extension))) {
      return null;
    }
    try {
      final preview = await _encodeWebp(
        bytes: bytes,
        quality: 90,
        maxDimension: 480,
      );
      return preview != null &&
              preview.isNotEmpty &&
              preview.length < bytes.length &&
              preview.length <= 128 * 1024
          ? preview
          : null;
    } on Object {
      return null;
    }
  }

  Future<Uint8List?> _encodeWebp({
    required Uint8List bytes,
    required int quality,
    required int maxDimension,
  }) async {
    final custom = _compressor;
    if (custom != null) {
      return custom(
        bytes: bytes,
        quality: quality,
        maxDimension: maxDimension,
      );
    }
    if (!supported) {
      return null;
    }
    return _channel.invokeMethod<Uint8List>('compressImage', {
      'bytes': bytes,
      'quality': quality,
      'maxDimension': maxDimension,
    });
  }

  static bool _shouldCompress(Uint8List bytes, String ext) {
    if (ext == 'gif' || ext == 'svg' || ext == 'ico') return false;
    if (_isGif(bytes) || _isAnimatedWebp(bytes) || _looksLikeSvg(bytes)) {
      return false;
    }
    return _compressibleExtensions.contains(ext);
  }

  static String _normalizeExtension(String extension) {
    final cleaned = extension
        .trim()
        .toLowerCase()
        .replaceFirst(RegExp(r'^\.+'), '');
    return cleaned.isEmpty ? 'png' : cleaned;
  }

  static bool _isGif(Uint8List bytes) =>
      bytes.length >= 6 &&
      bytes[0] == 0x47 &&
      bytes[1] == 0x49 &&
      bytes[2] == 0x46 &&
      bytes[3] == 0x38;

  /// 检测 WebP 是否携带 VP8X 动画标志位（ANIM bit 0x02），避免把动图压成静图。
  static bool _isAnimatedWebp(Uint8List bytes) {
    if (bytes.length < 21) return false;
    final isWebp =
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50;
    if (!isWebp) return false;
    final isVp8x =
        bytes[12] == 0x56 &&
        bytes[13] == 0x50 &&
        bytes[14] == 0x38 &&
        bytes[15] == 0x58;
    if (!isVp8x) return false;
    return (bytes[20] & 0x02) != 0;
  }

  static bool _looksLikeSvg(Uint8List bytes) {
    final sampleLength = bytes.length < 256 ? bytes.length : 256;
    final prefix = String.fromCharCodes(bytes.sublist(0, sampleLength))
        .trimLeft()
        .toLowerCase();
    return prefix.startsWith('<svg') ||
        (prefix.startsWith('<?xml') && prefix.contains('<svg'));
  }

  /// 根据字节头嗅探图片真实扩展名，确保相同字节在 CAS 共享池中总是映射到
  /// 完全一致的 `blobs/<sha256>.<ext>` 路径，避免因文件名后缀不同产生重复副本。
  static String? sniffImageExtension(Uint8List bytes) =>
      switch (sniffImageMimeType(bytes)) {
        'image/webp' => 'webp',
        'image/png' => 'png',
        'image/jpeg' => 'jpg',
        'image/gif' => 'gif',
        'image/bmp' => 'bmp',
        'image/avif' => 'avif',
        'image/svg+xml' => 'svg',
        _ => null,
      };

  /// 根据字节头嗅探图片真实 MIME 类型，供 HTML/WebView 内联 data URI 使用。
  static String? sniffImageMimeType(Uint8List bytes) {
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45 &&
        bytes[10] == 0x42 &&
        bytes[11] == 0x50) {
      return 'image/webp';
    }
    if (bytes.length >= 8 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47 &&
        bytes[4] == 0x0D &&
        bytes[5] == 0x0A &&
        bytes[6] == 0x1A &&
        bytes[7] == 0x0A) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (_isGif(bytes)) return 'image/gif';
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return 'image/bmp';
    }
    if (bytes.length >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      if (brand == 'avif' || brand == 'avis') return 'image/avif';
    }
    if (_looksLikeSvg(bytes)) return 'image/svg+xml';
    return null;
  }
}
