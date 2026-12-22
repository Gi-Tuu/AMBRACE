import 'dart:async';
import 'dart:typed_data';

import 'package:ai_companion/features/chat/chat_group_chat_screen.dart';
import 'package:ai_companion/l10n/app_localizations.dart';
import 'package:ai_companion/providers/settings_provider.dart';
import 'package:ai_companion/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_api_adapter.dart';

Map<String, dynamic> message(int id, String content, {int? character = 1}) => {
      'id': id,
      'sender_type': character == null ? 'user' : 'ai',
      'character_id': character,
      'sender_name': character == null ? 'Reader' : 'Speaker $character',
      'content': content,
      'created_at': '2026-12-12T00:00:00',
    };

class _PendingApi extends FakeApiAdapter {
  final _gates = <String, Completer<void>>{};

  Completer<void> defer(String method, String path, Object data) {
    json(method, path, data);
    return _gates[method] = Completer<void>();
  }

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final gate = _gates.remove(options.method);
    final response = await super.fetch(options, requestStream, cancelFuture);
    if (gate != null) await gate.future;
    return response;
  }
}

void main() {
  const path = '/api/v1/chat-groups/5/messages';
  final client = ApiClient();
  late _PendingApi api;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    api = _PendingApi();
    final previous = client.dio.httpClientAdapter;
    client.dio.httpClientAdapter = api;
    client.configure(baseUrl: 'https://test.invalid');
    addTearDown(() {
      client.dio.httpClientAdapter = previous;
      client.clearAuth();
    });
  });

  Future<void> open(WidgetTester tester) async {
    await tester.pumpWidget(ChangeNotifierProvider(
      create: (_) => SettingsProvider(),
      child: MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const ChatGroupChatScreen(groupId: 5, groupName: 'Group'),
      ),
    ));
    await tester.pump();
  }

  Future<void> send(WidgetTester tester) async {
    await tester.enterText(find.byType(TextField), 'question');
    await tester.tap(find.byIcon(Icons.send));
    await tester.pump();
  }

  final question = message(4, 'question', character: null);
  final reply = message(6, 'answer');
  final posted = {
    'user_message': question,
    'replies': [reply],
  };

  testWidgets('poll begun before send resolves first without duplicate bubbles',
      (tester) async {
    api.json('GET', path, {'items': []});
    await open(tester);
    await tester.pumpAndSettle();

    final poll = api.defer('GET', path, {
      'items': [question, reply],
    });
    await tester.pump(const Duration(seconds: 20));
    await tester.pump();
    expect(api.requests.where((r) => r.path == path), hasLength(2));
    final post = api.defer('POST', path, posted);
    await send(tester);
    poll.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('answer'), findsOneWidget);
    post.complete();
    await tester.pumpAndSettle();

    expect(find.text('question'), findsOneWidget);
    expect(find.text('answer'), findsOneWidget);
    expect(api.requests.where((r) => r.method == 'POST'), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('late initial history preserves replies and server order',
      (tester) async {
    final history = api.defer('GET', path, {
      'items': [message(1, 'older'), question],
    });
    api.json('POST', path, posted);
    await open(tester);
    await send(tester);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('answer'), findsOneWidget);

    history.complete();
    await tester.pumpAndSettle();
    expect(find.text('older'), findsOneWidget);
    expect(find.text('question'), findsOneWidget);
    expect(find.text('answer'), findsOneWidget);
    expect(tester.getTopLeft(find.text('older')).dy,
        lessThan(tester.getTopLeft(find.text('question')).dy));
    expect(tester.getTopLeft(find.text('question')).dy,
        lessThan(tester.getTopLeft(find.text('answer')).dy));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('poll fills a gap and keeps equal text sent by distinct members',
      (tester) async {
    api.json('GET', path, {
      'items': [question, reply],
    });
    await open(tester);
    await tester.pumpAndSettle();
    final other = message(5, 'answer', character: 2);
    api.json('GET', path, {
      'items': [question, other, other, reply],
    });
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(find.text('answer'), findsNWidgets(2));
    expect(tester.getTopLeft(find.text('Speaker 2')).dy,
        lessThan(tester.getTopLeft(find.text('Speaker 1')).dy));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('backgrounded group chat pauses polling until resumed',
      (tester) async {
    api.json('GET', path, {'items': []});
    await open(tester);
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.method == 'GET'), hasLength(1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 40));
    expect(api.requests.where((r) => r.method == 'GET'), hasLength(1));

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump(const Duration(seconds: 20));
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.method == 'GET'), hasLength(2));
    await tester.pumpWidget(const SizedBox());
  });
}
