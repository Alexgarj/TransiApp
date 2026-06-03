import 'dart:io';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import '../theme/nothing_theme.dart';
import '../services/supabase_service.dart';
import '../services/storage_service.dart';

class LoginConductorScreen extends StatefulWidget {
  final SupabaseService supabaseService;
  final StorageService  storageService;
  const LoginConductorScreen({
    required this.supabaseService,
    required this.storageService,
    super.key,
  });
  @override
  State<LoginConductorScreen> createState() => _LoginConductorScreenState();
}

class _LoginConductorScreenState extends State<LoginConductorScreen>
    with SingleTickerProviderStateMixin {

  final LocalAuthentication _localAuth = LocalAuthentication();
  final TextEditingController _ciCtrl  = TextEditingController();
  final TextEditingController _pinCtrl = TextEditingController();

  bool _bioDisponible       = false;
  bool _bioConfigurada      = false;
  bool _tieneSesionGuardada = false;
  bool _mostrarPin          = false;
  bool _cargando            = false;
  bool _ocultarPin          = true;

  late AnimationController _pulseCtrl;
  late Animation<double>   _pulseAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..repeat(reverse: true);
    _pulseAnim = Tween(begin: 1.0, end: 1.06).animate(
        CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    themeNotifier.addListener(_rebuild);
    _init();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _ciCtrl.dispose();
    _pinCtrl.dispose();
    themeNotifier.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  Future<void> _init() async {
    try {
      final disp  = await _localAuth.canCheckBiometrics;
      final tipos = await _localAuth.getAvailableBiometrics();
      final ciBio      = widget.storageService.obtenerCIBio();
      final ciGuardado = widget.storageService.obtenerCiGuardado();
      final ciValido   = (ciBio != null && ciBio.isNotEmpty) ||
                         (ciGuardado != null && ciGuardado.isNotEmpty);
      setState(() {
        _bioDisponible  = disp && tipos.isNotEmpty;
        // Mostrar huella siempre si el dispositivo la tiene,
        // aunque no haya CI guardado (se pedirá PIN la primera vez)
        _bioConfigurada = disp && tipos.isNotEmpty;
        _tieneSesionGuardada = ciValido;
      });
    } catch (_) {
      setState(() { _bioDisponible = false; _bioConfigurada = false; });
    }
    if (_bioDisponible && _bioConfigurada && _tieneSesionGuardada) {
      await Future.delayed(const Duration(milliseconds: 400));
      if (mounted) _autenticarConHuella();
    }
  }

  Future<void> _autenticarConHuella() async {
    if (!_bioDisponible || !_bioConfigurada) return;
    setState(() => _cargando = true);
    try {
      final ok = await _localAuth.authenticate(
        localizedReason: 'Confirma tu identidad para ingresar',
        options: const AuthenticationOptions(
            biometricOnly: true, stickyAuth: true, useErrorDialogs: true),
      );
      if (!ok || !mounted) { setState(() => _cargando = false); return; }

      final pinGuardado = widget.storageService.obtenerPINBio();
      final ciGuardado  = widget.storageService.obtenerCIBio()
                       ?? widget.storageService.obtenerCiGuardado();

      if (ciGuardado == null) {
        setState(() { _cargando = false; _mostrarPin = true; });
        return;
      }
      if (pinGuardado == null) {
        setState(() { _cargando = false; _mostrarPin = true; });
        _snack('Ingresa tu PIN una vez para habilitar la huella.');
        return;
      }

      final res = await widget.supabaseService.loginConductor(
          ci: ciGuardado, pin: pinGuardado);
      if (!mounted) return;

      if (res['exito'] == true) {
        if (res['conductor'] != null)
          await widget.storageService.guardarObjeto('conductor_data', res['conductor']);
        await widget.storageService.guardarTipoSesion('conductor');
        await widget.storageService.marcarCuentaRegistrada('conductor');
        await widget.storageService.desbloquearApp();
        Navigator.of(context).pushNamedAndRemoveUntil('/panel-conductor', (_) => false);
      } else {
        _snack(res['mensaje'] ?? 'Error al autenticar.');
        
        setState(() { _bioConfigurada = false; _cargando = false; });
      }
    } catch (e) {
      _snack(_mensajeError(e));
      setState(() => _cargando = false);
    }
  }

  Future<void> _loginConPin() async {
    final pin = _pinCtrl.text.trim();
    if (pin.length != 4) { _snack('PIN debe tener 4 dígitos'); return; }

    // Si no hay CI guardado necesitamos que lo ingrese
    final ci = _ciCtrl.text.trim().isNotEmpty
        ? _ciCtrl.text.trim()
        : (widget.storageService.obtenerCIBio()
           ?? widget.storageService.obtenerCiGuardado());

    if (ci == null || ci.isEmpty) {
      _snack('Ingresa tu CI para continuar');
      setState(() => _mostrarCi = true);
      return;
    }

    setState(() => _cargando = true);
    try {
      final res = await widget.supabaseService.loginConductor(ci: ci, pin: pin);
      if (!mounted) return;
      if (res['exito'] == true) {
        if (res['conductor'] != null)
          await widget.storageService.guardarObjeto('conductor_data', res['conductor']);
        await widget.storageService.guardarTipoSesion('conductor');
        await widget.storageService.marcarCuentaRegistrada('conductor');
        await widget.storageService.desbloquearApp();
        await widget.storageService.guardarCIBio(ci);
        await widget.storageService.guardarPINBio(pin);
        Navigator.of(context).pushNamedAndRemoveUntil('/panel-conductor', (_) => false);
      } else {
        _snack(res['mensaje'] ?? 'CI o PIN incorrecto');
      }
    } catch (e) {
      _snack(_mensajeError(e));
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  bool _mostrarCi = false;

  String _mensajeError(dynamic e) {
    final s = e.toString();
    if (e is SocketException || s.contains('SocketException') ||
        s.contains('Failed host lookup') || s.contains('No address associated')) {
      return 'Sin conexión a internet. Verifica tu red.';
    }
    if (s.contains('ClientException')) return 'Error de red. Revisa tu conexión.';
    return 'Error inesperado. Intenta de nuevo.';
  }

  void _snack(String m) {
    if (!mounted) return;
    final sinInternet = m.contains('internet') || m.contains('conexión') || m.contains('red');
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Row(children: [
        Icon(sinInternet ? Icons.wifi_off : Icons.error_outline,
            color: Colors.white, size: 18),
        const SizedBox(width: 10),
        Expanded(child: Text(m,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 11))),
      ]),
      backgroundColor: NothingTheme.error,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
      duration: const Duration(seconds: 4)));
  }

  Future<void> _cerrarSesionYCambiar() async {
    final dark = themeNotifier.isDark;
    await showModalBottomSheet(
      context: context,
      backgroundColor: NothingTheme.surf(dark),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (_) {
        final prim = NothingTheme.prim(dark);
        final sec  = NothingTheme.sec(dark);
        final div  = NothingTheme.div(dark);
        final surf = NothingTheme.surf(dark);
        return Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(width: 40, height: 3,
                decoration: BoxDecoration(color: div,
                    borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 20),
            Text('CAMBIAR MODO', style: TextStyle(
                fontFamily: 'monospace', fontSize: 13,
                fontWeight: FontWeight.w900, letterSpacing: 2, color: prim)),
            const SizedBox(height: 6),
            Text('Selecciona la cuenta a la que quieres acceder',
                style: TextStyle(fontFamily: 'monospace', fontSize: 10, color: sec)),
            const SizedBox(height: 24),
            // Ir a pasajero
            GestureDetector(
              onTap: () async {
                Navigator.pop(context);
                await widget.storageService.guardarTipoSesion('usuario');
                if (mounted) Navigator.of(context).pushReplacementNamed('/bienvenida');
              },
              child: Container(
                width: double.infinity, padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: surf,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: NothingTheme.accentBlue.withOpacity(0.4))),
                child: Row(children: [
                  const Icon(Icons.person_outline,
                      color: NothingTheme.accentBlue, size: 18),
                  const SizedBox(width: 12),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('PASAJERO', style: TextStyle(fontFamily: 'monospace',
                        fontSize: 11, fontWeight: FontWeight.w700,
                        color: NothingTheme.accentBlue)),
                    Text('Cambiar a cuenta pasajero', style: TextStyle(
                        fontFamily: 'monospace', fontSize: 9, color: sec)),
                  ]),
                ]),
              ),
            ),
            const SizedBox(height: 20),
            // Cerrar sesión completamente
            GestureDetector(
              onTap: () async {
                Navigator.pop(context);
                await widget.storageService.limpiarSesion();
                
                if (mounted) Navigator.of(context).pushNamedAndRemoveUntil(
                    '/onboarding', (route) => false);
              },
              child: Text('Cerrar sesión completamente',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 10,
                      color: NothingTheme.error)),
            ),
            const SizedBox(height: 8),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final dark = themeNotifier.isDark;
    final bg   = NothingTheme.bg(dark);
    final prim = NothingTheme.prim(dark);
    final sec  = NothingTheme.sec(dark);
    final div  = NothingTheme.div(dark);
    final surf = NothingTheme.surf(dark);

    return WillPopScope(
      onWillPop: () async {
        Navigator.of(context).pushReplacementNamed('/onboarding');
        return false;
      },
      child: Scaffold(
        backgroundColor: bg,
        body: SafeArea(
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 300),
            child: _mostrarPin ? _buildPinView(dark, prim, sec, div, surf)
                               : _buildBioView(dark, prim, sec, div, surf),
          ),
        ),
      ),
    );
  }

  // ── Vista huella ──
  Widget _buildBioView(bool dark, Color prim, Color sec, Color div, Color surf) {
    return Padding(
      key: const ValueKey('bio'),
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(children: [
        const SizedBox(height: 56),

        Center(child: Column(children: [
          Container(
            width: 72, height: 72,
            decoration: BoxDecoration(
              color: surf, borderRadius: BorderRadius.circular(18),
              border: Border.all(color: div, width: 0.5),
              boxShadow: [BoxShadow(
                  color: NothingTheme.accentOrange.withOpacity(0.12),
                  blurRadius: 20, spreadRadius: 2)],
            ),
            child: const Center(child: Icon(Icons.directions_bus_rounded,
                size: 36, color: NothingTheme.accentOrange)),
          ),
          const SizedBox(height: 16),
          Text('TRANSITAPP', style: TextStyle(fontFamily: 'monospace',
              fontSize: 20, fontWeight: FontWeight.w900,
              letterSpacing: 3, color: prim)),
          const SizedBox(height: 4),
          Text('PANEL CONDUCTOR', style: TextStyle(fontFamily: 'monospace',
              fontSize: 9, letterSpacing: 2.5, color: sec)),
        ])),

        const Spacer(flex: 2),

        if (_cargando)
          const CircularProgressIndicator(
              color: NothingTheme.accentOrange, strokeWidth: 2)
        else if (_bioDisponible && _bioConfigurada)
          GestureDetector(
            onTap: _autenticarConHuella,
            child: AnimatedBuilder(
              animation: _pulseAnim,
              builder: (_, child) =>
                  Transform.scale(scale: _pulseAnim.value, child: child),
              child: Container(
                width: 100, height: 100,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: NothingTheme.accentOrange.withOpacity(0.10),
                  border: Border.all(
                      color: NothingTheme.accentOrange.withOpacity(0.35), width: 1),
                ),
                child: const Icon(Icons.fingerprint, size: 56,
                    color: NothingTheme.accentOrange),
              ),
            ),
          )
        else
          Icon(Icons.lock_outline, size: 56, color: sec),

        const SizedBox(height: 16),

        if (!_cargando && _bioDisponible && _bioConfigurada)
          Text('TOCA PARA INGRESAR', style: TextStyle(fontFamily: 'monospace',
              fontSize: 9, letterSpacing: 3, color: sec))
        else if (!_cargando)
          Text('INGRESA CON TU PIN', style: TextStyle(fontFamily: 'monospace',
              fontSize: 9, letterSpacing: 3, color: sec)),

        const Spacer(flex: 2),

        _Btn(label: 'USAR PIN', icon: Icons.pin_outlined, color: prim,
            surf: surf, div: div,
            onTap: () => setState(() => _mostrarPin = true)),
        const SizedBox(height: 10),
        _Btn(label: 'CAMBIAR CUENTA', icon: Icons.swap_horiz,
            color: NothingTheme.error, surf: surf, div: div,
            onTap: _cerrarSesionYCambiar),
        const SizedBox(height: 20),
        Center(child: Text('TransitApp v1.0.0', style: TextStyle(
            fontFamily: 'monospace', fontSize: 9,
            letterSpacing: 2, color: sec.withOpacity(0.4)))),
        const SizedBox(height: 32),
      ]),
    );
  }

  // ── Vista PIN ──
  Widget _buildPinView(bool dark, Color prim, Color sec, Color div, Color surf) {
    return Padding(
      key: const ValueKey('pin'),
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(children: [
        const SizedBox(height: 48),
        Row(children: [
          GestureDetector(
            onTap: () => setState(() { _mostrarPin = false; _mostrarCi = false; }),
            child: Icon(Icons.arrow_back_ios, size: 18, color: sec),
          ),
        ]),
        const SizedBox(height: 32),

        Text('CONDUCTOR', style: TextStyle(fontFamily: 'monospace',
            fontSize: 22, fontWeight: FontWeight.w900,
            letterSpacing: 2, color: prim)),
        const SizedBox(height: 6),
        Text('Ingresa tu PIN de 4 dígitos', style: TextStyle(
            fontFamily: 'monospace', fontSize: 11, color: sec)),
        const SizedBox(height: 40),

        // Campo CI — siempre visible, pre-llenado si hay sesión
        Builder(builder: (_) {
          final ciGuardado = widget.storageService.obtenerCIBio()
              ?? widget.storageService.obtenerCiGuardado();
          if (ciGuardado != null && _ciCtrl.text.isEmpty) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (_ciCtrl.text.isEmpty) _ciCtrl.text = ciGuardado;
            });
          }
          return _Campo(
            label: 'CARNET DE IDENTIDAD', hint: 'Ej: 12345678',
            ctrl: _ciCtrl, tipo: TextInputType.number, oscuro: false,
            surf: surf, div: div, prim: prim, sec: sec);
        }),
        const SizedBox(height: 20),

        // Campo PIN
        _Campo(label: 'PIN', hint: '• • • •',
            ctrl: _pinCtrl, tipo: TextInputType.number,
            oscuro: _ocultarPin, maxLen: 4,
            sufixIcon: Icon(_ocultarPin ? Icons.visibility_off : Icons.visibility,
                size: 18, color: sec),
            onSuffix: () => setState(() => _ocultarPin = !_ocultarPin),
            surf: surf, div: div, prim: prim, sec: sec),
        const SizedBox(height: 32),

        // Botón ingresar
        GestureDetector(
          onTap: _cargando ? null : _loginConPin,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 18),
            decoration: BoxDecoration(
              color: NothingTheme.accentOrange,
              borderRadius: BorderRadius.circular(14),
            ),
            child: _cargando
                ? const Center(child: SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(
                        color: Colors.black, strokeWidth: 2)))
                : const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(Icons.directions_bus, color: Colors.black, size: 18),
                    SizedBox(width: 10),
                    Text('INGRESAR', style: TextStyle(fontFamily: 'monospace',
                        fontSize: 13, fontWeight: FontWeight.w700,
                        letterSpacing: 2, color: Colors.black)),
                  ]),
          ),
        ),

        if (_bioDisponible) ...[
          const SizedBox(height: 16),
          GestureDetector(
            onTap: () => setState(() { _mostrarPin = false; _autenticarConHuella(); }),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.fingerprint, size: 18, color: NothingTheme.accentOrange),
              const SizedBox(width: 6),
              Text('USAR HUELLA', style: TextStyle(fontFamily: 'monospace',
                  fontSize: 10, letterSpacing: 2,
                  color: NothingTheme.accentOrange)),
            ]),
          ),
        ],
        const Spacer(),
        Center(child: Text('TransitApp v1.0.0', style: TextStyle(
            fontFamily: 'monospace', fontSize: 9,
            letterSpacing: 2, color: sec.withOpacity(0.4)))),
        const SizedBox(height: 32),
      ]),
    );
  }
}

// ── Botón de acción ──
class _Btn extends StatelessWidget {
  final String label;
  final IconData icon;
  final Color color, surf, div;
  final VoidCallback onTap;
  const _Btn({required this.label, required this.icon, required this.color,
      required this.surf, required this.div, required this.onTap});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 16),
      decoration: BoxDecoration(
        color: surf,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: div, width: 0.5),
      ),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 16, color: color),
        const SizedBox(width: 10),
        Text(label, style: TextStyle(fontFamily: 'monospace', fontSize: 11,
            fontWeight: FontWeight.w700, letterSpacing: 2, color: color)),
      ]),
    ),
  );
}

// ── Campo de texto ──
class _Campo extends StatelessWidget {
  final String label, hint;
  final TextEditingController ctrl;
  final TextInputType tipo;
  final bool oscuro;
  final int? maxLen;
  final Widget? sufixIcon;
  final VoidCallback? onSuffix;
  final Color surf, div, prim, sec;
  const _Campo({required this.label, required this.hint, required this.ctrl,
      required this.tipo, required this.oscuro, this.maxLen, this.sufixIcon,
      this.onSuffix, required this.surf, required this.div,
      required this.prim, required this.sec});
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: TextStyle(fontFamily: 'monospace', fontSize: 9,
          letterSpacing: 2.5, fontWeight: FontWeight.w700, color: sec)),
      const SizedBox(height: 8),
      Container(
        decoration: BoxDecoration(
          color: surf,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: div, width: 0.5),
        ),
        child: Row(children: [
          Expanded(child: TextField(
            controller: ctrl,
            obscureText: oscuro,
            keyboardType: tipo,
            maxLength: maxLen,
            style: TextStyle(fontFamily: 'monospace', fontSize: 14, color: prim),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: TextStyle(fontFamily: 'monospace', fontSize: 13,
                  color: sec.withOpacity(0.4)),
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 16),
              counterText: '',
            ),
          )),
          if (sufixIcon != null)
            GestureDetector(
              onTap: onSuffix,
              child: Padding(
                  padding: const EdgeInsets.only(right: 14),
                  child: sufixIcon!),
            ),
        ]),
      ),
    ],
  );
}
