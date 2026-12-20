import 'dart:async';

import 'package:drift/drift.dart';

/// Conserva la apertura perezosa y las invalidaciones locales existentes.
/// Expone el identificador del worker nativo para que computeWithDatabase pueda
/// leer directamente allí, sin reenviar todas las filas por el isolate de UI.
/// Los comandos y las invalidaciones siguen en la conexión original de la app;
/// los cómputos del resumen son exclusivamente lectores.
DatabaseConnection lazyBackgroundReadConnection(
  FutureOr<DatabaseConnection> Function() open,
) {
  final data = Completer<Object?>();
  return DatabaseConnection(
    LazyDatabase(() async {
      try {
        final connection = await open();
        unawaited(
          Future<Object?>.value(connection.connectionData).then<void>(
            data.complete,
            onError: (Object _, StackTrace _) => data.complete(null),
          ),
        );
        return connection;
      } catch (_) {
        // El error real lo recibe la consulta que abrió LazyDatabase. No dejar
        // un segundo Future con error sin consumidor si nunca hubo un cómputo.
        data.complete(null);
        rethrow;
      }
    }),
    connectionData: data.future,
  );
}
