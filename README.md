# study_hub

Desktop platform (Windows) for the measurement sessions of PROFITH's wearable studies. It walks the technician through each participant's phases and brings together what is spread today: REDCap, the session folders, Lab Protocol Timer (LPT) and SAVES Studio.

It starts with RUN4HEALTH, then WEARGAP and other studies of the group. Each study is described in a configuration file, so a new study needs no new code as long as it uses visits, sensor slots and files.

## What version 0.1 does

- **One participant ID everywhere.** `R4H001`, `R4H002`…: the same text is the REDCap `record_id`, the participant's folder and the start of their file names. IDs typed another way (`8`, `R4H_8`) are read as `R4H008`.
- **New participant.** Proposes the next free ID (it can be changed), asks the enrolment fields of the study with the labels and choices of the REDCap data dictionary (the consent permissions; no identifying data), refuses an ID REDCap already has, creates the record and the participant's folder. It is the only thing study_hub writes to REDCap.
- **Participants and phase.** Reads the `record_id` and the consent from REDCap and looks for the participant folders. The phase is deduced: no consent, prepare the next visit, free living, files missing, complete.
- **File check.** For each visit it compares the folder with what is expected: one file per sensor slot with its name (`R4H008_D0_ax6_ankle_l.cwa`), the Polar files and the video LPT writes (the video only with permission), and LPT's own session files. It flags empty files and files that match nothing (downloads not renamed). It can look at the laboratory computer or at the server copy.
- **Shortcuts.** Buttons that open LPT and SAVES Studio (only those the study uses) and the folders.

Apart from creating participants it does not write to REDCap or to the folders. The unit inventory, assigning units to participants, the preparation LPT reads and questionnaires by link come later.

## Study configuration

`assets/studies/run4health.yaml` comes with the app. Another study is chosen in Settings with its `.yaml` file. It defines:

- `study`, `id_prefix`, `participant_id` (`{prefix}{n:3}`: R4H001), `participant_label` (folder and file start, `{id}`), `sessions_root`, `server_root`;
- `enrolment`: the REDCap event and fields of "New participant", and those that must be yes (`required_yes`);
- `tools`: the programs it uses (`lpt`, `saves`);
- `redcap`: address, the only fields that are read and the consent field;
- `lpt_files` and `ignore_files`;
- `slots`: each sensor slot with its device, site and file patterns (`{participant}_{visit}_{slot}.cwa`), who writes it (`written_by: lpt`) and the permission it needs (`requires_consent`);
- `visits`: in order, laboratory (`lab`, with REDCap event and LPT protocol) or free living (`free_living`), with their folder and slots. Free-living files go to their own folder (`R4H008\FL`), never inside a laboratory visit folder, because SAVES loads every sensor file of a session folder and its subfolders.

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
