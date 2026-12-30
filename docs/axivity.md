# Programming the Axivity units

"Program Axivity" talks to the AX3 and AX6 over their USB serial port, with the commands of the firmware that Open Movement documents ([ax3-technical.md](https://github.com/openmovementproject/openmovement/blob/master/Docs/ax3/ax3-technical.md)) and in the same order as their own tools: the web configurator [openmovement-axconfig](https://github.com/openmovementproject/openmovement-axconfig) and [libomapi](https://github.com/openmovementproject/openmovement/tree/master/Software/OM/omapi). Both are © Newcastle University under the BSD 2-clause licence; study_hub copies none of their code. The serial port is opened with [serial_port_win32](https://pub.dev/packages/serial_port_win32) (BSD 3-clause). OmGui stays the plan B for programming and downloading.

## What it does with each unit

1. Lists the COM ports of USB `VID_04D8&PID_0057` (AX3 and AX6) every 1.5 s.
2. Reads `ID` (type and number), `SAMPLE 1` (battery) and, through `READL`, the length and header of `CWA-DATA.CWA`.
3. Chooses its slot: the one whose serial is in the plan, else the next free slot of its type (participants in order, laboratory before free living).
4. Stops if it has a recording without a copy (a `.cwa` with the same 1024-byte header and at least 99 % of its length in the sessions folder, the server copy or `axivity.download_folders`), if the battery is below `axivity.min_battery`, or if the plan has its number in a slot of the other type.
5. Programs: `LED 1`, `TIME`, `RATE <code>[,<gyro>]`, `SESSION`, `MAXSAMPLES 0`, `DEBUG 3|0` (flash), `HIBERNATE`, `STOP`, `ANNOTATE00`…`13` (metadata), `FORMAT QC` (erases and commits).
6. Reads back rate, start, stop, session, clock and the new header; any difference is an error and the slot is not ticked.
7. `LED 2` (green), ticks the slot in the plan with what was programmed and saves the plan (and the sensor log in REDCap).

At most four units are programmed at the same time; the rest wait their turn.

## Downloading

"Download Axivity" (at the top, or on a visit card whose Axivity files are missing) needs no serial port: a plugged-in unit is also a USB drive with `CWA-DATA.CWA` at its root.

1. Looks at drives D: to Z: every 2 s for `CWA-DATA.CWA` and reads its 1024-byte header.
2. Chooses where it goes among the Axivity files still missing in the participants' folders: the participant, slot and visit in its metadata (`_sc`, `_n`, `_p`, written by Program Axivity), else the session it was programmed with, else its serial number in the plan. Metadata naming another participant is never overridden by the serial number. When two places fit, the technician chooses.
3. Copies it, one unit at a time, to `R4H001\<visit folder>\R4H001_<visit>_<slot>.cwa` as `.part`, checks length and first bytes, and only then gives it its name. An existing file is never replaced.
4. Records `downloaded` in the slot of the plan (when, bytes, unit, session) and saves it, without changing when the plan was prepared.

The unit is not erased: Program Axivity finds this copy and erases it when the unit is programmed again.

## To try on the laboratory computer before January

Not tried with a real sensor yet: the tests use a simulated unit. With two or three spare units:

- [ ] Close OmGui (it keeps the ports open) and plug one AX3: it shows its number and battery.
- [ ] Program it for a test participant and compare in OmGui: rate, range, start, stop, session ID and metadata.
- [ ] An AX6: the same, with the gyroscope at ±2000 °/s.
- [ ] Three or more at once through the powered hub.
- [ ] A unit with an old recording: it must stop and ask; after downloading it with OmGui into a participant's folder, it must find the copy.
- [ ] Record a few minutes and open the .cwa in OmGui or GGIR.
- [ ] Download Axivity: plug two units used for a test participant; each file lands in its folder with its name, and Program Axivity then erases them without asking.
