import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

/// 前台请求的分阶段等待上限。校时、推送、后台轮询仍有各自的短时限。
abstract final class RequestTimeouts {
  static const connect = Duration(seconds: 15);
  static const read = Duration(seconds: 45);
  static const transfer = Duration(seconds: 90);
  static const generation = Duration(seconds: 150);
  // 群聊等操作可能在同一请求中等待两轮模型生成。
  static const chat = Duration(minutes: 4);

  // Web 的 XHR 在响应头到达前仍算连接阶段，需给足服务端处理时间。
  static BaseOptions defaults({String baseUrl = ''}) => BaseOptions(
        baseUrl: baseUrl,
        connectTimeout: kIsWeb ? read : connect,
        receiveTimeout: read,
      );

  static Options request({
    Duration wait = read,
    Duration connection = connect,
    Duration? send,
    Map<String, dynamic>? headers,
    String? contentType,
    ResponseType? responseType,
  }) =>
      Options(
        connectTimeout: kIsWeb ? wait : connection,
        receiveTimeout: wait,
        sendTimeout: send,
        headers: headers,
        contentType: contentType,
        responseType: responseType,
      );

  static bool isTimeout(Object error) =>
      error is DioException &&
      (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.sendTimeout);
}
