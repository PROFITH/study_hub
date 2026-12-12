# Changelog

## 0.1.0 (unreleased)

First version.

- One participant ID everywhere: `R4H001` is the REDCap `record_id`, the folder and the start of the file names (`participant_id`, `participant_label`). IDs typed as `8` or `R4H_8` are read as `R4H008`, and repeated records are flagged.
- "New participant": the next free ID (editable), the enrolment fields with labels and choices from the REDCap dictionary, an ID REDCap already has is refused; creates the record and the folder. The only write to REDCap.
- "Prepare Day 0/Day 8": serial number of each unit (lab and free living handed out), settings and expected file; saves `R4H001\study_hub_D0.json` and one `sensor_log` row per unit in REDCap (updated, never repeated). The phase says when a visit is prepared.
- The new participant's folder is also made on the server when it answers; "Sync to server" copies the participant folders one way (new or changed files, never deleting).
- Participants from REDCap (only `record_id` and the consent fields) and from the session folders.
- Each participant's phase, deduced from REDCap and the folders: no consent, prepare visit, free living, files missing, complete.
- File check per visit from the study configuration: each sensor slot (found, empty, missing, not expected without permission), LPT's session files and unexpected files (downloads not renamed). Also looks at a second session of a visit (`D0_<date>`) and at the server copy.
- Buttons that open Lab Protocol Timer and SAVES Studio (only those the study uses) and the folders.
- RUN4HEALTH configuration bundled (`assets/studies/run4health.yaml`); another study with its file in Settings.
