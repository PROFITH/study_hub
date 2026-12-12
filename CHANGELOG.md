# Changelog

## 0.1.0 (sin publicar)

Primera versión, de solo lectura.

- Lista de participantes desde REDCap (solo `record_id` y los campos de consentimiento) y desde las carpetas de sesiones.
- Fase de cada participante deducida de REDCap y de las carpetas: sin consentimiento, preparar visita, vida libre, faltan archivos, completo.
- Control de archivos por visita según la configuración del estudio: cada hueco de sensor (encontrado, vacío, falta, no se espera sin permiso), los archivos de la sesión de LPT y los archivos no esperados (descargas sin renombrar). Mira también la segunda sesión de una visita (`D0_<fecha>`) y la copia del servidor.
- Botones que abren Lab Protocol Timer y SAVES Studio (solo los que usa el estudio) y las carpetas.
- Configuración de RUN4HEALTH incluida (`assets/studies/run4health.yaml`); otro estudio, con su archivo en Ajustes.
