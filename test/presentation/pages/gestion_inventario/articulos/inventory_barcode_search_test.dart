import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/articulos/inventory_barcode_search.dart';

void main() {
  for (final editable in [false, true]) {
    testWidgets('recuperación respeta control elegido, editable=$editable', (
      tester,
    ) async {
      final text = TextEditingController();
      final reader = FocusNode();
      final other = FocusNode();
      final reads = <String>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                InventoryBarcodeSearch(
                  controller: text,
                  focusNode: reader,
                  onChanged: (_) {},
                  onRead: (code) async {
                    reads.add(code);
                  },
                  enabled: true,
                ),
                if (editable)
                  TextField(focusNode: other)
                else
                  TextButton(
                    focusNode: other,
                    onPressed: () {},
                    child: const Text('Otro control'),
                  ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(reader.hasFocus, isTrue);
      final field = tester.widget<TextField>(
        find.byKey(const Key('article_search_field')),
      );
      text.text = '001';
      field.onSubmitted!('001');
      other.requestFocus();
      await tester.pump();
      expect(reads, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(other.hasFocus, isTrue);
      expect(reader.hasFocus, isFalse);
      // Un callback tardío tampoco puede admitir desde el campo sin foco.
      text.text = '002';
      field.onSubmitted!('002');
      await tester.pumpAndSettle();
      expect(reads, isEmpty);
      text.clear();
      // Recuperar el buscador con teclado también reanuda lo ya aceptado.
      reader.requestFocus();
      await tester.pumpAndSettle();
      expect(reads, ['001']);
      await tester.pumpWidget(const SizedBox.shrink());
      text.dispose();
      reader.dispose();
      other.dispose();
    });
  }
}
