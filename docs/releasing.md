# Publicar una versión

Igual que lab_protocol_timer.

1. Sube `version:` en `pubspec.yaml` y apunta los cambios en `CHANGELOG.md`.
2. Fusiona la PR en `main`.
3. Actions → «Windows build and release» → Run workflow en `main` con la etiqueta (`v0.1.0`). Sale como **pre-release** con el instalador `study_hub_setup_<versión>.exe` y el zip portátil.
4. Pruébala en un ordenador del laboratorio.
5. Actions → «Promote a release to stable» con la etiqueta y quién la probó y qué. Pasa a ser la última versión.

Flutter está fijado en 3.47.9 (`FLUTTER_VERSION` del workflow), la misma que lab_protocol_timer: Flutter 3.50 rompió LPT en los ordenadores del laboratorio. Súbelo solo con una pre-release probada allí.
