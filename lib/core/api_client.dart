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
  ApiClient({http.Client? client}) : _client = client ?? http.Client();

  final http.Client _client;
  String? token;
  String? t1;
  String? sessionId;

  Future<dynamic> get(String path, [Map<String, Object?> query = const {}]) {
    return _sendWithRetry(
      () => _client.get(AppConfig.apiUri(path, query), headers: _headers),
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
      () => _client.get(
        uri,
        headers: {'Accept': 'application/json', ...?headers},
      ),
      unwrap: unwrap,
    );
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
      () => _client.get(AppConfig.apiUri(path, query), headers: _headers),
      unwrap: false,
    );
  }

  Future<dynamic> post(
    String path, {
    Map<String, Object?> query = const {},
    Map<String, Object?>? body,
    bool unwrap = true,
  }) {
    return _sendWithRetry(
      () => _client.post(
        AppConfig.apiUri(path, query),
        headers: _headers,
        body: body == null ? null : jsonEncode(body),
      ),
      unwrap: unwrap,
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
  /// 对连接异常、TLS 握手中途断开及 5xx 响应执行有限重试。
  Future<dynamic> _sendWithRetry(
    Future<http.Response> Function() request, {
    int maxRetries = 2,
    bool unwrap = true,
  }) async {
    for (var attempt = 0; attempt <= maxRetries; attempt++) {
      try {
        final response = await request();
        if (response.statusCode < 500 || attempt == maxRetries) {
          return await _processResponse(response, unwrap: unwrap);
        }
      } on HandshakeException catch (error) {
        // 仅在握手被意外关闭时重试。证书校验等其他错误保留原样。
        if (error.message != 'Connection terminated during handshake') rethrow;
        if (attempt == maxRetries) {
          throw ApiException(
            '与服务器建立安全连接时中断，请检查网络或代理后重试。\n$error',
          );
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
  }) {
    final responseSessionId = response.headers['x-kg-session-id'];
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
