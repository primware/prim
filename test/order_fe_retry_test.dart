import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_localization/flutter_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:primware/API/endpoint.dart';
import 'package:primware/API/token.api.dart';
import 'package:primware/localization/app_locale.dart';
import 'package:primware/views/Home/order/my_order_detail.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> main() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  SharedPreferences.setMockInitialValues({});
  final localization = FlutterLocalization.instance;
  await localization.ensureInitialized();
  localization.init(
    mapLocales: [const MapLocale('es', AppLocale.es)],
    initLanguageCode: 'es',
  );
  const message = 'Rechazado: Número del documento fiscal duplicado';
  const retry = 'Reintentar Factura Electrónica';
  const rejected = {
    'id': 2,
    'FE_ResponseCode': 400,
    'FE_ResponseMessage': message,
  };
  const accepted = {
    'id': 3,
    'FE_ResponseCode': '200',
    'FE_ResponseQR': 'https://example.invalid/qr',
  };
  final posts = <http.Request>[];

  setUp(() {
    Base.baseURL = 'https://example.invalid';
    Token.auth = 'Bearer test';
    posts.clear();
  });

  Future<void> showOrder(
    WidgetTester tester,
    List<Map<String, dynamic>> logs, {
    int? invoiceId = 91,
    bool mobile = false,
  }) async {
    if (mobile) {
      await tester.binding.setSurfaceSize(const Size(360, 800));
      addTearDown(() => tester.binding.setSurfaceSize(null));
    }
    final client = MockClient((request) async {
      if (request.method == 'POST') {
        posts.add(request);
        return http.Response('{"isError":false}', 200);
      }
      return http.Response.bytes(
        utf8.encode(
          jsonEncode({
            'records': [
              {'id': invoiceId, 'FE_InvoiceResponseLog': logs},
            ],
          }),
        ),
        200,
      );
    });
    await http.runWithClient(() async {
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('es'),
          supportedLocales: localization.supportedLocales,
          localizationsDelegates: localization.localizationsDelegates,
          home: const OrderDetailPage(
            order: {
              'id': 42,
              'DocStatus': 'CO',
              'DocumentNo': '123',
              'Created': '2026-12-19T12:00:00Z',
              'doctypetarget': {'id': 2, 'name': 'POS'},
              'bpartner': {'name': 'Cliente'},
              'GrandTotal': 10,
              'C_OrderLine': [],
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
    }, () => client);
  }

  testWidgets(
    'rechazo sin QR muestra el motivo y pide confirmación antes de reenviar',
    (tester) async {
      await showOrder(tester, [rejected]);
      expect(find.textContaining('400'), findsOneWidget);
      expect(find.text(message), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      await tester.tap(find.text(retry));
      await tester.pumpAndSettle();
      expect(find.text('Sincronizar Factura Electrónica'), findsOneWidget);
      await tester.tap(find.text('No'));
      await tester.pumpAndSettle();
      expect(posts, isEmpty);
    },
  );

  testWidgets('confirmar sincroniza una vez la factura existente', (
    tester,
  ) async {
    await showOrder(tester, [rejected]);
    final client = MockClient((request) async {
      posts.add(request);
      return http.Response('{"isError":true}', 200);
    });
    await http.runWithClient(() async {
      await tester.tap(find.text(retry));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Sí'));
      await tester.pumpAndSettle();
    }, () => client);
    expect(posts.single.method, 'POST');
    expect(posts.single.url.toString(), Processes.syncFE);
    expect(jsonDecode(posts.single.body), {'C_Invoice_ID': 91});
  });

  testWidgets('en móvil un rechazo prevalece sobre un QR en la misma línea', (
    tester,
  ) async {
    await showOrder(tester, [
      {...rejected, 'FE_ResponseQR': 'https://example.invalid/qr'},
    ], mobile: true);
    expect(find.text(message), findsOneWidget);
    expect(find.text(retry), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
  });

  testWidgets('una autorización posterior oculta el rechazo anterior', (
    tester,
  ) async {
    await showOrder(tester, [rejected, accepted]);
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text(retry), findsNothing);
    expect(find.text(message), findsNothing);
  });

  testWidgets('sin log no ofrece reenvío', (tester) async {
    await showOrder(tester, []);
    expect(find.text(retry), findsNothing);
    expect(find.textContaining('Factura Electrónica'), findsNothing);
  });

  for (final code in ['200', '', '  ']) {
    testWidgets('un QR ausente con código "$code" no implica rechazo', (
      tester,
    ) async {
      await showOrder(tester, [
        {'id': 1, 'FE_ResponseCode': code},
      ]);
      expect(find.text(retry), findsNothing);
      expect(find.byType(QrImageView), findsNothing);
    });
  }

  testWidgets('sin ID de factura muestra el error sin permitir reenvío', (
    tester,
  ) async {
    await showOrder(tester, [rejected], invoiceId: null);
    expect(find.text(message), findsOneWidget);
    expect(find.text(retry), findsNothing);
  });
}
