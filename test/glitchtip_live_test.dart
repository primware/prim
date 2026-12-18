import 'dart:async';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:primware/API/token.api.dart';
import 'package:primware/API/user.api.dart';
import 'package:primware/shared/monitoring.dart';

void main() {
  if (!const bool.fromEnvironment('GLITCHTIP_SMOKE')) return;
  test('PrimPOS HTTPS', () async {
    final sent = Completer<int>();
    final client = http.Client();
    addTearDown(client.close);
    Monitoring.start(
      client: MockClient((request) async {
        final response = await client.post(
          request.url,
          headers: request.headers,
          body: request.bodyBytes,
        );
        print(
          jsonDecode(
            utf8.decode(request.bodyBytes).split('\n').last,
          )['event_id'],
        );
        sent.complete(response.statusCode);
        return response;
      }),
    );
    Token.auth = 'synthetic';
    Token.organitation = 999999;
    UserData.id = 999999;
    UserData.name = 'Prueba sintética';
    CurrentLogMessage.add(
      'Prueba local de privacidad',
      level: 'ERROR',
      tag: 'PrimPOS_smoke',
      status: 503,
    );
    expect(await sent.future.timeout(const Duration(seconds: 12)), 200);
  });
}
