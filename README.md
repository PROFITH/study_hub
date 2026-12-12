# study_hub

Desktop platform (Windows) for the measurement sessions of PROFITH's wearable studies. It walks the technician through each participant's phases and brings together what is spread today: REDCap, the session folders, Lab Protocol Timer (LPT) and SAVES Studio.

It starts with RUN4HEALTH, then WEARGAP and other studies of the group. Each study is described in a configuration file, so a new study needs no new code as long as it uses visits, sensor slots and files.

## What version 0.1 does (read only)

- **Participants and phase.** Reads the `record_id` and the consent from REDCap (no identifying data) and looks for the participant folders. The phase is deduced: no consent, prepare the next visit, free living, files missing, complete.
- **File check.** For each visit it compares the folder with what is expected: one file per sensor slot with its name (`R4H_8_D0_ax6_ankle_l.cwa`), the Polar files and the video LPT writes (the video only with permission), and LPT's own session files. It flags empty files and files that match nothing (downloads not renamed). It can look at the laboratory computer or at the server copy.
- **Shortcuts.** Buttons that open LPT and SAVES Studio (only those the study uses) and the folders.

It does not write to REDCap or to the folders. Enrolment, the unit inventory, assigning units to participants, the preparation LPT reads and questionnaires by link come later.

## Study configuration

`assets/studies/run4health.yaml` comes with the app. Another study is chosen in Settings with its `.yaml` file. It defines:

- `study`, `id_prefix`, `participant_folder` (`{prefix}_{id}`), `sessions_root`, `server_root`;
- `tools`: the programs it uses (`lpt`, `saves`);
- `redcap`: address, the only fields that are read and the consent field;
- `lpt_files` and `ignore_files`;
- `slots`: each sensor slot with its device, site and file patterns (`{prefix}_{id}_{visit}_{slot}.cwa`), who writes it (`written_by: lpt`) and the permission it needs (`requires_consent`);
- `visits`: in order, laboratory (`lab`, with REDCap event and LPT protocol) or free living (`free_living`), with their folder and slots. Free-living files go to their own folder (`R4H_8\FL`), never inside a laboratory visit folder, because SAVES loads every sensor file of a session folder and its subfolders.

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
