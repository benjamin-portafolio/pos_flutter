# Verificación de generación de códigos

Fecha: 2026-12-01. Implementación ensayada en los checkouts Flutter y NestJS;
no se aplicaron migraciones a bases operativas ni se probaron lectores físicos.
Contrato y límites: [arquitectura](../architecture/barcode_generation.md).

## Resultados por alcance

| Comprobación | Resultado |
| --- | --- |
| `dart run build_runner build` | Drift regenerado |
| `dart analyze` | Sin incidencias |
| Generación, almacenamiento, HTTP e interfaz | 50 aprobadas |
| Comandos de asignación/CSV e importación | 162 aprobadas |
| NestJS con integración de reservas habilitada | 689 aprobadas, 407 omitidas; 40 suites aprobadas, 35 omitidas |
| Handler de productos con PostgreSQL real aislado | 10 aprobadas |
| `npm run build` y ESLint del módulo/migración nuevos | Aprobados |
| Exportación SQLite y ER `--check` | Aprobados; SQLite v13, 48 tablas |

Los grupos pueden compartir cobertura; sus cantidades no se suman como una suite.
Las integraciones que requieren otras bases de ensayo permanecieron omitidas en
la ejecución general NestJS. La integración adicional del handler sí se ejecutó.

Flutter:

```sh
dart run build_runner build
dart analyze
flutter test --no-pub test/application/barcodes test/data/local/barcodes test/presentation/pages/gestion_inventario/articulos/variant_editor_barcode_test.dart
flutter test --no-pub test/application/commands/articulos/actualizar_articulo_csv_test.dart test/application/commands/articulos/asignar_codigo_barras_variante_test.dart test/application/import
```

NestJS, desde su repositorio:

```sh
RUN_BARCODE_POSTGRES=1 npm test -- --runInBand
RUN_POSTGRES_INTEGRATION=1 DATABASE_HOST=127.0.0.1 DATABASE_PORT=55439 DATABASE_USER=pos_barcode_test DATABASE_PASSWORD=test DATABASE_NAME=postgres npm test -- --runInBand producto-event.handler.postgres.spec.ts
npm run build
./node_modules/.bin/eslint src/barcodes/*.ts src/migrations/1796083200000-CreateBarcodeAllocation.ts
```

Las pruebas de reservas usan exclusivamente un PostgreSQL desechable en
127.0.0.1:55439, usuario `pos_barcode_test`, base `postgres`, con esquemas y roles
de prueba que crean/eliminan. El cluster del ensayo está en `/tmp/pos-barcode-pg/data`;
no apuntar estas pruebas a una base comercial. El comando requiere preparar antes
ese cluster y rol; no presupone un servicio persistente disponible.

Se cubren generación online/offline/standalone, ausencia de red y refs persistidos
en standalone, reposición y agotamiento, concurrencia, exclusión de bloques,
idempotencia y respuestas perdidas, cancelación, doble pulsación, ocupación histórica,
legado duplicado, procedencia al guardar/leer/importar/sincronizar, migraciones,
restore de contadores y rechazo de clones sin archivo externo. PostgreSQL acredita
además permisos del rol restringido, recuperación lógica y rollback posterior a
persistir la reserva externa. El HTTP real valida el binding de instalación.

## Suite completa Flutter

Se ejecutaron `flutter test --no-pub` y una repetición secuencial con
`flutter test --no-pub --concurrency=1 --timeout=60s`. Ninguna acredita suite verde:

- La ejecución paralela alcanzó 3727 aprobadas y 41 omitidas, con un fallo del
  lector en segundo plano; se interrumpió después al quedar detenida en una
  prueba de captura de recuperación. Esa captura pasa aislada.
- La secuencial terminó con 3714 aprobadas, 41 omitidas y 32 fallos reportados.
  El primer timeout fue en `physical_barcode_assignment_test.dart`, caso
  “alta guarda código y agrega a la misma venta, buscador=true, oferta=true,
  camara=false”. Después aparecen errores `_parentZone != null` del binding
  de Flutter en ese archivo. El caso inicial pasó aislado en cuatro segundos.
- El fallo “segundo plano conserva asignación y exige reanudar antes de agregar”
  se reprodujo también en HEAD `f4a1692`, exportado a una carpeta temporal sin
  estos cambios. No se omitió ni relajó. Esta comprobación no demuestra que los
  otros fallos sean anteriores al cambio.

Los logs del ensayo permanecen en `/tmp/barcode-acceptance-final.log`,
`/tmp/barcode-command-import-final.log`, `/tmp/pos-nest-barcode-final-tests.log`,
`/tmp/barcode-server-product.log`, `/tmp/pos-flutter-barcode-final-tests.log`,
`/tmp/pos-flutter-barcode-serial-tests.log`, `/tmp/barcode-baseline-result.log`
y `/tmp/barcode-timeout-recheck.log`. Son evidencia temporal, no archivos del repo.

## Despliegue y límites pendientes

Aplicar explícitamente `CreateBarcodeAllocation1796083200000` antes de arrancar
el nuevo servidor; el inicio no ejecuta migraciones automáticamente. Preparar
`POS_BARCODE_FENCE_FILE` persistente, escribible y exclusivo del asignador. Mantenerlo
fuera de restauraciones PostgreSQL que puedan retroceder su estado. Flutter migra
a SQLite v13 mediante reconocimiento físico conservador al abrir la base.

La consulta operativa de solo lectura detectó 105 códigos duplicados y 221 variantes
afectadas; se conservan. No se acredita un ensayo de actualización con respaldo real
de cada instalación. Borrar todos los datos standalone no garantiza unicidad ante
etiquetas históricas; clonar también credenciales y archivos externos a dos equipos
no está admitido. Recuperar el servidor solo desde una tablet congela reservas hasta
restaurar/verificar el registro global. Los códigos offline borrados sin sincronizar
pierden su asociación. No se implementó impresión.


## Revisión de formatos cortos (2026-12-02)

El estado vigente de formato, migraciones, conservación y pruebas está en
[verificación de códigos cortos](compact_barcodes.md). Las secciones anteriores
conservan evidencia histórica; no describen el formato nuevo ni su activación.
