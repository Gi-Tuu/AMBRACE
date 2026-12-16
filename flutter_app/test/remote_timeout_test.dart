import 'dart:convert';
import 'dart:typed_data';

import 'package:ai_companion/features/auth/login_screen.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/models/character.dart';
import 'package:ai_companion/providers/chat_provider.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/services/server_identity.dart';
import 'package:ai_companion/services/websocket_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api_adapter.dart';
import 'support/porch_platform.dart';

class _Socket extends WebSocketService {
  final sent = <Map<String, dynamic>>[];

  @override
  bool get hasChannel => true;

  @override
  void connect(String baseUrl, int sessionId,
      {String token = '', MessageCallback? onMessage}) {}

  @override
  void send(Map<String, dynamic> data) => sent.add(data);
}

void main() {
  const url = 'https://test.invalid';
  const streamPath = '/api/v1/chat/sessions/7/messages/stream';
  final client = ApiClient();
  late FakeApiAdapter api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    api = FakeApiAdapter();
    final previous = client.dio.httpClientAdapter;
    client.dio.httpClientAdapter = api;
    client.configure(baseUrl: url);
    addTearDown(() {
      client.dio.httpClientAdapter = previous;
      client.clearAuth();
    });
  });

  testWidgets('editing the address cancels a pending auto check',
      (tester) async {
    installPorchPlatform();
    SharedPreferences.setMockInitialValues({'server_url': url});
    final requests = <RequestOptions>[];
    final dio = Dio();
    addTearDown(() => dio.close(force: true));
    dio.interceptors.add(InterceptorsWrapper(onRequest: (req, handler) {
      requests.add(req);
      if (requests.length == 1) {
        req.cancelToken!.whenCancel.then((error) => handler.reject(error));
      } else {
        handler.resolve(Response(requestOptions: req, statusCode: 200));
      }
    }));
    const locale = Locale('zh');
    final l10n = lookupAppLocalizations(locale);
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => SettingsProvider(),
      child: MaterialApp(
        locale: locale,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LoginScreen(client: dio),
      ),
    ));
    await tester.pumpAndSettle();
    sendPorchMessage('ledger');
    await tester.pumpAndSettle();
    expect(requests.single.connectTimeout, const Duration(seconds: 15));
    expect(requests.single.receiveTimeout, const Duration(seconds: 45));
    await tester.enterText(find.widgetWithText(TextField, l10n.serverAddress),
        'https://new.invalid');
    await tester.pumpAndSettle();
    expect(requests.single.cancelToken!.isCancelled, isTrue);
    final check = find.text(l10n.testConnection);
    await tester.ensureVisible(check);
    await tester.tap(check);
    await tester.pumpAndSettle();
    expect(requests.last.uri.host, 'new.invalid');
    expect(find.text(l10n.connectSuccess), findsOneWidget);
  });

  test('pairing and regular reads share the foreground limits', () async {
    final requests = <RequestOptions>[];
    ResponseBody capture(RequestOptions request) {
      requests.add(request);
      return FakeApiAdapter.body({'characters': []});
    }

    api.handle('POST', '/api/v1/system/identity/pair-start', capture);
    api.handle('GET', '/api/v1/characters', capture);
    final identity = ServerIdentity(
        newDio: (options) => Dio(options)..httpClientAdapter = api);
    await identity.pair('A2B3C4D5E6F7', url);
    await client.getCharacters();
    expect(requests, hasLength(2));
    for (final request in requests) {
      expect(request.connectTimeout, const Duration(seconds: 15));
      expect(request.receiveTimeout, const Duration(seconds: 45));
    }
  });

  test('model waits and uploads have separate budgets; no group replay',
      () async {
    final requests = <RequestOptions>[];
    ResponseBody capture(RequestOptions request) {
      requests.add(request);
      return FakeApiAdapter.body({});
    }

    api.handle('POST', '/api/v1/chat/sessions/7/image', capture);
    api.handle('POST', '/api/v1/characters/1/generate-greeting', capture);
    api.handle('POST', '/api/v1/chat-groups/5/messages', (request) {
      requests.add(request);
      throw DioException(
          requestOptions: request, type: DioExceptionType.receiveTimeout);
    });
    await client.uploadChatImage(
        7, MultipartFile.fromBytes([1], filename: 'a'));
    await client.generateGreeting(1);
    await expectLater(
        client.sendChatGroupMessage(5, 'hi'), throwsA(isA<DioException>()));
    expect(requests, hasLength(3));
    expect(requests[0].sendTimeout, const Duration(seconds: 90));
    expect(requests[0].receiveTimeout, const Duration(minutes: 4));
    expect(requests[1].receiveTimeout, const Duration(seconds: 150));
    expect(requests[2].receiveTimeout, const Duration(minutes: 4));
  });

  Future<ChatProvider> start(_Socket socket) async {
    api.json('GET', '/api/v1/system/health', {'status': 'ok'});
    api.json('POST', '/api/v1/chat/sessions', {'id': 7, 'character_id': 1});
    api.json('GET', '/api/v1/chat/sessions/7/messages', {'messages': []});
    final chat = ChatProvider(wsService: socket)
      ..setCharacter(AICharacter(id: 1, name: 'Test'));
    addTearDown(chat.dispose);
    await chat.startSession();
    expect(chat.sessionId, 7);
    return chat;
  }

  test('pre-upload connection failure falls back once', () async {
    final socket = _Socket();
    final chat = await start(socket);
    api.handle('POST', streamPath, (request) {
      throw DioException(
          requestOptions: request, type: DioExceptionType.connectionTimeout);
    });
    await chat.sendMessage('once');
    expect(socket.sent.single['content'], 'once');
    expect(chat.isStreaming, isFalse);
  });

  test('lost headers after upload do not replay the message', () async {
    final socket = _Socket();
    final chat = await start(socket);
    api.handle('POST', streamPath, (request) {
      request.onSendProgress!(8, 8);
      throw DioException(
          requestOptions: request, type: DioExceptionType.connectionError);
    });
    await chat.sendMessage('once');
    expect(socket.sent, isEmpty);
    expect(chat.isTyping, isFalse);
    expect(chat.error, isNotNull);
  });

  test('an interrupted SSE keeps confirmed blocks without replay', () async {
    final socket = _Socket();
    final chat = await start(socket);
    late RequestOptions post;
    Stream<Uint8List> interrupted() async* {
      for (final event in ['user_message', 'block']) {
        final payload = jsonEncode({
          'type': event,
          'id': event == 'block' ? 2 : 1,
          'session_id': 7,
          'sender_type': event == 'block' ? 'ai' : 'user',
          'content': event == 'block' ? 'confirmed' : 'once',
          'created_at': '2026-12-12T00:00:00Z',
        });
        yield Uint8List.fromList(utf8.encode('data: $payload\n\n'));
      }
      throw DioException(
          requestOptions: post, type: DioExceptionType.connectionError);
    }

    api.handle('POST', streamPath, (request) {
      post = request;
      return ResponseBody(interrupted(), 200);
    });
    await chat.sendMessage('once');
    expect(post.receiveTimeout, const Duration(seconds: 150));
    expect(socket.sent, isEmpty);
    expect(chat.messages.map((message) => message.id), unorderedEquals([1, 2]));
    expect(chat.isStreaming, isFalse);
    expect(chat.isTyping, isFalse);
  });
}
