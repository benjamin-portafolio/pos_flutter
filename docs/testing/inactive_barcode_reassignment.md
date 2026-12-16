# Reasignación de códigos de variantes inactivas

Fecha: 2026-12-16.

Caja (lector físico/cámara) e Inventario consultan también las coincidencias
inactivas. El diálogo conserva el nombre del producto y de la variante anterior,
y ofrece asignar a una variante existente, dar de alta un producto o cancelar.
La selección y la confirmación reutilizan los formularios habituales. El origen
no se reactiva. Si ya existe una coincidencia activa, se conserva el recorrido
normal y no se ofrece otra alta para ese código.

## Guardado e historial

La asignación usa producto_actualizado y el alta usa producto_creado. No hay
escrituras de proyección desde la UI ni un segundo evento que reactive el origen.
Se conservan el código de la variante inactiva, todas las filas históricas de
claims y todos los eventos anteriores. El destino añade su asociación histórica.
No se trasladan existencias ni se reescriben ventas anteriores.

La regla también admite códigos generados. Su procedencia sigue siendo generated;
se conservan fecha, emisión y first_variant_id como primer propietario. No se
vuelve a consumir numeración ni se libera una emisión para el asignador.
Si solo queda una reserva histórica sin una variante que conserve el código,
no se interpreta como un código libre. Tampoco se permite un propietario nuevo
si hay otro activo. PostgreSQL serializa la validación y escritura con el bloqueo
del espacio de códigos; dos destinos concurrentes no ganan simultáneamente.

Guardar el código y agregar a la venta siguen siendo operaciones separadas.
Cancelar el formulario no escribe; cancelar cantidad o fallar al agregar conserva
el catálogo ya guardado, como en el alta y asignación normales. Los errores
transaccionales revierten también la nueva asociación a claims.

## Compatibilidad e instalación

SQLite v20 cambia solo los dos triggers de claims. La apertura acredita la huella
completa del esquema anterior, migra de manera atómica y conserva un desconocido.
PostgreSQL requiere AllowInactiveBarcodeReassignment1797379200000, que cambia la
función del trigger sin reescribir datos. La API anuncia barcode_reassignment_v1
solo si se acredita esa función instalada.

En server_sync la captura de una reasignación exige la capacidad ya observada
en el endpoint actual; el caché permite operar sin una consulta nueva a la red.
El servidor revalida la actividad efectiva al recibir el evento y puede rechazar
un intento basado en un catálogo anterior. Standalone omite capacidades/red,
conserva not_required, declara y valida refs y no persiste event_refs. No convierte
historial standalone en pendientes de sincronización.

No se aplicaron migraciones operativas. El SQLite del usuario se consultó en modo
de solo lectura y sigue en v19. Se conserva la última captura PostgreSQL operativa;
la captura nueva de PostgreSQL es un ensayo de 6 tablas sintéticas en un cluster
temporal. El ER del vault distingue código, instalado y pendiente. Para usar este
flujo en server_sync es necesario actualizar servidor y app, y acreditar la
capacidad en la conexión habitual.

## Verificación

- Pruebas de comandos en ambos modos: reasignación y alta, comercial y generado,
  conservación del origen y de eventos, refs por modo, idempotencia, rollback tras
  fallo de proyección y rechazo de un nuevo propietario activo.
- Migración SQLite: v19 acreditada, conservación de filas, rollback de DDL,
  bloqueo de huellas desconocidas y rutas de versiones anteriores.
- UI con SQLite real: ambas opciones HID completan el agregado a la misma venta;
  cámara muestra el origen y cancelar no escribe.
- PostgreSQL temporal: 5 pruebas aprobadas, incluidas migración interrumpida,
  conservación de emisiones, fechas y filas, colisiones y dos transacciones
  concurrentes con un ganador.
- API health: 2 pruebas aprobadas; no anuncia compatibilidad sin migración.
- TypeScript de producción: compilación sin errores.
- Exportación SQLite y regeneración ER con --check: correctas.

Logs de la sesión en %TEMP%/pos-barcode-reassign-*.log. Teclado y cámara están
simulados; estas pruebas no acreditan un ensayo físico nuevo ni la instalación
de las versiones actualizadas en equipos operativos.

Cierre de verificación: 13 pruebas finales de comandos, capacidades, migración,
registro físico de recuperación y exportación ER aprobadas; 37 pruebas adicionales
de recuperación/coordinador/esquema y la prueba FIFO corregida aprobadas. La
regresión ampliada obtuvo 315 aprobadas y 2 fallidas: se ajustó la expectativa de
consultas de FIFO por la lectura informativa adicional y su reejecución pasó;
se conserva el fallo de segundo plano ya reproducido con el coordinador anterior.
La suite general con fail-fast falló en el diario de oferta en disco y no completó
varios workers. No se declara verde. dart analyze no tiene observaciones. La
compilación Windows Release y la compilación TypeScript de producción terminaron
correctamente. ESLint no pudo completar la lectura de dependencias en Google Drive
(ETIMEDOUT); no se presenta como aprobado.

Los propietarios históricos no pueden reclamar de nuevo el código desde una
actualización local si ahora pertenece a otra variante activa. Se respeta el
replay oficial del servidor con su nueva secuencia. Hay prueba SQLite y prueba
PostgreSQL de esta cadena de reasignaciones.

Es necesario actualizar todos los clientes que reciban este catálogo antes de
usar reasignaciones de códigos generados: los triggers de clientes anteriores
conservan la restricción de primera variante. No se sustituyó la app instalada ni
se desplegó el servidor. Los artefactos compilados quedan en el Release de Flutter
y dist de NestJS para preparar la actualización.
