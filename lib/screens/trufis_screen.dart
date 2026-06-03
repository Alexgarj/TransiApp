import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map/flutter_map.dart' show PolylineLayer, Polyline;
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../theme/nothing_theme.dart';
import '../services/storage_service.dart';

class TrufisScreen extends StatefulWidget {
  final StorageService? storageService;
  const TrufisScreen({this.storageService, super.key});
  @override
  State<TrufisScreen> createState() => _TrufisScreenState();
}

class _TrufisScreenState extends State<TrufisScreen>
    with TickerProviderStateMixin {
  final SupabaseClient   _supabase = Supabase.instance.client;
  final MapController    _mapCtrl  = MapController();

  // Ubicación
  Position?              _miPos;
  StreamSubscription<Position>? _gpsSub;
  bool                   _mapaListo = false;

  // Trufis
  final Map<String, _TrufiData> _trufis = {};
  _TrufiData?            _seleccionado;
  StreamSubscription?    _realtimeSub;

  // Rutas
  final Map<String, List<LatLng>> _rutasPolylines = {};
  final Map<String, Color> _rutasColor = {};  // color por rutaId para mostrar siempre

  // UI
  bool   _cargando   = true;
  String? _error;
  bool   _siguiendoUbicacion = true;
  double _zoom       = 15;

  // Animación marcadores
  late AnimationController _pulseCtrl;
  late Animation<double>   _pulseAnim;

  static const LatLng _cochabamba = LatLng(-17.3935, -66.1570);

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1500))
      ..repeat(reverse: true);
    _pulseAnim = Tween(begin: 0.9, end: 1.1).animate(
        CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    themeNotifier.addListener(_rebuild);
    _inicializar();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _gpsSub?.cancel();
    _realtimeSub?.cancel();
    themeNotifier.removeListener(_rebuild);
    super.dispose();
  }

  void _rebuild() => setState(() {});

  // ── Inicializar todo ──
  Future<void> _inicializar() async {
    await _obtenerUbicacion();
    await _cargarTrufis();
    await _cargarRutas();
    _suscribirRealtime();
    _iniciarGPSStream();
  }

  // ── GPS continuo ──
  Future<void> _obtenerUbicacion() async {
    try {
      bool ok = await Geolocator.isLocationServiceEnabled();
      if (!ok) return;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      final pos = await Geolocator.getCurrentPosition(
          desiredAccuracy: LocationAccuracy.high);
      if (mounted) setState(() => _miPos = pos);
    } catch (_) {}
  }

  void _iniciarGPSStream() {
    _gpsSub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high, distanceFilter: 5),
    ).listen((pos) {
      if (!mounted) return;
      setState(() => _miPos = pos);
      if (_mapaListo && _siguiendoUbicacion) {
        _mapCtrl.move(LatLng(pos.latitude, pos.longitude), _zoom);
      }
    });
  }

  // ── Cargar trufis desde Supabase ──
  Future<void> _cargarTrufis() async {
    try {
      if (mounted) setState(() { _cargando = true; _error = null; });
      final data = await _supabase
          .from('conductor_ubicaciones')
          .select('''
            conductor_id, latitud, longitud, velocidad, rumbo,
            en_servicio, updated_at,
            conductores(id, nombre, apellido, numero_bus, empresa, estado,
              rutas_trufis(id, codigo, nombre, color_hex, origen, destino, paradas))
          ''')
          .eq('en_servicio', true)
          .gte('updated_at',
              DateTime.now().subtract(const Duration(minutes: 2)).toIso8601String());

      final nuevos = <String, _TrufiData>{};
      for (final item in data) {
        final t = _TrufiData.fromJson(item);
        if (t != null) nuevos[t.id] = t;
      }
      if (mounted) {
        setState(() {
        _trufis.clear();
        _trufis.addAll(nuevos);
        _cargando = false;
      });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
        _error   = 'Sin conexión';
        _cargando = false;
      });
      }
    }
  }

  // ── Cargar polilíneas de rutas ──
  Future<void> _cargarRutas() async {
    try {
      final data = await _supabase
          .from('rutas_trufis')
          .select('id, paradas, color_hex');
      for (final r in data) {
        final id      = r['id']?.toString();
        final paradas = r['paradas'];
        if (id == null || paradas == null) continue;
        try {
          // Guardar color de la ruta
          final hex = (r['color_hex'] ?? '#6B46C1').toString().replaceAll('#', '');
          _rutasColor[id] = Color(int.parse('FF$hex', radix: 16));

          final List pts = paradas is List ? paradas : [];
          final puntos = pts.map<LatLng>((p) =>
              LatLng((p['lat'] as num).toDouble(),
                     (p['lng'] as num).toDouble())).toList();
          if (puntos.length >= 2) {
            _rutasPolylines[id] = puntos;
            // Enriquecer con ruta real por calles (OSRM)
            _enrichRouteWithOSRM(id, puntos);
          }
        } catch (_) {}
      }
      if (mounted) setState(() {});
    } catch (_) {}
  }

  Future<void> _enrichRouteWithOSRM(String rutaId, List<LatLng> waypoints) async {
    try {
      final pts = waypoints.length > 10
          ? [waypoints.first, ...waypoints.sublist(1, 9), waypoints.last]
          : waypoints;
      final coords = pts.map((p) => '${p.longitude},${p.latitude}').join(';');
      final url = 'https://router.project-osrm.org/route/v1/driving/$coords'
          '?overview=full&geometries=geojson';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return;
      final data = jsonDecode(res.body);
      final routes = data['routes'] as List?;
      if (routes == null || routes.isEmpty) return;
      final coords2 = routes[0]['geometry']['coordinates'] as List;
      final routePoints = coords2
          .map<LatLng>((c) => LatLng((c[1] as num).toDouble(), (c[0] as num).toDouble()))
          .toList();
      if (routePoints.length >= 2 && mounted) {
        setState(() => _rutasPolylines[rutaId] = routePoints);
      }
    } catch (_) {}
  }

  // ── Realtime: actualizar posición sin reload completo ──
  void _suscribirRealtime() {
    _realtimeSub = _supabase
        .from('conductor_ubicaciones')
        .stream(primaryKey: ['conductor_id'])
        .listen((rows) {
      if (!mounted) return;
      bool changed = false;
      for (final row in rows) {
        final id = row['conductor_id']?.toString();
        if (id == null) continue;
        if (row['en_servicio'] == true) {
          final lat = double.tryParse(row['latitud'].toString()) ?? 0;
          final lng = double.tryParse(row['longitud'].toString()) ?? 0;
          final vel = double.tryParse(row['velocidad'].toString()) ?? 0;
          final rum = double.tryParse(row['rumbo']?.toString() ?? '0') ?? 0;
          if (_trufis.containsKey(id)) {
            _trufis[id] = _trufis[id]!.copyWith(
                lat: lat, lng: lng, vel: vel, rumbo: rum);
            changed = true;
          } else {
            // Nuevo trufi apareció — recargar
            _cargarTrufis();
            return;
          }
        } else {
          if (_trufis.remove(id) != null) changed = true;
        }
      }
      if (changed) setState(() {});
    });
  }

  // ── Distancia y tiempo estimado ──
  String _distancia(_TrufiData t) {
    if (_miPos == null) return '—';
    final m = Geolocator.distanceBetween(
        _miPos!.latitude, _miPos!.longitude, t.lat, t.lng);
    return m < 1000 ? '${m.toInt()} m' : '${(m / 1000).toStringAsFixed(1)} km';
  }

  String _tiempoEstimado(_TrufiData t) {
    if (_miPos == null) return '—';
    final dist = Geolocator.distanceBetween(
        _miPos!.latitude, _miPos!.longitude, t.lat, t.lng) / 1000;
    final vel = t.vel > 2 ? t.vel : 30.0;
    final min = (dist / vel * 60).ceil();
    return '$min min';
  }

  @override
  Widget build(BuildContext context) {
    final dark = themeNotifier.isDark;
    final bg   = NothingTheme.bg(dark);
    final centro = _miPos != null
        ? LatLng(_miPos!.latitude, _miPos!.longitude)
        : _cochabamba;

    // ── Polilíneas de rutas — mostrar TODAS siempre ──
    final polylines = <Polyline>[];
    // Primero dibujar todas las rutas en gris tenue
    for (final entry in _rutasPolylines.entries) {
      final rutaId = entry.key;
      final pts    = entry.value;
      final color  = _rutasColor[rutaId] ?? const Color(0xFF6B46C1);
      final tieneConductor = _trufis.values.any((t) => t.rutaId == rutaId);
      polylines.add(Polyline(
        points: pts,
        color: tieneConductor
            ? color.withOpacity(0.5)   // ruta con conductor activo: más visible
            : color.withOpacity(0.2),  // ruta sin conductor activo: tenue
        strokeWidth: tieneConductor ? 4 : 2.5,
        pattern: tieneConductor
            ? const StrokePattern.solid()
            : StrokePattern.dashed(segments: const [6, 5]),
      ));
    }
    // Ruta seleccionada más gruesa encima
    if (_seleccionado != null) {
      final pts = _rutasPolylines[_seleccionado!.rutaId];
      if (pts != null) {
        polylines.add(Polyline(
          points: pts,
          color: _seleccionado!.color,
          strokeWidth: 5,
        ));
      }
    }

    // ── Marcadores trufis ──
    final trufiMarkers = _trufis.values.map((t) {
      final sel = _seleccionado?.id == t.id;
      return Marker(
        point: LatLng(t.lat, t.lng),
        width: sel ? 56 : 44,
        height: sel ? 56 : 44,
        child: GestureDetector(
          onTap: () {
            setState(() => _seleccionado = t);
            _siguiendoUbicacion = false;
            if (_mapaListo) _mapCtrl.move(LatLng(t.lat, t.lng), 16);
          },
          child: AnimatedBuilder(
            animation: _pulseAnim,
            builder: (_, child) => Transform.scale(
              scale: sel ? _pulseAnim.value : 1.0,
              child: child,
            ),
            child: Container(
              decoration: BoxDecoration(
                color: t.color,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white,
                    width: sel ? 3 : 2),
                boxShadow: [BoxShadow(
                  color: t.color.withOpacity(sel ? 0.7 : 0.4),
                  blurRadius: sel ? 16 : 8,
                  spreadRadius: sel ? 2 : 0,
                )],
              ),
              child: Center(child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  const Icon(Icons.directions_bus,
                      color: Colors.white, size: 16),
                  Text(t.rutaCodigo, style: const TextStyle(
                      fontFamily: 'monospace', fontSize: 7,
                      fontWeight: FontWeight.w900, color: Colors.white)),
                ],
              )),
            ),
          ),
        ),
      );
    }).toList();

    // ── Marcador mi posición ──
    final miMarcador = _miPos != null ? Marker(
      point: LatLng(_miPos!.latitude, _miPos!.longitude),
      width: 56, height: 56,
      child: Stack(alignment: Alignment.center, children: [
        // Halo pulsante
        AnimatedBuilder(
          animation: _pulseAnim,
          builder: (_, __) => Container(
            width: 56 * _pulseAnim.value,
            height: 56 * _pulseAnim.value,
            decoration: BoxDecoration(
              color: NothingTheme.accentBlue.withOpacity(0.15),
              shape: BoxShape.circle,
            ),
          ),
        ),
        // Punto
        Container(
          width: 18, height: 18,
          decoration: BoxDecoration(
            color: NothingTheme.accentBlue,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 3),
            boxShadow: [BoxShadow(
              color: NothingTheme.accentBlue.withOpacity(0.5),
              blurRadius: 8)],
          ),
        ),
      ]),
    ) : null;

    return Scaffold(
      backgroundColor: bg,
      body: Stack(children: [

        // ══════════════════════════════════════
        //  MAPA PRINCIPAL
        // ══════════════════════════════════════
        FlutterMap(
          mapController: _mapCtrl,
          options: MapOptions(
            initialCenter: centro,
            initialZoom: _zoom,
            minZoom: 10,
            maxZoom: 19,
            onMapReady: () => setState(() => _mapaListo = true),
            onPositionChanged: (pos, hasGesture) {
              if (hasGesture) {
                setState(() {
                  _siguiendoUbicacion = false;
                  _zoom = pos.zoom ?? _zoom;
                });
              }
            },
            onTap: (_, __) => setState(() => _seleccionado = null),
          ),
          children: [
            // Tiles CartoDB (dark/light)
            TileLayer(
              urlTemplate: dark
                  ? 'https://{s}.basemaps.cartocdn.com/dark_all/{z}/{x}/{y}{r}.png'
                  : 'https://{s}.basemaps.cartocdn.com/light_all/{z}/{x}/{y}{r}.png',
              subdomains: const ['a', 'b', 'c', 'd'],
              userAgentPackageName: 'com.transitapp.app',
              maxZoom: 19,
            ),
            // Polilíneas de rutas
            if (polylines.isNotEmpty)
              PolylineLayer(polylines: polylines),
            // Marcadores trufis
            MarkerLayer(markers: trufiMarkers),
            // Mi posición
            if (miMarcador != null)
              MarkerLayer(markers: [miMarcador]),
          ],
        ),

        // ══════════════════════════════════════
        //  BARRA SUPERIOR
        // ══════════════════════════════════════
        SafeArea(child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Row(children: [
            // Botón volver
            _BtnMapa(
              onTap: () => Navigator.pop(context),
              dark: dark,
              child: Icon(Icons.arrow_back_ios_new, size: 16,
                  color: NothingTheme.prim(dark)),
            ),
            const SizedBox(width: 12),
            // Info tiempo real
            Expanded(child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: (dark ? NothingTheme.cardColor : Colors.white)
                    .withOpacity(0.95),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: NothingTheme.divider, width: 0.5),
                boxShadow: [BoxShadow(
                    color: Colors.black.withOpacity(0.1), blurRadius: 8)],
              ),
              child: Row(children: [
                // Indicador live
                Container(
                  width: 8, height: 8,
                  decoration: BoxDecoration(
                    color: _trufis.isEmpty
                        ? NothingTheme.sec(dark)
                        : NothingTheme.accentGreen,
                    shape: BoxShape.circle,
                    boxShadow: _trufis.isNotEmpty ? [BoxShadow(
                        color: NothingTheme.accentGreen.withOpacity(0.6),
                        blurRadius: 6, spreadRadius: 1)] : null,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  _trufis.isEmpty ? 'Sin trufis activos' :
                  '${_trufis.length} trufi${_trufis.length > 1 ? 's' : ''} activo${_trufis.length > 1 ? 's' : ''}',
                  style: TextStyle(fontFamily: 'monospace', fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: NothingTheme.prim(dark)),
                ),
                const Spacer(),
                const Text('EN VIVO', style: TextStyle(
                    fontFamily: 'monospace', fontSize: 8,
                    letterSpacing: 1.5,
                    color: NothingTheme.accentGreen)),
              ]),
            )),
          ]),
        )),

        // ══════════════════════════════════════
        //  BOTONES LATERALES
        // ══════════════════════════════════════
        Positioned(
          right: 16,
          bottom: _seleccionado != null ? 280 : 100,
          child: Column(children: [
            // Centrar en mi ubicación
            _BtnMapa(
              dark: dark,
              onTap: () {
                setState(() => _siguiendoUbicacion = true);
                if (_mapaListo && _miPos != null) {
                  _mapCtrl.move(
                      LatLng(_miPos!.latitude, _miPos!.longitude), 15);
                  _zoom = 15;
                }
              },
              child: Icon(
                _siguiendoUbicacion
                    ? Icons.my_location
                    : Icons.location_searching,
                size: 20,
                color: _siguiendoUbicacion
                    ? NothingTheme.accentBlue
                    : NothingTheme.prim(dark),
              ),
            ),
            const SizedBox(height: 10),
            // Zoom +
            _BtnMapa(
              dark: dark,
              onTap: () {
                _zoom = (_zoom + 1).clamp(10, 19);
                if (_mapaListo) _mapCtrl.move(_mapCtrl.camera.center, _zoom);
              },
              child: Icon(Icons.add, size: 20, color: NothingTheme.prim(dark)),
            ),
            const SizedBox(height: 6),
            // Zoom -
            _BtnMapa(
              dark: dark,
              onTap: () {
                _zoom = (_zoom - 1).clamp(10, 19);
                if (_mapaListo) _mapCtrl.move(_mapCtrl.camera.center, _zoom);
              },
              child: Icon(Icons.remove, size: 20,
                  color: NothingTheme.prim(dark)),
            ),
            const SizedBox(height: 10),
            // Refrescar
            _BtnMapa(
              dark: dark,
              onTap: _cargarTrufis,
              child: Icon(Icons.refresh, size: 20,
                  color: NothingTheme.prim(dark)),
            ),
          ]),
        ),

        // ══════════════════════════════════════
        //  LOADING
        // ══════════════════════════════════════
        if (_cargando)
          Positioned(
            top: 0, left: 0, right: 0, bottom: 0,
            child: IgnorePointer(
              child: Center(child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: bg.withOpacity(0.8),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const CircularProgressIndicator(
                      color: NothingTheme.accentGreen, strokeWidth: 2),
                  const SizedBox(height: 12),
                  Text('Buscando trufis...', style: TextStyle(
                      fontFamily: 'monospace', fontSize: 11,
                      color: NothingTheme.prim(dark))),
                ]),
              )),
            ),
          ),

        // ══════════════════════════════════════
        //  ERROR
        // ══════════════════════════════════════
        if (_error != null && !_cargando)
          Positioned(
            bottom: 100, left: 20, right: 20,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: NothingTheme.error.withOpacity(0.9),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(children: [
                const Icon(Icons.wifi_off, color: Colors.white, size: 16),
                const SizedBox(width: 10),
                const Expanded(child: Text('Sin conexión — mostrando última info',
                    style: TextStyle(fontFamily: 'monospace',
                        fontSize: 10, color: Colors.white))),
                GestureDetector(
                  onTap: _cargarTrufis,
                  child: const Text('REINTENTAR', style: TextStyle(
                      fontFamily: 'monospace', fontSize: 9,
                      fontWeight: FontWeight.w700, color: Colors.white)),
                ),
              ]),
            ),
          ),

        // ══════════════════════════════════════
        //  SIN TRUFIS
        // ══════════════════════════════════════
        if (!_cargando && _error == null && _trufis.isEmpty)
          Positioned(
            bottom: 100, left: 0, right: 0,
            child: Center(child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                color: (dark ? NothingTheme.cardColor : Colors.white)
                    .withOpacity(0.95),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: NothingTheme.divider, width: 0.5),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.directions_bus_outlined,
                    size: 16, color: NothingTheme.sec(dark)),
                const SizedBox(width: 8),
                Text('No hay trufis en servicio ahora',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 11,
                        color: NothingTheme.sec(dark))),
              ]),
            )),
          ),

        // ══════════════════════════════════════
        //  PANEL DETALLE TRUFI SELECCIONADO
        // ══════════════════════════════════════
        if (_seleccionado != null)
          Positioned(
            bottom: 0, left: 0, right: 0,
            child: _buildPanelDetalle(_seleccionado!, dark),
          ),
      ]),
    );
  }

  // ── Panel detalle estilo Yango ──
  Widget _buildPanelDetalle(_TrufiData t, bool dark) {
    final pts = _rutasPolylines[t.rutaId];
    return Container(
      decoration: BoxDecoration(
        color: dark ? NothingTheme.cardColor : Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: [BoxShadow(
          color: Colors.black.withOpacity(0.2),
          blurRadius: 20, offset: const Offset(0, -4))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // Handle
        Container(
          margin: const EdgeInsets.only(top: 10, bottom: 4),
          width: 44, height: 4,
          decoration: BoxDecoration(
            color: NothingTheme.div(dark),
            borderRadius: BorderRadius.circular(2)),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Column(children: [

            // ── Header ──
            Row(children: [
              Container(
                width: 56, height: 56,
                decoration: BoxDecoration(
                  color: t.color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: t.color, width: 1.5),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center, children: [
                  Icon(Icons.directions_bus, color: t.color, size: 20),
                  Text(t.rutaCodigo, style: TextStyle(fontFamily: 'monospace',
                      fontSize: 11, fontWeight: FontWeight.w900, color: t.color)),
                ]),
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(t.rutaNombre, style: TextStyle(fontFamily: 'monospace',
                    fontSize: 13, fontWeight: FontWeight.w700,
                    color: NothingTheme.prim(dark))),
                const SizedBox(height: 3),
                Text('Bus ${t.numeroBus} · ${t.empresa}',
                    style: TextStyle(fontFamily: 'monospace', fontSize: 10,
                        color: NothingTheme.sec(dark))),
                if (t.rutaOrigen.isNotEmpty || t.rutaDestino.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(children: [
                    Icon(Icons.trip_origin, size: 10, color: t.color),
                    const SizedBox(width: 4),
                    Flexible(child: Text(
                      '${t.rutaOrigen} → ${t.rutaDestino}',
                      style: TextStyle(fontFamily: 'monospace', fontSize: 9,
                          color: NothingTheme.sec(dark)),
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                    )),
                  ]),
                ],
              ])),
              // Badge EN VIVO
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: NothingTheme.accentGreen.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: NothingTheme.accentGreen.withOpacity(0.5)),
                ),
                child: Row(children: [
                  Container(width: 6, height: 6,
                      decoration: const BoxDecoration(
                          color: NothingTheme.accentGreen,
                          shape: BoxShape.circle)),
                  const SizedBox(width: 4),
                  const Text('LIVE', style: TextStyle(fontFamily: 'monospace',
                      fontSize: 8, fontWeight: FontWeight.w700,
                      color: NothingTheme.accentGreen)),
                ]),
              ),
            ]),

            const SizedBox(height: 16),
            Divider(color: NothingTheme.div(dark), height: 1),
            const SizedBox(height: 16),

            // ── Stats ──
            Row(children: [
              _StatCard(
                icon: Icons.speed,
                valor: t.vel.toStringAsFixed(0),
                unidad: 'km/h',
                label: 'VELOCIDAD',
                color: NothingTheme.accentBlue,
                dark: dark,
              ),
              _StatCard(
                icon: Icons.access_time,
                valor: _tiempoEstimado(t),
                unidad: '',
                label: 'LLEGA EN',
                color: NothingTheme.accentOrange,
                dark: dark,
              ),
              _StatCard(
                icon: Icons.near_me,
                valor: _distancia(t),
                unidad: '',
                label: 'DISTANCIA',
                color: NothingTheme.accentGreen,
                dark: dark,
              ),
              _StatCard(
                icon: Icons.attach_money,
                valor: 'Bs 2.50',
                unidad: '',
                label: 'TARIFA',
                color: NothingTheme.accentPurple,
                dark: dark,
              ),
            ]),

            // ── Ver ruta completa ──
            if (pts != null) ...[
              const SizedBox(height: 14),
              GestureDetector(
                onTap: () {
                  if (!_mapaListo || pts.isEmpty) return;
                  // Centrar en la ruta completa
                  double minLat = pts.map((p) => p.latitude).reduce(math.min);
                  double maxLat = pts.map((p) => p.latitude).reduce(math.max);
                  double minLng = pts.map((p) => p.longitude).reduce(math.min);
                  double maxLng = pts.map((p) => p.longitude).reduce(math.max);
                  _mapCtrl.fitCamera(CameraFit.bounds(
                    bounds: LatLngBounds(
                        LatLng(minLat, minLng), LatLng(maxLat, maxLng)),
                    padding: const EdgeInsets.all(60),
                  ));
                  setState(() => _siguiendoUbicacion = false);
                },
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  decoration: BoxDecoration(
                    color: t.color.withOpacity(0.1),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: t.color.withOpacity(0.4), width: 0.5),
                  ),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                    Icon(Icons.route, size: 16, color: t.color),
                    const SizedBox(width: 8),
                    Text('VER RUTA COMPLETA', style: TextStyle(
                        fontFamily: 'monospace', fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1, color: t.color)),
                  ]),
                ),
              ),
            ],
          ]),
        ),
      ]),
    );
  }
}

// ══════════════════════════════════════
//  DATA MODEL
// ══════════════════════════════════════
class _TrufiData {
  final String id, nombre, numeroBus, empresa;
  final String rutaId, rutaCodigo, rutaNombre, rutaOrigen, rutaDestino;
  final double lat, lng, vel, rumbo;
  final Color  color;

  const _TrufiData({
    required this.id, required this.nombre,
    required this.numeroBus, required this.empresa,
    required this.rutaId, required this.rutaCodigo,
    required this.rutaNombre, required this.rutaOrigen,
    required this.rutaDestino,
    required this.lat, required this.lng,
    required this.vel, required this.rumbo,
    required this.color,
  });

  static _TrufiData? fromJson(Map<String, dynamic> j) {
    final cid = j['conductor_id']?.toString();
    if (cid == null) return null;
    final c = j['conductores'] as Map<String, dynamic>?;
    if (c == null || c['estado'] != 'activo') return null;
    final r = c['rutas_trufis'] as Map<String, dynamic>?;

    Color col;
    try {
      col = Color(int.parse(
          (r?['color_hex'] ?? '#6B46C1').replaceFirst('#', '0xFF')));
    } catch (_) { col = const Color(0xFF6B46C1); }

    return _TrufiData(
      id:          cid,
      nombre:      '${c['nombre'] ?? ''} ${c['apellido'] ?? ''}'.trim(),
      numeroBus:   c['numero_bus']?.toString() ?? 'S/N',
      empresa:     c['empresa']?.toString() ?? '',
      rutaId:      r?['id']?.toString() ?? '',
      rutaCodigo:  r?['codigo']?.toString() ?? '?',
      rutaNombre:  r?['nombre']?.toString() ?? 'Sin ruta',
      rutaOrigen:  r?['origen']?.toString() ?? '',
      rutaDestino: r?['destino']?.toString() ?? '',
      lat:   double.tryParse(j['latitud'].toString()) ?? 0,
      lng:   double.tryParse(j['longitud'].toString()) ?? 0,
      vel:   double.tryParse(j['velocidad'].toString()) ?? 0,
      rumbo: double.tryParse(j['rumbo']?.toString() ?? '0') ?? 0,
      color: col,
    );
  }

  _TrufiData copyWith({double? lat, double? lng, double? vel, double? rumbo}) =>
      _TrufiData(
        id: id, nombre: nombre, numeroBus: numeroBus, empresa: empresa,
        rutaId: rutaId, rutaCodigo: rutaCodigo, rutaNombre: rutaNombre,
        rutaOrigen: rutaOrigen, rutaDestino: rutaDestino,
        lat: lat ?? this.lat, lng: lng ?? this.lng,
        vel: vel ?? this.vel, rumbo: rumbo ?? this.rumbo,
        color: color,
      );
}

// ══════════════════════════════════════
//  WIDGETS PRIVADOS
// ══════════════════════════════════════
class _BtnMapa extends StatelessWidget {
  final Widget child;
  final VoidCallback onTap;
  final bool dark;
  const _BtnMapa({required this.child, required this.onTap, required this.dark});
  @override
  Widget build(BuildContext context) => GestureDetector(
    onTap: onTap,
    child: Container(
      width: 44, height: 44,
      decoration: BoxDecoration(
        color: (dark ? NothingTheme.cardColor : Colors.white).withOpacity(0.95),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: NothingTheme.divider, width: 0.5),
        boxShadow: [BoxShadow(
            color: Colors.black.withOpacity(0.1), blurRadius: 6)],
      ),
      child: Center(child: child),
    ),
  );
}

class _StatCard extends StatelessWidget {
  final IconData icon;
  final String valor, unidad, label;
  final Color color;
  final bool dark;
  const _StatCard({required this.icon, required this.valor,
      required this.unidad, required this.label,
      required this.color, required this.dark});
  @override
  Widget build(BuildContext context) => Expanded(child: Column(children: [
    Container(
      width: 36, height: 36,
      decoration: BoxDecoration(
        color: color.withOpacity(0.1),
        shape: BoxShape.circle,
      ),
      child: Icon(icon, size: 16, color: color),
    ),
    const SizedBox(height: 6),
    RichText(text: TextSpan(
      text: valor,
      style: TextStyle(fontFamily: 'monospace', fontSize: 12,
          fontWeight: FontWeight.w900, color: color),
      children: unidad.isNotEmpty ? [TextSpan(
        text: ' $unidad',
        style: TextStyle(fontFamily: 'monospace', fontSize: 8, color: color),
      )] : [],
    )),
    const SizedBox(height: 2),
    Text(label, style: TextStyle(fontFamily: 'monospace', fontSize: 7,
        letterSpacing: 0.5, color: NothingTheme.sec(dark)),
        textAlign: TextAlign.center),
  ]));
}
