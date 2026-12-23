import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../services/cover_service.dart';
import '../../services/netease_image_provider.dart';

/// 为播放背景一次性生成小尺寸模糊图，复用 Flutter 图片缓存及其内存回收机制。
class BakedCoverImage extends ImageProvider<BakedCoverImage> {
  const BakedCoverImage({required this.url, required this.blurSigma});

  final String url;
  final double blurSigma;

  static const pixels = 360;

  @override
  Future<BakedCoverImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture(this);

  @override
  ImageStreamCompleter loadImage(
    BakedCoverImage key,
    ImageDecoderCallback decode,
  ) => OneFrameImageStreamCompleter(key._bake());

  Future<ImageInfo> _bake() async {
    final resolved = CoverService.sized(url, pixels / 2) ?? url;
    final ImageProvider source = CoverService.isNeteaseImage(resolved)
        ? NeteaseImageProvider(resolved)
        : ResizeImage(NetworkImage(resolved), width: pixels, height: pixels);
    final original = await _firstFrame(source);
    try {
      final image = original.image;
      final recorder = ui.PictureRecorder();
      final paint = Paint()
        ..imageFilter = ui.ImageFilter.blur(
          sigmaX: blurSigma,
          sigmaY: blurSigma,
          tileMode: TileMode.clamp,
        );
      Canvas(recorder).drawImage(image, Offset.zero, paint);
      final picture = recorder.endRecording();
      try {
        return ImageInfo(
          image: await picture.toImage(image.width, image.height),
        );
      } finally {
        picture.dispose();
      }
    } finally {
      original.dispose();
    }
  }

  static Future<ImageInfo> _firstFrame(ImageProvider source) async {
    final stream = source.resolve(ImageConfiguration.empty);
    final frame = Completer<ImageInfo>();
    final listener = ImageStreamListener(
      (image, _) {
        if (frame.isCompleted) {
          image.dispose();
        } else {
          frame.complete(image);
        }
      },
      onError: (error, stack) {
        if (!frame.isCompleted) frame.completeError(error, stack);
      },
    );
    stream.addListener(listener);
    try {
      return await frame.future;
    } finally {
      stream.removeListener(listener);
    }
  }

  @override
  bool operator ==(Object other) =>
      other is BakedCoverImage &&
      url == other.url &&
      blurSigma == other.blurSigma;

  @override
  int get hashCode => Object.hash(url, blurSigma);
}
