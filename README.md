# study_hub

Plataforma de escritorio (Windows) para las sesiones de medición de los estudios con wearables de PROFITH. Lleva al técnico por las fases de cada participante y reúne en un sitio lo que hoy está repartido: REDCap, las carpetas de las sesiones, Lab Protocol Timer (LPT) y SAVES Studio.

Empieza con RUN4HEALTH; después WEARGAP y otros estudios del grupo. Cada estudio se describe en un archivo de configuración, así que un estudio nuevo no necesita código nuevo mientras use visitas, huecos de sensor y archivos.

## Qué hace la versión 0.1 (solo lectura)

- **Participantes y fase.** Lee de REDCap el `record_id` y el consentimiento (ningún dato identificativo) y busca las carpetas de participante. La fase se deduce: sin consentimiento, preparar la siguiente visita, vida libre, faltan archivos, completo.
- **Control de archivos.** Para cada visita compara la carpeta con lo esperado: un archivo por hueco de sensor con su nombre (`R4H_8_D0_ax6_ankle_l.cwa`), los de los Polar y el vídeo que escribe LPT (el vídeo solo si hay permiso), y los archivos propios de la sesión de LPT. Señala los vacíos y los que no encajan con nada (descargas sin renombrar). Puede mirar el ordenador del laboratorio o la copia del servidor.
- **Accesos.** Botones que abren LPT y SAVES Studio (solo los que usa el estudio) y las carpetas.

No escribe en REDCap ni en las carpetas. El alta, el inventario de unidades, la asignación a participantes, la preparación que lee LPT y los cuestionarios por enlace vienen después (ver la estrategia).

## Configuración del estudio

`assets/studies/run4health.yaml` viene con la app. Otro estudio se elige en Ajustes con su archivo `.yaml`. Define:

- `study`, `id_prefix`, `participant_folder` (`{prefix}_{id}`), `sessions_root`, `server_root`;
- `tools`: los programas que usa (`lpt`, `saves`);
- `redcap`: dirección, los únicos campos que se leen y el campo de consentimiento;
- `lpt_files` e `ignore_files`;
- `slots`: cada hueco de sensor con su dispositivo, sitio y patrones de archivo (`{prefix}_{id}_{visit}_{slot}.cwa`), quién lo escribe (`written_by: lpt`) y el permiso que necesita (`requires_consent`);
- `visits`: en orden, de laboratorio (`lab`, con evento de REDCap y protocolo de LPT) o de vida libre (`free_living`), con su carpeta y sus huecos.

## Token de REDCap

Nunca va en el código ni en el repositorio. Se escribe en Ajustes en cada ordenador y queda en las preferencias de ese usuario de Windows, sin cifrar, como en LPT.

## Desarrollo

```
flutter pub get --enforce-lockfile
flutter test
flutter run -d windows
```

Flutter 3.47.9 (fijado, ver `docs/releasing.md`). Cada cambio va en una rama con su PR; las versiones se publican con GitHub Actions como pre-release.
