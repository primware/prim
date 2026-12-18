import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:stack_trace/stack_trace.dart';

import '../API/endpoint.dart';
import '../API/pos.api.dart';
import '../API/token.api.dart';
import '../API/user.api.dart';
import 'sale_trace.dart';

class Monitoring {
  static http.Client? _client;
  static final _random = Random.secure();
  static int _pending = 0;

  static void start({http.Client? client}) {
    if (!const bool.fromEnvironment('GLITCHTIP_ENABLED', defaultValue: true)) {
      return;
    }
    _client = client ?? http.Client();
    CurrentLogMessage.onError = (operation, status) {
      report(
        operation,
        status == null
            ? 'application'
            : status >= 400
            ? 'http'
            : 'unexpected_response',
        status: status,
        warning:
            (operation == 'preAuth' || operation == 'usuarioAuth') &&
            (status == 401 || status == 403),
        critical:
            operation == 'postInvoicePaymentBatch' &&
            status != null &&
            (status == 200 || status >= 500 || status == 408),
        stack: StackTrace.current,
      );
    };
  }

  static String newId() => List.generate(
    16,
    (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();

  static void report(
    String operation,
    String reason, {
    Object? error,
    StackTrace? stack,
    int? status,
    String? attempt,
    int? recordId,
    String? action,
    String? method,
    int? elapsedMs,
    bool critical = false,
    bool warning = false,
    String? documentStatus,
    int? lines,
    bool? refund,
    SaleTrace? sale,
  }) {
    final client = _client;
    if (client == null || _pending >= 8) return;
    try {
      final signedIn = Token.auth?.isNotEmpty == true;
      method ??= sale?.method;
      final tags = <String, String>{
        'operation': operation,
        'reason': reason,
        'os': kIsWeb ? 'web' : defaultTargetPlatform.name,
        'severity': critical
            ? 'critical'
            : warning
            ? 'warning'
            : 'error',
        if (status != null) 'http.status_code': '$status',
        if (method != null) 'http.method': method,
        if (action != null) 'doc_action': action,
        if (documentStatus != null &&
            RegExp(r'^[A-Z]{2}$').hasMatch(documentStatus))
          'doc_status': documentStatus,
        if (refund != null) 'refund': '$refund',
        if (attempt != null) 'attempt': attempt,
        if (sale?.displayedSequence case final String sequence)
          'expected_document_no': sequence,
        if (signedIn) ...{
          if (Token.client != null) 'AD_Client_ID': '${Token.client}',
          if (Token.organitation != null) 'AD_Org_ID': '${Token.organitation}',
          if (Token.rol != null) 'AD_Role_ID': '${Token.rol}',
          if (POS.cPosID != null) 'C_POS_ID': '${POS.cPosID}',
          if ((POS.warehouseID ?? Token.warehouseID) != null)
            'M_Warehouse_ID': '${POS.warehouseID ?? Token.warehouseID}',
        },
      };
      final title = [
        operation,
        reason,
        if (status != null) 'HTTP $status',
        if (error != null) error.runtimeType.toString(),
      ].join(' | ');
      final frames = stack == null
          ? <Map<String, dynamic>>[]
          : Trace.from(stack).frames
                .where(
                  (frame) =>
                      frame.uri.scheme == 'package' &&
                      frame.uri.path.startsWith('primware/') &&
                      !frame.uri.path.endsWith('/monitoring.dart') &&
                      !frame.uri.path.endsWith('/token.api.dart'),
                )
                .take(24)
                .toList()
                .reversed
                .map(
                  (frame) => {
                    'filename': frame.uri.path,
                    'function': frame.member,
                    'lineno': frame.line,
                    'in_app': true,
                  },
                )
                .toList();
      final id = newId();
      final event = {
        'event_id': id,
        'platform': 'dart',
        'level': critical
            ? 'fatal'
            : warning
            ? 'warning'
            : 'error',
        'message': title,
        'tags': tags,
        'fingerprint': [
          title,
          if (frames.isNotEmpty) frames.last['function'] ?? operation,
        ],
        if (AppInfo.appVersion != null)
          'release': 'primware@${AppInfo.appVersion}',
        if (signedIn && UserData.id != null)
          'user': {
            'id': '${UserData.id}',
            if (UserData.name != null) 'username': UserData.name,
          },
        if (sale != null && sale.actions.isNotEmpty)
          'breadcrumbs': sale.actions,
        'extra': {
          if (sale?.body != null)
            'order_request': {
              'method': sale!.method,
              'path': '/api/v1/windows/sales-order',
              'body': sale.body,
            },
          if (recordId != null) 'record_id': recordId,
          if (elapsedMs != null) 'duration_ms': elapsedMs,
          if (lines != null) 'lines': lines,
        },
        if (frames.isNotEmpty)
          'exception': {
            'values': [
              {
                'type': error?.runtimeType.toString() ?? operation,
                'value': title,
                'stacktrace': {'frames': frames},
              },
            ],
          },
      };
      final body = [
        {'event_id': id},
        {'type': 'event'},
        event,
      ].map(jsonEncode).join('\n');
      unawaited(_send(client, body));
    } catch (_) {}
  }

  static Future<void> _send(http.Client client, String body) async {
    _pending++;
    try {
      final request = http.Request('POST', Uri.parse(EndPoints.glitchTip))
        ..followRedirects = false
        ..headers['Content-Type'] = 'application/x-sentry-envelope'
        ..headers['X-Sentry-Auth'] =
            'Sentry sentry_version=7, sentry_key=${EndPoints.glitchTipKey}'
        ..bodyBytes = utf8.encode(body);
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 8));
      await response.stream.drain<void>().timeout(const Duration(seconds: 8));
    } catch (_) {
    } finally {
      _pending--;
    }
  }
}
