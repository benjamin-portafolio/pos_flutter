# Contraseña local de Informes

## Alcance

- Configuración → Contraseña de Informes permite poner, cambiar y quitar la
  contraseña. Cambiarla o quitarla exige la contraseña actual.
- Desactivada por defecto. Activada, solicita la contraseña en cada cambio hacia
  la pestaña Informes. No conserva autorización al cambiar a otra pestaña.
- Los filtros y detalles de Informes pertenecen a la misma entrada autorizada.
- Contraseña incorrecta, cancelación o error de lectura conservan la pestaña
  anterior sin montar Informes. Si Caja tenía el lector HID activo, se restaura
  al cancelar o fallar el acceso.
- Ajuste exclusivo del dispositivo en ambos modos de operación. No crea eventos,
  referencias ni llamadas de red; no cambia Drift ni el esquema de SQLite.
- `reports_access.json` es independiente de AppConfig y de los snapshots SQLite.
  Los respaldos y la recuperación del servidor no transportan este ajuste.

## Persistencia

Se guarda un verificador PBKDF2-HMAC-SHA256, con 600000 iteraciones, sal aleatoria
de 16 bytes y salida de 32 bytes, mediante `cryptography`. El cálculo se ejecuta
fuera del hilo de UI. No se guarda la contraseña original; sus espacios y Unicode
se conservan. Solo se rechaza una nueva contraseña vacía o compuesta de espacios.

El archivo se escribe primero en `.pending` con flush y se reemplaza por rename.
Errores, formatos desconocidos o un primer guardado interrumpido con solo
`.pending` no desactivan silenciosamente la protección. No hay flujo de
recuperación de contraseña implementado.

Esta protección controla el acceso desde la pestaña de la aplicación; no cifra
los datos SQLite ni introduce cuentas o permisos del servidor.

## Verificación automatizada

- `test/application/reports/reports_access_service_test.dart`: alta, cambio,
  retirada, validación de la contraseña actual, espacios y fallos de persistencia.
  Verifica PBKDF2 contra un vector independiente calculado con Python y la
  generación de sales distintas para una misma contraseña.
- `test/data/local/reports/reports_access_file_store_test.dart`: reapertura,
  poner/quitar/poner, formatos corruptos, guardado interrumpido y escritura fallida.
- `test/presentation/pages/informes/reports_access_test.dart`: formularios,
  confirmación, errores, acceso repetido, cancelación, bloqueo de doble envío y
  restauración del lector HID en widgets con plataforma Windows.
- `test/core/di/reports_access_dependencies_test.dart`: DI real y reinicio en
  `standalone` y `serverSync`, sin eventos ni red y sin contraseña en AppConfig.

Las pruebas usan directorios temporales y no modifican la instalación del usuario.
La prueba del lector usa widgets; no acredita una prueba con hardware físico.

## Resultado del 2026-12-02

- `dart analyze`: sin problemas.
- Las 15 pruebas nuevas pasan (servicio 3, persistencia 4, widgets 6 y DI 2).
- `flutter test`: 3887 pruebas pasan, 41 se omiten y falla una prueba previa de
  `physical_barcode_assignment_test.dart`, caso «segundo plano conserva asignación
  y exige reanudar antes de agregar»: espera una línea de venta y obtiene dos.
  Se reprodujo por separado tanto con estos cambios como en una copia limpia de
  `HEAD` obtenida con `git archive`, sin esta funcionalidad. Se mantiene fuera del
  alcance de la contraseña de Informes.
