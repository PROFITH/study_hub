# study_hub

Desktop platform (Windows) for the measurement sessions of PROFITH's wearable studies. It walks the technician through each participant's phases and brings together what is spread today: REDCap, the session folders, Lab Protocol Timer (LPT) and SAVES Studio.

It starts with RUN4HEALTH, then WEARGAP and other studies of the group. Each study is described in a configuration file, so a new study needs no new code as long as it uses visits, sensor slots and files.

## What version 0.1 does

- **One participant ID everywhere.** `R4H001`, `R4H002`…: the same text is the REDCap `record_id`, the participant's folder and the start of their file names. IDs typed another way (`8`, `R4H_8`) are read as `R4H008`.
- **New participant.** Proposes the next free ID (it can be changed), asks the enrolment fields of the study with the labels and choices of the REDCap data dictionary (the consent permissions; no identifying data), refuses an ID REDCap already has, creates the record and the participant's folder. It is the only thing study_hub writes to REDCap.
- **Prepare a visit.** "Prepare Day 0" lists every slot of the visit and the free-living units handed out there, with device, site, sampling rate, range and expected file name; the technician types each unit's serial number. It saves the visit plan beside the visit folders (`R4H001\study_hub_D0.json`, for LPT to read later) and one `sensor_log` row per unit in REDCap; saving again updates those rows, never repeats them.
- **Server copy.** A new participant's folder is made here and, if it answers, on the server. "Sync to server" copies every participant folder to the server, one way: new or changed files, never deleting, through `.partial` files so a cut network leaves no half file.
- **Participants and phase.** Reads the `record_id` and the consent from REDCap and looks for the participant folders. The phase is deduced: no consent, prepare the next visit, free living, files missing, complete.
- **File check.** For each visit it compares the folder with what is expected: one file per sensor slot with its name (`R4H008_D0_ax6_ankle_l.cwa`), the Polar files and the video LPT writes (the video only with permission), and LPT's own session files. It flags empty files and files that match nothing (downloads not renamed). It can look at the laboratory computer or at the server copy.
- **Shortcuts.** Buttons that open LPT and SAVES Studio (only those the study uses) and the folders.
- **Surveys.** "Links and codes" on each visit card lists the forms that REDCap has enabled as surveys in that visit's event, says which are complete and gives each link with its access code, as a QR code, in this computer's browser or as text; "All in one link" gives the survey queue. Nothing has to be listed in the study file.
- **Digital consent (optional).** "New participant" can create only the ID and open the consent survey (REDCap e-Consent); the participant signs on screen and study_hub reads only whether it is signed and what it authorises.
- **Program Axivity.** Programs the AX3 and AX6 by USB with each slot's preset, the participant's code and the start and stop counted from the appointment: one by one, in batches or all at once, for one or several participants. It checks for recordings not downloaded before erasing and ticks each unit in the plan (`docs/axivity.md`).
- **Download Axivity.** Copies the recordings of the units plugged in to their files in the participants' folders, already named, and records it in the plan.
- **SENS.** Through the SENS Cloud API (key typed in Settings on each computer): creates the participant in the SENS project with the sensor of the plan and the start and stop of the appointment, asks the sensor to start, shows whether it is on, its battery and last sync, and downloads the accelerometer into the expected CSV (`unixts`, `x`, `y`, `z`, as SAVES reads it). The SENS app on a phone still turns the sensor on and syncs it (`docs/sens.md`).
- **Units for the phone app.** Preparing free living also writes the units the participant takes home in `onboarding_config`, so healthy_tracker lists them before LPT finishes the session.

In REDCap it creates participants (only the ID with a digital consent), writes the sensor log of a prepared visit and the free-living units in `onboarding_config`. The unit inventory and assigning units to participants come later. How to set up REDCap for the surveys and the digital consent: `docs/redcap_surveys.md`.

## Study configuration

`assets/studies/run4health.yaml` comes with the app. Another study is chosen in Settings with its `.yaml` file. It defines:

- `study`, `id_prefix`, `participant_id` (`{prefix}{n:3}`: R4H001), `participant_label` (folder and file start, `{id}`), `sessions_root`, `server_root`;
- `enrolment`: the REDCap event and fields of "New participant", those that must be yes (`required_yes`) and, optionally, the consent survey (`digital_consent`);
- `phone_devices`: the name and reference fields of `onboarding_config` where the free-living units go, the text of the reference and other fields set with them (`also_set`); each slot's `phone_name` is how the phone app names it;
- `axivity`: how "Program Axivity" programs the AX3 and AX6 (minimum battery, start and stop from the appointment, flash, session ID, metadata, download folders); each slot's `gyro_dps` sets the AX6 gyroscope;
- `sensor_log`: the repeating instrument and fields "Prepare" writes; each slot's `redcap` holds its codes (device, location, side), and `sampling_hz` and `range_g` its settings;
- `tools`: the programs it uses (`lpt`, `saves`);
- `redcap`: address, the only fields that are read and the consent field;
- `lpt_files` and `ignore_files`;
- `slots`: each sensor slot with its device, site and file patterns (`{participant}_{visit}_{slot}.cwa`), who writes it (`written_by: lpt`) and the permission it needs (`requires_consent`);
- `visits`: in order, laboratory (`lab`, with REDCap event and LPT protocol) or free living (`free_living`), with their folder, slots and, only to show fewer surveys than REDCap has in the event, the list to keep (`surveys`). Free-living files go to their own folder (`R4H008\FL`), never inside a laboratory visit folder, because SAVES loads every sensor file of a session folder and its subfolders.

## REDCap token

Never in the code or the repository. It is typed in Settings on each computer and kept in that Windows user's preferences, unencrypted, as in LPT.

## Development

Flutter 3.47.9 (pinned, see `docs/releasing.md`) and Visual Studio with "Desktop development with C++".

```
flutter pub get
flutter test
flutter run -d windows
```

Every change goes in a branch with its pull request. Each pull request run leaves the installer and the portable zip as artifacts in GitHub Actions; releases are published as pre-releases.
