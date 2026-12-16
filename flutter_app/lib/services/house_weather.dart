import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:geolocator/geolocator.dart';

import 'api_client.dart';

class HouseWeather extends ChangeNotifier with WidgetsBindingObserver {
  static final instance = HouseWeather();
  final _api = ApiClient();
  Timer? _timer;
  int _generation = 0;
  bool _active = false;
  int? code;
  bool south = false;
  String line = '';
  DateTime? _sample;

  void start() {
    WidgetsBinding.instance.addObserver(this);
    _api.weatherRevision.addListener(_reset);
    _active = true;
    _reset();
  }

  void stop() {
    _active = false;
    WidgetsBinding.instance.removeObserver(this);
    _api.weatherRevision.removeListener(_reset);
    _reset();
  }

  void _clear() {
    code = null;
    south = false;
    line = '';
    _sample = null;
    notifyListeners();
  }

  void _reset() {
    _timer?.cancel();
    _generation++;
    _clear();
    _schedule(Duration.zero);
  }

  void _schedule(Duration delay) {
    if (!_active || _api.token.isEmpty || _api.baseUrl.isEmpty) return;
    _timer = Timer(delay, () => _refresh(_generation));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _active = state == AppLifecycleState.resumed;
    _generation++;
    _timer?.cancel();
    if (!_active) return;
    final age = _sample == null ? null : DateTime.now().difference(_sample!);
    if (age != null && age >= const Duration(hours: 1)) _clear();
    _schedule(age != null && age < const Duration(minutes: 30)
        ? const Duration(minutes: 30) - age
        : Duration.zero);
  }

  Future<void> _refresh(int generation) async {
    var delay = const Duration(minutes: 5);
    try {
      final settings = await _api.getUserLocation();
      if (generation != _generation) return;
      if (settings['location_enabled'] != true) {
        delay = const Duration(minutes: 30);
        _clear();
        return;
      }
      if (settings['location_gps_enabled'] == true) {
        try {
          final permission = await Geolocator.checkPermission();
          if (generation != _generation) return;
          if (permission == LocationPermission.always ||
              permission == LocationPermission.whileInUse) {
            final pos = await Geolocator.getCurrentPosition(
              locationSettings: AndroidSettings(
                accuracy: LocationAccuracy.medium,
                forceLocationManager: true,
                timeLimit: const Duration(seconds: 15),
              ),
            );
            if (generation != _generation) return;
            final lat = settings['location_lat'] as num?;
            final lng = settings['location_lng'] as num?;
            if (lat == null ||
                lng == null ||
                Geolocator.distanceBetween(lat.toDouble(), lng.toDouble(),
                        pos.latitude, pos.longitude) >
                    3000) {
              // Never re-enable GPS if the switch changed during acquisition.
              await _api.dio.put('/api/v1/users/location', data: {
                'location_lat': pos.latitude,
                'location_lng': pos.longitude,
              });
            }
          }
        } catch (_) {
          // The server can still use the last authorized location.
        }
      }
      if (generation != _generation) return;
      final response = await _api.dio.get('/api/v1/users/location/weather');
      if (generation != _generation) return;
      final data = response.data as Map;
      if (data['ok'] != true) {
        _clear();
        return;
      }
      code = data['code'] as int?;
      south = data['south'] == true;
      line = [data['city'], data['weather']]
          .whereType<String>()
          .where((s) => s.isNotEmpty)
          .join(' · ');
      _sample = DateTime.now();
      delay = const Duration(minutes: 30);
      notifyListeners();
    } catch (_) {
      if (generation == _generation &&
          _sample != null &&
          DateTime.now().difference(_sample!) >= const Duration(hours: 1)) {
        _clear();
      }
    } finally {
      if (generation == _generation) _schedule(delay);
    }
  }
}
