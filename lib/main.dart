import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'theme/nothing_theme.dart';
import 'services/storage_service.dart';
import 'services/supabase_service.dart';
import 'screens/splash_screen.dart';
import 'screens/login_screen.dart';
import 'screens/onboarding_screen.dart';
import 'screens/bienvenida_screen.dart';
import 'screens/home_screen.dart';
import 'screens/registro_escanear_screen.dart';
import 'screens/generar_qr_screen.dart';
import 'screens/viajes_screen.dart';
import 'screens/perfil_screen.dart';
import 'screens/recarga_screen.dart';
import 'screens/validador_screen.dart';
import 'screens/registro_conductor_screen.dart';
import 'screens/panel_conductor_screen.dart';
import 'screens/panel_admin_contratos_screen.dart';
import 'screens/login_conductor_screen.dart';
import 'screens/ajustes_screen.dart';
import 'screens/perfil_conductor_screen.dart';
import 'screens/ajustes_conductor_screen.dart';
import 'screens/trufis_screen.dart'; // ← NUEVO
import 'screens/editar_perfil_screen.dart'; // ← NUEVO

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  print('[APP] Inicializando Supabase...');
  try {
    await Supabase.initialize(
      url: 'https://nhjmudtkmqkxwhoeqjps.supabase.co',
      anonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Im5oam11ZHRrbXFreHdob2VxanBzIiwicm9sZSI6ImFub24iLCJpYXQiOjE3Nzg3OTM2OTAsImV4cCI6MjA5NDM2OTY5MH0.u-UlllE7vfdiOB5BBrcMbO--3HXjaYkYMFwoZTGJXqo',
    );
    print('[APP] ✓ Supabase inicializado correctamente');
  } catch (e) {
    print('[APP] ✗ Error al inicializar Supabase: $e');
  }

  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  await StorageService.initStatic();
  final storageService = StorageService();

  // Restaurar tema guardado
  final isDark = storageService.obtenerTema();
  if (!isDark && themeNotifier.isDark) themeNotifier.toggle();
  if (isDark && !themeNotifier.isDark) themeNotifier.toggle();

  runApp(MyApp(storageService: storageService));
}

class MyApp extends StatefulWidget {
  final StorageService storageService;
  const MyApp({required this.storageService, super.key});
  @override State<MyApp> createState() => _MyAppState();
}

class _MyAppState extends State<MyApp> with WidgetsBindingObserver {
  late SupabaseService _supabaseService;
  final _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _supabaseService = SupabaseService(widget.storageService);
    themeNotifier.addListener(_rebuild);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    themeNotifier.removeListener(_rebuild);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  /// Bloquea la app cuando va al fondo y redirige a bienvenida al volver
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Solo bloquear en paused (app realmente en segundo plano),
    // NO en inactive — ese estado se activa con la cámara/escáner y causa bucles.
    if (state == AppLifecycleState.paused) {
      if (widget.storageService.tieneToken()) {
        widget.storageService.bloquearApp();
      }
    }
    if (state == AppLifecycleState.resumed) {
      if (widget.storageService.estaAppBloqueada() &&
          widget.storageService.tieneToken()) {
        widget.storageService.desbloquearApp(); // evitar bucle si ya está en bienvenida
        _navigatorKey.currentState?.pushNamedAndRemoveUntil(
            '/bienvenida', (route) => false);
      }
    }
  }

  void _rebuild() => setState(() {});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'TransitApp',
      debugShowCheckedModeBanner: false,
      theme: NothingTheme.themeLight,
      darkTheme: NothingTheme.theme,
      themeMode: themeNotifier.mode,
      home: SplashScreen(storageService: widget.storageService),
      routes: {
        '/splash':             (_) => SplashScreen(storageService: widget.storageService),
        '/onboarding':         (_) => OnboardingScreen(storageService: widget.storageService),
        '/bienvenida':         (_) => BienvenidaScreen(supabaseService: _supabaseService, storageService: widget.storageService),
        '/login':              (_) => LoginScreen(supabaseService: _supabaseService, storageService: widget.storageService),
        '/home':               (_) => HomeScreen(storageService: widget.storageService),
        '/registro-escanear':  (_) => const RegistroEscanearScreen(),
        '/generar-qr':         (_) => GenerarQRScreen(storageService: widget.storageService),
        '/viajes':             (_) => ViajesScreen(storageService: widget.storageService),
        '/perfil':             (_) => PerfilScreen(storageService: widget.storageService),
        '/recarga':            (_) => RecargaScreen(storageService: widget.storageService),
        '/validador':          (_) => const ValidadorScreen(),
        '/registro-conductor': (_) => const RegistroConductorScreen(),
        '/panel-conductor':    (_) => const PanelConductorScreen(),
        '/admin/contratos':    (_) => const PanelAdminContratosScreen(),
        '/ajustes':            (_) => const AjustesScreen(),
        '/login-conductor':    (_) => LoginConductorScreen(supabaseService: _supabaseService, storageService: widget.storageService),
        '/trufis':             (_) => const TrufisScreen(), // ← NUEVO
        '/editar-perfil':      (_) => EditarPerfilScreen(storageService: widget.storageService),
        '/perfil-conductor':   (_) => const PerfilConductorScreen(),
        '/ajustes-conductor':  (_) => const AjustesConductorScreen(),
      },
    );
  }
}