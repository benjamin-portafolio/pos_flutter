# pos_flutter

A new Flutter project.

## Arranque y recuperación de SQLite

Desde 0.1.0+7, el arranque normal incluye recuperación de journals pendientes
de SQLite: valida una copia y conserva los archivos previos antes de recuperar
el original. Se incluye en todos los APK compilados desde esta revisión o sus
sucesoras, sin flags especiales. No desinstalar ni borrar datos para actualizar.

Al compilar en otra computadora, usar esta revisión del código y la misma clave
de firma de la instalación existente. Conservar esa clave fuera del repositorio.
[Corrección, pruebas y verificación en Android](docs/testing/startup_hot_journal_recovery.md).

En Gestión del inventario → Artículos, el lector sobre `+` permite escanear y
editar una coincidencia o asignar/reemplazar el código de una variante existente
con confirmación. [Verificación y pruebas físicas pendientes](docs/testing/inventory_barcode_verification.md).

## Recuperación por HTTP en red local

En Windows, recuperar y vincular por HTTP en una red local de confianza está
habilitado por defecto, sin parámetros adicionales de compilación. HTTPS sigue
disponible. En las demás plataformas, habilitar HTTP local al compilar con:

```sh
flutter build apk --release --dart-define=POS_ALLOW_LOCAL_HTTP=true
```

Esta opción admite IP privadas IPv4 literales (10/8, 172.16/12 y 192.168/16),
por ejemplo `http://192.168.0.202:3000`. No admite HTTP hacia dominios ni IP
públicas. La pantalla informa que la conexión no está cifrada. Se aplica la
misma política a comprobación, transferencia y bootstrap/vinculación. No cambia
las reglas de standalone ni requiere cambios de base de datos.

## Standalone sin Google y respaldos desde archivo

En la configuración inicial selecciona **Local** y **Guardar y entrar** para
iniciar sin cuenta Google ni conexión a internet. **Usar Google Drive** es
opcional y también puede activarse o desactivarse después.

En **Configuración → Respaldos**, **Guardar respaldo** exporta un ZIP y
**Restaurar desde archivo** permite recuperarlo, con confirmación antes de
sustituir los datos locales. También puedes restaurar desde el alta inicial.
El ZIP contiene SQLite y sus metadatos de integridad; no incluye las
configuraciones externas del dispositivo ni está cifrado. Conserva una copia
fuera del dispositivo. Este flujo acepta los ZIP exportados por el POS.

[Contrato, alcance y verificación](docs/testing/standalone_file_backup_verification.md).
