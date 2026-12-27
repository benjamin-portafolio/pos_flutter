// Contrato S1 rev. 2. No transporte, entidades ni acceso a bases.
import 'dart:convert';
import 'package:unorm_dart/unorm_dart.dart' as unorm;

class ContractError implements Exception {
  const ContractError(this.code);
  final String code;
  @override
  String toString() => code;
}

Never fail([String code = 'invalid_contract']) => throw ContractError(code);
Map<String, Object?> obj(Object? v) {
  if (v is! Map<String, Object?>) fail();
  return v;
}

void keys(
  Map<String, Object?> v,
  List<String> required, [
  bool strict = false,
]) {
  if (required.any((k) => !v.containsKey(k)) ||
      (strict && v.keys.any((k) => !required.contains(k)))) {
    fail();
  }
}

String text(Object? v, [int max = 120]) {
  if (v is! String ||
      v.isEmpty ||
      v.runes.length > max ||
      v.runes.any(forbidden)) {
    fail();
  }
  return v;
}

String uuid(Object? v) {
  final s = text(v, 36);
  if (!RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  ).hasMatch(s)) {
    fail();
  }
  return s;
}

String decimal(Object? v, [bool zero = false]) {
  if (v is! String ||
      !RegExp(r'^(0|[1-9][0-9]{0,18})$').hasMatch(v) ||
      BigInt.parse(v) > BigInt.parse('9223372036854775807') ||
      (!zero && v == '0')) {
    fail();
  }
  return v;
}

int version(Object? v) {
  if (v is! num || v != 1) fail('unsupported_contract');
  return 1;
}

const ws = r'[\u0020\u00a0\u1680\u2000-\u200a\u202f\u205f\u3000]';
String trim(String s) => s.replaceAll(RegExp('^$ws+|$ws+\$'), '');
String fold(String s) =>
    s.replaceAllMapped(RegExp('[A-Z]'), (m) => m[0]!.toLowerCase());
bool forbidden(int c) =>
    c <= 0x1f ||
    (c >= 0x7f && c <= 0x9f) ||
    (c >= 0xd800 && c <= 0xdfff) ||
    [
      0xad,
      0x61c,
      0x200b,
      0x200e,
      0x200f,
      0x2028,
      0x2029,
      0x2060,
      0xfeff,
    ].contains(c) ||
    (c >= 0x202a && c <= 0x202e) ||
    (c >= 0x2066 && c <= 0x2069);
String? alias(Object? v) {
  if (v == null) return null;
  if (v is! String || v.runes.length > 1024 || v.runes.any(forbidden)) {
    fail('invalid_name');
  }
  final s = trim(unorm.nfc(v));
  if (s.runes.length > 80) fail('name_too_long');
  return s.isEmpty ? null : s;
}

String? metadataText(Object? v, int max) {
  if (v == null) return null;
  if (v is! String || v.runes.length > 1024 || v.runes.any(forbidden)) {
    fail('invalid_metadata');
  }
  final s = trim(unorm.nfc(v)).replaceAll(RegExp('$ws+'), ' ');
  if (s.runes.length > max) fail('invalid_metadata');
  if ([
    '',
    'unknown',
    'null',
    'undefined',
    'n/a',
    'not specified',
    'default string',
    'to be filled by o.e.m.',
    'system product name',
  ].contains(fold(s))) {
    return null;
  }
  return s;
}

const fallbacks = {
  'android': 'Equipo Android',
  'ios': 'Equipo iOS',
  'macos': 'Equipo macOS',
  'windows': 'Equipo Windows',
  'unknown': 'Dispositivo',
};
Map<String, Object?> canonicalModel(Map<String, Object?> m) {
  final platform = m['platform'] as String;
  if (!fallbacks.containsKey(platform)) fail('invalid_metadata');
  final code = m['model_code'] as String?,
      maker = code == null ? null : m['manufacturer'] as String?;
  final label = code == null
      ? fallbacks[platform]!
      : (m['model_label'] as String? ?? code);
  final prefixed =
      code != null &&
          maker != null &&
          fold(label) != fold(maker) &&
          !fold(label).startsWith('${fold(maker)} ')
      ? '$maker $label'
      : label;
  return {
    'model_key_version': 1,
    'model_key': jsonEncode([
      1,
      platform,
      code == null ? 'unknown' : 'known',
      maker == null ? null : fold(maker),
      code == null ? null : fold(code),
    ]),
    'model_label': prefixed,
  };
}

bool same(Object? a, Object? b) => jsonEncode(a) == jsonEncode(b);
String? cursor(Object? v) {
  if (v == null) return null;
  final s = text(v, 2048);
  if (!RegExp(r'^[A-Za-z0-9_-]+$').hasMatch(s)) fail();
  return s;
}
