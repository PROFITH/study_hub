# SENS from study_hub

"SENS" uses the SENS Cloud REST API (https://app.sens.dk/api/docs) to do in
study_hub what is otherwise done in the SENS web app. The SENS app on a
phone is still needed: it is what turns the sensor on and brings its data to
the cloud over Bluetooth.

## What it does

- **Put on at the next visit.** For each participant whose next laboratory
  visit (or the free living it hands out) has a SENS slot: creates the
  participant in the SENS project, named `R4H001_D0` (`sens.participant`),
  with the sensor of the plan, the time zone of the study and the start and
  stop counted from the appointment like the Axivity units (1 h before; the
  end of the free living). Then it asks the sensor to start (`activate`) and
  ticks the slots as initialized in the plan (`programmed.by` is
  `study_hub (SENS API)`). If the participant is already in SENS it only asks
  the sensor again.
- **Is it on?** Each row shows "On", "Waiting for the SENS app to turn it
  on" or "Off", with the battery, memory and last sync. Open the SENS app
  next to the sensor and shake it until it says "On" (Refresh).
- **Download.** For each SENS file still missing: how many days of the
  recording window the cloud has in full, and "Download" writes the
  accelerometer of the window into `R4H001_FL_sens_thigh.csv` with the
  columns `unixts` (Unix milliseconds), `x`, `y`, `z` (g), as SAVES reads
  the SENS export. It writes a `.part` file first, never replaces a file that
  is there and records `downloaded` in the plan. If some days are not synced
  yet the button says "Download what there is"; better wait for the phone to
  sync everything (the sensor keeps about 10 days).

The sensor settings (12.5 Hz, ±4 g) are fixed by SENS.

## Setting it up

1. Get an API key (token and secret) from the SENS web app or from SENS.
2. In study_hub, Settings of this computer, SENS Cloud: type the token and
   the secret. They are kept only on that computer, for that Windows user,
   like the REDCap token; never in the study file or the repository.
3. In the study file, `sens.project` is the name of the SENS project; empty
   when the key reaches only one.
4. The sensor's number in the plan is its short name in SENS
   (`SENS-0042`, case and dashes do not matter) or its MAC.

## To try with a real sensor

- [ ] The key signs in and the project is found.
- [ ] Creating `R4H001_D0` with the sensor: it appears in the web app with
      the right start, stop and time zone.
- [ ] The sensor turns on with the SENS app after study_hub asked it to
      start, and the row says "On".
- [ ] After a day of recording and a sync, the downloaded CSV has 12.5
      samples per second (the API endpoint used, `sensor/data/raw` by day,
      is assumed to give the raw signal; if it gives a summary study_hub
      says so and writes nothing), and SAVES opens it.
- [ ] The first and last rows match the start and stop of the window.
