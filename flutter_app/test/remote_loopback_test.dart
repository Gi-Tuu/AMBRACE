import 'dart:io';

import 'package:ai_companion/services/api_client.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('delayed HTTP, lost POST response and subsequent recovery', () async {
    SharedPreferences.setMockInitialValues({});
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final client = ApiClient();
    final previous = client.dio.options.baseUrl;
    client.dio.options.baseUrl = 'http://127.0.0.1:${server.port}';
    addTearDown(() => client.dio.options.baseUrl = previous);
    var received = 0;
    server.listen((request) async {
      await request.drain<void>();
      if (request.method == 'POST') {
        received++;
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.destroy();
        return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 350));
      request.response.headers.contentType = ContentType.json;
      request.response.write('{"ok":true}');
      await request.response.close();
    });
    expect((await client.getAgentMind(1))['ok'], true);
    await expectLater(
      client.dio.post('/synthetic', data: {'body': 'probe'}),
      throwsA(isA<DioException>()),
    );
    expect((await client.getAgentMind(1))['ok'], true);
    expect(received, 1);
  });
}
