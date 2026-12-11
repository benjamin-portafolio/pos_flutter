# Standalone sin Google y respaldo desde archivo

Fecha: 2026-12-10. Flutter 3.41.6 / Dart 3.11.4, macOS arm64.

## Comportamiento

- Primera instalación: Local → Guardar y entrar, sin Google ni internet.
- Primera instalación: Restaurar desde archivo permite seleccionar un ZIP del
  POS; conserva los interruptores elegidos de caja y saldo bancario.
- Configuración → Respaldos ofrece Guardar respaldo y Restaurar desde archivo.
  Cancelar selección, guardado o confirmación no cambia los datos.
- Drive queda opcional. Se puede activar, conectar o desactivar después del
  alta. La autorización cancelada conserva la operación local. Con datos locales
  existentes, conectar una cuenta no los reemplaza.
- Las configuraciones existentes con `google_drive` conservan proveedor, cuenta
  y horario; `none` deja de convertirse a Drive al reiniciar.
- No se activan servicios de sincronización en standalone. Se conservan eventos
  `not_required` y ausencia de `event_refs` persistidas.

## Formato y restauración

ZIP versión 1, `format = pos-standalone-backup`, con exactamente
`pos_backup_latest.db` y `pos_backup_manifest.json`. El SQLite se genera con
`VACUUM INTO`. El manifest incluye esquema, fecha UTC, dispositivo origen,
conteo/secuencia de eventos, nombre comercial y SHA-256. No requiere cuenta.

El ZIP no está cifrado ni firmado. No contiene archivos externos de configuración
(impresoras, básculas, contraseña de Informes, identidad del dispositivo ni
autorizaciones Google). Recupera el nombre comercial y mantiene la identidad y
los ajustes de la instalación destino. No admite un `.db` suelto.

Antes de reemplazar se comprueban formato, nombres, duplicados, rutas/enlaces,
hash, integridad y pertenencia a standalone. Se rechazan referencias de servidor,
eventos con entrega requerida y binding de servidor. La restauración existente
valida huella física, migra solo staging reconocido, comprueba FK y sustituye
mediante diario recuperable. Un archivo incompatible conserva la base instalada.

La UI bloquea navegación mientras opera y reinicia dependencias al restaurar.
Detiene el programador de Drive y espera la copia activa antes de sustituir.
Guardar archivo no actualiza el estado de respaldo remoto; restaurar invalida
sus marcadores si Drive estaba activado, sin cambiar la cuenta elegida.

No cambia tablas, índices, triggers ni migraciones SQLite/PostgreSQL; no requiere
regenerar el ER ni modificar NestJS. La dependencia directa `archive` reutiliza
la versión 4.0.9 ya resuelta. `flutter pub get --offline` ajustó `meta` y
`test_api` a las versiones requeridas por el Flutter instalado.

## Pruebas automatizadas

- `test/application/config/app_config_test.dart`: defaults locales, lectura al
  reiniciar y conservación de la elección de Drive y sus metadatos.
- `test/presentation/initial_sync_test.dart`: alta local sin registrar servicios
  Google y regresión del alta servidor.
- `test/application/backup/file_backup_service_test.dart`: exportación de SQLite
  real con eventos, modificación posterior, restauración y reapertura; igualdad
  de tablas, estados y referencias; restauración inicial, identidad/configuración,
  marcadores Drive, limpieza de temporales y rechazo sin modificar el destino de
  hash inválido, ZIP roto, versión/mode incorrectos, rutas extra, eventos pendientes,
  refs, binding de servidor y huella física desconocida.
- `test/presentation/pages/backup/`: guardado, cancelación del selector y de la
  confirmación, error/reintento, reapertura, alta desde archivo y desactivación
  de Drive con persistencia.
- `test/application/backup/backup_service_test.dart`: conexión opcional desde
  local, autorización cancelada y regresiones de respaldo/restauración remoto.
- `test/application/backup/backup_scheduler_test.dart`: espera de la copia activa
  antes de permitir sustitución de SQLite.
- `test/core/di/quotation_dependencies_test.dart`: servicios por modo y standalone
  sin Google sin resolver servicios externos.

## Resultados

- `dart analyze`: sin incidencias.
- Pruebas focalizadas: **53 aprobadas**, sin fallos, con:

  ```sh
  flutter test test/application/backup test/application/config/app_config_test.dart test/presentation/pages/backup test/presentation/initial_sync_test.dart test/core/di/quotation_dependencies_test.dart
  ```

- `flutter test`: **4088 aprobadas, 44 omitidas, 1 fallo**. El fallo está en
  `test/presentation/pages/caja/physical_barcode_assignment_test.dart:756`, caso
  «segundo plano conserva asignación y exige reanudar antes de agregar»:
  espera una línea de venta y encuentra dos. Se reproduce al ejecutar el archivo
  de forma aislada: 34 aprobadas y el mismo fallo.
- Comprobación de antecedente: checkout separado del commit **09eb0dc**, sin
  cambios de esta tarea, con el mismo Flutter y resolución offline; el mismo
  caso falla con la misma diferencia de una frente a dos líneas:

  ```sh
  flutter test test/presentation/pages/caja/physical_barcode_assignment_test.dart --plain-name 'segundo plano conserva asignación y exige reanudar antes de agregar'
  ```

  El defecto es preexistente; no se modificó el lector de Caja en esta tarea.
- `git diff --check`: sin errores en Flutter ni en los documentos editados.

Las pruebas focalizadas incluyen los nuevos casos de conexión opcional,
drenado del programador y desactivación de Drive. Se corrigieron las esperas de
animación de las pruebas del diálogo de confirmación antes de su ejecución
focalizada final; con el diálogo abierto, el indicador indeterminado impide usar
`pumpAndSettle` hasta cerrarlo.

## Límites de la verificación

Las pruebas usan bases temporales y adaptadores simulados para el selector y
Google; no acceden a datos reales del usuario. Falta ensayo manual del selector
y autorización en los dispositivos de destino. Las bases de versiones anteriores
solo son compatibles cuando su huella/migración ya está acreditada por el
restaurador existente; no se declara compatibilidad universal.

El selector de guardado recibe los bytes del ZIP completo; no se ha medido memoria
con bases grandes en dispositivos físicos. No incorpora cifrado, retención
remota nueva ni importación de historial a servidor.
