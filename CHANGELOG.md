# Changelog

## 0.1.0 (unreleased)

First version, read only.

- Participants from REDCap (only `record_id` and the consent fields) and from the session folders. A record typed as `R4H_8` joins `8`, and repeated records are flagged.
- Each participant's phase, deduced from REDCap and the folders: no consent, prepare visit, free living, files missing, complete.
- File check per visit from the study configuration: each sensor slot (found, empty, missing, not expected without permission), LPT's session files and unexpected files (downloads not renamed). Also looks at a second session of a visit (`D0_<date>`) and at the server copy.
- Buttons that open Lab Protocol Timer and SAVES Studio (only those the study uses) and the folders.
- RUN4HEALTH configuration bundled (`assets/studies/run4health.yaml`); another study with its file in Settings.
