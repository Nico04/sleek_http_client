import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sleek_http_client/sleek_http_client.dart';
import 'package:test/test.dart';

void main() {
  group('ConnectivityInterceptor', () {
    group('does not call the check', () {
      test('when the request succeeds', () async {
        final check = _Check(online: false);

        final response = await _run(check, (request) async => http.Response('ok', 200));

        expect(response.body, 'ok');
        expect(check.calls, 0);
      });

      test('for an HTTP error response, which is a regular response in the chain', () async {
        final check = _Check(online: false);

        final response = await _run(check, (request) async => http.Response('boom', 500));

        expect(response.statusCode, 500);
        expect(check.calls, 0);
      });

      test('for an aborted request, which is rethrown as is', () async {
        final check = _Check(online: false);
        final error = http.RequestAbortedException();

        await expectLater(_run(check, (request) => throw error), throwsA(same(error)));
        expect(check.calls, 0);
      });

      test('for an error that is not a NetworkException', () async {
        final check = _Check(online: false);

        await expectLater(_run(check, (request) => throw const FormatException('bad')), throwsA(isA<FormatException>()));
        expect(check.calls, 0);
      });
    });

    group('when the device is offline', () {
      test('turns an UnreachableException into a NoInternetException, keeping the original cause', () async {
        final check = _Check(online: false);
        const socketError = SocketException('Failed host lookup');

        await expectLater(
          _run(check, (request) => throw const UnreachableException(socketError)),
          throwsA(isA<NoInternetException>().having((e) => e.cause, 'cause', same(socketError))),
        );
        expect(check.calls, 1);
      });

      test('turns a RequestTimeoutException into a NoInternetException, keeping it as cause', () async {
        final check = _Check(online: false);
        const timeout = RequestTimeoutException();

        await expectLater(
          _run(check, (request) => throw timeout),
          throwsA(isA<NoInternetException>().having((e) => e.cause, 'cause', same(timeout))),
        );
        expect(check.calls, 1);
      });

      test('rethrows a NoInternetException as is, without checking again', () async {
        final check = _Check(online: false);
        const error = NoInternetException();

        await expectLater(_run(check, (request) => throw error), throwsA(same(error)));
        expect(check.calls, 0);
      });
    });

    group('when the device is online', () {
      test('rethrows the UnreachableException as is', () async {
        final check = _Check(online: true);
        const error = UnreachableException(SocketException('Connection refused'));

        await expectLater(_run(check, (request) => throw error), throwsA(same(error)));
        expect(check.calls, 1);
      });

      test('rethrows the RequestTimeoutException as is', () async {
        final check = _Check(online: true);
        const error = RequestTimeoutException();

        await expectLater(_run(check, (request) => throw error), throwsA(same(error)));
        expect(check.calls, 1);
      });
    });

    group('when the check itself fails', () {
      test('keeps the original error if it throws', () async {
        const error = UnreachableException(SocketException('Network is unreachable'));
        final interceptor = ConnectivityInterceptor(isOnline: () => throw StateError('no connectivity plugin'));

        await expectLater(_runWith(interceptor, (request) => throw error), throwsA(same(error)));
      });

      test('keeps the original error if it never answers, after about 2 seconds', () async {
        const error = UnreachableException(SocketException('Network is unreachable'));
        final interceptor = ConnectivityInterceptor(isOnline: () => Completer<bool>().future);

        final stopwatch = Stopwatch()..start();
        await expectLater(
          // Outer guard, so a regression fails the test instead of hanging it.
          _runWith(interceptor, (request) => throw error).timeout(const Duration(seconds: 5)),
          throwsA(same(error)),
        );

        expect(stopwatch.elapsed, greaterThanOrEqualTo(const Duration(milliseconds: 1900)));
        expect(stopwatch.elapsed, lessThan(const Duration(seconds: 4)));
      });
    });

    group('through SleekHttpClient', () {
      test('turns a real network failure into a NoInternetException when offline', () async {
        final client = SleekHttpClient(
          client: MockClient((request) => throw http.ClientException('Failed host lookup', request.url)),
          authorityGetter: () => 'api.example.com',
          interceptors: [ConnectivityInterceptor(isOnline: () async => false)],
        );

        await expectLater(client.send<JsonObject>(HttpMethod.get, '/users/1'), throwsA(isA<NoInternetException>()));
      });

      test('turns a timeout into a NoInternetException when offline', () async {
        final client = SleekHttpClient(
          client: MockClient((request) => Completer<http.Response>().future),
          authorityGetter: () => 'api.example.com',
          timeOutDuration: const Duration(milliseconds: 100),
          interceptors: [ConnectivityInterceptor(isOnline: () async => false)],
        );

        await expectLater(
          client.send<JsonObject>(HttpMethod.get, '/slow').timeout(const Duration(seconds: 2)),
          throwsA(isA<NoInternetException>().having((e) => e.cause, 'cause', isA<RequestTimeoutException>())),
        );
      });

      test('does not check again when the check sends its probe through the same client and the probe fails', () async {
        var checks = 0;
        late final SleekHttpClient client;
        client = SleekHttpClient(
          client: MockClient((request) => throw http.ClientException('Failed host lookup', request.url)),
          authorityGetter: () => 'api.example.com',
          interceptors: [
            ConnectivityInterceptor(
              isOnline: () async {
                // Stops a runaway recursion, so that a regression fails the test instead of hanging it.
                if (++checks > 5) return true;
                try {
                  await client.send<String>(HttpMethod.get, '/ping');
                  return true;
                } on NetworkException {
                  return false;
                }
              },
            ),
          ],
        );

        await expectLater(client.send<JsonObject>(HttpMethod.get, '/users/1'), throwsA(isA<NoInternetException>()));
        expect(checks, 1);
      });

      test('never blocks a request, even when the check says the device is offline', () async {
        final check = _Check(online: false);
        final client = SleekHttpClient(
          client: MockClient((request) async => http.Response('ok', 200)),
          authorityGetter: () => 'api.example.com',
          interceptors: [ConnectivityInterceptor(isOnline: check.call)],
        );

        expect(await client.send<String>(HttpMethod.get, '/users/1'), 'ok');
        expect(check.calls, 0);
      });
    });
  });
}

/// A connectivity check that counts its calls.
class _Check {
  _Check({required this.online});

  final bool online;
  int calls = 0;

  Future<bool> call() async {
    calls++;
    return online;
  }
}

Future<http.Response> _run(_Check check, Future<http.Response> Function(http.BaseRequest request) terminal) =>
    _runWith(ConnectivityInterceptor(isOnline: check.call), terminal);

Future<http.Response> _runWith(
  ConnectivityInterceptor interceptor,
  Future<http.Response> Function(http.BaseRequest request) terminal,
) => runInterceptorChain(http.Request('GET', Uri.parse('https://example.com/users/1')), [interceptor], terminal);
