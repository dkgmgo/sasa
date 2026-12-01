import 'dart:async';

import 'package:http/http.dart' as http;
import 'package:sasa_core/sasa_core.dart';

/// `User-Agent` sent to every research service (arXiv asks clients to
/// identify themselves).
const String researchUserAgent = 'Sasa/0.1 (reading queue; dart:http)';

/// How long a request may take before it fails.
const Duration requestTimeout = Duration(seconds: 30);

/// A research service could not be read. Messages are for the user: they
/// name the service and the HTTP status, never a key.
class ResearchException implements Exception {
  ResearchException(this.message, {this.statusCode});

  final String message;
  final int? statusCode;

  @override
  String toString() =>
      'ResearchException: $message'
      '${statusCode == null ? '' : ' (HTTP $statusCode)'}';
}

/// The service refused the key or the access (401/403).
final class ResearchAuthException extends ResearchException {
  ResearchAuthException(super.message, {super.statusCode});
}

/// Waits for [d]; replaced in tests.
typedef Sleep = Future<void> Function(Duration d);

Future<void> realSleep(Duration d) => Future<void>.delayed(d);

/// Keeps at least [interval] between requests to the same host (arXiv:
/// one request every 3 seconds).
final class HostThrottle {
  HostThrottle({
    required this.interval,
    required this.clock,
    this.sleep = realSleep,
  });

  final Duration interval;
  final Clock clock;
  final Sleep sleep;
  final _last = <String, DateTime>{};

  /// Waits until a request to [uri]'s host is allowed, then records it.
  Future<void> wait(Uri uri) async {
    final last = _last[uri.host];
    if (last != null) {
      final ready = last.add(interval);
      final now = clock.now();
      if (ready.isAfter(now)) await sleep(ready.difference(now));
    }
    _last[uri.host] = clock.now();
  }
}

/// GETs [uri] with [headers]; network failures and timeouts become a
/// [ResearchException] naming [service].
Future<http.Response> getOrThrow(
  http.Client client,
  Uri uri, {
  required String service,
  Map<String, String> headers = const {},
}) async {
  try {
    return await client
        .get(uri, headers: {'User-Agent': researchUserAgent, ...headers})
        .timeout(requestTimeout);
  } on TimeoutException {
    throw ResearchException('$service did not answer in time.');
  } on http.ClientException catch (e) {
    throw ResearchException('Could not reach $service (${e.message}).');
  }
}

/// Seconds in a `Retry-After` or `Backoff` header, if any.
Duration? secondsHeader(http.Response r, String name) {
  final v = int.tryParse(r.headers[name.toLowerCase()]?.trim() ?? '');
  return v == null || v < 0 ? null : Duration(seconds: v);
}
