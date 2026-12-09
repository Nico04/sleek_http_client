import 'dart:async';

import 'package:http/http.dart' as http;

import '../exceptions.dart';
import '../sleek_http_client.dart' show SleekHttpClient;
import 'interceptor.dart';
import 'logging_interceptor.dart' show LoggingInterceptor;

/// Turns a network failure into a [NoInternetException] when the device is offline, using a connectivity check
/// provided by the app (e.g. with `connectivity_plus`).
///
/// Without it, [SleekHttpClient] throws [UnreachableException] / [RequestTimeoutException] and does not tell whether
/// the device or the server is at fault. The check is only called after a request failed: a wrong "offline" answer can
/// only change the type of a real error, never block a request.
///
/// Place it last in [SleekHttpClient.interceptors] (innermost), after [LoggingInterceptor], so the log shows the
/// precise error:
///
/// ```dart
/// SleekHttpClient(
///   interceptors: [
///     TokenRefreshInterceptor(refresh, excludedPaths: ['/auth/refresh']),
///     LoggingInterceptor(logger: print),
///     ConnectivityInterceptor(
///       isOnline: () async => !(await Connectivity().checkConnectivity()).contains(ConnectivityResult.none),
///     ),
///   ],
/// );
/// ```
class ConnectivityInterceptor implements HttpInterceptor {
  const ConnectivityInterceptor({required this.isOnline});

  /// Returns `false` when the device has no network connection.
  ///
  /// Only called after a [UnreachableException] or a [RequestTimeoutException]. When it throws or takes more than
  /// 2 seconds, the device is considered online and the original error is kept.
  ///
  /// It may send its probe through the same client: a failure of that probe is not checked again. It is not
  /// interrupted by [SleekHttpClient.abortAll]: a call that already failed may still end with a [NoInternetException]
  /// instead of a `RequestAbortedException`.
  final Future<bool> Function() isOnline;

  /// A check that hangs must not hold the error back.
  static const _checkTimeout = Duration(seconds: 2);

  /// Marks the zone [isOnline] runs in, so that a request it sends through the same client is not checked in turn.
  static const _insideCheck = #sleekHttpClientConnectivityCheck;

  @override
  Future<http.Response> intercept(http.BaseRequest request, HttpInterceptorChain chain) async {
    try {
      return await chain.proceed(request);
    } on NetworkException catch (e) {
      if (e is NoInternetException || Zone.current[_insideCheck] == true || !await _isOffline()) rethrow;
      throw NoInternetException(e.cause ?? e);
    }
  }

  /// Any failure of the check (exception, timeout) counts as online: the original error is kept.
  Future<bool> _isOffline() async {
    try {
      return !await runZoned(isOnline, zoneValues: {_insideCheck: true}).timeout(_checkTimeout);
    } catch (_) {
      return false;
    }
  }
}
