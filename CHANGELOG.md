# Changelog

## 0.1.0 (unreleased)

First version.

- One participant ID everywhere: `R4H001` is the REDCap `record_id`, the folder and the start of the file names (`participant_id`, `participant_label`). IDs typed as `8` or `R4H_8` are read as `R4H008`, and repeated records are flagged.
- "New participant": the next free ID (editable), the enrolment fields with labels and choices from the REDCap dictionary, an ID REDCap already has is refused; creates the record and the folder. The only write to REDCap.
- "Prepare Day 0/Day 8" and "Prepare Free living" (each on its own card): serial number of each unit, settings and expected file, and an "Initialized" tick per unit (the mark that was in LPT's device sheet; LPT units are connected in the session and need none). Saves `R4H001\study_hub_D0.json` (`study_hub_FL.json`) and one `sensor_log` row per unit in REDCap (updated, never repeated; free living in the event where the units are handed out). The tick goes to REDCap once `sensor_log.initialized` is set in the study file. The visit card says how many units are initialized.
- The new participant's folder is also made on the server when it answers; "Sync to server" copies the participant folders one way (new or changed files, never deleting).
- Participants from REDCap (only `record_id` and the consent fields) and from the session folders.
- Each participant's phase, deduced from REDCap and the folders: no consent, prepare visit, free living, files missing, complete.
- File check per visit from the study configuration: each sensor slot (found, empty, missing, not expected without permission), LPT's session files and unexpected files (downloads not renamed). Also looks at a second session of a visit (`D0_<date>`) and at the server copy.
- Buttons that open Lab Protocol Timer, SAVES Studio and OmGui (only those the study uses, `tools`), the study's web pages (`links`, e.g. the SENS web app) and the folders.
- "Check REDCap dictionary" (app bar): reads the project's data dictionary and compares it with the fields the study needs (its own dictionary, `redcap.dictionary`, plus study_hub's sensor_log fields that the configuration names, `assets/redcap/study_hub_fields.csv`). Lists the fields to add, those REDCap has with another definition (never changed), choice codes the slots use that a field lacks, forms missing from their events and a sensor log that does not repeat. Another dictionary (a questionnaire) can be added with the same rule: only names REDCap lacks. Saves the dictionary as it was and the merged one (every existing row unchanged, new fields after their form) in `Documents\study_hub\redcap`, to upload on REDCap's Data Dictionary page. REDCap is only read.
- RUN4HEALTH configuration bundled (`assets/studies/run4health.yaml`); another study with its file in Settings.
