class Token {
  static String? preAuth;
  static String? auth;
  static String? superAuth;
  static int? client;
  static int? rol;
  static int? organitation;
  static int? warehouseID; //? Estandar
  static String? adOrgInfoUU;

  static String tokenType = 'Bearer';
}

class CurrentLogMessage {
  static List<Map<String, dynamic>> log = [];
  static void Function(String operation, int? status)? onError;
  static void add(
    String message, {
    String level = 'INFO',
    String? tag,
    int? status,
    bool report = true,
  }) {
    if (report && level == 'ERROR') onError?.call(tag ?? 'app', status);
    final entry = {
      'ts': DateTime.now().toIso8601String(),
      'level': level,
      'tag': tag,
      'message': message,
    };
    log.add(entry);
    print(message);

    if (log.length > 1000) {
      log.removeAt(0);
    }
  }
}

class AppInfo {
  static String? appVersion;
}
