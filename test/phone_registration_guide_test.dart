import 'dart:convert';
import 'dart:io' show HandshakeException;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:lce_music/controllers/auth_controller.dart';
import 'package:lce_music/core/api_client.dart';
import 'package:lce_music/services/cache_service.dart';
import 'package:lce_music/services/music_api.dart';
import 'package:lce_music/ui/pages/login_page.dart';

const _missingAccount = {
  'userid': null,
  'token': null,
  't1': null,
  'data': '该账号不存在',
  'status': 0,
  'error_code': 34182,
};
const _mobile = '13800000000';
const _code = '123456';
const _interruptedHandshake = HandshakeException(
  'Connection terminated during handshake',
);
const _urlLauncherChannel = MethodChannel('plugins.flutter.io/url_launcher');

http.Response _jsonResponse(Object payload, int statusCode) {
  return http.Response(
    jsonEncode(payload),
    statusCode,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  final phoneInput = find.byType(TextField).at(0);
  final codeInput = find.byType(TextField).at(1);
  final openRegistration = find.text('去酷狗官网注册');

  Future<void> showLogin(WidgetTester tester, MockClientHandler respond) async {
    final client = ApiClient(client: MockClient(respond));
    final api = MusicApi(client);
    final auth = AuthController(api, CacheService());
    addTearDown(client.close);
    addTearDown(auth.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: LoginPage(auth: auth, api: api),
      ),
    );
    await tester.enterText(phoneInput, _mobile);
  }

  Future<void> submitCode(WidgetTester tester) async {
    await tester.enterText(codeInput, _code);
    await tester.tap(find.text('登录'));
    await tester.pumpAndSettle();
  }

  void mockBrowser(Future<Object?> Function(MethodCall) handler) {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_urlLauncherChannel, handler);
    addTearDown(
      () => messenger.setMockMethodCallHandler(_urlLauncherChannel, null),
    );
  }

  testWidgets('登录收到 HTTP 错误时引导注册，外部打开后保留手机号并清空旧验证码', (tester) async {
    final launches = <MethodCall>[];
    mockBrowser((call) async {
      launches.add(call);
      return true;
    });
    await showLogin(tester, (request) async {
      expect(request.url.path, '/login/cellphone');
      return _jsonResponse(_missingAccount, 400);
    });
    await submitCode(tester);

    expect(find.text('账号尚未注册'), findsOneWidget);
    expect(find.text('复制错误信息'), findsNothing);
    expect(tester.widget<TextField>(phoneInput).controller!.text, _mobile);
    expect(launches, isEmpty);

    await tester.tap(openRegistration);
    await tester.pumpAndSettle();
    expect(launches.single.method, 'launch');
    expect(
      launches.single.arguments,
      containsPair('url', 'https://m.kugou.com/loginReg.php?act=login'),
    );
    expect(launches.single.arguments, containsPair('useWebView', false));
    expect(launches.single.arguments, containsPair('useSafariVC', false));
    expect(find.text('账号尚未注册'), findsNothing);
    expect(tester.widget<TextField>(phoneInput).controller!.text, _mobile);
    expect(tester.widget<TextField>(codeInput).controller!.text, isEmpty);
  });

  testWidgets('发码收到 HTTP 200 业务失败也提示注册，可取消并修改手机号', (tester) async {
    await showLogin(tester, (request) async {
      expect(request.url.path, '/captcha/sent');
      return _jsonResponse(_missingAccount, 200);
    });
    await tester.tap(find.text('获取验证码'));
    await tester.pumpAndSettle();

    expect(openRegistration, findsOneWidget);
    await tester.tap(find.text('返回登录'));
    await tester.pumpAndSettle();
    expect(openRegistration, findsNothing);
    expect(tester.widget<TextField>(phoneInput).controller!.text, _mobile);
    expect(find.text('获取验证码'), findsOneWidget);
  });

  testWidgets('验证码失效即使使用相同错误码，也显示普通登录错误', (tester) async {
    await showLogin(tester, (_) async {
      return _jsonResponse({..._missingAccount, 'data': '验证码已失效'}, 200);
    });
    await submitCode(tester);

    expect(openRegistration, findsNothing);
    expect(find.text('复制错误信息'), findsOneWidget);
    expect(
      tester.widget<SelectableText>(find.byType(SelectableText)).data,
      contains('验证码已失效'),
    );
  });

  test('手机号登录在 TLS 握手意外中断后可以重试成功', () async {
    var attempts = 0;
    final client = ApiClient(
      client: MockClient((request) async {
        expect(request.url.path, '/login/cellphone');
        expect(request.method, 'POST');
        expect(jsonDecode(request.body), {'mobile': _mobile, 'code': _code});
        if (++attempts == 1) throw _interruptedHandshake;
        return _jsonResponse({'status': 1, 'userid': '10', 'token': 'test'}, 200);
      }),
    );
    addTearDown(client.close);

    final result = await MusicApi(client).loginWithPhone(
      mobile: _mobile,
      code: _code,
    );

    expect(result.session?.userId, '10');
    expect(attempts, 2);
  });

  test('握手持续中断时返回网络提示并保留原始错误', () async {
    var attempts = 0;
    final client = ApiClient(
      client: MockClient((_) async {
        attempts++;
        throw _interruptedHandshake;
      }),
    );
    addTearDown(client.close);

    await expectLater(
      MusicApi(client).loginWithPhone(mobile: _mobile, code: _code),
      throwsA(
        isA<ApiException>().having(
          (error) => error.message,
          '错误信息',
          allOf(
            contains('请检查网络或代理'),
            contains(_interruptedHandshake.toString()),
          ),
        ),
      ),
    );

    expect(attempts, 3);
  });

  test('证书验证失败时直接返回原始握手错误', () async {
    const certificateError = HandshakeException('CERTIFICATE_VERIFY_FAILED');
    var attempts = 0;
    final client = ApiClient(
      client: MockClient((_) async {
        attempts++;
        throw certificateError;
      }),
    );
    addTearDown(client.close);

    await expectLater(
      MusicApi(client).loginWithPhone(mobile: _mobile, code: _code),
      throwsA(same(certificateError)),
    );
    expect(attempts, 1);
  });

  testWidgets('默认浏览器启动失败时可以重试，验证码在成功打开后才清除', (tester) async {
    var attempts = 0;
    mockBrowser((_) async => ++attempts == 2);
    await showLogin(tester, (_) async => _jsonResponse(_missingAccount, 200));
    await submitCode(tester);
    await tester.tap(openRegistration);
    await tester.pumpAndSettle();

    expect(find.text('无法打开浏览器，请重试。'), findsOneWidget);
    expect(tester.widget<TextField>(codeInput).controller!.text, _code);
    await tester.tap(openRegistration);
    await tester.pumpAndSettle();
    expect(openRegistration, findsNothing);
    expect(tester.widget<TextField>(codeInput).controller!.text, isEmpty);
  });

  test('手机号登录保留原有登录成功和多账号响应的解包方式', () async {
    var requiresSelection = true;
    final client = ApiClient(
      client: MockClient((request) async {
        if (requiresSelection) {
          return _jsonResponse({
            'data': {
              'status': 0,
              'errorCode': 34175,
              'accounts': [
                {'userId': '10', 'nickname': '测试账号'},
              ],
            },
          }, 200);
        }
        expect(jsonDecode(request.body)['userId'], '10');
        return _jsonResponse({
          'status': 1,
          'userid': '10',
          'token': 'test-token',
        }, 200);
      }),
    );
    addTearDown(client.close);
    final api = MusicApi(client);

    final selection = await api.loginWithPhone(mobile: _mobile, code: _code);
    expect(selection.requiresUserSelection, isTrue);
    expect(selection.accounts.single.userId, '10');
    requiresSelection = false;
    final signedIn = await api.loginWithPhone(
      mobile: _mobile,
      code: _code,
      userId: selection.accounts.single.userId,
    );
    expect(signedIn.session?.token, 'test-token');
  });
}
