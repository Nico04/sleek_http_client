import 'package:http/http.dart' as http;

/// A request failed at the network level, without any HTTP response.
///
/// Sealed: switch on it to tell the cases apart, or catch [NetworkException] for all of them.
/// [UnreachableException] and [RequestTimeoutException] do not say whether the device or the server is at fault:
/// only [NoInternetException] (raised by [ConnectivityInterceptor]) states that the device is offline.
///
/// Not covered: a cancelled request throws a `RequestAbortedException`. A TLS failure (invalid certificate, ...) is
/// not covered either, as far as the transport lets it through: `IOClient` throws it as is (`HandshakeException`),
/// while a native client (e.g. `CupertinoClient`) may report it as a `ClientException`, turned into an
/// [UnreachableException].
sealed class NetworkException implements Exception {
  const NetworkException([this.cause]);

  /// The original error (e.g. a `SocketException`), when there is one.
  final Object? cause;

  /// Explicit name for [toString] (not `runtimeType`, which is unreadable in obfuscated builds).
  String get _name;

  @override
  String toString() => cause == null ? _name : '$_name($cause)';
}

/// The device has no network connection. Only raised by [ConnectivityInterceptor].
final class NoInternetException extends NetworkException {
  const NoInternetException([super.cause]);

  @override
  String get _name => 'NoInternetException';
}

/// The request failed at the network level (DNS, connection refused or reset, ...): the device may be offline,
/// or the server unreachable. Use [ConnectivityInterceptor] to tell the first case apart.
///
/// Any `ClientException` other than an abort ends up here, whatever its origin (including, e.g., a request sent
/// through an already closed client): [cause] keeps the original error.
final class UnreachableException extends NetworkException {
  const UnreachableException([super.cause]);

  @override
  String get _name => 'UnreachableException';
}

/// No complete response was received within [SleekHttpClient.timeOutDuration]: slow server or bad network.
/// Named so to avoid clashing with `dart:async`'s `TimeoutException`.
final class RequestTimeoutException extends NetworkException {
  const RequestTimeoutException([super.cause]);

  @override
  String get _name => 'RequestTimeoutException';
}

/// Thrown when the server returns a non-2xx HTTP response.
class HttpResponseException implements Exception {
  const HttpResponseException(this.response, [this.jsonBody]);

  /// The raw HTTP response.
  final http.Response response;

  /// Parsed JSON body, if any.
  final dynamic jsonBody;

  /// HTTP status code of the response.
  int get statusCode => response.statusCode;

  @override
  String toString() => 'HttpResponseException(statusCode: $statusCode)';
}

/// Builder that creates a custom [HttpResponseException] from a response.
typedef HttpClientErrorBuilder = HttpResponseException Function(http.Response response, Map<String, dynamic>? responseJson);

/// Thrown when a successful (2xx) response body is the JSON literal `null` (or
/// empty), but the caller requested a non-nullable type, e.g. `send<JsonObject>()`.
///
/// Use the nullable form of the type argument (e.g. `send<JsonObject?>()`)
/// if a `null` body is a legitimate, expected outcome for that call.
class NullResponseBodyException implements Exception {
  const NullResponseBodyException(this.expectedType);

  /// The non-nullable type that was requested (e.g. `JsonObject`).
  final Type expectedType;

  @override
  String toString() =>
      'NullResponseBodyException: expected a non-null $expectedType response body, '
      'but the server returned JSON `null` (or an empty body). Use send<$expectedType?>() if a null body is expected.';
}
