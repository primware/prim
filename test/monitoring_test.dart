import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:primware/API/token.api.dart';
import 'package:primware/API/user.api.dart';
import 'package:primware/shared/monitoring.dart';
import 'package:primware/views/Home/order/order_funtions.dart';

void main() {
  late List<Map<String, dynamic>> events;
  test(
    'la relectura distingue borradores, órdenes completadas y respuestas ausentes',
    () {
      expect(isOrderUnconfirmed('DR', {'DocStatus': 'DR'}), isFalse);
      expect(isOrderUnconfirmed('CO', {'DocStatus': 'DR'}), isTrue);
      expect(isOrderUnconfirmed('CO', {'DocStatus': 'CO'}), isFalse);
      expect(isOrderUnconfirmed('CO', {'DocStatus': 'CL'}), isFalse);
      expect(isOrderUnconfirmed('CO', null), isTrue);
      expect(isOrderUnconfirmed('CO', {}), isTrue);
    },
  );
  setUp(() {
    events = [];
    Token.auth = 'Bearer top-secret';
    Token.organitation = 123;
    UserData.id = 321;
    UserData.name = 'Usuario de prueba';
    Monitoring.start(
      client: MockClient((request) async {
        events.add(jsonDecode(utf8.decode(request.bodyBytes).split('\n').last));
        return http.Response('{}', 200);
      }),
    );
  });

  test(
    'el registro selecciona contexto y omite los mensajes y credenciales',
    () async {
      CurrentLogMessage.add(
        'token top-secret y tarjeta',
        level: 'ERROR',
        tag: 'test',
      );
      CurrentLogMessage.add('normal');
      await Future<void>.delayed(Duration.zero);
      expect(events.single['tags']['AD_Org_ID'], '123');
      expect(events.single['user']['username'], 'Usuario de prueba');
      expect(jsonEncode(events), isNot(contains('top-secret')));
      expect(jsonEncode(events), isNot(contains('tarjeta')));
      Token.auth = null;
      Monitoring.report(
        'Flutter',
        'framework',
        error: Exception('sensitive'),
        stack: StackTrace.current,
      );
      await Future<void>.delayed(Duration.zero);
      expect(events.last.containsKey('user'), isFalse);
      expect(events.last['tags'].containsKey('AD_Org_ID'), isFalse);
      expect(jsonEncode(events.last), isNot(contains('sensitive')));
    },
  );

  test(
    'los rechazos de acceso son advertencias y los fallos del servidor son errores',
    () async {
      for (final status in [401, 403, 500]) {
        CurrentLogMessage.add(
          'fallo',
          level: 'ERROR',
          tag: 'preAuth',
          status: status,
        );
      }
      await Future<void>.delayed(Duration.zero);
      expect(events.map((event) => event['level']), [
        'warning',
        'warning',
        'error',
      ]);
      expect(events.first['tags']['severity'], 'warning');
    },
  );

  test('una falla del monitor no interrumpe la aplicación', () async {
    Monitoring.start(
      client: MockClient(
        (request) async => throw http.ClientException('offline'),
      ),
    );
    Monitoring.report('startup', 'error');
    await Future<void>.delayed(Duration.zero);
  });

  testWidgets('una espera prolongada se registra sin reenviar la venta', (
    tester,
  ) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    final response = Completer<http.Response>();
    var sent = 0;
    final result = http.runWithClient(
      () => postInvoice(
        displayedSequence: '00011495',
        cBPartnerID: 1,
        invoiceLines: const [],
        discounts: const [],
        payments: const [],
        context: context,
        docAction: 'CO',
        isRefund: false,
        salesRepID: 2,
      ),
      () => MockClient((request) {
        sent++;
        return response.future;
      }),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 121));
    expect(events.single['tags']['reason'], 'pending_response');
    expect(events.single['tags']['expected_document_no'], '00011495');
    response.complete(http.Response('{"id":42}', 201));
    await tester.pump();
    final completed = await result;
    expect(completed['attempt'], events.single['tags']['attempt']);
    expect(completed['success'], isTrue);
    expect(sent, 1);
  });

  for (final (status, body, reason, critical) in [
    (200, '{}', 'missing_order_id', true),
    (201, '{"id":0}', 'missing_order_id', true),
    (200, '{"id":42,"success":false}', 'erp_rejected', true),
    (201, '{"isError":true}', 'erp_rejected', true),
    (200, '<html>secret</html>', 'invalid_response', true),
    (400, 'secret', 'http', false),
    (503, 'secret', 'http', true),
    (0, 'secret', 'timeout', true),
    (201, '{"id":42}', null, false),
  ]) {
    testWidgets('orden $status $body', (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      final result = await http.runWithClient(
        () => postInvoice(
          displayedSequence: '00011496',
          cBPartnerID: 1,
          invoiceLines: const [],
          discounts: const [],
          payments: const [],
          context: context,
          docAction: 'CO',
          isRefund: false,
          salesRepID: 2,
        ),
        () => MockClient((request) async {
          if (status == 0) throw TimeoutException(body);
          return http.Response(body, status);
        }),
      );
      await tester.pump();
      expect(result['success'], reason == null);
      if (reason == null) {
        expect(events, isEmpty);
        expect(result['Record_ID'], 42);
      } else {
        final event = events.single;
        expect(event['tags']['reason'], reason);
        expect(event['tags']['expected_document_no'], '00011496');
        expect(event['tags']['attempt'], result['attempt']);
        expect(event['level'], critical ? 'fatal' : 'error');
        expect(jsonEncode(event), isNot(contains('secret')));
        expect(result['message'], contains(result['attempt']));
      }
    });
  }
}
