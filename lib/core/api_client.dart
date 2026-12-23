import 'dart:async';
import 'dart:convert';
import 'dart:io' show HandshakeException;

import 'package:http/http.dart' as http;

import '../config/app_config.dart';

class ApiException implements Exception {
  ApiException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() => 'ApiException($statusCode): $message';
}

class ApiClient {
  ApiClient({
    http.Client? client,
    this.requestTimeout = const Duration(seconds: 15),
  }) : _client = client ?? http.Client();

  final Duration requestTimeout;

  final http.Client _client;
  String? token;
  String? t1;
  String? sessionId;
  int _sessionGeneration = 0;
  int get sessionGeneration => _sessionGeneration;

  void clearSession() {
    _sessionGeneration++;
    token = null;
    t1 = null;
    sessionId = null;
  }

  // 覆盖连接和读取响应体。到期后中止底层传输，晚到的响应也不能更新会话。
  Future<http.Response> _request(
    String method,
    Uri uri, {
    required Map<String, String> headers,
    Map<String, Object?>? body,
    Duration? timeout,
  }) {
    final abort = Completer<void>();
    final request = http.AbortableRequest(
      method,
      uri,
      abortTrigger: abort.future,
    )..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    return _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(
          timeout ?? requestTimeout,
          onTimeout: () {
            abort.complete();
            throw ApiException('请求超时，请检查网络后重试');
          },
        );
  }

  Future<http.Response> _get(Uri uri, {required Map<String, String> headers}) =>
      _request('GET', uri, headers: headers);

  Future<dynamic> get(String path, [Map<String, Object?> query = const {}]) {
    return _sendWithRetry(
      () => _get(AppConfig.apiUri(path, query), headers: _headers),
    );
  }

  /// 直接请求外部 URI（不经过 AppConfig.apiUri），返回原始 JSON。
  /// 用于跨平台 API 调用（如网易云 API、酷狗搜索提示）。
  Future<dynamic> getRaw(
    Uri uri, {
    Map<String, String>? headers,
    bool unwrap = true,
  }) {
    return _sendWithRetry(
      () => _get(uri, headers: {'Accept': 'application/json', ...?headers}),
      unwrap: unwrap,
      updateSession: false,
    );
  }

  /// 直接请求外部 URI 并保留外层结构（不剥离 `data`）。
  ///
  /// 用于需要读取响应状态码/元数据的跨平台接口（如网易云 `/song/url`
  /// 的 `code` 与 `data`）。不附带酷狗 session 头，不会影响本应用登录态。
  Future<dynamic> getRawEnvelope(Uri uri, {Map<String, String>? headers}) {
    return getRaw(uri, headers: headers, unwrap: false);
  }

  /// GET 并保留响应外层结构（不剥离 `data`）。
  ///
  /// 分页接口（如 `/artist/albums`）的总数/总页数与列表同级，被
  /// [unwrapData] 剥离后就读取不到分页元数据。
  Future<dynamic> getEnvelope(
    String path, [
    Map<String, Object?> query = const {},
  ]) {
    return _sendWithRetry(
      () => _get(AppConfig.apiUri(path, query), headers: _headers),
      unwrap: false,
    );
  }

  Future<dynamic> post(
    String path, {
    Map<String, Object?> query = const {},
    Map<String, Object?>? body,
    Duration? timeout,
    bool unwrap = true,
    bool retry = true,
  }) {
    return _sendWithRetry(
      () => _request(
        'POST',
        AppConfig.apiUri(path, query),
        headers: _headers,
        body: body,
        timeout: timeout,
      ),
      unwrap: unwrap,
      maxRetries: retry ? 2 : 0,
    );
  }

  /// POST 并保留响应外层结构（不剥离 `data`）。
  ///
  /// 需要读取顶层 `status` / `error_code` 判断结果是否被服务端接受的接口用这个。
  Future<dynamic> postEnvelope(
    String path, {
    Map<String, Object?> query = const {},
    Map<String, Object?>? body,
    bool retry = true,
  }) {
    // 写入结果未知时不能重放。给服务端留足确认时间，同时避免无限期挂起。
    return post(
      path,
      query: query,
      body: body,
      unwrap: false,
      retry: retry,
      timeout: retry ? null : const Duration(seconds: 60),
    );
  }

  Map<String, String> get _headers {
    final headers = <String, String>{
      'Accept': 'application/json',
      'Content-Type': 'application/json',
    };

    if (token case final value? when value.isNotEmpty) {
      headers['X-Kg-Session-Id'] = value;
    }
    if (t1 case final value? when value.isNotEmpty) {
      headers['t1'] = value;
    }
    if (sessionId case final value? when value.isNotEmpty) {
      headers['X-Kg-Session-Id'] = value;
    }

    return headers;
  }

  /// 带自动重试的请求发送。
  ///
  /// 允许重试时，对连接异常、握手中断和 5xx 响应执行有限重试。
  /// 其他错误（如 4xx、格式异常）不重试，直接抛出。
  Future<dynamic> _sendWithRetry(
    Future<http.Response> Function() request, {
    int maxRetries = 2,
    bool unwrap = true,
    bool updateSession = true,
  }) async {
    final generation = _sessionGeneration;
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      if (updateSession && generation != _sessionGeneration) {
        throw ApiException('会话已切换');
      }
      try {
        final response = await request();
        if (updateSession && generation != _sessionGeneration) {
          throw ApiException('会话已切换');
        }
        if (response.statusCode < 500 || attempt == maxRetries) {
          return await _processResponse(
            response,
            unwrap: unwrap,
            updateSession: updateSession,
          );
        }
      } on HandshakeException catch (error) {
        // 仅在握手被意外关闭时重试。证书校验等其他错误保留原样。
        if (error.message != 'Connection terminated during handshake') rethrow;
        if (attempt == maxRetries) {
          throw ApiException('与服务器建立安全连接时中断，请检查网络或代理后重试。\n$error');
        }
      } on http.ClientException {
        if (attempt == maxRetries) rethrow;
      }
      await Future<void>.delayed(Duration(milliseconds: 500 * (1 << attempt)));
    }
    // 理论上不会到达这里，但为了保证编译器认为有返回值
    throw ApiException('请求失败，已重试 $maxRetries 次');
  }

  /// 处理响应：更新 sessionId、校验状态码、解码 JSON。
  Future<dynamic> _processResponse(
    http.Response response, {
    bool unwrap = true,
    bool updateSession = true,
  }) {
    final responseSessionId = updateSession
        ? response.headers['x-kg-session-id']
        : null;
    if (responseSessionId != null && responseSessionId.isNotEmpty) {
      sessionId = responseSessionId;
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw ApiException(response.body, statusCode: response.statusCode);
    }
    if (response.body.trim().isEmpty) {
      return Future.value(null);
    }
    try {
      final decoded = jsonDecode(response.body);
      return Future.value(unwrap ? unwrapData(decoded) : decoded);
    } on FormatException {
      return Future.value(response.body);
    }
  }

  void close() => _client.close();
}

dynamic unwrapData(dynamic json) {
  if (json is Map<String, dynamic>) {
    final data = json['data'];
    if (data != null) {
      return data;
    }
  }
  return json;
}
