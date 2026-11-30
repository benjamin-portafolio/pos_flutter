# Entrada de texto en macOS

## Incidencia

El arranque de `simulate_first_install.sh --full --skip-android` con Flutter
3.41.6 dejó campos sin admitir escritura. El log registró `KeyDownEvent`
duplicados, `Failed to foreground app; open returned 1` y el uso experimental de
hilos UI/plataforma combinados. El antecedente está en
`server_administration_verification.md`, sección «Corrección de entrada de
contraseña en escritorio»; aquel ensayo no aisló el efecto del reinicio.

## Ajuste acotado

`macos/Runner/Info.plist` declara `FLTEnableMergedPlatformUIThread = false`.
El motor instalado 3.41.6 lee esa clave en `FlutterEngine.mm` y, si no existe,
habilita la combinación de hilos por defecto. Se usa como mitigación de macOS;
no implica actualizar Flutter ni interceptar, descartar o reiniciar eventos
del teclado en Dart.

La opción pertenece al motor macOS y está documentada por Flutter:
https://flutter.dev/blog/whats-new-in-flutter-3-32#desktop-thread-merging
Debe reevaluarse al actualizar el SDK; no se presume que versiones futuras
conserven este modo de ejecución.

## Verificación manual

- La instancia original no mostró letras tras pulsar `a` y `b` en el campo
  vacío de «Nueva categoría (Gasto)».
- Build debug macOS aprobado y plist del bundle generado con la clave en false.
- Tras cerrar la instancia bloqueada y abrir el bundle recompilado, la búsqueda
  de Artículos mostró `ab` mediante pulsaciones individuales; el texto se borró
  al terminar. No se guardaron registros de prueba.
- Segundo arranque con el comando del script (`flutter run -d macos` con los
  mismos defines y `--no-resident`): compilación y salida aprobadas, sin
  `Failed to foreground app` ni excepciones de teclado en el log. La búsqueda
  volvió a admitir `a`, `b`, otra `a` y borrado, mostrando `ab`; se dejó vacía.
- `plutil -lint macos/Runner/Info.plist`: aprobado. `dart analyze`: sin incidencias.
- Suite completa `flutter test`: 3690 aprobadas, 41 omitidas y 1 fallo en
  `physical_barcode_assignment_test.dart`, «segundo plano conserva asignación y
  exige reanudar antes de agregar». Coincide con el fallo previo documentado en
  `server_administration_verification.md`; no se declara verde la suite global.
- Este ensayo acredita el ajuste junto al reinicio; no demuestra por sí solo
  que la combinación de hilos sea la única causa de los eventos duplicados.

Para repetir sin limpiar datos, usar desde el proyecto Flutter:

```sh
flutter run -d macos --dart-define=POS_INITIAL_SYNC_BASE_URL=http://127.0.0.1:3000 --dart-define=POS_INITIAL_REQUIRE_WIFI_FOR_SERVER_DETECTION=false --no-resident
```

No hace falta ejecutar `--full`: esa opción reconstruye PostgreSQL y limpia
las instalaciones. La modificación queda en la configuración nativa de macOS
y se incorpora también al siguiente build iniciado por el script.
