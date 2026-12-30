import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart';
import 'package:intl/intl.dart';
import '../../../API/endpoint.dart';
import 'close_cash_dates.dart';
import '../../../API/token.api.dart';
import '../../../API/user.api.dart';
import '../../../API/pos.api.dart';
import '../../Auth/auth_funtions.dart';

Future<List<Map<String, dynamic>>> fetchRecords({required BuildContext context, String? filter, bool onlyMyRecords = true}) async {
  try {
    await usuarioAuth(context: context);

    filter = onlyMyRecords == true ? 'SalesRep_ID eq ${UserData.id}' : '';

    final response = await get(
      Uri.parse('${EndPoints.cdsCloseCash}?\$filter=$filter&\$orderby=DateTrx desc&\$expand=CDS_CloseCash_Line'),
      headers: {'Content-Type': 'application/json; charset=UTF-8', 'Authorization': Token.auth!},
    );

    if (response.statusCode == 200) {
      final jsonResponse = json.decode(utf8.decode(response.bodyBytes));
      final List records = jsonResponse['records'];

      return records.map((record) {
        return {
          'id': record['id'],
          'Created': record['Created'],
          'DateFrom': record['DateFrom'],
          'DateTrx': record['DateTrx'],
          'GrandTotal': record['GrandTotal'],
          'TotalOrders': record['CDS_QtyOrder'] + record['CDS_QtyRefund'],

          'C_POS_ID': {'id': record['C_POS_ID']?['id'], 'name': record['C_POS_ID']?['identifier']},
          'SalesRep_ID': {'id': record['SalesRep_ID']?['id'], 'name': record['SalesRep_ID']?['identifier']},
          'CDS_CloseCash_Line': record['CDS_CloseCash_Line'] ?? [],
          'DocStatus': record['DocStatus']['id'],
        };
      }).toList();
    } else {
      debugPrint('Error al obtener Cierre de cajas: ${response.body}');
      return [];
    }
  } catch (e) {
    debugPrint('Error de red en fetchRecords: $e');
    return [];
  }
}

Future<Map<String, dynamic>?> fetchCloseCash({required BuildContext context, required int closeCashId}) async {
  try {
    await usuarioAuth(context: context);

    final response = await get(
      Uri.parse('${EndPoints.cdsCloseCash}?\$filter=id eq $closeCashId&\$orderby=DateTrx desc&\$expand=CDS_CloseCash_Line'),
      headers: {'Content-Type': 'application/json; charset=UTF-8', 'Authorization': Token.auth!},
    );

    if (response.statusCode == 200) {
      final jsonResponse = json.decode(utf8.decode(response.bodyBytes));
      final List records = jsonResponse['records'] ?? [];

      if (records.isEmpty) {
        return null;
      }

      final record = records.first as Map<String, dynamic>;

      // Fallback de vendedor: si no viene SalesRep_ID, usamos CreatedBy
      final Map<String, dynamic>? salesRep =
          (record['SalesRep_ID'] as Map<String, dynamic>?) ?? (record['CreatedBy'] as Map<String, dynamic>?);

      final List<dynamic> lines = (record['CDS_CloseCash_Line'] ?? []) as List;

      final payments = lines.map((l) {
        final line = l as Map<String, dynamic>;
        return {
          'C_POSTenderType_ID': {'id': line['C_POSTenderType_ID']?['id'], 'identifier': line['C_POSTenderType_ID']?['identifier']},
          'PayAmt': line['PayAmt'] ?? 0,
          'C_DocType_ID': {'id': line['C_DocType_ID']?['id'], 'identifier': line['C_DocType_ID']?['identifier']},
        };
      }).toList();

      final int qtyOrder = (record['CDS_QtyOrder'] ?? 0) as int;
      final int qtyRefund = (record['CDS_QtyRefund'] ?? 0) as int;

      return {
        'id': record['id'],
        'Created': record['Created'],
        'DateFrom': record['DateFrom'],
        'DateTrx': record['DateTrx'],
        'IsActive': record['IsActive'] ?? true,
        'Processed': record['Processed'] ?? false,
        'GrandTotal': record['GrandTotal'] ?? 0,

        // Cantidades
        'QtyOrders': qtyOrder,
        'QtyReturns': qtyRefund,
        'TotalOrders': qtyOrder + qtyRefund,

        // Órdenes
        'TaxBaseAmt': record['CDS_TaxBaseAmt'] ?? 0,
        'TaxAmt': record['CDS_TaxAmt'] ?? 0,
        'ExemptAmt': record['CDS_TotalExemptOrders'] ?? 0,
        'TotalOrdersAmt': record['CDS_TotalOrders'] ?? record['GrandTotal'] ?? 0,

        // Devoluciones
        'ReturnTaxBaseAmt': record['CDS_TaxBaseAmtRefund'] ?? 0,
        'ReturnTaxAmt': record['CDS_TaxAmtRefund'] ?? 0,
        'ReturnExemptAmt': record['CDS_TotalExemptRefund'] ?? 0,
        'TotalReturnsAmt': record['CDS_TotalRefund'] ?? 0,

        // Referencias
        'C_POS_ID': {'id': record['C_POS_ID']?['id'], 'name': record['C_POS_ID']?['identifier']},
        'SalesRep_ID': {'id': salesRep?['id'], 'name': salesRep?['identifier']},
        'DocStatus': record['DocStatus']?['id'],

        // Líneas (raw)
        'CDS_CloseCash_Line': lines,

        // Líneas normalizadas para UI
        'payments': payments,
      };
    } else {
      debugPrint('Error al obtener detalle Cierre de caja: ${response.body}');
      return null;
    }
  } catch (e) {
    debugPrint('Error de red en fetchCloseCashDetailById: $e');
    return null;
  }
}

Future<Map<String, dynamic>> _postNewCloseCash({
  required int salesRepID,
  required int terminalID,
}) async {
  try {
    // DateTrx no se envía: el servidor la asigna con su hora al crear el registro, para no
    // depender del reloj ni de la zona horaria del dispositivo.
    final Map<String, dynamic> data = {
      "SalesRep_ID": {"id": salesRepID},
      "C_POS_ID": {"id": terminalID},
    };

    final response = await post(
      Uri.parse(EndPoints.cdsCloseCash),
      headers: {'Content-Type': 'application/json', 'Authorization': Token.auth!},
      body: jsonEncode(data),
    );

    if (response.statusCode != 201) {
      CurrentLogMessage.add('Error al crear y completar el cierre de caja: ${response.body}', level: 'ERROR', tag: 'postNewCloseCash', status: response.statusCode);

      return {'success': false, 'message': 'Error al crear y completar el cierre de caja.'};
    }

    final Map<String, dynamic> jsonData = jsonDecode(utf8.decode(response.bodyBytes));
    final int? closeCashId = jsonData['id'] as int?;
    if (closeCashId == null || closeCashId <= 0) {
      CurrentLogMessage.add('Cierre sin ID', level: 'ERROR', tag: 'postNewCloseCash', status: response.statusCode);
      return {'success': false, 'message': 'El servidor creó el cierre sin devolver su identificador.'};
    }

    final processResult = await refreshCloseCash(cdsCloseCashID: closeCashId);
    if (processResult['success'] != true) {
      return {
        'success': false,
        'Record_ID': closeCashId,
        'message': processResult['message'] ?? 'El cierre fue creado, pero no se pudo calcular.',
      };
    }

    return {'success': true, 'Record_ID': closeCashId};
  } catch (e) {
    CurrentLogMessage.add('Excepción general: $e', level: 'ERROR', tag: 'postNewCloseCash');
    return {'success': false, 'message': 'Excepción inesperada: $e'};
  }
}

Future<Map<String, dynamic>> refreshCloseCash({required int cdsCloseCashID}) async {
  try {
    // CloseCash.java carga el encabezado mediante CDS_CloseCash_ID y obtiene
    // desde ese registro C_POS_ID, SalesRep_ID, DateTrx y los demás datos.
    final Map<String, dynamic> data = {'CDS_CloseCash_ID': cdsCloseCashID};

    final response = await post(
      Uri.parse(Processes.cdsCloseCashProcess),
      headers: {'Content-Type': 'application/json', 'Authorization': Token.auth!},
      body: jsonEncode(data),
    );

    Map<String, dynamic>? responseData;
    try {
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is Map<String, dynamic>) responseData = decoded;
    } catch (_) {
      // El status HTTP todavía permite informar una respuesta no JSON.
    }

    final bool processFailed = responseData == null || responseData['isError'] == true || responseData['success'] == false;
    if (response.statusCode != 200 || processFailed) {
      final message = _processErrorMessage(
        responseData,
        fallback: response.statusCode == 200
            ? 'El proceso no pudo calcular el cierre de caja.'
            : 'Error al ejecutar el proceso de cierre de caja (HTTP ${response.statusCode}).',
      );
      CurrentLogMessage.add('Error al actualizar el cierre de caja: ${response.body}', level: 'ERROR', tag: 'refreshCloseCash', status: response.statusCode);

      return {'success': false, 'message': message};
    }

    return {'success': true, 'message': responseData['summary']};
  } catch (e) {
    CurrentLogMessage.add('Excepción general: $e', level: 'ERROR', tag: 'refreshCloseCash');
    return {'success': false, 'message': 'Excepción inesperada: $e'};
  }
}

String _processErrorMessage(Map<String, dynamic>? data, {required String fallback}) {
  if (data == null) return fallback;

  for (final key in ['summary', 'message', 'error']) {
    final value = data[key]?.toString().trim();
    if (value != null && value.isNotEmpty) return value;
  }

  final logs = data['logs'];
  if (logs is List) {
    for (final rawLog in logs.reversed) {
      if (rawLog is Map) {
        for (final key in ['message', 'msg', 'summary']) {
          final value = rawLog[key]?.toString().trim();
          if (value != null && value.isNotEmpty) return value;
        }
      }
    }
  }

  return fallback;
}

Future<Map<String, dynamic>> updateCloseCashStatus({required int cdsCloseCashID}) async {
  try {
    final Map<String, dynamic> data = {"DocStatus": 'CO', "Processed": true};

    final response = await put(
      Uri.parse('${EndPoints.cdsCloseCash}/$cdsCloseCashID'),
      headers: {'Content-Type': 'application/json', 'Authorization': Token.auth!},
      body: jsonEncode(data),
    );

    if (response.statusCode != 200) {
      CurrentLogMessage.add('Error al cerrar el cierre de caja: ${response.body}', level: 'ERROR', tag: 'updateCloseCashStatus', status: response.statusCode);

      return {'success': false, 'message': 'Error al cerrar el cierre de caja.'};
    }

    return {'success': true};
  } catch (e) {
    CurrentLogMessage.add('Excepción general: $e', level: 'ERROR', tag: 'updateCloseCashStatus');
    return {'success': false, 'message': 'Excepción inesperada: $e'};
  }
}

Future<Map<String, dynamic>> updateCloseCashDateTrx({required int cdsCloseCashID}) async {
  try {
    final String nowText = DateFormat('yyyy-MM-dd HH:mm:ss').format(DateTime.now());
    final String dateTrxIso = formatCloseCashDateForApi(nowText);
    final Map<String, dynamic> data = {"DateTrx": dateTrxIso};

    final response = await put(
      Uri.parse('${EndPoints.cdsCloseCash}/$cdsCloseCashID'),
      headers: {'Content-Type': 'application/json', 'Authorization': Token.auth!},
      body: jsonEncode(data),
    );

    if (response.statusCode != 200) {
      CurrentLogMessage.add('Error al cerrar el cierre de caja: ${response.body}', level: 'ERROR', tag: 'updateCloseCashDateTrx', status: response.statusCode);

      return {'success': false, 'message': 'Error al cerrar el cierre de caja.'};
    }

    return {'success': true};
  } catch (e) {
    CurrentLogMessage.add('Excepción general: $e', level: 'ERROR', tag: 'updateCloseCashDateTrx');
    return {'success': false, 'message': 'Excepción inesperada: $e'};
  }
}

Future<Map<String, dynamic>> openCloseCash({
  required Future<bool> Function() renewSession,
}) async {
  final salesRepID = UserData.id;
  final terminalID = POS.cPosID;
  if (salesRepID == null || salesRepID <= 0 || terminalID == null || terminalID <= 0) {
    return {'success': false, 'message': 'Verifique el usuario y la terminal antes de cerrar la caja.'};
  }

  const failure = {'success': false, 'message': 'No se pudo verificar el borrador de caja. Intente nuevamente.'};
  const sessionFailure = {'success': false, 'message': 'Verifique la sesión y la terminal antes de volver a intentar el cierre.'};
  final uri = Uri.parse(EndPoints.cdsCloseCash).replace(queryParameters: {
    r'$filter': "DocStatus eq 'DR' and SalesRep_ID eq $salesRepID and C_POS_ID eq $terminalID",
    r'$orderby': 'DateTrx desc',
    r'$top': '1',
  });

  bool sameSession() => UserData.id == salesRepID && POS.cPosID == terminalID;
  Future<Response> lookup() => get(uri, headers: {'Authorization': Token.auth!}).timeout(const Duration(seconds: 30));

  try {
    final needsToken = Token.auth?.trim().isNotEmpty != true;
    if (needsToken && (!await renewSession() || !sameSession())) return sessionFailure;
    var response = await lookup();
    if (response.statusCode == 401 && !needsToken) {
      if (!await renewSession() || !sameSession()) return sessionFailure;
      response = await lookup();
    }
    if (!sameSession()) return sessionFailure;
    if (response.statusCode != 200) return failure;

    final data = jsonDecode(utf8.decode(response.bodyBytes));
    if (data is! Map || data['isError'] == true || data['success'] == false) return failure;
    final records = data['records'];
    if (records is! List) return failure;
    if (records.isEmpty) {
      if ((data['row-count'] ?? 0) != 0) return failure;
      return await _postNewCloseCash(salesRepID: salesRepID, terminalID: terminalID);
    }

    final draft = records.first;
    final id = draft['id'];
    if (id is! int || id <= 0 || draft['SalesRep_ID']['id'] != salesRepID ||
        draft['C_POS_ID']['id'] != terminalID || draft['DocStatus']['id'] != 'DR') {
      return failure;
    }
    final update = await updateCloseCashDateTrx(cdsCloseCashID: id);
    if (update['success'] != true) return update;
    if (!sameSession()) return sessionFailure;
    final process = await refreshCloseCash(cdsCloseCashID: id);
    return {...process, 'Record_ID': id};
  } catch (e) {
    debugPrint('Error al verificar el borrador de caja: $e');
    return failure;
  }
}
