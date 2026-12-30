import 'dart:convert';

import 'package:primware/API/user.api.dart';
import 'package:primware/API/pos.api.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:primware/API/endpoint.dart';
import 'package:primware/API/token.api.dart';
import 'package:primware/views/Home/report/report_funtions.dart';

void main() {
  final requests = <http.Request>[];
  setUp(() {
    requests.clear();
    UserData.id = 101;
    POS.cPosID = 100;
    final String? previousBaseURL = Base.baseURL;
    Base.baseURL = 'https://example.invalid';
    Token.auth = 'Bearer test';
    addTearDown(() {
      Base.baseURL = previousBaseURL;
      Token.auth = null;
      UserData.id = null;
      POS.cPosID = null;
    });
  });

  Future<Map<String, dynamic>> run(
    List<http.Response> replies, {
    Future<bool> Function()? renew,
  }) {
    return http.runWithClient(
      () => openCloseCash(renewSession: renew ?? () async => false),
      () => MockClient((request) async {
        requests.add(request);
        return replies.removeAt(0);
      }),
    );
  }

  const draft =
      '{"records":[{"id":42,"SalesRep_ID":{"id":101},"C_POS_ID":{"id":100},"DocStatus":{"id":"DR"}}]}';

  test('renueva la sesión y reutiliza el mismo borrador', () async {
    final result = await run(
      [
        http.Response('', 401),
        http.Response(draft, 200),
        http.Response('{}', 200),
        http.Response('{"isError":false}', 200),
      ],
      renew: () async {
        Token.auth = 'Bearer renewed';
        return true;
      },
    );
    expect(result['success'], true);
    expect(result['Record_ID'], 42);
    expect(requests.map((r) => r.method), ['GET', 'GET', 'PUT', 'POST']);
    expect(
      requests.first.url.queryParameters[r'$filter'],
      "DocStatus eq 'DR' and SalesRep_ID eq 101 and C_POS_ID eq 100",
    );
    expect(requests[1].url, requests.first.url);
    expect(requests[1].headers['Authorization'], 'Bearer renewed');
    expect(requests[2].url.toString(), '${EndPoints.cdsCloseCash}/42');
    expect(jsonDecode(requests[2].body).keys, ['DateTrx']);
    expect(requests.last.url.toString(), Processes.cdsCloseCashProcess);
    expect(jsonDecode(requests.last.body), {'CDS_CloseCash_ID': 42});
  });

  for (final entry in {
    'sesión vencida': http.Response('', 401),
    'error HTTP': http.Response('', 500),
    'respuesta incompleta': http.Response('{}', 200),
    'otra terminal': http.Response(draft.replaceFirst('100', '102'), 200),
    'otra cajera': http.Response(draft.replaceFirst('101', '102'), 200),
    'completo': http.Response(draft.replaceFirst('DR', 'CO'), 200),
  }.entries) {
    test('evita escrituras ante el caso de ${entry.key}', () async {
      final result = await run([entry.value]);
      expect(result['success'], false);
      expect(requests.map((r) => r.method), ['GET']);
    });
  }

  test('detiene el cierre si cambia la terminal al renovar', () async {
    final result = await run(
      [http.Response('', 401)],
      renew: () async {
        POS.cPosID = 102;
        return true;
      },
    );
    expect(result['success'], false);
    expect(requests.length, 1);
  });

  // DateTrx lo asigna el servidor al crear el CDS_CloseCash (X_CDS_CloseCash lo inicializa con
  // la hora actual): la app no la envía, para no depender del reloj del dispositivo.
  test(
    'crea sin DateTrx solo después de confirmar que no hay borrador',
    () async {
      final client = MockClient((request) async {
        requests.add(request);
        if (request.method == 'GET') {
          return http.Response('{"records":[]}', 200);
        }
        if (request.url.toString() == EndPoints.cdsCloseCash) {
          return http.Response('{"id": 1000130}', 201);
        }
        return http.Response(
          '{"isError": false}',
          200,
        ); // proceso que calcula el cierre
      });

      final result = await http.runWithClient(
        () => openCloseCash(renewSession: () async => false),
        () => client,
      );

      expect(requests.map((r) => r.method), ['GET', 'POST', 'POST']);
      expect(result, {'success': true, 'Record_ID': 1000130});
      final http.Request create = requests.firstWhere(
        (r) => r.url.toString() == EndPoints.cdsCloseCash,
      );
      expect(create.method, 'POST');
      expect(jsonDecode(create.body), {
        'SalesRep_ID': {'id': 101},
        'C_POS_ID': {'id': 100},
      });
    },
  );
}
