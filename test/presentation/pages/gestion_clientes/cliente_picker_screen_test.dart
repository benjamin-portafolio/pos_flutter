import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/domain/clientes/cliente.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/cliente_picker_screen.dart';

const _rows = [
  Cliente(id: 'a', nombre: 'Ana', telefono: '00-123'),
  Cliente(id: 'b', nombre: 'José Álvarez', telefono: null),
  Cliente(id: 'c', nombre: 'María', telefono: '00 123'),
  Cliente(id: 'd', nombre: 'Inactiva', telefono: '00123', active: false),
  Cliente(id: 'e', nombre: 'Otro', telefono: '123'),
];

void main() {
  testWidgets(
    'comparte comparación, conserva formato y devuelve la persona elegida',
    (tester) async {
      Cliente? selected;
      await _pump(tester, (value) => selected = value);
      expect(find.text('Inactiva'), findsNothing);
      for (final search in ['00123', '(00) 123', '+00-123']) {
        await tester.enterText(find.byType(TextField), search);
        await tester.pumpAndSettle();
        expect(find.text('Ana'), findsOneWidget);
        expect(find.text('María'), findsOneWidget);
        expect(find.text('00-123'), findsOneWidget);
        expect(find.text('00 123'), findsOneWidget);
        expect(find.text('Inactiva'), findsNothing);
        expect(find.text('Otro'), findsNothing);
        expect(find.byType(ClientePickerScreen), findsOneWidget);
        expect(selected, isNull);
      }
      await tester.tap(find.text('María'));
      await tester.pumpAndSettle();
      expect(find.byType(ClientePickerScreen), findsNothing);
      expect(selected, same(_rows[2]));
      expect(selected!.telefono, '00 123');
    },
  );

  testWidgets('nombre acentuado sin teléfono, signos, vacío y cancelar', (
    tester,
  ) async {
    Cliente? selected;
    await _pump(tester, (value) => selected = value);
    await tester.enterText(find.byType(TextField), ' JOSE ');
    await tester.pumpAndSettle();
    expect(find.text('José Álvarez'), findsOneWidget);
    expect(find.text('Sin teléfono'), findsOneWidget);
    expect(find.text('Ana'), findsNothing);
    for (final search in ['+()-', 'ext 00123', '']) {
      await tester.enterText(find.byType(TextField), search);
      await tester.pumpAndSettle();
      if (search.isEmpty) {
        expect(find.byType(ListTile), findsNWidgets(4));
      } else {
        expect(find.text('No hay clientes que coincidan.'), findsOneWidget);
      }
      expect(find.text('Inactiva'), findsNothing);
    }
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byType(ClientePickerScreen), findsNothing);
    expect(selected, isNull);
  });
}

Future<void> _pump(
  WidgetTester tester,
  ValueChanged<Cliente?> onSelected,
) async {
  await tester.pumpWidget(
    MaterialApp(
      home: Builder(
        builder: (context) => Scaffold(
          body: TextButton(
            onPressed: () async {
              onSelected(
                await Navigator.push<Cliente>(
                  context,
                  MaterialPageRoute(
                    builder: (_) => ClientePickerScreen(repository: _Clients()),
                  ),
                ),
              );
            },
            child: const Text('Elegir cliente'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Elegir cliente'));
  await tester.pumpAndSettle();
}

class _Clients implements ClienteRepository {
  @override
  Stream<List<Cliente>> watchClientes() => Stream.value(_rows);
}
