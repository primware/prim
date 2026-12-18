enum SaleAction {
  opened('Venta abierta'),
  resumed('Venta retomada'),
  seller('Vendedor seleccionado'),
  customer('Cliente seleccionado'),
  removedCustomer('Cliente retirado'),
  added('Producto agregado'),
  edited('Línea modificada'),
  removed('Producto eliminado'),
  payment('Método de pago editado'),
  clearedPayments('Pagos reiniciados'),
  discount('Descuento modificado'),
  yappy('Solicitud de pago Yappy'),
  voidPayment('Pago anulado'),
  document('Acción del documento seleccionada'),
  process('Procesar'),
  confirmed('Procesamiento confirmado'),
  submitted('Solicitud de orden enviada'),
  failed('Error al procesar la orden'),
  received('ID de orden recibido'),
  readback('Verificación de estado solicitada');

  const SaleAction(this.label);
  final String label;
}

class SaleTrace {
  final _actions = <Map<String, dynamic>>[];
  Map<String, dynamic>? _body;
  String? _method;
  String? _displayedSequence;

  List<Map<String, dynamic>> get actions => List.unmodifiable(_actions);
  Map<String, dynamic>? get body => _body;
  String? get method => _method;
  String? get displayedSequence => _displayedSequence;

  void reset({bool resumed = false}) {
    _actions.clear();
    beginAttempt();
    add(resumed ? SaleAction.resumed : SaleAction.opened);
  }

  void add(
    SaleAction action, {
    Object? product,
    Object? tender,
    Object? quantity,
  }) {
    final data = {
      if (product is int) 'product_id': product,
      if (tender is int) 'tender_id': tender,
      if (quantity is num && quantity.isFinite) 'quantity': quantity,
    };
    if (action == SaleAction.payment &&
        _actions.isNotEmpty &&
        _actions.last['message'] == action.label &&
        _actions.last['data']?['tender_id'] == tender) {
      _actions.removeLast();
    }
    _actions.add({
      'timestamp': DateTime.now().toUtc().toIso8601String(),
      'category': 'pos',
      'type': 'default',
      'level': 'info',
      'message': action.label,
      if (data.isNotEmpty) 'data': data,
    });
    if (_actions.length > 20) _actions.removeAt(0);
  }

  void beginAttempt({String? displayedSequence}) {
    _displayedSequence =
        displayedSequence == null || displayedSequence.trim().isEmpty
        ? null
        : displayedSequence;
    _body = null;
    _method = null;
  }

  static Map<String, dynamic> _fields(Map source, List<String> allowed) {
    final result = <String, dynamic>{};
    for (final key in allowed) {
      final value = source[key];
      if (value is num && value.isFinite || value is bool) {
        result[key] = value;
      } else if (value is Map && value['id'] is int) {
        result[key] = {'id': value['id']};
      }
    }
    return result;
  }

  void capture(Map<String, dynamic> order, {required bool update}) {
    _method = update ? 'PUT' : 'POST';
    final lines = order['order-line'];
    final payments = order['pos-payment'];
    final action = order['doc-action'];
    final rule = order['PaymentRule'];
    _body = {
      ..._fields(order, const [
        'AD_Org_ID',
        'M_Warehouse_ID',
        'C_DocTypeTarget_ID',
        'C_PaymentTerm_ID',
        'M_PriceList_ID',
        'IsSOTrx',
        'Ref_Order_ID',
      ]),
      if (action is String && RegExp(r'^[A-Za-z]{2,3}$').hasMatch(action))
        'doc-action': action,
      if (rule is String && RegExp(r'^[A-Z]$').hasMatch(rule))
        'PaymentRule': rule,
      if (lines is List)
        'order-line': [
          for (final line in lines.whereType<Map>().take(100))
            _fields(line, const [
              'M_Product_ID',
              'C_Tax_ID',
              'C_Charge_ID',
              'QtyEntered',
              'QtyOrdered',
              'PriceActual',
              'PriceEntered',
              'PriceList',
              'IsGlobalDiscount',
            ]),
        ],
      if (lines is List && lines.length > 100)
        'omitted_lines': lines.length - 100,
      if (payments is List)
        'pos-payment': [
          for (final payment in payments.whereType<Map>().take(30))
            _fields(payment, const ['C_POSTenderType_ID', 'PayAmt']),
        ],
      if (payments is List && payments.length > 30)
        'omitted_payments': payments.length - 30,
    };
    add(SaleAction.submitted);
  }
}
