import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import '../theme/nothing_theme.dart';
import '../models/usuario_model.dart';
import '../services/supabase_service.dart';
import '../services/storage_service.dart';
import '../utils/helpers.dart';

class HomeScreen extends StatefulWidget {
  final StorageService? storageService;
  const HomeScreen({this.storageService, super.key});
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late SupabaseService _svc;
  late StorageService _store;
  UsuarioModel? _usuario;
  bool _cargando = true;
  final MapController _mapCtrl = MapController();
  static const LatLng _centro = LatLng(-17.3935, -66.1568);
  LatLng? _miPos;
  bool _mapaListo = false;

  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _store = widget.storageService ?? StorageService();
    _svc = SupabaseService(_store);
    _cargarPerfil();
    _obtenerUbicacion();
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1200))
      ..repeat(reverse: true);
    _pulse = Tween(begin: 0.95, end: 1.05)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    themeNotifier.addListener(_rebuild);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _pulseCtrl.dispose();
    themeNotifier.removeListener(_rebuild);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Refrescar saldo cuando la app vuelve al primer plano
    if (state == AppLifecycleState.resumed && mounted) {
      _cargarPerfil();
    }
  }

  void _rebuild() => setState(() {});

  Future<void> _obtenerUbicacion() async {
    try {
      bool svcOk = await Geolocator.isLocationServiceEnabled();
      if (!svcOk) return;
      LocationPermission perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied)
        perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) return;
      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high);
      if (!mounted) return;
      setState(() => _miPos = LatLng(pos.latitude, pos.longitude));
      if (_mapaListo) _mapCtrl.move(_miPos!, 15);
    } catch (_) {}
  }

  Future<void> _cargarPerfil() async {
    setState(() => _cargando = true);
    try {
      // Intentar con sesión Auth primero
      var u = await _svc.obtenerPerfil();

      // Fallback: buscar directo por CI guardado (funciona sin sesión Auth)
      if (u == null) {
        final ciGuardado =
            _store.obtenerUsuario()?.ci ?? _store.obtenerCiGuardado() ?? '';
        if (ciGuardado.isNotEmpty) {
          u = await _svc.obtenerPerfilPorCI(ciGuardado);
        }
      }

      if (u != null) {
        await _store.guardarUsuario(u);
        if (mounted) setState(() => _usuario = u);
      } else {
        if (mounted) setState(() => _usuario = _store.obtenerUsuario());
      }
    } catch (_) {
      if (mounted) setState(() => _usuario = _store.obtenerUsuario());
    } finally {
      if (mounted) setState(() => _cargando = false);
    }
  }

  // Método para actualizar solo el saldo sin modificar UsuarioModel
  // Usamos fromJson y toJson para crear una copia con el nuevo saldo
  Future<void> _actualizarSaldo(double nuevoSaldo) async {
    if (_usuario != null) {
      // Convertir el usuario actual a JSON
      final usuarioJson = _usuario!.toJson();

      usuarioJson['saldo'] = nuevoSaldo;

      // Crear un nuevo objeto UsuarioModel desde el JSON modificado
      final usuarioActualizado = UsuarioModel.fromJson(usuarioJson);

      setState(() {
        _usuario = usuarioActualizado;
      });

      // Guardar en storage local
      await _store.guardarUsuario(_usuario!);
    }
  }

  Future<void> _cerrarSesion() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('CERRAR SESIÓN',
            style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                fontWeight: FontWeight.w700,
                letterSpacing: 2)),
        content: const Text('¿Deseas salir?',
            style: TextStyle(fontFamily: 'monospace', fontSize: 12)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('CANCELAR')),
          TextButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('SALIR',
                  style: TextStyle(color: NothingTheme.error))),
        ],
      ),
    );
    if (ok == true) {
      await _svc.logout();
      if (mounted)
        Navigator.of(context)
            .pushNamedAndRemoveUntil('/bienvenida', (route) => false);
    }
  }

  String _saludo() {
    final h = DateTime.now().hour;
    if (h < 12) return 'BUENOS DÍAS';
    if (h < 18) return 'BUENAS TARDES';
    return 'BUENAS NOCHES';
  }

  @override
  Widget build(BuildContext context) {
    final dark = themeNotifier.isDark;
    final bg = NothingTheme.bg(dark);
    final prim = NothingTheme.prim(dark);
    final sec = NothingTheme.sec(dark);
    final div = NothingTheme.div(dark);
    final surf = NothingTheme.surf(dark);

    if (_cargando) {
      return Scaffold(
        backgroundColor: bg,
        body: Center(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
          _GlyphLoader(isDark: dark),
          const SizedBox(height: 20),
          Text('CARGANDO...',
              style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 2.5,
                  color: sec)),
        ])),
      );
    }

    return WillPopScope(
      onWillPop: () async => true,
      child: Scaffold(
        backgroundColor: bg,
        body: Stack(children: [
          // ── Mapa OpenStreetMap ──
          FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: _miPos ?? _centro,
              initialZoom: 15,
              onMapReady: () {
                setState(() => _mapaListo = true);
                if (_miPos != null) _mapCtrl.move(_miPos!, 15);
              },
            ),
            children: [
              TileLayer(
                urlTemplate: dark
                    ? 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}{r}.png'
                    : 'https://{s}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}{r}.png',
                subdomains: const ['a', 'b', 'c', 'd'],
                userAgentPackageName: 'com.transitapp.app',
              ),
              MarkerLayer(markers: [
                if (_miPos != null)
                  Marker(
                    point: _miPos!,
                    width: 48,
                    height: 48,
                    child: Stack(alignment: Alignment.center, children: [
                      Container(
                        width: 48,
                        height: 48,
                        decoration: BoxDecoration(
                          color: NothingTheme.accentBlue.withOpacity(0.2),
                          shape: BoxShape.circle,
                        ),
                      ),
                      Container(
                        width: 16,
                        height: 16,
                        decoration: BoxDecoration(
                          color: NothingTheme.accentBlue,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                          boxShadow: [
                            BoxShadow(
                                color: NothingTheme.accentBlue.withOpacity(0.5),
                                blurRadius: 8)
                          ],
                        ),
                      ),
                    ]),
                  ),
              ]),
            ],
          ),

          // ── Header ──
          SafeArea(
              child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Row(children: [
              // Avatar → perfil
              GestureDetector(
                onTap: () => Navigator.pushNamed(context, '/perfil'),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: dark ? NothingTheme.cardColor : Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: div, width: 0.5),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withOpacity(0.2), blurRadius: 8)
                    ],
                  ),
                  child: Center(
                      child: Text(
                    (_usuario?.nombre.isNotEmpty == true)
                        ? _usuario!.nombre[0].toUpperCase()
                        : 'U',
                    style: TextStyle(
                        fontFamily: 'monospace',
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        color: prim),
                  )),
                ),
              ),
              const SizedBox(width: 10),
              // Barra búsqueda → trufis
              Expanded(
                  child: GestureDetector(
                onTap: () => Navigator.pushNamed(context, '/trufis'),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  decoration: BoxDecoration(
                    color: dark
                        ? NothingTheme.cardColor.withOpacity(0.95)
                        : Colors.white.withOpacity(0.95),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: div, width: 0.5),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withOpacity(0.15), blurRadius: 8)
                    ],
                  ),
                  child: Row(children: [
                    const Icon(Icons.directions_bus_outlined,
                        size: 16, color: NothingTheme.accentGreen),
                    const SizedBox(width: 8),
                    Text('Ver trufis en tiempo real',
                        style: TextStyle(
                            fontFamily: 'monospace', fontSize: 11, color: sec)),
                  ]),
                ),
              )),
              const SizedBox(width: 10),
              // Ajustes
              GestureDetector(
                onTap: () => Navigator.pushNamed(context, '/ajustes'),
                child: Container(
                  width: 42,
                  height: 42,
                  decoration: BoxDecoration(
                    color: dark ? NothingTheme.cardColor : Colors.white,
                    shape: BoxShape.circle,
                    border: Border.all(color: div, width: 0.5),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withOpacity(0.15), blurRadius: 8)
                    ],
                  ),
                  child: Icon(Icons.tune, size: 18, color: prim),
                ),
              ),
            ]),
          )),

          // ── Botón centrar ──
          Positioned(
            right: 16,
            bottom: 290,
            child: GestureDetector(
              onTap: () {
                final dest = _miPos ?? _centro;
                if (_mapaListo) _mapCtrl.move(dest, 15);
              },
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: dark ? NothingTheme.cardColor : Colors.white,
                  shape: BoxShape.circle,
                  border: Border.all(color: div, width: 0.5),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withOpacity(0.2), blurRadius: 8)
                  ],
                ),
                child: Icon(Icons.my_location, size: 20, color: prim),
              ),
            ),
          ),

          // ── Panel inferior ──
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              decoration: BoxDecoration(
                color: dark
                    ? NothingTheme.cardColor.withOpacity(0.97)
                    : Colors.white.withOpacity(0.97),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(24)),
                border: Border(top: BorderSide(color: div, width: 0.5)),
                boxShadow: [
                  BoxShadow(
                      color: Colors.black.withOpacity(0.3),
                      blurRadius: 24,
                      offset: const Offset(0, -4))
                ],
              ),
              child: SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      // Handle
                      Center(
                          child: Container(
                              width: 36,
                              height: 3,
                              decoration: BoxDecoration(
                                  color: div,
                                  borderRadius: BorderRadius.circular(2)))),
                      const SizedBox(height: 16),

                      // Saludo + saldo
                      Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(_saludo(),
                                      style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 9,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: 2.5,
                                          color: sec)),
                                  Text(_usuario?.nombre ?? 'Usuario',
                                      style: TextStyle(
                                          fontFamily: 'monospace',
                                          fontSize: 20,
                                          fontWeight: FontWeight.w900,
                                          color: prim)),
                                  const SizedBox(height: 4),
                                  NothingBadge(
                                      label:
                                          (_usuario?.tipoUsuario ?? 'general')
                                              .toUpperCase(),
                                      color: NothingTheme.accentGreen),
                                ]),
                            // Saldo
                            AnimatedBuilder(
                                animation: _pulse,
                                builder: (_, __) => Transform.scale(
                                      scale: (_usuario != null &&
                                              _usuario!.saldo < 5)
                                          ? _pulse.value
                                          : 1.0,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 16, vertical: 12),
                                        decoration: BoxDecoration(
                                          color: surf,
                                          borderRadius:
                                              BorderRadius.circular(14),
                                          border: Border.all(
                                              color: (_usuario != null &&
                                                      _usuario!.saldo < 5)
                                                  ? NothingTheme.error
                                                      .withOpacity(0.6)
                                                  : NothingTheme.accentGreen
                                                      .withOpacity(0.4),
                                              width: 0.5),
                                        ),
                                        child: Column(children: [
                                          Text('SALDO',
                                              style: TextStyle(
                                                  fontFamily: 'monospace',
                                                  fontSize: 8,
                                                  fontWeight: FontWeight.w700,
                                                  letterSpacing: 2,
                                                  color: sec)),
                                          Text(
                                              FormateoHelper.formatearMoneda(
                                                  _usuario?.saldo ?? 0),
                                              style: const TextStyle(
                                                  fontFamily: 'monospace',
                                                  fontSize: 18,
                                                  fontWeight: FontWeight.w900,
                                                  color: NothingTheme
                                                      .accentGreen)),
                                        ]),
                                      ),
                                    )),
                          ]),

                      const SizedBox(height: 16),
                      _GlyphDivider(isDark: dark),
                      const SizedBox(height: 16),

                      // Acciones rápidas
                      Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            _QuickBtn(
                                icon: Icons.qr_code_scanner,
                                label: 'PAGAR',
                                isDark: dark,
                                onTap: () async {
                                  await Navigator.pushNamed(
                                      context, '/generar-qr');
                                  if (mounted) _cargarPerfil();
                                }),
                            _QuickBtn(
                                icon: Icons.credit_card_outlined,
                                label: 'RECARGAR',
                                isDark: dark,
                                onTap: () async {
                                  // Navegar a RecargaScreen y esperar el resultado
                                  final resultado = await Navigator.pushNamed(
                                      context, '/recarga');

                                  // Si la recarga devolvió un nuevo saldo (double)
                                  if (resultado != null &&
                                      resultado is double) {
                                    await _actualizarSaldo(resultado);

                                    // Mostrar mensaje de éxito
                                    if (mounted) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(
                                              '✓ Saldo actualizado: Bs. ${resultado.toStringAsFixed(2)}'),
                                          backgroundColor: NothingTheme.success,
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                    }
                                  }
                                  // Si no devolvió saldo, recargar todo el perfil como fallback
                                  else if (mounted) {
                                    await _cargarPerfil();
                                  }
                                }),
                            _QuickBtn(
                                icon: Icons.directions_bus_outlined,
                                label: 'TRUFIS',
                                isDark: dark,
                                onTap: () =>
                                    Navigator.pushNamed(context, '/trufis')),
                            _QuickBtn(
                                icon: Icons.history_outlined,
                                label: 'VIAJES',
                                isDark: dark,
                                onTap: () =>
                                    Navigator.pushNamed(context, '/viajes')),
                            _QuickBtn(
                                icon: Icons.settings_outlined,
                                label: 'AJUSTES',
                                isDark: dark,
                                onTap: () =>
                                    Navigator.pushNamed(context, '/ajustes')),
                          ]),

                      const SizedBox(height: 12),
                      Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                        GestureDetector(
                            onTap: _cerrarSesion,
                            child: Row(children: [
                              Icon(Icons.logout, size: 12, color: sec),
                              const SizedBox(width: 4),
                              Text('SALIR',
                                  style: TextStyle(
                                      fontFamily: 'monospace',
                                      fontSize: 9,
                                      letterSpacing: 2,
                                      color: sec)),
                            ])),
                      ]),
                    ]),
                  )),
            ),
          ),
        ]),
      ), // Scaffold
    ); // WillPopScope
  }
}

// ── Widgets privados (QuickBtn, GlyphDivider, GlyphLoader permanecen igual) ──

class _QuickBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool isDark;
  final VoidCallback onTap;
  const _QuickBtn(
      {required this.icon,
      required this.label,
      required this.isDark,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
        onTap: onTap,
        child: Column(children: [
          Container(
              width: 54,
              height: 54,
              decoration: BoxDecoration(
                color: NothingTheme.surf(isDark),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: NothingTheme.div(isDark), width: 0.5),
              ),
              child: Icon(icon, size: 22, color: NothingTheme.prim(isDark))),
          const SizedBox(height: 5),
          Text(label,
              style: TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 8,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.5,
                  color: NothingTheme.sec(isDark))),
        ]));
  }
}

class _GlyphDivider extends StatelessWidget {
  final bool isDark;
  const _GlyphDivider({required this.isDark});

  @override
  Widget build(BuildContext context) {
    final c = isDark ? Colors.white : Colors.black;
    return Row(children: [
      Expanded(child: Container(height: 0.5, color: c.withOpacity(0.12))),
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
              children: List.generate(
                  3,
                  (i) => Container(
                        width: 4,
                        height: 4,
                        margin: const EdgeInsets.symmetric(horizontal: 2),
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: c.withOpacity(0.15 + i * 0.1)),
                      )))),
      Expanded(child: Container(height: 0.5, color: c.withOpacity(0.12))),
    ]);
  }
}

class _GlyphLoader extends StatefulWidget {
  final bool isDark;
  const _GlyphLoader({required this.isDark});
  @override
  State<_GlyphLoader> createState() => _GlyphLoaderState();
}

class _GlyphLoaderState extends State<_GlyphLoader>
    with SingleTickerProviderStateMixin {
  late AnimationController _c;
  @override
  void initState() {
    super.initState();
    _c = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1000))
      ..repeat();
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
      width: 48,
      height: 48,
      child: AnimatedBuilder(
          animation: _c,
          builder: (_, __) => CustomPaint(
              painter: _GlyphLoaderPainter(
                  progress: _c.value, isDark: widget.isDark))));
}

class _GlyphLoaderPainter extends CustomPainter {
  final double progress;
  final bool isDark;
  const _GlyphLoaderPainter({required this.progress, required this.isDark});
  @override
  void paint(Canvas canvas, Size size) {
    final c = isDark ? Colors.white : Colors.black;
    final p1 = Paint()
      ..color = c.withOpacity(0.8)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    final p2 = Paint()
      ..color = c.withOpacity(0.1)
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;
    final r = Rect.fromLTWH(4, 4, size.width - 8, size.height - 8);
    canvas.drawArc(r, 0, 6.28, false, p2);
    canvas.drawArc(r, -1.57, progress * 6.28, false, p1);
  }

  @override
  bool shouldRepaint(_GlyphLoaderPainter o) => o.progress != progress;
}
