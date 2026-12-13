# Arranque con journal pendiente (2026-12-13)

## Problema y corrección

En Android, `prepareAppDatabase` fallaba con `SQLITE_READONLY_ROLLBACK`
(776) al consultar `PRAGMA user_version` en la base original abierta en
solo lectura. Un journal activo requiere que SQLite revierta la transacción
sin confirmar antes de permitir consultas.

La inspección ahora copia base, WAL, SHM y journal y permite recuperación
SQLite en esa copia. Solo tras reconocer el esquema y comprobar integridad
y claves foráneas se abre el original con escritura. Si existe journal,
primero conserva sus archivos en un directorio hermano
`pos-before-rollback-*`, con nombres `database`, `database-journal`, etc.
Si falla la copia o la validación, no se abre el original con escritura.
El journal nunca se elimina manualmente. Las bases desconocidas se rechazan
conservando sus bytes originales.

La recuperación conserva transacciones confirmadas y revierte la transacción
incompleta conforme al protocolo de SQLite. No cambia DDL, versión de esquema,
eventos ni las reglas standalone/server_sync; no requiere regenerar el ER.

## Pruebas

`test/data/local/drift/startup_hot_journal_test.dart` provoca una salida abrupta
de un proceso hijo tras forzar páginas sin confirmar a disco. Antes de ejecutar
la corrección comprueba que abrir en solo lectura reproduce exactamente el
código 776. Verifica recuperación de esquemas legado y actual, conservación
de datos previos, copia previa byte por byte, segunda apertura y rechazo de
esquema desconocido sin modificar sus archivos.

Junto con `offer_pricing_migration_test.dart`: 14 pruebas aprobadas.
`dart analyze`: sin incidencias.

La suite global `flutter test --no-pub` fue interrumpida tras 1645 casos
aprobados y 77 fallos: rutas absolutas de macOS inexistentes, lanzamiento de
procesos Flutter no resuelto en Windows y limpieza de temporales bloqueados.
No se declara la regresión global en verde ni se atribuye cada fallo a una
línea base verificada por separado. Logs completos en el directorio local
de diagnóstico.

Revisión adicional de `test/data/local/drift` y las pruebas
`recovery_migration_test.dart` y `recovery_source_schema_test.dart`:
263 aprobadas, 5 fallidas. Tres fallos escriben en rutas `/tmp` inexistentes;
uno no encuentra un widget en `supplier_local_acceptance_test.dart:312`;
uno agota 30 segundos en `recovery_source_schema_test.dart`. No se corrigieron
pruebas ajenas a este cambio ni se declara que esos cinco casos estén
acreditados contra una ejecución separada de la versión anterior.

## Dispositivo e instalación

Dispositivo Xiaomi 2303ERA42L, paquete `com.example.pos_flutter`, versión
instalada 0.1.0 (6). Los archivos privados no son accesibles mediante `run-as`
porque es una compilación release. El APK original fue copiado al directorio
local `C:/Users/Benjamin/POS-Pruebas/diagnostico-android-20261213`; eso no es
un respaldo de la base de datos.

La firma SHA-256 del APK instalado es
`dc75b4f30e497c36b8a44aaff7430ce9a4a206c82ff7570b94ee38aba7c0bbb7`.
La clave debug local tiene huella
`43937a62984118cf336252746ce09d077aecd53533d4e6eff28f98dab60e49db`.
Actualizar conservando datos requiere la clave original; no desinstalar,
no borrar datos y no sustituir la clave local.

APK 0.1.0 (7), compilado release arm64 con Gradle offline tras una descarga
sin progreso del intento Flutter inicial. `apksigner verify` aprobado;
metadatos acreditan paquete, versión y minSdk 24. Archivo:
`pos-0.1.0-7-clave-local.apk`, en el directorio local de diagnóstico.
SHA-256: `8db51514025d8279800fd53a2f9cc8d5ee50b39d14c68f603e1c205da40509ce`.
Está firmado con la clave local y no puede actualizar el dispositivo de este
incidente. No se intentó instalar, desinstalar ni borrar datos. Al terminar
la compilación, ADB ya no detectaba el dispositivo. Recuperación e integridad
de la base real siguen pendientes de instalación con la firma original.

## APK firmado con la clave original

Se encontró la clave aportada como `debug.keystore` dentro del directorio
local de diagnóstico. Su certificado coincide exactamente con el del APK
extraído del teléfono (`dc75b4f3…a7c0bbb7`). Se firmó el artefacto ya probado
sin modificar código ni contenido de la aplicación.

Archivo listo para actualización: `POS-0.1.0-7-recuperacion.apk`, en el mismo
directorio local. SHA-256:
`4e05104b1dfc337cf9e3381c3d3806246f8c452546af50a85ea96347a7b5b154`.
Verificaciones: firma APK v2/v3 válida, zipalign 16 KiB aprobado,
paquete `com.example.pos_flutter`, versionCode 7, versionName 0.1.0,
minSdk 24; 445 entradas de contenido idénticas al APK probado con clave local
(excluyendo metadatos de firma).

La firma permite actualizar la instalación diagnosticada sin desinstalarla.
La conservación y recuperación de la base real aún requieren comprobación
en el teléfono. En las dos consultas ADB posteriores al aviso de conexión,
la lista de dispositivos estuvo vacía; no se ejecutó instalación ni se
modificaron datos del dispositivo.

## Aplicación y comprobación en el teléfono

El 2026-12-13 se volvió a detectar el dispositivo `HQQSNVWSHE7DVCPJ`, modelo
2303ERA42L. Se verificó el SHA-256 del APK firmado antes de instalar.
`adb install -r` terminó en `Success`; el paquete pasó de versionCode 6 a 7
sin desinstalarlo ni borrar datos. `lastUpdateTime`: 2026-12-13 11:56:41.

Primer arranque (PID 27814): abrió Caja para PASTOR, con las pestañas Venta 1
y Venta 2. La UI pasó de «Sincronizando…» a «Sincronizado · verificado hace
15 s». El log del proceso no mostró `SqliteException`, el error 776 ni fallo
fatal de arranque. Después de finalizar la sincronización se detuvo y abrió
de nuevo la app (PID 28049): volvió a Caja y mostró «Sincronizado · verificado
hace 1 s», sin excepción SQLite en el nuevo log.

Evidencia local: `pos-arranque-corregido.log`, `pos-estado-final.png`,
`pos-segundo-arranque.log` y `pos-segundo-arranque.png`, en el directorio de
diagnóstico. Arranque y sincronización quedan verificados en el dispositivo.
No se obtuvo una copia privada ni un conteo anterior/posterior de todas las
filas de negocio; no se afirma una auditoría exhaustiva de datos a partir de
la pantalla o del estado de sincronización. El código conserva la copia previa
al rollback dentro de los archivos privados de la aplicación, inaccesibles
por `run-as` en esta compilación release.

## Inclusión en futuras compilaciones

La corrección pertenece al código fuente de producción en
`lib/data/local/drift/offer_pricing_schema.dart`, llamado por `_openConnection`
en `app_database.dart` antes de abrir Drift. No depende de parches del APK,
scripts de diagnóstico, flags ni archivos del teléfono. `pubspec.yaml` declara
0.1.0+7. El README enlaza esta verificación y recuerda conservar la firma al
actualizar instalaciones existentes. Las claves y los APK quedan fuera de Git.

Antes de registrar la integración en `main` se repitieron las dos suites
enfocadas: 14 pruebas aprobadas. Logs de esta comprobación:
`source-integration-test.log` y `source-integration-analyze.log`, dentro del
directorio local de diagnóstico. Para compilar desde otro checkout o equipo,
usar el commit que contiene esta corrección o una revisión que lo incluya.
