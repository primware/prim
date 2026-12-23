import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'product_repository.dart';

/// Productos favoritos compartidos entre la lista de Productos y el popup de
/// selección de productos de la orden. Se guardan en SharedPreferences por
/// servidor/cliente (`catalogCacheNamespace`).
class FavoriteProductsStore extends ChangeNotifier {
  FavoriteProductsStore._();
  static final FavoriteProductsStore instance = FavoriteProductsStore._();

  static const String _legacyKey = 'favorite_products';

  final Set<int> _ids = {};
  String? _loadedNamespace;
  String? _loadingNamespace;
  Future<void>? _loading;

  String get _namespace => ProductRepository.instance.catalogCacheNamespace;
  String get _key => '${_legacyKey}_$_namespace';

  Set<int> get ids => Set.unmodifiable(_ids);

  bool contains(Object? id) => _ids.contains(id);

  /// Carga los favoritos del servidor/cliente actual. Si todavía no existe la
  /// clave nueva, une los favoritos guardados antes por lista de precios
  /// (`favorite_products_<namespace>_<priceListID>`) y la clave genérica.
  Future<void> load() {
    final namespace = _namespace;
    if (_loadedNamespace == namespace) return Future.value();
    if (_loading != null && _loadingNamespace == namespace) return _loading!;
    _loadingNamespace = namespace;
    return _loading = _load(namespace).whenComplete(() => _loading = null);
  }

  Future<void> _load(String namespace) async {
    final prefs = await SharedPreferences.getInstance();
    var stored = prefs.getStringList(_key);
    if (stored == null) {
      final legacyPrefix = '${_key}_';
      final merged = <String>{
        ...?prefs.getStringList(_legacyKey),
        for (final key in prefs.getKeys().where((k) => k.startsWith(legacyPrefix)))
          ...?prefs.getStringList(key),
      };
      stored = merged.toList();
      await prefs.setStringList(_key, stored);
    }
    _ids
      ..clear()
      ..addAll(stored.map(int.tryParse).whereType<int>());
    _loadedNamespace = namespace;
    notifyListeners();
  }

  Future<void> toggle(int id) async {
    await load();
    if (!_ids.remove(id)) _ids.add(id);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_key, _ids.map((id) => id.toString()).toList());
  }
}
