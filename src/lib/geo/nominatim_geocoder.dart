import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

class NominatimGeocoder {
  static const String userAgent = 'WorkingHoursTimekeeper/0.1.1 (+https://github.com/andreaskroop/working-hours)';
  static const Duration requestTimeout = Duration(seconds: 15);

  static Future<void> _requestQueue = Future<void>.value();
  static final Stopwatch _clock = Stopwatch()..start();
  static Duration? _lastRequestStarted;

  final Uri baseUri;
  final http.Client _client;
  final bool _ownsClient;
  final Duration minimumRequestInterval;

  NominatimGeocoder({
    required this.baseUri,
    http.Client? client,
    this.minimumRequestInterval = const Duration(seconds: 1),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  static Uri parseBaseUri(String value) {
    final uri = Uri.tryParse(value.trim());
    if (uri == null ||
        !uri.isAbsolute ||
        uri.host.isEmpty ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment) {
      throw const FormatException('Enter an absolute Nominatim base URL without credentials, query, or fragment.');
    }

    if (uri.host.toLowerCase() == 'nominatim.openstreetmap.org') {
      throw const FormatException(
        'The public Nominatim service must not receive saved personal locations. '
        'Configure a private Nominatim endpoint instead.',
      );
    }

    final localHosts = {'localhost', '127.0.0.1', '::1'};
    if (uri.scheme != 'https' && !localHosts.contains(uri.host.toLowerCase())) {
      throw const FormatException('Use HTTPS for non-local Nominatim endpoints.');
    }

    return uri;
  }

  Future<String?> reverse({required double latitude, required double longitude, String? language}) async {
    final response = await _get(
      _endpoint('reverse', {
        'format': 'jsonv2',
        'lat': '$latitude',
        'lon': '$longitude',
        'zoom': '18',
        'addressdetails': '1',
        if (language != null && language.isNotEmpty) 'accept-language': language,
      }),
    );
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Nominatim returned an invalid response.');
    }
    final displayName = decoded['display_name'];
    if (displayName is! String || displayName.trim().isEmpty) return null;
    return displayName.trim();
  }

  Uri _endpoint(String resource, Map<String, String> parameters) {
    final pathPrefix = baseUri.path.replaceAll(RegExp(r'/+$'), '');
    return baseUri.replace(path: '$pathPrefix/$resource', queryParameters: parameters);
  }

  Future<http.Response> _get(Uri uri) {
    final completer = Completer<http.Response>();
    _requestQueue = _requestQueue.then((_) async {
      final lastRequestStarted = _lastRequestStarted;
      if (lastRequestStarted != null) {
        final elapsed = _clock.elapsed - lastRequestStarted;
        final remaining = minimumRequestInterval - elapsed;
        if (remaining > Duration.zero) {
          await Future<void>.delayed(remaining);
        }
      }

      _lastRequestStarted = _clock.elapsed;
      try {
        final response = await _client.get(uri, headers: const {'User-Agent': userAgent}).timeout(requestTimeout);
        if (response.statusCode != 200) {
          throw StateError('Nominatim request failed with HTTP ${response.statusCode}.');
        }
        completer.complete(response);
      } catch (error, stackTrace) {
        completer.completeError(error, stackTrace);
      }
    });
    return completer.future;
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}
