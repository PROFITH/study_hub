# Releasing

As in lab_protocol_timer.

1. Raise `version:` in `pubspec.yaml` and note the changes in `CHANGELOG.md`.
2. Merge the pull request into `main`.
3. Actions → "Windows build and release" → Run workflow on `main` with the tag (`v0.1.0`). It comes out as a **pre-release** with the installer `study_hub_setup_<version>.exe` and the portable zip.
4. Try it on a laboratory computer.
5. Actions → "Promote a release to stable" with the tag and who tried it and what. It becomes the latest release.

To try a change without a release, download the artifact of the pull request's run in Actions.

Flutter is pinned to 3.47.9 (`FLUTTER_VERSION` in the workflow), the same as lab_protocol_timer: Flutter 3.50 broke LPT on the laboratory computers. Raise it only through a pre-release tried there.
