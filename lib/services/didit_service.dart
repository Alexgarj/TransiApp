import 'dart:io';
import 'dart:convert';
import 'package:http/http.dart' as http;

/// Servicio de verificación de identidad usando Didit API v3.
/// Endpoint: POST https://verification.didit.me/v3/id-verification/
/// Docs: https://docs.didit.me/reference/id-verification-standalone-api
class DiditService {
  static const String _apiKey = 'wiiKZK-5FtE587pUNTBm9KME1w9L-jHx0NGVyduxWp0';
  static const String _baseUrl = 'https://verification.didit.me';

  // ─────────────────────────────────────────────────────────────────────────
  //  Envío genérico a Didit — reutilizado por todos los métodos
  // ─────────────────────────────────────────────────────────────────────────
  static Future<Map<String, dynamic>?> _enviar({
    required File frente,
    File? reverso,
    String? vendorData,
  }) async {
    final request = http.MultipartRequest(
      'POST',
      Uri.parse('$_baseUrl/v3/id-verification/'),
    );
    request.headers['x-api-key'] = _apiKey;

    // Comprimir imagen si es muy grande (>3MB → escalar)
    final frontBytes = await _prepararImagen(frente);
    request.files.add(http.MultipartFile.fromBytes(
      'front_image',
      frontBytes,
      filename: 'front.jpg',
    ));

    if (reverso != null) {
      final backBytes = await _prepararImagen(reverso);
      request.files.add(http.MultipartFile.fromBytes(
        'back_image',
        backBytes,
        filename: 'back.jpg',
      ));
    }

    if (vendorData != null) request.fields['vendor_data'] = vendorData;
    request.fields['save_api_request'] = 'true';

    try {
      final streamed =
          await request.send().timeout(const Duration(seconds: 40));
      final body = await streamed.stream.bytesToString();
      if (streamed.statusCode == 200) {
        return jsonDecode(body) as Map<String, dynamic>;
      }
      print('Didit error ${streamed.statusCode}: $body');
      return null;
    } catch (e) {
      print('Didit network error: $e');
      return null;
    }
  }

  /// Reducir imagen a máx 1200px para mejorar OCR y velocidad
  static Future<List<int>> _prepararImagen(File archivo) async {
    // Por ahora retorna los bytes tal cual.
    // Si quieres comprimir, agrega el paquete flutter_image_compress.
    return await archivo.readAsBytes();
  }

  // ─────────────────────────────────────────────────────────────────────────
  //  Verificar CI boliviano
  // ─────────────────────────────────────────────────────────────────────────
  static Future<DiditCIResult> verificarCI({
    required File anverso,
    File? reverso,
    String? vendorData,
  }) async {
    try {
      final json = await _enviar(
        frente: anverso,
        reverso: reverso,
        vendorData: vendorData ?? 'ci-boliviano',
      );
      if (json == null) return DiditCIResult.error('Sin respuesta de Didit');
      return DiditCIResult.fromJson(json);
    } on SocketException {
      return DiditCIResult.error('Sin conexión a internet');
    } catch (e) {
      return DiditCIResult.error('Error: $e');
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  //  Verificar licencia de conducir
  // ─────────────────────────────────────────────────────────────────────────
  static Future<DiditLicenciaResult> verificarLicencia({
    required File foto,
    File? reverso,
    String? vendorData,
  }) async {
    try {
      final json = await _enviar(
        frente: foto,
        reverso: reverso,
        vendorData: vendorData ?? 'licencia-conductor',
      );
      if (json == null)
        return DiditLicenciaResult.error('Sin respuesta de Didit');
      return DiditLicenciaResult.fromJson(json);
    } catch (e) {
      return DiditLicenciaResult.error('Error: $e');
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  //  Verificar carnet universitario
  //  Didit no tiene template para carnets universitarios bolivianos,
  //  pero extrae el texto via OCR igual.
  // ─────────────────────────────────────────────────────────────────────────
  static Future<DiditUnivResult> verificarCarnetUniversitario({
    required File foto,
    String? vendorData,
  }) async {
    try {
      final json = await _enviar(
        frente: foto,
        vendorData: vendorData ?? 'carnet-universitario',
      );
      if (json == null) return DiditUnivResult.needsFallback();
      return DiditUnivResult.fromJson(json);
    } catch (e) {
      return DiditUnivResult.needsFallback();
    }
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  MODELO: CI boliviano
// ═════════════════════════════════════════════════════════════════════════════
class DiditCIResult {
  final bool valido;
  final String ci;
  final String nombre;
  final String apellido;
  final String fechaNacimiento; // YYYY-MM-DD
  final String estado; // Approved / Declined / In Review
  final String? error;
  final List<DiditWarning> warnings;

  DiditCIResult({
    required this.valido,
    this.ci = '',
    this.nombre = '',
    this.apellido = '',
    this.fechaNacimiento = '',
    this.estado = '',
    this.error,
    this.warnings = const [],
  });

  factory DiditCIResult.error(String msg) =>
      DiditCIResult(valido: false, error: msg);

  factory DiditCIResult.fromJson(Map<String, dynamic> json) {
    final idV = json['id_verification'] as Map<String, dynamic>?;
    if (idV == null) return DiditCIResult.error('Respuesta inesperada');

    final status = idV['status']?.toString() ?? '';
    final warnings = DiditWarning.parseList(idV['warnings']);

    // ── Detectar problemas graves que requieren retomar la foto ──
    final fotoDigital = warnings.any((w) =>
        w.tag == 'SCREEN_CAPTURE_DETECTED' || w.tag == 'PRINTED_COPY_DETECTED');
    if (fotoDigital) {
      return DiditCIResult(
        valido: false,
        estado: status,
        warnings: warnings,
        error: 'Se detectó una foto de pantalla o fotocopia. '
            'Por favor fotografía el carnet físico directamente.',
      );
    }

    // ── Extraer número de CI ──
    // Bolivia: document_number o personal_number, solo dígitos, 7-8 chars
    String ci = _soloDigitos(idV['document_number']?.toString() ?? '');
    if (ci.length < 7)
      ci = _soloDigitos(idV['personal_number']?.toString() ?? '');
    // Fallback: MRZ
    if (ci.length < 7) {
      final mrz = idV['mrz'] as Map<String, dynamic>?;
      if (mrz != null) {
        final mrzNum = _soloDigitos(mrz['document_number']?.toString() ?? '');
        if (mrzNum.length >= 7) ci = mrzNum;
      }
    }

    // ── Extraer nombre y apellido ──
    // Didit devuelve first_name y last_name separados.
    // En Bolivia el CI tiene: NOMBRES en un campo, APELLIDO PATERNO MATERNO en otro.
    // Didit mapea: first_name → nombres, last_name → apellidos.
    String firstName = (idV['first_name']?.toString() ?? '').trim();
    String lastName = (idV['last_name']?.toString() ?? '').trim();

    // Si vino todo en full_name y first/last están vacíos, separar
    if (firstName.isEmpty && lastName.isEmpty) {
      final fullName = (idV['full_name']?.toString() ?? '').trim();
      if (fullName.isNotEmpty) {
        final partes = fullName.split(' ');
        // Asumir: primeras 2 palabras = apellidos, resto = nombres
        if (partes.length >= 3) {
          lastName = partes.sublist(0, 2).join(' ');
          firstName = partes.sublist(2).join(' ');
        } else if (partes.length == 2) {
          lastName = partes[0];
          firstName = partes[1];
        } else {
          firstName = fullName;
        }
      }
    }

    // Si first_name llegó vacío pero last_name tiene todo (bug de Didit con Bolivia)
    if (firstName.isEmpty && lastName.contains(' ')) {
      final partes = lastName.split(' ');
      lastName = partes.sublist(0, (partes.length / 2).ceil()).join(' ');
      firstName = partes.sublist((partes.length / 2).ceil()).join(' ');
    }

    // También revisar MRZ que suele ser más confiable
    final mrz = idV['mrz'] as Map<String, dynamic>?;
    if (mrz != null) {
      final mrzSurname = (mrz['surname']?.toString() ?? '').trim();
      final mrzGiven = (mrz['given_name']?.toString() ?? '').trim();
      if (mrzSurname.isNotEmpty && lastName.isEmpty) lastName = mrzSurname;
      if (mrzGiven.isNotEmpty && firstName.isEmpty) firstName = mrzGiven;
    }

    final dob = idV['date_of_birth']?.toString() ?? '';
    final tieneNombre = firstName.isNotEmpty || lastName.isNotEmpty;
    final aprobado = status == 'Approved';
    // Considerar válido si Approved, o si extrajo datos esenciales
    final validoFinal = aprobado || (tieneNombre && ci.length >= 7);

    return DiditCIResult(
      valido: validoFinal,
      ci: ci,
      nombre: _cap(firstName),
      apellido: _cap(lastName),
      fechaNacimiento: dob,
      estado: status,
      warnings: warnings,
    );
  }

  /// Fecha formateada DD/MM/YYYY para mostrar en pantalla
  String get fechaFormateada {
    if (fechaNacimiento.isEmpty) return '';
    try {
      final p = fechaNacimiento.split('-');
      if (p.length == 3) return '${p[2]}/${p[1]}/${p[0]}';
    } catch (_) {}
    return fechaNacimiento;
  }

  /// Mensaje de warning legible para mostrar al usuario
  String? get mensajeWarning {
    if (warnings.isEmpty) return null;
    return warnings.map((w) => w.descripcionCorta).join(', ');
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  MODELO: Licencia de conducir
// ═════════════════════════════════════════════════════════════════════════════
class DiditLicenciaResult {
  final bool valido;
  final String numeroLicencia;
  final String nombre;
  final String apellido;
  final String vencimiento;
  final List<String> categorias;
  final String estado;
  final String? error;
  final List<DiditWarning> warnings;

  DiditLicenciaResult({
    required this.valido,
    this.numeroLicencia = '',
    this.nombre = '',
    this.apellido = '',
    this.vencimiento = '',
    this.categorias = const [],
    this.estado = '',
    this.error,
    this.warnings = const [],
  });

  factory DiditLicenciaResult.error(String msg) =>
      DiditLicenciaResult(valido: false, error: msg);

  factory DiditLicenciaResult.fromJson(Map<String, dynamic> json) {
    final idV = json['id_verification'] as Map<String, dynamic>?;
    if (idV == null) return DiditLicenciaResult.error('Respuesta inesperada');

    final status = idV['status']?.toString() ?? '';
    final warnings = DiditWarning.parseList(idV['warnings']);

    final fotoDigital = warnings.any((w) =>
        w.tag == 'SCREEN_CAPTURE_DETECTED' || w.tag == 'PRINTED_COPY_DETECTED');
    if (fotoDigital) {
      return DiditLicenciaResult(
        valido: false,
        estado: status,
        warnings: warnings,
        error: 'Fotografía la licencia física, no una pantalla o fotocopia.',
      );
    }

    final docNum = idV['document_number']?.toString() ?? '';
    final extra = idV['extra_fields'] as Map<String, dynamic>? ?? {};
    final cats = (extra['dl_categories'] as List? ?? [])
        .map((c) => c.toString())
        .toList();
    final exp = idV['expiration_date']?.toString() ?? '';

    final firstName = (idV['first_name']?.toString() ?? '').trim();
    final lastName = (idV['last_name']?.toString() ?? '').trim();

    final tieneNombre = firstName.isNotEmpty || lastName.isNotEmpty;
    final aprobado = status == 'Approved';
    final validoFinal = aprobado || (tieneNombre && docNum.isNotEmpty);

    return DiditLicenciaResult(
      valido: validoFinal,
      numeroLicencia: docNum,
      nombre: _cap(firstName),
      apellido: _cap(lastName),
      vencimiento: exp,
      categorias: cats,
      estado: status,
      warnings: warnings,
    );
  }

  String get vencimientoFormateado {
    if (vencimiento.isEmpty) return '';
    try {
      final p = vencimiento.split('-');
      if (p.length == 3) return '${p[2]}/${p[1]}/${p[0]}';
    } catch (_) {}
    return vencimiento;
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  MODELO: Carnet universitario
// ═════════════════════════════════════════════════════════════════════════════
class DiditUnivResult {
  final bool valido;
  final bool usarFallback;
  final String nombre;
  final String apellido;
  final String codigo;
  final String universidad;
  final String estado;
  final String? error;

  DiditUnivResult({
    required this.valido,
    this.usarFallback = false,
    this.nombre = '',
    this.apellido = '',
    this.codigo = '',
    this.universidad = '',
    this.estado = '',
    this.error,
  });

  factory DiditUnivResult.needsFallback() =>
      DiditUnivResult(valido: false, usarFallback: true);

  factory DiditUnivResult.fromJson(Map<String, dynamic> json) {
    final idV = json['id_verification'] as Map<String, dynamic>?;
    if (idV == null) return DiditUnivResult.needsFallback();

    final nombre = _cap((idV['first_name']?.toString() ?? '').trim());
    final apellido = _cap((idV['last_name']?.toString() ?? '').trim());
    final docNum = idV['document_number']?.toString() ?? '';
    final status = idV['status']?.toString() ?? '';

    if (nombre.isEmpty && apellido.isEmpty)
      return DiditUnivResult.needsFallback();

    return DiditUnivResult(
      valido: true,
      nombre: nombre,
      apellido: apellido,
      codigo: docNum,
      estado: status,
    );
  }
}

// ═════════════════════════════════════════════════════════════════════════════
//  MODELO: Warning de Didit
// ═════════════════════════════════════════════════════════════════════════════
class DiditWarning {
  final String tag;
  final String descripcionCorta;
  final String descripcionLarga;

  DiditWarning({
    required this.tag,
    this.descripcionCorta = '',
    this.descripcionLarga = '',
  });

  factory DiditWarning.fromJson(Map<String, dynamic> json) => DiditWarning(
        tag: json['risk']?.toString() ?? '',
        descripcionCorta: json['short_description']?.toString() ?? '',
        descripcionLarga: json['long_description']?.toString() ?? '',
      );

  static List<DiditWarning> parseList(dynamic raw) {
    if (raw == null) return [];
    return (raw as List)
        .map((w) => DiditWarning.fromJson(w as Map<String, dynamic>))
        .toList();
  }

  /// Mensaje amigable para mostrar al usuario
  String get mensajeUsuario {
    switch (tag) {
      case 'SCREEN_CAPTURE_DETECTED':
        return 'Fotografía el carnet físico, no una pantalla.';
      case 'PRINTED_COPY_DETECTED':
        return 'No se aceptan fotocopias. Usa el documento original.';
      case 'DOCUMENT_EXPIRED':
        return 'El documento está vencido.';
      case 'MRZ_NOT_DETECTED':
        return 'No se pudo leer el código del documento. Intenta con mejor iluminación.';
      case 'MRZ_VALIDATION_FAILED':
        return 'El código del documento no coincide. Toma una foto más clara.';
      case 'PORTRAIT_IMAGE_NOT_DETECTED':
        return 'No se detectó la foto en el carnet. Asegúrate de fotografiar el anverso.';
      case 'NAME_NOT_DETECTED':
        return 'No se detectó el nombre. Intenta con mejor iluminación y enfoque.';
      default:
        return descripcionCorta.isNotEmpty ? descripcionCorta : tag;
    }
  }
}

// ─────────────────────────────────────────────────────────────────────────────
//  Utilidades
// ─────────────────────────────────────────────────────────────────────────────
String _soloDigitos(String s) => s.replaceAll(RegExp(r'[^0-9]'), '');

String _cap(String s) {
  if (s.isEmpty) return '';
  return s
      .toLowerCase()
      .split(' ')
      .map((w) => w.isEmpty ? '' : w[0].toUpperCase() + w.substring(1))
      .join(' ');
}
