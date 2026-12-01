import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Contents of `test/fixtures/<name>`.
String fixture(String name) => File('test/fixtures/$name').readAsStringSync();

/// A request seen by [FakeHttp].
typedef Seen = ({Uri uri, Map<String, String> headers});

/// Answers requests with [handler], recording each one.
final class FakeHttp {
  FakeHttp(this.handler);

  final http.Response Function(http.Request req) handler;
  final List<Seen> seen = [];

  late final http.Client client = MockClient((req) async {
    seen.add((uri: req.url, headers: req.headers));
    return handler(req);
  });
}

http.Response json(
  String body, {
  int status = 200,
  Map<String, String>? headers,
}) => http.Response.bytes(
  utf8.encode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8', ...?headers},
);

http.Response xml(String body, {int status = 200}) => http.Response.bytes(
  utf8.encode(body),
  status,
  headers: {'content-type': 'application/xml; charset=utf-8'},
);
