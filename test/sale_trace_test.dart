import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:primware/API/pos.api.dart';
import 'package:primware/API/token.api.dart';
import 'package:primware/shared/monitoring.dart';
import 'package:primware/shared/sale_trace.dart';
import 'package:primware/views/Home/order/order_funtions.dart';

void main() {
  test('la secuencia visible pertenece solo al intento actual', () {
    final sale = SaleTrace()..beginAttempt(displayedSequence: '00011495');
    expect(sale.displayedSequence, '00011495');
    sale.beginAttempt(displayedSequence: '');
    expect(sale.displayedSequence, isNull);
    sale.beginAttempt(displayedSequence: '00011496');
    expect(sale.displayedSequence, '00011496');
    sale.reset();
    expect(sale.displayedSequence, isNull);
  });
  test(
    'solo conserva las últimas 20 acciones, sin guardar teclas ni mezclar ventas',
    () {
      final sale = SaleTrace()..reset();
      for (var i = 0; i < 25; i++) {
        sale.add(SaleAction.added, product: i);
      }
      expect(sale.actions.length, 20);
      expect(sale.actions.first['data']['product_id'], 5);
      for (var i = 0; i < 8; i++) {
        sale.add(SaleAction.payment, tender: 9);
      }
      expect(sale.actions.first['data']['product_id'], 6);
      sale.capture({'order-line': []}, update: true);
      expect(sale.method, 'PUT');
      sale.beginAttempt();
      expect(sale.body, isNull);
      sale.reset(resumed: true);
      expect(sale.actions.single['message'], SaleAction.resumed.label);
    },
  );
  test('limita las colecciones y omite valores arbitrarios', () {
    final sale = SaleTrace()
      ..capture({
        'password': 'omitir',
        'doc-action': 'omitir',
        'order-line': List.filled(105, {
          'M_Product_ID': {'id': 1, 'secret': 'omitir'},
          'QtyEntered': 'omitir',
        }),
        'pos-payment': List.filled(35, {'RoutingNo': 'omitir', 'PayAmt': 10}),
      }, update: false);
    expect(sale.body!['omitted_lines'], 5);
    expect(sale.body!['omitted_payments'], 5);
    expect(jsonEncode(sale.body), isNot(contains('omitir')));
  });
  testWidgets(
    'la venta conserva el cuerpo para el ERP y filtra los datos en el evento',
    (tester) async {
      late BuildContext context;
      await tester.pumpWidget(
        Builder(
          builder: (c) {
            context = c;
            return const SizedBox();
          },
        ),
      );
      Token.auth = 'Bearer secreto';
      final previous = POSTenderType.isMultiPayment;
      POSTenderType.isMultiPayment = true;
      addTearDown(() {
        POSTenderType.isMultiPayment = previous;
        Token.auth = null;
      });
      late Map event;
      late Map sent;
      Monitoring.start(
        client: MockClient((request) async {
          event = jsonDecode(utf8.decode(request.bodyBytes).split('\n').last);
          return http.Response('{}', 200);
        }),
      );
      final trace = SaleTrace()
        ..reset()
        ..add(SaleAction.customer)
        ..add(SaleAction.added, product: 123);
      final result = await http.runWithClient(
        () => postInvoice(
          trace: trace,
          cBPartnerID: 9876,
          invoiceLines: const [
            {
              'M_Product_ID': 123,
              'Price': 12.50,
              'Quantity': 2,
              'Description': 'secreto',
            },
          ],
          discounts: const [],
          payments: const [
            {'PayAmt': 25, 'C_POSTenderType_ID': 8, 'RoutingNo': 'secreto'},
          ],
          context: context,
          docAction: 'CO',
          isRefund: false,
          salesRepID: 100,
        ),
        () => MockClient((req) async {
          sent = jsonDecode(req.body);
          return http.Response('{"success":false,"token":"secreto"}', 200);
        }),
      );
      await tester.pump();
      expect(result['success'], false);
      expect(sent['pos-payment'][0]['RoutingNo'], 'secreto');
      expect(sent['C_BPartner_ID']['id'], 9876);
      expect(jsonEncode(event), isNot(contains('secreto')));
      final body = event['extra']['order_request']['body'];
      expect(body.containsKey('C_BPartner_ID'), isFalse);
      expect(body['order-line'][0]['M_Product_ID']['id'], 123);
      expect(body['order-line'][0]['QtyEntered'], 2);
      expect(body['order-line'][0]['PriceActual'], 12.5);
      expect(body['pos-payment'][0], {
        'PayAmt': 25,
        'C_POSTenderType_ID': {'id': 8},
      });
      expect(event['breadcrumbs'].last['message'], SaleAction.failed.label);
    },
  );
}
