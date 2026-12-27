# How it works

## Why Revian's app fails for two people
The cap keeps a finished session's record until a phone acknowledges it. It has no idea who the session belonged to.
Revian's app credits the record to whoever connects next, and locks its own screen for the day ("Treatment started date and
current date are same, locking UI with treatment completed screen" is a log line in v3.2.1). The lock is in the app, not the cap.

Cap Ten acknowledges leftover records and counts them for nobody, unless the start time matches a session this phone started.

## Protocol (from the decompiled Android app, v3.2.1 and v1.4.4)
Service E302EA71-E690-4BAA-8CC4-82A9C2CD4694, characteristic 573B2CBF-7ECE-4B3D-AA64-D63266688C3B (write + notify).
The app writes ASCII. The cap notifies with a letter followed by decimal digits packed as hex.

| Step | App | Cap |
|---|---|---|
| Hello | `W` | `C` + 4-byte challenge + 3 digits seconds left + 3 digits status (005 = record waiting, 017 = session on cap) |
| Login | `K` + 4 bytes (`CapProtocol.authReply`) | `A07` |
| Identify | `KPHOTONMD` | `F` firmware, `B` battery %, `O`.., `R` seconds left |
| Old record | `J01` after `M`, and after the end row | `M` + yyMMddHHmm, rows of `N`, then `N` + FF x8 |
| Start time | `D` + yyMMddHHmm | `A03` |
| Length | `T600` | `A05` |
| Start / resume | `SS` | `A01` |
| Pause | `PP` | `A02` |

`A04` not on head, `A06` press power, `A09`/`A10` send start time again.
`O01` ready, `O04`/`O05` off head, `O06` charging, `O03`/`O07` low battery, `O08` upload failed, `O10` too hot,
`O11`/`O12` abandoned, `O13` complete.

Never send `I` 0x0E: it puts the cap into firmware-update mode.

## Seen on the real cap (firmware 71, 2026-12-26)
- It sends `C` the moment the phone subscribes, and hangs up after 5 seconds without a login.
- It skips `A07` and goes straight to `R`, `B`, `F`, `O`. So `KPHOTONMD` is never needed.
- The first `SS` was answered `A09`; sending start time, length and `SS` again gave `A01`.
- `R` arrives about once a minute while running. `PP` stops it (`A02`).
- Leftover time restarts by itself when the cap goes on a head. While running it ignores `D`, takes `T600`, never sends
  `A01`, and only answers `R 0600`. So `R` after `SS` counts as started. Status 009 = already running.
- A full 10-minute session: `O13`, then `M` + rows of `N`, acknowledged with `J01`, link released.
  The record carried the start time of the earlier session on the other device, not the one that just ran. It was still counted for the right person.
- Battery `B` read 100 then 75, never anything between. Too low to run is the cap's own decision (`O03`/`O07`).

## How the code is built
- `CapEngine` (talking to the cap) inside `PhoneMachine` (the whole app): state machines with no I/O and no clock.
- Tests: recorded real conversations, household scenes with two phones and one cap (`World`), and property tests that play
  random days and random bytes, shrinking any failure to its shortest story.
- `CapDay`: the day turns over at 4 AM. A second session on the same day, or within 8 hours, asks first. The cap is cleared
  for one 10-minute session per person per day (FDA K173729); no set number of hours between sessions was found.

## Not yet proven on the real cap
- The second person starting right after a finished session, with both phones running Cap Ten.
- Battery on the widget after a real connection.
If something misbehaves: Settings > Share cap log. On a Mac: ~/Library/Application Support/CapTen/cap.log
