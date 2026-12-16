import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:primware/API/endpoint.dart';
import 'package:primware/API/token.api.dart';
import 'package:primware/views/Home/report/report_funtions.dart';

void main() {
  // DateTrx lo asigna el servidor al crear el CDS_CloseCash (X_CDS_CloseCash lo inicializa con
  // la hora actual): la app no la envía, para no depender del reloj del dispositivo.
  testWidgets('postNewCloseCash crea el cierre sin enviar DateTrx', (tester) async {
    late BuildContext context;
    await tester.pumpWidget(
      Builder(
        builder: (c) {
          context = c;
          return const SizedBox();
        },
      ),
    );
    final String? previousBaseURL = Base.baseURL;
    Base.baseURL = 'https://example.invalid';
    Token.auth = 'Bearer test';
    addTearDown(() {
      Base.baseURL = previousBaseURL;
      Token.auth = null;
    });

    final List<http.Request> requests = [];
    final client = MockClient((request) async {
      requests.add(request);
      if (request.url.toString() == EndPoints.cdsCloseCash) {
        return http.Response('{"id": 1000130}', 201);
      }
      return http.Response('{"isError": false}', 200); // proceso que calcula el cierre
    });

    final result = await http.runWithClient(
      () => postNewCloseCash(context: context, salesRepID: 101, terminalID: 100),
      () => client,
    );

    expect(result, {'success': true, 'Record_ID': 1000130});
    final http.Request create = requests.firstWhere((r) => r.url.toString() == EndPoints.cdsCloseCash);
    expect(create.method, 'POST');
    expect(jsonDecode(create.body), {
      'SalesRep_ID': {'id': 101},
      'C_POS_ID': {'id': 100},
    });
  });
}
