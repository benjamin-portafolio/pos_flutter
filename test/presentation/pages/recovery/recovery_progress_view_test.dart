import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/presentation/pages/recovery/recovery_progress_view.dart';

void main() {
  testWidgets(
    'shows a real stage count while publishing and survives disconnection',
    (tester) async {
      Future<void> view(Map pending) => tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: RecoveryProgressView(
              pending: pending,
              operation: const {
                'phase': 'loading_rows',
                'completed': 120,
                'total': 900,
                'unit': 'rows',
              },
            ),
          ),
        ),
      );
      await view({
        'kind': 'finalize',
        'status': 'running',
        'started_at': DateTime.now().toUtc().toIso8601String(),
      });
      expect(find.text('Publicando recuperación'), findsOneWidget);
      expect(
        find.text('Avance de esta etapa: 120 / 900 filas'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        closeTo(120 / 900, 0.001),
      );
      await view({
        'kind': 'finalize',
        'status': 'running',
        'disconnected': true,
      });
      expect(find.textContaining('Seguimos consultando'), findsOneWidget);
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      await tester.pumpWidget(const SizedBox());
    },
  );
  testWidgets(
    'an uncertain result is informational and never claims completion',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: RecoveryProgressView(
            pending: {'kind': 'finalize', 'status': 'unconfirmed'},
          ),
        ),
      );
      expect(find.text('Resultado pendiente de confirmar'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );
}
