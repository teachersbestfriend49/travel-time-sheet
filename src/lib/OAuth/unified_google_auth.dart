import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:google_sign_in/google_sign_in.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../util.dart';

class UnifiedGoogleAuth {
  static const String _clientId = String.fromEnvironment('GOOGLE_CLIENT_ID');
  static const String _clientSecret = String.fromEnvironment('GOOGLE_CLIENT_SECRET');
  static const List<String> _scopes = <String>[
    'https://www.googleapis.com/auth/userinfo.profile',
    'https://www.googleapis.com/auth/userinfo.email',
  ];

  static bool _initialized = false;
  static bool _initializedAsDesktop = false;

  static Future<AuthenticatedClient?> authenticatedClient() async {
    try {
      final credentials = await _authenticate();
      return await _authenticatedClient(credentials);
    } catch (error, stackTrace) {
      talker.verbose('Google Drive authentication failed: $error\n$stackTrace');
      return null;
    }
  }

  static Future<GoogleDriveCredentials> _authenticate() async {
    final userData = await signIn(scopes: const <String>['https://www.googleapis.com/auth/drive.file']);
    if (userData == null) {
      throw const GoogleDriveCancelledException();
    }
    final accessToken = userData['accessToken'] as String?;
    if (accessToken == null || accessToken.isEmpty) {
      throw StateError('Google authentication did not provide an access token.');
    }
    return GoogleDriveCredentials(accessToken);
  }

  static Future<AuthenticatedClient> _authenticatedClient(GoogleDriveCredentials credentials) async {
    if (credentials.accessToken.isEmpty) {
      throw StateError('Google authentication did not provide an access token.');
    }
    return AuthenticatedClient(credentials.accessToken);
  }

  /// Call once at app startup.
  static Future<void> initialize() async {
    if (_initialized) return;

    final isDesktop = !kIsWeb && (Platform.isWindows || Platform.isLinux);

    if (!isDesktop) {
      await GoogleSignIn.instance.initialize(clientId: _clientId.isEmpty ? null : _clientId);
    }

    _initializedAsDesktop = isDesktop;
    _initialized = true;
  }

  /// Unified sign-in for Android, iOS, macOS, Windows, Linux, and web.
  static Future<Map<String, dynamic>?> signIn({List<String> scopes = _scopes}) async {
    await initialize();
    if (_initializedAsDesktop) {
      return _signInDesktop(scopes);
    }
    return _signInMobile(scopes);
  }

  static Future<Map<String, dynamic>?> _signInMobile(List<String> scopes) async {
    try {
      final scopeHint = <String>{...scopes, ..._scopes}.toList();
      final account = await GoogleSignIn.instance.authenticate(scopeHint: scopeHint);
      var authorization = await account.authorizationClient.authorizationForScopes(scopeHint);
      authorization ??= await account.authorizationClient.authorizeScopes(scopeHint);

      final userInfo = await _getUserInfo(authorization.accessToken);
      return <String, dynamic>{
        'email': account.email,
        'displayName': account.displayName ?? userInfo['name'],
        'idToken': account.authentication.idToken,
        'accessToken': authorization.accessToken,
      };
    } on GoogleSignInException catch (error) {
      if (error.code == GoogleSignInExceptionCode.canceled) return null;
      talker.verbose('Mobile Google Sign-In failed: ${error.description}');
      return null;
    }
  }

  static Future<Map<String, dynamic>?> _signInDesktop(List<String> scopes) async {
    if (_clientId.isEmpty || _clientSecret.isEmpty) {
      throw StateError(
        'Google sign-in is not configured. Build with '
        '--dart-define=GOOGLE_CLIENT_ID=... '
        '--dart-define=GOOGLE_CLIENT_SECRET=...',
      );
    }

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 8000);
    final redirectUri = 'http://localhost:8000';
    final verifier = _createCodeVerifier();
    final challenge = _createCodeChallenge(verifier);

    try {
      final authUri = Uri.https('accounts.google.com', '/o/oauth2/v2/auth', <String, String>{
        'client_id': _clientId,
        'redirect_uri': redirectUri,
        'response_type': 'code',
        'scope': <String>{..._scopes, ...scopes}.join(' '),
        'access_type': 'offline',
        'prompt': 'select_account',
        'code_challenge': challenge,
        'code_challenge_method': 'S256',
      });
      if (!await launchUrl(authUri, mode: LaunchMode.externalApplication)) {
        throw StateError('Could not launch the browser for Google Sign-In.');
      }

      final request = await server.first.timeout(const Duration(minutes: 2));
      final code = request.uri.queryParameters['code'];
      final error = request.uri.queryParameters['error'];

      request.response
        ..statusCode = code == null ? HttpStatus.badRequest : HttpStatus.ok
        ..headers.contentType = ContentType.html
        ..write(
          code == null
              ? '<h3>Google sign-in cancelled or failed.</h3>'
              : '<h3>Sign-in successful! You can close this window.</h3>',
        );
      await request.response.close();

      if (error != null || code == null) return null;

      final tokenResponse = await http.post(
        Uri.https('oauth2.googleapis.com', '/token'),
        body: <String, String>{
          'client_id': _clientId,
          'client_secret': _clientSecret,
          'code': code,
          'code_verifier': verifier,
          'grant_type': 'authorization_code',
          'redirect_uri': redirectUri,
        },
      );
      if (tokenResponse.statusCode < 200 || tokenResponse.statusCode >= 300) {
        throw StateError('Google token exchange failed: ${tokenResponse.body}');
      }

      final tokens = jsonDecode(tokenResponse.body) as Map<String, dynamic>;
      final accessToken = tokens['access_token'] as String;
      final userInfo = await _getUserInfo(accessToken);

      return <String, dynamic>{
        'email': userInfo['email'],
        'displayName': userInfo['name'],
        'idToken': tokens['id_token'],
        'accessToken': accessToken,
      };
    } on TimeoutException {
      return null;
    } finally {
      await server.close(force: true);
    }
  }

  static String _createCodeVerifier() {
    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static String _createCodeChallenge(String verifier) {
    final bytes = sha256.convert(utf8.encode(verifier)).bytes;
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  static Future<void> signOut() async {
    if (!kIsWeb && (Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      await GoogleSignIn.instance.signOut();
    }
  }

  static Future<Map<String, dynamic>> _getUserInfo(String accessToken) async {
    try {
      final response = await http.get(
        Uri.https('www.googleapis.com', '/oauth2/v3/userinfo'),
        headers: <String, String>{'Authorization': 'Bearer $accessToken'},
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw StateError('Google returned HTTP ${response.statusCode} for user profile.');
      }
      return Map<String, dynamic>.from(jsonDecode(response.body) as Map);
    } catch (error) {
      talker.verbose('Could not load Google user profile: $error');
      return const <String, dynamic>{};
    }
  }
}

class GoogleDriveCancelledException implements Exception {
  const GoogleDriveCancelledException();

  @override
  String toString() => 'Google Sign-In was cancelled.';
}

class GoogleDriveAuthenticationException implements Exception {
  const GoogleDriveAuthenticationException();

  @override
  String toString() => 'Google Drive authentication failed.';
}

class GoogleDriveCredentials {
  const GoogleDriveCredentials(this.accessToken);

  final String accessToken;
}

class AuthenticatedClient extends http.BaseClient {
  AuthenticatedClient(this.accessToken);

  final String accessToken;
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    request.headers['Authorization'] = 'Bearer $accessToken';
    return _inner.send(request);
  }

  @override
  void close() {
    _inner.close();
  }
}
