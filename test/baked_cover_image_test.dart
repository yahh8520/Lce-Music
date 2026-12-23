import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lce_music/ui/widgets/baked_cover_image.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('同封面同模糊半径复用一次渲染，半径变化时重新生成背景', () async {
    const url = 'https://example.invalid/lce/cover.jpg';
    final source = ResizeImage(
      const NetworkImage(url),
      width: BakedCoverImage.pixels,
      height: BakedCoverImage.pixels,
    );
    final cache = PaintingBinding.instance.imageCache;
    final sourceKey = await source.obtainKey(ImageConfiguration.empty);
    final frame = await createTestImage(width: 32, height: 32);
    cache.putIfAbsent(
      sourceKey,
      () => OneFrameImageStreamCompleter(Future.value(ImageInfo(image: frame))),
    );
    const small = BakedCoverImage(url: url, blurSigma: 9);
    const large = BakedCoverImage(url: url, blurSigma: 6);
    addTearDown(() {
      for (final key in [sourceKey, small, large]) {
        cache.evict(key);
      }
    });
    final stream = small.resolve(ImageConfiguration.empty);
    final result = Completer<ImageInfo>();
    final listener = ImageStreamListener(
      (image, _) => result.complete(image),
      onError: result.completeError,
    );
    stream.addListener(listener);
    final image = await result.future;
    expect(image.image.width, 32);
    expect(image.image.height, 32);
    image.dispose();
    stream.removeListener(listener);
    final repeat = BakedCoverImage(
      url: url,
      blurSigma: 9,
    ).resolve(ImageConfiguration.empty);
    expect(repeat.completer, same(stream.completer));
    expect(cache.containsKey(large), isFalse);
  });
}
