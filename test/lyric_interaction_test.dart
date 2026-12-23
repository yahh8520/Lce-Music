import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_lyric/flutter_lyric.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/controllers/player_controller.dart';
import 'package:lce_music/controllers/theme_controller.dart';
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/models/music_models.dart';
import 'package:lce_music/services/cache_service.dart';
import 'package:lce_music/services/music_api.dart';
import 'package:lce_music/services/music_audio_handler.dart';
import 'package:lce_music/ui/pages/player_page.dart';
import 'package:lce_music/ui/widgets/blurred_lyric_view.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _AudioHandler extends MusicAudioHandler {
  @override
  Future<void> seek(Duration position) async {}
}

class _Player extends PlayerController {
  _Player(MusicApi api) : super(api, _AudioHandler());

  void refresh() => notifyListeners();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channels = [
    'com.ryanheise.just_audio.methods',
    'com.ryanheise.audio_service.client.methods',
    'com.ryanheise.audio_service.handler.methods',
    'kgka_music_hl/audio_effects',
    'kgka_music_hl/super_lyric',
    'kgka_music_hl/bluetooth_lyrics',
    'kgka_music_hl/desktop_lyrics',
  ];

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    for (final name in channels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), (call) async {
            if (name == 'com.ryanheise.just_audio.methods') {
              return call.method == 'init'
                  ? {'id': 'player-interaction-test'}
                  : {};
            }
            if (call.method == 'checkPermission') return true;
            if (name == 'kgka_music_hl/super_lyric') return true;
            return null;
          });
    }
  });

  tearDown(() {
    for (final name in channels) {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(MethodChannel(name), null);
    }
  });

  Future<_Player> openPlayer(
    WidgetTester tester, {
    Size size = const Size(412, 915),
    bool carMode = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final theme = ThemeController();
    await theme.setCarModeEnabled(carMode);
    final client = ApiClient();
    final api = MusicApi(client);
    final auth = AuthController(api, CacheService());
    final player = _Player(api);
    await player.settingsRestored;
    player.currentSong = Song(
      id: 'song',
      title: '测试',
      artist: '歌手',
      hash: 'test',
    );
    player.duration = const Duration(minutes: 3);
    player.lyrics = List.generate(
      60,
      (i) => LyricLine(
        time: Duration(seconds: i * 3),
        text: 'Line $i',
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerPage(player: player, auth: auth),
      ),
    );
    await tester.pumpAndSettle();
    addTearDown(() {
      player.dispose();
      auth.dispose();
      theme.dispose();
      client.close();
    });
    return player;
  }

  Future<void> swipe(WidgetTester tester, double dx) async {
    await tester.drag(find.byType(PageView).first, Offset(dx, 0));
    await tester.pumpAndSettle();
  }

  final view = find.byType(BlurredLyricView);
  for (final (size, car) in [
    (const Size(320, 568), false),
    (const Size(740, 320), false),
    (const Size(740, 320), true),
  ]) {
    testWidgets('小屏播放按键与实际音质提示可见 $size 车机 $car', (tester) async {
      final player = await openPlayer(tester, size: size, carMode: car);
      player.audioQuality = AudioQuality.lossless;
      player.currentActualQualityLabel = '320K';
      player.qualityAdjustmentNote = '移动网络自动调整';
      expect(find.byTooltip('播放').hitTestable(), findsOneWidget);
      expect(find.byTooltip('下一首').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      final summary = find.text('FLAC → 320K');
      await tester.ensureVisible(summary);
      await tester.pumpAndSettle();
      await tester.tap(summary);
      await tester.pump(const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
      expect(find.textContaining('当前实际音质 320K'), findsOneWidget);
      expect(find.textContaining('移动网络自动调整'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('重复时间戳切页和点击歌词时保持同一个播放行', (tester) async {
    final player = await openPlayer(tester);
    player.lyrics = const [
      LyricLine(time: Duration.zero, text: '第一句'),
      LyricLine(time: Duration(seconds: 3), text: '同刻前句'),
      LyricLine(time: Duration(seconds: 3), text: '同刻末句'),
    ];
    await player.seek(const Duration(seconds: 3));
    await tester.pumpAndSettle();
    expect(find.text('同刻末句', findRichText: true), findsOneWidget);
    await swipe(tester, -340);
    final controller = tester.widget<BlurredLyricView>(view).controller;
    expect(controller.activeIndexNotifiter.value, 2);
    controller.notifyEvent(LyricEvent.tapLine, 1);
    await tester.pumpAndSettle();
    expect(controller.activeIndexNotifiter.value, 2);
  });

  testWidgets('暂停时调整补偿，封面和歌词页同步换行且不改变播放进度', (tester) async {
    final player = await openPlayer(tester);
    const position = Duration(milliseconds: 30100);
    await player.seek(position);
    await tester.pumpAndSettle();
    expect(find.text('Line 10', findRichText: true), findsOneWidget);
    player.previewLyricOffset(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('Line 9', findRichText: true), findsOneWidget);
    await swipe(tester, -340);
    final controller = tester.widget<BlurredLyricView>(view).controller;
    expect(controller.activeIndexNotifiter.value, 9);
    player.previewLyricOffset(Duration.zero);
    await tester.pumpAndSettle();
    expect(controller.activeIndexNotifiter.value, 10);
    expect(player.position, position);
    expect(player.isPlaying, isFalse);
  });

  testWidgets('暂停时切页、跳转和返回封面都同步当前歌词', (tester) async {
    final player = await openPlayer(tester);
    await player.seek(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    await swipe(tester, -340);
    final controller = tester.widget<BlurredLyricView>(view).controller;
    expect(controller.activeIndexNotifiter.value, 20);
    await player.seek(const Duration(seconds: 30));
    await tester.pumpAndSettle();
    expect(controller.activeIndexNotifiter.value, 10);
    await swipe(tester, 340);
    expect(find.text('Line 10', findRichText: true), findsOneWidget);
    expect(player.isPlaying, isFalse);
  });
  testWidgets('暂停浏览不回弹，点击选中时间立即跳转并保持暂停', (tester) async {
    final player = await openPlayer(tester);
    player.previewLyricOffset(const Duration(milliseconds: 500));
    await player.seek(const Duration(seconds: 61));
    await swipe(tester, -340);
    final controller = tester.widget<BlurredLyricView>(view).controller;
    await tester.drag(view, const Offset(0, -210));
    await tester.pumpAndSettle();
    final selected = controller.selectedIndexNotifier.value;
    expect(selected, greaterThan(20));
    await tester.pump(const Duration(seconds: 6));
    await tester.pumpAndSettle();
    expect(controller.selectedIndexNotifier.value, selected);
    expect(controller.activeIndexNotifiter.value, 20);
    expect(player.position, const Duration(seconds: 61));
    expect(find.byTooltip('播放').hitTestable(), findsOneWidget);
    final jump = find.byTooltip(
      '跳转到 ${formatDuration(Duration(seconds: selected * 3, milliseconds: 500))}',
    );
    expect(jump, findsOneWidget);
    await tester.tap(jump);
    await tester.pumpAndSettle();
    expect(controller.isSelectingNotifier.value, isFalse);
    expect(controller.activeIndexNotifiter.value, selected);
    expect(player.position, Duration(seconds: selected * 3, milliseconds: 500));
    expect(player.isPlaying, isFalse);
  });

  testWidgets('点歌词文字跳转、点右侧空白切换控件不误跳、回到当前只移动视口', (tester) async {
    final player = await openPlayer(tester);
    await player.seek(const Duration(seconds: 60));
    await swipe(tester, -340);
    final controller = tester.widget<BlurredLyricView>(view).controller;
    await tester.drag(view, const Offset(0, 220));
    await tester.pumpAndSettle();
    final revision = player.seekRevision;
    await tester.tap(find.byTooltip('回到当前歌词'));
    await tester.pumpAndSettle();
    expect(player.seekRevision, revision);
    expect(controller.isSelectingNotifier.value, isFalse);

    // 点击右侧空白区切换底部控件显隐，不触发误跳转。
    final rect = tester.getRect(view);
    final rightEmpty = Offset(rect.right - 16, rect.top + rect.height * 0.43);
    await tester.tapAt(rightEmpty);
    await tester.pumpAndSettle();
    expect(player.seekRevision, revision);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byTooltip('调整歌词字号'),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      0.0,
    );
    await tester.tapAt(rightEmpty);
    await tester.pumpAndSettle();
    expect(player.seekRevision, revision);
    expect(
      tester
          .widget<AnimatedOpacity>(
            find
                .ancestor(
                  of: find.byTooltip('调整歌词字号'),
                  matching: find.byType(AnimatedOpacity),
                )
                .first,
          )
          .opacity,
      1.0,
    );

    await tester.tap(find.byTooltip('调整歌词字号'));
    await tester.pumpAndSettle();
    await tester.tapAt(Offset(rect.left + 48, rect.top + rect.height * 0.43));
    await tester.pumpAndSettle();
    expect(player.seekRevision, revision);
    expect(find.byTooltip('缩小歌词'), findsNothing);
    await tester.drag(view, const Offset(0, -180));
    await tester.pumpAndSettle();
    final target = controller.selectedIndexNotifier.value;
    await tester.tapAt(Offset(rect.left + 48, rect.top + rect.height * 0.43));
    await tester.pumpAndSettle();
    expect(player.seekRevision, revision + 1);
    expect(player.position, Duration(seconds: target * 3));
    expect(controller.isSelectingNotifier.value, isFalse);
  });

  testWidgets('车机歌词跳转叠加补偿，负值不越过开头', (tester) async {
    final player = await openPlayer(
      tester,
      size: const Size(1280, 720),
      carMode: true,
    );
    player.previewLyricOffset(const Duration(milliseconds: 500));
    await player.seek(const Duration(seconds: 16));
    await tester.pumpAndSettle();
    final controller = tester
        .widget<LyricView>(find.byType(LyricView))
        .controller;
    controller.notifyEvent(LyricEvent.tapLine, 10);
    await tester.pumpAndSettle();
    expect(player.position, const Duration(milliseconds: 30500));
    player.previewLyricOffset(const Duration(milliseconds: -500));
    controller.notifyEvent(LyricEvent.tapLine, 0);
    await tester.pumpAndSettle();
    expect(player.position, Duration.zero);
  });

  for (final tapBlank in [false, true]) {
    testWidgets('播放中浏览继续更新当前行，停止浏览后恢复跟随（点击空白 $tapBlank）', (tester) async {
      final player = await openPlayer(tester);
      await player.seek(const Duration(seconds: 60));
      await swipe(tester, -340);
      final controller = tester.widget<BlurredLyricView>(view).controller;
      player.isPlaying = true;
      await player.seek(const Duration(seconds: 60));
      await tester.pump();
      await tester.drag(view, const Offset(0, 230));
      await tester.pump(const Duration(milliseconds: 500));
      player.position = const Duration(seconds: 66);
      await tester.pump(const Duration(milliseconds: 500));
      expect(controller.isSelectingNotifier.value, isTrue);
      expect(controller.activeIndexNotifiter.value, 22);
      expect(controller.selectedIndexNotifier.value, isNot(22));
      if (tapBlank) {
        final rect = tester.getRect(view);
        final revision = player.seekRevision;
        await tester.tapAt(
          Offset(rect.right - 18, rect.top + rect.height * .23),
        );
        await tester.pump();
        expect(player.seekRevision, revision);
      }
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(seconds: 1));
      expect(controller.isSelectingNotifier.value, isFalse);
      expect(controller.selectedIndexNotifier.value, 22);
      player.isPlaying = false;
      await player.seek(const Duration(seconds: 66));
      await tester.pumpAndSettle();
    });
  }

  testWidgets('拖动歌词期间后台刷新歌词后废弃旧手势，自动跟随保持有效', (tester) async {
    final player = await openPlayer(tester);
    await player.seek(const Duration(seconds: 75));
    await swipe(tester, -340);
    final controller = tester.widget<BlurredLyricView>(view).controller;
    player.isPlaying = true;
    await player.seek(const Duration(seconds: 75));
    await tester.pump();

    final gesture = await tester.startGesture(tester.getCenter(view));
    await gesture.moveBy(const Offset(0, -180));
    await tester.pump();
    expect(controller.isSelectingNotifier.value, isTrue);

    // 模拟后台静默刷新替换歌词列表
    player.lyrics = List.generate(
      60,
      (i) => LyricLine(
        time: Duration(seconds: i * 3),
        text: 'Refreshed Line $i',
      ),
    );
    player.refresh();
    await tester.pump();

    // 旧手势继续移动并抬手，不能再次写入无效偏移
    await gesture.moveBy(const Offset(0, -120));
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 500));

    expect(controller.isSelectingNotifier.value, isFalse);
    final state = tester.state(view) as dynamic;
    final scrollBefore = state.scrollYNotifier.value as double;
    player.position = const Duration(seconds: 120);
    await tester.pump(const Duration(milliseconds: 600));
    await tester.pump(const Duration(milliseconds: 600));
    expect(controller.activeIndexNotifiter.value, 40);
    expect(state.scrollYNotifier.value as double, greaterThan(scrollBefore));

    player.isPlaying = false;
    await player.seek(const Duration(seconds: 120));
    await tester.pumpAndSettle();
  });

  testWidgets('暂停浏览时连续缩放字号保持阅读句不漂移，末尾缩小时不越界，读屏语义可见', (tester) async {
    final semantics = tester.ensureSemantics();
    try {
      final player = await openPlayer(tester);
      await player.seek(const Duration(seconds: 120));
      await swipe(tester, -340);
      final controller = tester.widget<BlurredLyricView>(view).controller;
      expect(find.bySemanticsLabel(RegExp('当前歌词：Line 40')), findsOneWidget);

      await tester.drag(view, const Offset(0, -180));
      await tester.pumpAndSettle();
      final initialSelected = controller.selectedIndexNotifier.value;
      expect(initialSelected, greaterThan(40));
      expect(
        find.bySemanticsLabel(RegExp('已定位歌词：Line $initialSelected')),
        findsOneWidget,
      );

      await tester.tap(find.byTooltip('调整歌词字号'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 5; i++) {
        await tester.tap(find.byTooltip('放大歌词'));
        await tester.pumpAndSettle();
      }
      expect(controller.isSelectingNotifier.value, isTrue);
      expect(controller.selectedIndexNotifier.value, initialSelected);

      // 滑到末尾再连续缩小字号，不应漂移越界
      await tester.tap(find.byTooltip('调整歌词字号'));
      await tester.pumpAndSettle();
      await tester.drag(view, const Offset(0, -2400));
      await tester.pumpAndSettle();
      final nearEndSelected = controller.selectedIndexNotifier.value;
      await tester.tap(find.byTooltip('调整歌词字号'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 4; i++) {
        await tester.tap(find.byTooltip('缩小歌词'));
        await tester.pumpAndSettle();
      }
      expect(controller.selectedIndexNotifier.value, nearEndSelected);
    } finally {
      semantics.dispose();
    }
  });

  testWidgets('播放无翻译歌曲后再播有翻译歌曲，翻译开关记忆不丢失且可持久化', (tester) async {
    final translatedLyrics = List.generate(
      10,
      (i) => LyricLine(
        time: Duration(seconds: i * 3),
        text: 'Line $i',
        translation: '翻译 $i',
      ),
    );
    final plainLyrics = List.generate(
      10,
      (i) => LyricLine(
        time: Duration(seconds: i * 3),
        text: 'Plain $i',
      ),
    );

    final player = await openPlayer(tester, size: const Size(360, 784));
    player.lyrics = translatedLyrics;
    player.refresh();
    await tester.pumpAndSettle();
    await swipe(tester, -340);

    expect(find.byTooltip('切换歌词模式（当前：歌词 + 翻译）'), findsOneWidget);

    // 切到加载中空歌词，再切到无翻译歌曲
    player.lyrics = const [];
    player.refresh();
    await tester.pumpAndSettle();
    player.currentSong = Song(
      id: 'song2',
      title: '纯歌词歌曲',
      artist: '歌手',
      hash: 'plain',
    );
    player.lyrics = plainLyrics;
    player.refresh();
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换歌词模式（当前：歌词 + 翻译）'), findsNothing);

    // 再切回有翻译的歌曲：应自动恢复“歌词 + 翻译”
    player.currentSong = Song(
      id: 'song3',
      title: '翻译歌曲',
      artist: '歌手',
      hash: 'trans2',
    );
    player.lyrics = translatedLyrics;
    player.refresh();
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换歌词模式（当前：歌词 + 翻译）'), findsOneWidget);
    final controller = tester.widget<BlurredLyricView>(view).controller;
    expect(controller.lyricNotifier.value?.lines.first.translation, '翻译 0');

    // 用户主动关闭翻译 -> 经无翻译歌曲切回后仍保持“仅歌词”，并持久化
    await tester.tap(find.byTooltip('切换歌词模式（当前：歌词 + 翻译）'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换歌词模式（当前：仅歌词）'), findsOneWidget);

    player.lyrics = plainLyrics;
    player.refresh();
    await tester.pumpAndSettle();
    player.lyrics = translatedLyrics;
    player.refresh();
    await tester.pumpAndSettle();
    expect(find.byTooltip('切换歌词模式（当前：仅歌词）'), findsOneWidget);
    expect(controller.lyricNotifier.value?.lines.first.translation, isNull);

    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('settings.lyric_display_mode'), 'lyricsOnly');
  });
}
