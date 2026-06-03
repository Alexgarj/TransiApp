import 'dart:io';
import 'package:flutter/material.dart';
import '../theme/nothing_theme.dart';
import '../services/storage_service.dart';

class SplashScreen extends StatefulWidget {
  final StorageService storageService;
  const SplashScreen({required this.storageService, super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fade;
  late Animation<double> _scale;

  // Estado para el overlay de sin internet
  bool _sinInternet = false;
  bool _comprobando = false;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200));
    _fade  = CurvedAnimation(parent: _ctrl, curve: Curves.easeIn);
    _scale = Tween(begin: 0.85, end: 1.0).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack));
    _ctrl.forward();
    _verificar();
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  Future<bool> _tieneInternet() async {
    try {
      final result = await InternetAddress.lookup('supabase.co')
          .timeout(const Duration(seconds: 5));
      return result.isNotEmpty && result[0].rawAddress.isNotEmpty;
    } catch (_) {
      return false;
    }
  }

  Future<void> _verificar() async {
    await Future.delayed(const Duration(milliseconds: 1800));
    if (!mounted) return;

    final conectado = await _tieneInternet();
    if (!mounted) return;

    if (!conectado) {
      setState(() => _sinInternet = true);
      return;
    }

    _navegar();
  }

  void _navegar() {
    if (widget.storageService.esPrimerLanzamiento()) {
      Navigator.of(context).pushReplacementNamed('/onboarding');
      return;
    }
    if (widget.storageService.tieneToken()) {
      Navigator.of(context).pushReplacementNamed('/bienvenida');
      return;
    }
    Navigator.of(context).pushReplacementNamed('/onboarding');
  }

  Future<void> _reintentar() async {
    setState(() { _sinInternet = false; _comprobando = true; });
    await Future.delayed(const Duration(milliseconds: 600));
    final conectado = await _tieneInternet();
    if (!mounted) return;
    setState(() => _comprobando = false);
    if (conectado) {
      _navegar();
    } else {
      setState(() => _sinInternet = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final dark = themeNotifier.isDark;
    final bg   = NothingTheme.bg(dark);
    final prim = NothingTheme.prim(dark);
    final sec  = NothingTheme.sec(dark);
    final surf = NothingTheme.surf(dark);
    final div  = NothingTheme.div(dark);

    return Scaffold(
      backgroundColor: bg,
      body: Stack(
        children: [
          // ── Logo principal ──
          Center(
            child: FadeTransition(
              opacity: _fade,
              child: ScaleTransition(
                scale: _scale,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 90, height: 90,
                      decoration: BoxDecoration(
                        color: surf,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: div, width: 0.5),
                        boxShadow: [BoxShadow(
                            color: NothingTheme.accentGreen.withOpacity(0.15),
                            blurRadius: 30, spreadRadius: 4)],
                      ),
                      child: const Center(child: Icon(
                          Icons.directions_bus_rounded,
                          size: 46, color: NothingTheme.accentGreen)),
                    ),
                    const SizedBox(height: 32),
                    Text('TRANSIT', style: NothingTheme.heading.copyWith(
                        color: prim, fontSize: 36, letterSpacing: 4)),
                    Text('APP', style: NothingTheme.heading.copyWith(
                        color: NothingTheme.accentGreen,
                        fontSize: 36, letterSpacing: 4)),
                    const SizedBox(height: 56),
                    if (!_sinInternet)
                      SizedBox(
                        width: 20, height: 20,
                        child: CircularProgressIndicator(
                            strokeWidth: 1.5,
                            color: sec.withOpacity(0.5)),
                      ),
                  ],
                ),
              ),
            ),
          ),

          // ── Overlay sin internet ──
          if (_sinInternet)
            Positioned(
              left: 0, right: 0, bottom: 0,
              child: _NoInternetBanner(
                dark: dark,
                comprobando: _comprobando,
                onReintentar: _reintentar,
              ),
            ),
        ],
      ),
    );
  }
}

// ─────────────────────────────────────────────
//  Widget banner "Sin conexión"
// ─────────────────────────────────────────────
class _NoInternetBanner extends StatelessWidget {
  final bool dark;
  final bool comprobando;
  final VoidCallback onReintentar;

  const _NoInternetBanner({
    required this.dark,
    required this.comprobando,
    required this.onReintentar,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: NothingTheme.error.withOpacity(0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: NothingTheme.error.withOpacity(0.4), width: 1),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Icono con círculo
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              color: NothingTheme.error.withOpacity(0.15),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.wifi_off_rounded,
                color: NothingTheme.error, size: 18),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Sin conexión a internet',
                    style: NothingTheme.heading.copyWith(
                        color: NothingTheme.error, fontSize: 13)),
                const SizedBox(height: 4),
                Text(
                  'Error: ClientException con SocketException: Failed host lookup. '
                  'Verifica que tengas datos móviles o Wi-Fi activo e intenta de nuevo.',
                  style: TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 11,
                    color: NothingTheme.error.withOpacity(0.85),
                    height: 1.5,
                  ),
                ),
                const SizedBox(height: 14),
                SizedBox(
                  width: double.infinity,
                  child: TextButton.icon(
                    onPressed: comprobando ? null : onReintentar,
                    style: TextButton.styleFrom(
                      backgroundColor: NothingTheme.error,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: comprobando
                        ? const SizedBox(
                            width: 14, height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 1.5, color: Colors.white))
                        : const Icon(Icons.refresh_rounded, size: 16),
                    label: Text(
                      comprobando ? 'VERIFICANDO...' : 'REINTENTAR',
                      style: NothingTheme.heading.copyWith(
                          color: Colors.white, fontSize: 12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
