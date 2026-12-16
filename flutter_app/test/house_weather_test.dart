import 'package:ai_companion/services/api_client.dart';
import 'package:ai_companion/services/house_weather.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('weather refreshes, stops on opt-out and clears on logout',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = ApiClient();
    final weather = HouseWeather.instance;
    var enabled = true;
    var reads = 0;
    final interceptor = InterceptorsWrapper(onRequest: (options, handler) {
      if (options.method == 'PUT') enabled = options.data['location_enabled'];
      final sample = options.path.endsWith('/weather');
      if (sample) reads++;
      handler.resolve(Response(
        requestOptions: options,
        statusCode: 200,
        data: sample
            ? {'ok': true, 'south': true, 'weather': 'rain', 'code': 63}
            : {'location_enabled': enabled},
      ));
    });
    api.dio.interceptors.insert(0, interceptor);
    addTearDown(() {
      weather.stop();
      api.clearAuth();
      api.dio.interceptors.remove(interceptor);
    });
    api.configure(baseUrl: 'https://example.invalid', token: 'fixture');
    weather.start();
    await tester.pump(Duration.zero);
    expect(weather.code, 63);
    expect(weather.south, isTrue);
    await tester.pump(const Duration(minutes: 30));
    expect(reads, 2);
    final disable = api.updateUserLocation(locationEnabled: false);
    await tester.pump(Duration.zero);
    await disable;
    expect(weather.code, isNull);
    expect(reads, 2);
    final enable = api.updateUserLocation(locationEnabled: true);
    await tester.pump(Duration.zero);
    await enable;
    expect(weather.line, 'rain');
    api.configure(baseUrl: 'https://example.invalid', token: 'other');
    expect(weather.line, isEmpty);
    await tester.pump(Duration.zero);
    expect(weather.line, 'rain');
    api.clearAuth();
    expect(weather.line, isEmpty);
    expect(weather.south, isFalse);
    await tester.pump(const Duration(hours: 1));
    expect(reads, 4);
  });
}
