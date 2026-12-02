# Verificación de formatos cortos

Revisión: 2026-12-02, hora de México. [Contrato y transición](../architecture/barcode_generation.md#formatos-cortos-vigentes-revisión-2026-12-02).

## Resultado y cobertura

- Servidor: 12 dígitos, bloque 100, reposición al quedar diez o menos, límite
  99 999 999. Se comparte el contador global con v1, sin reiniciarlo.
- Independiente: 18 dígitos, namespace aleatorio de doce y segmentos de 9999.
  Se conservan filas anteriores y protecciones de consumo/restore.
- Las solicitudes nuevas usan v2; los recibos sin versión y las solicitudes
  pendientes históricas siguen siendo v1. Se ensaya servidor antiguo que ignora
  v2, actualización posterior y resolución de bloque v1 antes de reservar v2.
- Confirmar un bloque corto retira el remanente largo y adelanta también el
  archivo externo; restaurar next_value local no vuelve a habilitarlo.
- La migración SQLite v14→v15 conserva emisiones, solicitudes, rangos, fechas y
  contador; rollback y huellas completas anteriores están cubiertos. Se exportó
  v15 en memoria (48 tablas). No se usó una base SQLite del usuario.
- PostgreSQL real desechable: 34 pruebas aprobadas de asignación/HTTP/contrato/
  migraciones. Incluyen mezcla de versiones concurrentes, ocupación manual,
  reintento con preferencia cambiada, versión del rango offline y agotamiento.
  Además, diez regresiones del handler de productos pasaron con la cadena real
  de migraciones aplicada a su esquema vacío de ensayo.
- Suite general NestJS: 675 aprobadas y 432 omitidas. TypeScript y ESLint del
  módulo y migración aprobados. Las omisiones corresponden a integraciones
  optativas; la ejecución PostgreSQL anterior se habilitó explícitamente.
- Suite enfocada Flutter de generación, gateway, migraciones, recuperación,
  impresión y widgets: 53 aprobadas. Importación/generación: 72 aprobadas en la
  ejecución previa, con casos compartidos; no sumar grupos como una sola suite.
- `dart analyze`: sin incidencias. `dart run build_runner build`: aprobado.
  Builds macOS debug y APK debug aprobados. ER regenerado y `--check` aprobado;
  se abrió el documento en Obsidian y se verificó el diagrama de reservas.

## PDF

`output/pdf/codigos_cortos_cuatro_columnas.pdf`: 41 códigos ficticios de 12/18
dígitos, cuatro columnas Carta, dos páginas, renderer real y fuentes Vera.
Poppler renderizó ambas páginas y se inspeccionaron barras, nombres, márgenes,
zonas blancas y separación. pypdf comprobó 41 identificadores textuales exactos
y únicos y las dos páginas. El test calcula cuatro columnas también en A4 con
módulo mínimo 0.254 mm y zonas blancas de diez módulos.

Los códigos existentes se conservan íntegros: una selección con códigos de
32 dígitos sigue necesitando dos columnas. No se ha probado la lectura física ni
la impresión en papel; la geometría conserva los límites del generador original.

## Suite global Flutter

La primera ejecución de esta revisión reportó 3825 aprobadas, 41 omitidas y cinco
fallos: tres expectativas antiguas de importación corregidas y verificadas con
72 pruebas, un timeout de cotización que pasó aislado y el fallo de asignación
física en segundo plano ya acreditado en baseline f4a1692.

La repetición global alcanzó 3753 aprobadas y 41 omitidas. Varios tests de informes
agotaron diez minutos y el binding produjo errores posteriores; se interrumpió
la ejecución detenida y reportó 42 fallos, incluido el archivo activo al cortar.
Los tres archivos afectados de informes pasaron después secuencialmente: 47
pruebas aprobadas. El archivo de lector físico que estaba activo al interrumpir
pasó también aislado: 146 pruebas aprobadas. No se declara suite global verde ni se atribuyen todos los
timeouts a una causa demostrada. No se omitieron ni relajaron pruebas de negocio.

## Activación y conservación

Se instaló únicamente AddCompactBarcodes1796256000000 en pos_nest/public el
2026-12-01, hora de México. Respaldo custom restaurado en instancia aislada y
hashes/conteos de las 53 tablas coincidentes; valores anteriores conservados,
1691 productos, 2017 variantes y 7140 eventos. Estado active, revisión 12→13,
contador 1002 y archivo externo sin cambios. Los dos bloques históricos son v1.
No se generó ningún código productivo para probar. Manifiesto privado:
`/Users/benjamin/Library/Application Support/POS Backups/pos_nest-before-compact-barcodes-2026-12-02T04-55-06-461Z/manifest.json`.
El nombre del respaldo usa UTC.

La API respondió 200 en GET /sync/health y 400 «Formato de código incompatible»
al enviar versión 3 con identificadores ficticios, antes del acceso al asignador.
Esto confirma el contrato actualizado sin consumir numeración. Flutter debe
cerrarse y abrirse completamente para ejecutar la preparación física v15.
No acredita actualización de otros servidores ni migración de cada instalación.

## Reproducción

```sh
dart run build_runner build
dart analyze
flutter test
flutter test test/application/barcodes test/data/local/barcodes test/application/barcode_printing test/presentation/pages/gestion_inventario/articulos/barcode_print_screen_test.dart
flutter test test/application/import/articulo_import_barcode_generation_test.dart
BARCODE_COMPACT_SAMPLE_PDF="$PWD/output/pdf/codigos_cortos_cuatro_columnas.pdf" flutter test test/application/barcode_printing/barcode_printing_test.dart
flutter build macos --debug
flutter build apk --debug
```

Backend, exclusivamente con PostgreSQL desechable en 127.0.0.1:55439, rol
pos_barcode_test y base postgres; las suites crean y eliminan esquemas/roles de
ensayo. Nunca apuntar a una base comercial:

```sh
npx tsc -p tsconfig.build.json --noEmit
npm test -- --runInBand
RUN_BARCODE_POSTGRES=1 npm test -- --runInBand --testPathPatterns='barcodes/|AddBarcodeGenerationDate|AddCompactBarcodes'
RUN_POSTGRES_INTEGRATION=1 DATABASE_HOST=127.0.0.1 DATABASE_PORT=55439 DATABASE_USER=pos_barcode_test DATABASE_PASSWORD=test DATABASE_NAME=postgres npm test -- --runInBand producto-event.handler.postgres.spec.ts
```

Los logs temporales `/tmp/pos_compact_*` conservan los resultados de esta revisión;
no son archivos versionados. Las cantidades son por ejecución, no cobertura física.
