# Questionnaires and digital consent in REDCap

study_hub only asks REDCap for the link of each survey and reads whether it is complete. These settings are made once, in REDCap, by someone with design rights; the API cannot make them or check them all.

## Questionnaires by link

1. Project Setup → "Use surveys in this project": on.
2. Online Designer → each questionnaire the participant fills in (RUN4HEALTH: for example `sociodemographics`, `psqi_sleep_quality` or `app_usability`) → "Enable" as survey. study_hub shows every form enabled as a survey in the visit's event; `surveys` in a visit of the study file only limits them.
3. Longitudinal project: each of them designated in its visit's event (Designate instruments for my events).
4. Optional, for "All in one link": Online Designer → Survey Queue, with each survey shown when the previous one is complete (or always).

"Check REDCap dictionary" warns when surveys are off, and when a form listed in the study file does not exist or is not in its event.

## Digital consent (e-Consent)

1. The consent instrument (`consent_and_inclusion_crit`) enabled as a survey, in the Day 0 event.
2. Its survey settings → "e-Consent Framework": on, with the version of the information sheet and the fields REDCap needs (name, date of birth and signature are asked in that instrument, so they stay in REDCap only).
3. The consent fields study_hub reads (`ci`, `fecha_ci`, `ci_video`, `ci_api`, `ci_future_use`) answered in that survey: the participant answers them when signing.
4. REDCap keeps the signed PDF in the File Repository; study_hub never downloads it.

Before using it with participants: the ethics committee and the data protection officer must accept that the signature and the name are kept in REDCap instead of on paper.
