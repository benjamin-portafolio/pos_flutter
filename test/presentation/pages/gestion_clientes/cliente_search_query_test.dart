import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/domain/clientes/cliente_search_query.dart';

void main() {
  test('normaliza nombres parciales, acentos compuestos y extremos', () {
    for (final search in [' JOSE ', 'alv', 'JOSE\u0301']) {
      expect(
        ClienteSearchQuery(
          search,
        ).matches(nombre: 'José Álvarez', telefono: null),
        isTrue,
      );
    }
    expect(ClienteSearchQuery.normalizeName(' Ñandú MARÍA '), 'nandu maria');
  });

  for (final search in [
    '+52 (55) 0000-0103',
    '525500000103',
    '55 0000 0103',
    '(55) 0000-0103',
    '5500000103',
    '0103',
    '  0000-01  ',
  ]) {
    test('teléfono completo/parcial/formateado: $search', () {
      expect(
        ClienteSearchQuery(
          search,
        ).matches(nombre: 'Ana', telefono: '+52 (55) 0000-0103'),
        isTrue,
      );
    });
  }

  test('conserva ceros iniciales y no equipara prefijos distintos', () {
    final search = ClienteSearchQuery('00123');
    expect(search.matches(nombre: 'Ana', telefono: '00-123'), isTrue);
    expect(search.matches(nombre: 'Ana', telefono: '123'), isFalse);
    expect(
      ClienteSearchQuery(
        '+1 55 0000 0103',
      ).matches(nombre: 'Ana', telefono: '+52 55 0000 0103'),
      isFalse,
    );
  });

  for (final search in [
    '+',
    '---',
    '()+ -',
    'ext 0103',
    '0103x',
    '01.03',
    '01/03',
  ]) {
    test(
      'signos solos o caracteres no permitidos no activan teléfono: $search',
      () {
        expect(
          ClienteSearchQuery(search).matches(nombre: 'Ana', telefono: '0103'),
          isFalse,
        );
        expect(
          ClienteSearchQuery(search).matches(nombre: 'José', telefono: null),
          isFalse,
        );
      },
    );
  }

  test('consulta vacía admite teléfono nulo o vacío', () {
    for (final search in ['', '   ']) {
      for (final phone in [null, '', '+52 00123']) {
        expect(
          ClienteSearchQuery(search).matches(nombre: 'Ana', telefono: phone),
          isTrue,
        );
      }
    }
  });
}
