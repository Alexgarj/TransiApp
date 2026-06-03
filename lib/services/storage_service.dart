import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import '../models/usuario_model.dart';

class StorageService {
  static const String _tokenKey            = 'auth_token';
  static const String _usuarioKey          = 'usuario_data';
  static const String _ciKey               = 'usuario_ci';
  static const String _kCIBio              = 'bio_ci';
  static const String _kPINBio             = 'bio_pin';
  static const String _kPrimerLanz         = 'primer_lanzamiento';
  static const String _kBloqueado          = 'app_bloqueada';
  static const String _kTipoSesion         = 'tipo_sesion';
  static const String _kCuentasRegistradas = 'cuentas_registradas';

  // Singleton estático — se inicializa UNA sola vez en main()
  // y nunca más puede ser null
  static SharedPreferences? _staticPrefs;
  SharedPreferences get _prefs {
    assert(_staticPrefs != null,
        'StorageService.init() debe llamarse antes de usar StorageService');
    return _staticPrefs!;
  }

  /// Llama esto UNA vez en main() antes de runApp()
  static Future<void> initStatic() async {
    _staticPrefs = await SharedPreferences.getInstance();
  }

  /// Compatibilidad — no hace nada si ya está inicializado
  Future<void> init() async {
    _staticPrefs ??= await SharedPreferences.getInstance();
  }

  // ── Token ──
  Future<bool> guardarToken(String token) async =>
      _prefs.setString(_tokenKey, token);
  String? obtenerToken() => _prefs.getString(_tokenKey);
  Future<bool> eliminarToken() async => _prefs.remove(_tokenKey);
  bool tieneToken() {
    final t = _prefs.getString(_tokenKey);
    return t != null && t.isNotEmpty;
  }

  // ── Usuario ──
  Future<bool> guardarUsuario(UsuarioModel usuario) async {
    await _prefs.setString(_usuarioKey, jsonEncode(usuario.toJson()));
    await _prefs.setString(_ciKey, usuario.ci);
    return true;
  }

  UsuarioModel? obtenerUsuario() {
    final s = _prefs.getString(_usuarioKey);
    if (s == null) return null;
    try { return UsuarioModel.fromJson(jsonDecode(s) as Map<String, dynamic>); }
    catch (_) { return null; }
  }

  String? obtenerCiGuardado() => _prefs.getString(_ciKey);

  Future<bool> eliminarUsuario() async {
    await _prefs.remove(_usuarioKey);
    await _prefs.remove(_ciKey);
    return true;
  }

  // ── Sesión ──
  Future<void> limpiarSesion() async {
    await eliminarToken();
    await eliminarUsuario();
    await _prefs.remove(_kTipoSesion);
  }

  Future<void> guardarTipoSesion(String tipo) async =>
      _prefs.setString(_kTipoSesion, tipo);
  String? obtenerTipoSesion() => _prefs.getString(_kTipoSesion);

  // ── Genérico clave-valor ──
  Future<bool> guardar(String key, String value) async =>
      _prefs.setString(key, value);
  String? obtener(String key) => _prefs.getString(key);
  Future<bool> eliminar(String key) async => _prefs.remove(key);

  // ── Objetos JSON ──
  Future<bool> guardarObjeto(String key, Map<String, dynamic> obj) async =>
      _prefs.setString(key, jsonEncode(obj));

  Map<String, dynamic>? obtenerObjeto(String key) {
    final s = _prefs.getString(key);
    if (s == null) return null;
    try { return jsonDecode(s) as Map<String, dynamic>; }
    catch (_) { return null; }
  }

  // ── Preferencias UI ──
  Future<void> guardarTema(bool isDark) async =>
      _prefs.setBool('pref_tema_oscuro', isDark);
  bool obtenerTema() => _prefs.getBool('pref_tema_oscuro') ?? true;

  Future<void> guardarPreferencia(String key, String value) async =>
      _prefs.setString('pref_$key', value);
  String? obtenerPreferencia(String key) => _prefs.getString('pref_$key');

  // ── Biometría ──
  Future<void> guardarCIBio(String ci)   async => _prefs.setString(_kCIBio, ci);
  Future<void> guardarPINBio(String pin) async => _prefs.setString(_kPINBio, pin);
  String? obtenerCIBio()  => _prefs.getString(_kCIBio);
  String? obtenerPINBio() => _prefs.getString(_kPINBio);
  Future<void> limpiarBio() async {
    await _prefs.remove(_kCIBio);
    await _prefs.remove(_kPINBio);
  }

  // ── Primer lanzamiento ──
  bool esPrimerLanzamiento() => _prefs.getBool(_kPrimerLanz) ?? true;
  Future<void> marcarLanzamiento() async =>
      _prefs.setBool(_kPrimerLanz, false);

  // ── Bloqueo de app ──
  Future<void> bloquearApp()    async => _prefs.setBool(_kBloqueado, true);
  Future<void> desbloquearApp() async => _prefs.setBool(_kBloqueado, false);
  bool estaAppBloqueada() => _prefs.getBool(_kBloqueado) ?? false;

  // ── Cuentas registradas ──
  Future<void> marcarCuentaRegistrada(String tipo) async {
    final lista = obtenerCuentasRegistradas();
    if (!lista.contains(tipo)) {
      lista.add(tipo);
      await _prefs.setStringList(_kCuentasRegistradas, lista);
    }
  }

  List<String> obtenerCuentasRegistradas() =>
      _prefs.getStringList(_kCuentasRegistradas) ?? [];

  bool tieneCuenta(String tipo) => obtenerCuentasRegistradas().contains(tipo);

  Future<void> limpiarCuentasRegistradas() async =>
      _prefs.remove(_kCuentasRegistradas);
}
