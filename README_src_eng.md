# BladeGNSS — how the program works

> A real-time GPS L1 C/A signal simulator for the bladeRF 2.0 SDR transmitter.
> The program synthesizes the same radio signal that real GPS satellites emit and
> puts it on the air (or into a cable) so that an ordinary GPS receiver on the
> ground "believes" it is standing at a chosen point at a chosen moment in time.

The core computation engine is [SRC/gpssim.c](SRC/gpssim.c) (inherited from the
`gps-sdr-sim` project). Startup and bladeRF hardware control live in
[SRC/bladegps.c](SRC/_bladegps_src/bladeGPS-master/bladegps.c), and all run-time
parameters are collected in [bladegps.conf](bladegps.conf).

---

## 1. The general idea

Real GPS works like this: each satellite transmits a coded signal, the receiver
measures the **propagation time** of the signal from several satellites and, from
those times (pseudoranges), computes its own position. The simulator does this in
reverse:

1. We **set a point** where the receiver is supposed to be (`LAT/LON/HEIGHT`).
2. We **set a moment in time** (`START_TIME`).
3. Using the **ephemeris** (RINEX file), the program computes where each satellite
   actually is in orbit at that moment.
4. For each visible satellite the program computes what the signal at our point
   **should be**: with the correct delay, Doppler frequency shift and navigation
   message.
5. All of these signals are combined into a single stream of samples (baseband)
   and emitted through the bladeRF on the L1 frequency = **1575.42 MHz**.

The receiver on the ground picks up this artificial signal and determines
coordinates equal to those set in `bladegps.conf`.

---

## 2. Input data (what is set in `bladegps.conf`)

```ini
LAT=48.188351        # receiver latitude (WGS84), degrees
LON=16.376741        # receiver longitude (WGS84), degrees
HEIGHT=150           # height above the ellipsoid, meters
EPHEMERIS=SRC/brdc3310.26n   # RINEX 2 ephemeris file (satellite orbits)
START_TIME=2026/11/27,10:00:00  # scenario moment (must be within the ephemeris)
FREQUENCY=1575420000 # L1 C/A carrier
SAMPLERATE=2600000   # sample rate
BANDWIDTH=2500000    # transmitter analog bandwidth
TX_GAIN=45           # transmitter gain, dB
DURATION=3600        # scenario duration, s
```

The coordinates `48.188351, 16.376741` are in the area of **Vienna (Austria)**.

The script [run_bladegps.sh](run_bladegps.sh) reads this file and builds the
command-line arguments for the `bladegps` executable from it.

---

## 3. The satellite constellation over the chosen point

For the coordinates **LAT=48.188351, LON=16.376741** the scenario uses the
satellites (PRNs) that at the chosen moment are **above the horizon** (above the
line of sight):

```
PRN: 05, 10, 12, 14, 15, 17, 19, 20, 22, 23, 24, 30
```

How the program decides which satellites to use:

- The orbital parameters of all satellites are read from the ephemeris file
  (`EPHEMERIS=SRC/brdc3310.26n`) — function `readRinexNavAll()`.
- For each satellite the function `satpos()` computes its position in the ECEF
  frame at the chosen moment.
- The function `checkSatVisibility()`
  ([SRC/gpssim.c:1549](SRC/gpssim.c#L1549)) converts the "receiver→satellite"
  vector into local coordinates (north/east/up) and computes the **elevation
  angle**.
- If the elevation angle is greater than the **elevation mask** `elvmask`
  (0° by default), the satellite is considered visible and a channel is
  allocated to it (`allocateChannel()`, [SRC/gpssim.c:1572](SRC/gpssim.c#L1572)).
- Up to `MAX_CHAN = 16` channels (satellites) are processed at once.

So the list `05,10,12,14,15,17,19,20,22,23,24,30` are the satellites that are
geometrically "visible" from Vienna at `2026/11/27, 10:00:00` and for which the
ephemeris file has valid orbital data. A separate signal is formed for each of
them, and they are all summed into one transmission.

---

## 4. What is accounted for when forming the signal

The heart of the computation is the function `computeRange()`
([SRC/gpssim.c:1253](SRC/gpssim.c#L1253)). For each satellite it successively
accounts for all the physical effects without which the receiver could not
correctly process the signal.

### 4.1 Geometric range

```c
subVect(los, pos, xyz);          // receiver → satellite vector
range = normVect(los);           // length of this vector, meters
```

`pos` is the satellite position, `xyz` is the receiver position (our point from
the config, converted to ECEF). `range` is the straight-line distance in meters.

### 4.2 Propagation delay (light-time) and orbit extrapolation

The signal takes a finite time to travel from the satellite to the ground:

```c
tau = normVect(los)/SPEED_OF_LIGHT;   // propagation time, ~0.067–0.086 s
```

The satellite is moving (≈3.9 km/s), so during `tau` it shifts position. The
program "rolls back" the satellite position — to the moment of **transmission**
of the signal, not of reception:

```c
pos[0] -= vel[0]*tau;
pos[1] -= vel[1]*tau;
pos[2] -= vel[2]*tau;
```

### 4.3 Earth rotation correction (Sagnac effect)

While the signal travels for `tau` seconds, the Earth (and with it the receiver in
ECEF) manages to rotate. This is accounted for by rotating the satellite
coordinates:

```c
xrot = pos[0] + pos[1]*OMEGA_EARTH*tau;
yrot = pos[1] - pos[0]*OMEGA_EARTH*tau;
```

Without this correction the range error would reach tens of meters.

### 4.4 Satellite clock error

The satellite's atomic clock is not perfect. Its offset `clk[0]` (from the
ephemeris) is converted to meters and subtracted — this is how the
**pseudorange** is formed:

```c
rho->range = range - SPEED_OF_LIGHT*clk[0];
```

### 4.5 Ionospheric delay

The ionosphere slows the signal depending on the satellite elevation angle and the
state of the ionosphere. It is computed by the function `ionosphericDelay()`
([SRC/gpssim.c:1170](SRC/gpssim.c#L1170)) using the standard **Klobuchar model**
(the α/β coefficients are taken from the RINEX file header):

```c
rho->iono_delay = ionosphericDelay(ionoutc, g, llh, rho->azel);
rho->range += rho->iono_delay;
```

The lower the satellite is above the horizon, the longer its path through the
ionosphere and the larger the delay. For a satellite at zenith it is minimal.

> Note: the tropospheric delay is **not modeled** separately in this engine —
> geometry, Earth rotation, the satellite clock and the ionosphere are accounted for.

### 4.6 Summary: the pseudorange

So the final `rho->range` for each satellite =
`(geometric range) − (satellite clock correction) + (ionospheric delay)`,
with the propagation delay and the Earth rotation already accounted for. It is this
value that sets the **C/A code time delay** in that satellite's signal.

---

## 5. Doppler: carrier shift and code rate

The satellite moves relative to the receiver, so the frequency of the received
signal shifts (the **Doppler effect**). A GPS receiver necessarily searches for
this shift during signal acquisition — if it is not reproduced, the receiver will
not "lock" onto the satellite.

### 5.1 Range rate

```c
rate = dotProd(vel, los)/range;   // computeRange(): projection of SV velocity onto the ray
```

This is the radial velocity of the satellite along the line of sight. In the
function `computeCodePhase()` ([SRC/gpssim.c:1317](SRC/gpssim.c#L1317)) it is
recomputed more precisely — as the change of pseudorange over a small interval:

```c
rhorate = (rho1.range - chan->rho0.range)/dt;
```

### 5.2 Carrier Doppler

```c
chan->f_carr = -rhorate/LAMBDA_L1;   // LAMBDA_L1 ≈ 0.1903 m
```

`f_carr` is the Doppler shift of the L1 carrier. Typically it is **±5 kHz** (the
sign depends on whether the satellite is approaching or receding). The carrier
phase is shifted by this frequency during generation:

```c
chan->carr_phase += chan->f_carr * delt;
```

### 5.3 C/A code Doppler

The same velocity also stretches or compresses the C/A code itself. The code
frequency is scaled from the carrier frequency by the coefficient
`CARR_TO_CODE = 1/1540`:

```c
chan->f_code = CODE_FREQ + chan->f_carr*CARR_TO_CODE;  // CODE_FREQ = 1.023 MHz
```

```c
chan->code_phase += chan->f_code * delt;
```

So the carrier, the code rate and the code phase shift in a **coordinated** way due
to Doppler — exactly as for a real moving satellite. This is critical: if the
carrier and the code "drift apart", the receiver will not be able to keep lock on
both frequency and code at the same time.

---

## 6. Assembling the final signal

In the main loop ([SRC/gpssim.c](SRC/gpssim.c), roughly lines 2141–2300) the
following are multiplied together for each sample and each satellite channel:

1. The **C/A code** of the specific PRN (a pseudo-random sequence, 1023 chips,
   `codegen()`), taking into account the current code phase (the delay from
   section 4).
2. The **navigation message** — data bits with the ephemeris, time, ionospheric
   coefficients, etc. (`generateNavMsg()`, `eph2sbf()`). It is from these that the
   receiver recovers the orbits and time.
3. The **carrier** with the Doppler phase shift (section 5).
4. The **amplitude** depending on the elevation angle (lower satellites are
   weaker), via the antenna gain table.

All channels are summed into complex I/Q samples, which are transmitted by the
bladeRF on frequency `FREQUENCY` at sample rate `SAMPLERATE`.

```
          ┌─ PRN 05: code × nav × carrier(+Doppler) × delay ─┐
          ├─ PRN 10: ...                                      │
ephemeris ├─ PRN 12: ...                                      ├─ Σ → I/Q → bladeRF → air
 + point  ├─  ...                                             │
 + time   └─ PRN 30: ...                                      ┘
```

---

## 7. Why the receiver on the ground processes this correctly

The receiver knows nothing about the simulation — it sees an ordinary set of GPS
signals. It works correctly precisely because every signal preserves all the real
physical features:

| What the receiver expects      | What the simulator provides                               |
|--------------------------------|-----------------------------------------------------------|
| Correct code delay             | pseudorange from sec. 4 (geometry, Sagnac, clock, iono)   |
| Correct carrier Doppler        | `f_carr` from sec. 5.2 (±5 kHz)                            |
| Coordinated code Doppler       | `f_code` from sec. 5.3                                     |
| Correct orbits and time        | navigation message from the ephemeris (sec. 6)            |
| Sufficient signal level        | `TX_GAIN` + amplitude by elevation angle                  |
| Geometry of ≥4 satellites      | constellation from sec. 3 (12 visible PRNs)               |

When the receiver measures the delays from all these signals and solves the
navigation equation, the solution converges exactly to the point
`LAT=48.188351, LON=16.376741, HEIGHT=150` at the moment `START_TIME`.

---

## 8. How to run

```bash
./run_bladegps.sh              # with the default bladegps.conf
./run_bladegps.sh my.conf      # with a different config
./run_bladegps.sh --dry-run    # just print the command, do not run
```

Stop with `Ctrl+C` or the `q` key. In `INTERACTIVE=1` mode the point can be moved
in real time with the N/S/E/W keys (then `DURATION` is ignored).

---

## 9. Algorithm block diagram

### 9.0 Simplified — in a nutshell

The main idea: we want to **fool the receiver** into thinking it is standing at a
chosen point at a chosen time. To do that, the program goes through 4 simple steps.

```
  ┌──────────────────────────────────────────────────────────┐
  │ 🎯 GOAL: the receiver must think it is at the point        │
  │          48.19° N, 16.38° E at 10:00, 27.11.2026          │
  └──────────────────────────────────────────────────────────┘
                              │
                              ▼
  ┌──────────────────────────────────────────────────────────┐
  │ 1. WHERE ARE THE SATELLITES NOW?                           │
  │    Take the orbit file (ephemeris) + time                 │
  │    → compute the position of each satellite in the sky    │
  └──────────────────────────────────────────────────────────┘
                              │
                              ▼
  ┌──────────────────────────────────────────────────────────┐
  │ 2. WHICH SATELLITES ARE VISIBLE FROM OUR POINT?            │
  │    Keep only those above the horizon                      │
  │    → 12 satellites: 05 10 12 14 15 17 19 20 22 23 24 30    │
  └──────────────────────────────────────────────────────────┘
                              │
                              ▼
  ┌──────────────────────────────────────────────────────────┐
  │ 3. WHAT SHOULD THEIR SIGNAL BE HERE?                       │
  │    For each one we compute:                               │
  │      • DELAY            (because the satellite is far)     │
  │      • FREQUENCY SHIFT  (because it moves — Doppler)       │
  └──────────────────────────────────────────────────────────┘
                              │
                              ▼
  ┌──────────────────────────────────────────────────────────┐
  │ 4. ASSEMBLE AND TRANSMIT                                   │
  │    Combine all 12 signals into one                        │
  │    → bladeRF transmits on the air at the GPS frequency    │
  └──────────────────────────────────────────────────────────┘
                              │
                              ▼
  ┌──────────────────────────────────────────────────────────┐
  │ ✅ The receiver catches the signal and shows our point     │
  └──────────────────────────────────────────────────────────┘
```

The same logic in words:

| Step | Question | Where the data comes from | Output |
|------|----------|---------------------------|--------|
| **1** | Where are the satellites? | ephemeris + time | satellite positions in the sky |
| **2** | Which of them are visible? | positions + our point | 12 visible PRNs |
| **3** | What signal should arrive? | range + satellite velocity | delay + Doppler for each |
| **4** | How to transmit it? | all signals together | radio wave via bladeRF |

> 💡 **Analogy.** Imagine 12 flashlights (satellites) at different distances. Light
> from a distant one arrives **later** (that is the delay), and if a flashlight is
> moving, its color shifts a little (that is Doppler). The program precisely
> reproduces with what delay and "color" each signal should arrive exactly at your
> point — and the receiver believes it.

---

### 9.1 Detailed diagram (with function names)

The same logic, but in detail: **what is derived from what** and **which function
does it** (the names match the code in [SRC/gpssim.c](SRC/gpssim.c)).

```mermaid
flowchart TD
    %% ---- Input data ----
    CONF["bladegps.conf<br/>LAT, LON, HEIGHT, START_TIME,<br/>FREQUENCY, SAMPLERATE, TX_GAIN"]
    RINEX["RINEX ephemeris file<br/>SRC/brdc3310.26n<br/>(orbits + ionosphere coeff. α/β)"]

    %% ---- Preparation ----
    CONF -->|"LAT/LON/HEIGHT"| XYZ["llh2xyz()<br/>receiver point → ECEF (xyz)"]
    RINEX -->|"readRinexNavAll()"| EPH["Ephemeris array eph[sv]<br/>+ ionoutc (α/β, time)"]
    CONF -->|"START_TIME"| GRX["Model time grx<br/>(gpstime_t)"]

    %% ---- Satellite selection ----
    EPH --> SATPOS["satpos()<br/>SV position and velocity<br/>at the moment grx"]
    GRX --> SATPOS
    SATPOS --> VIS{"checkSatVisibility()<br/>elevation angle &gt; elvmask ?"}
    XYZ --> VIS
    VIS -->|"no — skip"| SKIP["SV not used"]
    VIS -->|"yes"| ALLOC["allocateChannel()<br/>visible PRNs:<br/>05 10 12 14 15 17<br/>19 20 22 23 24 30<br/>→ channels chan[0..15]"]

    %% ---- Range computation ----
    ALLOC --> RANGE["computeRange()"]
    XYZ --> RANGE
    EPH --> RANGE
    RANGE --> R1["geometry + delay tau<br/>+ Sagnac + SV clock<br/>+ ionosphericDelay()<br/>= pseudorange rho.range"]
    RANGE --> R2["rate = SV radial velocity"]

    %% ---- Doppler / phases ----
    R1 --> CODEPH["computeCodePhase()"]
    R2 --> CODEPH
    CODEPH --> FCARR["f_carr = -rhorate / LAMBDA_L1<br/>(carrier Doppler, ±5 kHz)"]
    CODEPH --> FCODE["f_code = CODE_FREQ + f_carr/1540<br/>(C/A code Doppler)"]
    CODEPH --> CPHASE["code_phase<br/>(initial code delay)"]

    %% ---- Navigation data ----
    EPH --> NAV["eph2sbf() + generateNavMsg()<br/>navigation message (bits)"]

    %% ---- Signal synthesis ----
    FCARR --> MIX["Main loop over samples<br/>for each channel:<br/>C/A code × nav × carrier(+Doppler)<br/>× amplitude(elevation angle)"]
    FCODE --> MIX
    CPHASE --> MIX
    NAV --> MIX
    CACODE["codegen()<br/>C/A code PRN (1023 chips)"] --> MIX

    %% ---- Output ----
    MIX --> SUM["Σ of all channels → I/Q samples (baseband)"]
    SUM --> TX["bladeRF 2.0<br/>TX @ 1575.42 MHz, TX_GAIN dB"]
    TX --> AIR["Air / cable"]
    AIR --> RX["GPS receiver on the ground →<br/>solution = chosen point"]
```

### Text version (ASCII) — with functions and explanations

Here each block shows right away **which function** does it (file:line) and **what
exactly**. The code is procedural — these are functions, not classes; the data is
"carried" between them by the structures from [gpssim.h](SRC/gpssim.h):
`ephem_t`, `channel_t`, `range_t`, `gpstime_t`, `ionoutc_t`.

```
  INPUT: bladegps.conf                   INPUT: RINEX (SRC/brdc3310.26n)
         LAT/LON/HEIGHT  START_TIME             SV orbits + ionosphere α/β
            │               │                           │
            ▼               ▼                           ▼
  ┌───────────────────┐  ┌──────────┐   ┌──────────────────────────────────┐
  │ llh2xyz()         │  │ time grx │   │ readRinexNavAll()   gpssim.c:818  │
  │ gpssim.c:279      │  │ (GPS)    │   │ reads all SV orbits → eph[sv]     │
  │ point → ECEF(xyz) │  │          │   │ + ionosphere coeff. → ionoutc(α/β)│
  └───────────────────┘  └──────────┘   └──────────────────────────────────┘
            │               │                           │
            │               └─────────────┬─────────────┘
            │                              ▼
            │              ┌───────────────────────────────────────────┐
            │              │ satpos()                     gpssim.c:379  │
            │              │ where the SV is at the moment grx:          │
            │              │ pos (position) + vel (velocity) + clk (clk) │
            │              └───────────────────────────────────────────┘
            │                              │
            └───────────────┬──────────────┘
                            ▼
          ┌─────────────────────────────────────────────────┐
          │ checkSatVisibility()                gpssim.c:1549│
          │ computes elevation; visible if angle > elvmask   │
          └─────────────────────────────────────────────────┘
                            │ yes (visible satellites)
                            ▼
          ┌─────────────────────────────────────────────────┐
          │ allocateChannel()                   gpssim.c:1572│
          │ visible PRNs 05 10 12 14 15 17 19 20 22 23 24 30 │
          │ assigned to channels chan[0..15]                 │
          └─────────────────────────────────────────────────┘
                            │
                            ▼
          ┌─────────────────────────────────────────────────┐
          │ computeRange()  (xyz + eph + grx)   gpssim.c:1253│
          │  ├─ geometric range + delay tau                  │
          │  ├─ Earth rotation correction (Sagnac)           │
          │  ├─ − satellite clock clk                        │
          │  ├─ + ionosphericDelay()            gpssim.c:1170 │
          │  │      (Klobuchar model, depends on elevation)   │
          │  │   = pseudorange rho.range → CODE DELAY         │
          │  └─ rate = SV radial velocity                    │
          └─────────────────────────────────────────────────┘
                            │
                            ▼
          ┌─────────────────────────────────────────────────┐
          │ computeCodePhase()                  gpssim.c:1317│
          │  ├─ f_carr  = −rhorate / LAMBDA_L1 (carrier DOPPLER)│
          │  ├─ f_code  = CODE_FREQ + f_carr/1540 (code Doppler)│
          │  └─ code_phase (initial code delay)              │
          └─────────────────────────────────────────────────┘
                            │
   ┌────────────────────────────────────┐   ┌────────────────────────────┐
   │ eph2sbf()         gpssim.c:490      │   │ codegen()      gpssim.c:132 │
   │ generateNavMsg()  gpssim.c:1467     │   │ C/A code PRN (1023 chips)   │
   │ → navigation bits (orbits/time/iono)│   │                             │
   └────────────────────────────────────┘   └────────────────────────────┘
                            │                        │
                            ▼                        ▼
          ┌─────────────────────────────────────────────────┐
          │ MAIN GENERATION LOOP              gpssim.c:2141+ │
          │ for each sample and channel:                     │
          │   C/A code × nav × carrier(+Doppler)             │
          │           × amplitude(elevation angle)           │
          │ → sums all channels into Σ → I/Q samples         │
          └─────────────────────────────────────────────────┘
                            │
                            ▼
          ┌─────────────────────────────────────────────────┐
          │ tx_task()                          bladegps.c:101│
          │ takes I/Q from the FIFO → bladeRF 2.0             │
          │ TX @ 1575.42 MHz, gain TX_GAIN                   │
          └─────────────────────────────────────────────────┘
                            │
                            ▼
              Air / cable → GPS receiver → chosen point
```

---

## 10. Which file does what

So you don't get lost in the source files — here is who does what. Everything
working lives in the [SRC/](SRC/) folder.

### Main files (the simulator itself)

| File | Simple role | What's inside |
|------|-------------|---------------|
| [SRC/bladegps.c](SRC/_bladegps_src/bladeGPS-master/bladegps.c) | **"Control panel"** — startup and hardware | Reads arguments, turns on the bladeRF transmitter, runs the threads and the queue (FIFO), passes the ready samples to the air. Contains `main()`. |
| [SRC/gpssim.c](SRC/gpssim.c) | **"The brain"** — all the GPS math | Satellite orbits (`satpos`), visibility (`checkSatVisibility`), range/delay/Doppler (`computeRange`, `computeCodePhase`), C/A code (`codegen`), navigation message (`eph2sbf`, `generateNavMsg`). The signal is born here. |
| [SRC/gpssim.h](SRC/gpssim.h) | Constants and structures | Speed of light, L1/code frequencies, `MAX_SAT=32`, `MAX_CHAN=16`, definitions of `ephem_t`, `channel_t`, `range_t`, etc. |
| [SRC/bladegps.h](SRC/_bladegps_src/bladeGPS-master/bladegps.h) | Structure definitions for the hardware part | Type `sim_t`, transmitter parameters, FIFO. |
| [SRC/getopt.c](SRC/getopt.c), [SRC/getopt.h](SRC/getopt.h) | Parsing of the `-l -e -t ...` arguments | Needed for Windows (there is no built-in `getopt` there). |
| [SRC/Makefile](SRC/Makefile) | Build | The `make` command compiles `bladegps` from the `.c` files. |

### Input data (NOT code — you set it)

| File | Role |
|------|------|
| [bladegps.conf](bladegps.conf) | **All the run settings**: point, time, frequency, gain. The only file you usually edit. |
| [SRC/brdc3310.26n](SRC/brdc3310.26n) | **Ephemeris** (satellite orbits + ionosphere) in RINEX format. This is where the program learns where the satellites are. |
| [SRC/brdc3540.14n](SRC/brdc3540.14n) | Another ephemeris set (for a different date) — an alternative. |
| `*.csv` (circle, rocket, satellite…) | Ready-made motion trajectories for dynamic scenarios. |

### Running

| File | Role |
|------|------|
| [run_bladegps.sh](run_bladegps.sh) | **The "Start" button**: reads `bladegps.conf`, builds the command and runs `bladegps`. Works on Linux and in Git Bash on Windows. |
| `bladerf.script`, `bladerf2.script` | Commands for `bladeRF-cli` (e.g. an external reference clock). Rarely needed. |

### Secondary (can be ignored for this scenario)

| File / folder | Role |
|---------------|------|
| [SRC/player/](SRC/player/) | Separate players of ready-made `.bin` files for **other** SDRs (HackRF, LimeSDR, PlutoSDR). Not needed for the bladeRF in real time. |
| [SRC/satgen/](SRC/satgen/) | Utility: converts an NMEA track into a trajectory for the simulator. |
| [SRC/rtk/](SRC/rtk/) | Example data for RTK post-processing (an accuracy demo). |
| [SRC/extclk/](SRC/extclk/) | Material about an external reference clock (frequency accuracy). |
| [SRC/_bladegps_src/](SRC/_bladegps_src/) | The original bladeGPS source (for reference/recompilation). |

### Who "calls" whom (the chain)

```
You edit:      bladegps.conf   +   brdc3310.26n (ephemeris)
                     │
                     ▼
run_bladegps.sh  — reads the config, builds the command
                     │
                     ▼
bladegps(.exe)   — main() in bladegps.c  (control + hardware)
                     │  calls
                     ▼
gpssim.c         — computes the signal (orbits, delay, Doppler, code)
                     │  ready I/Q back into
                     ▼
bladegps.c       — hands the stream to bladeRF 2.0 → air
```

**In short:** you edit only `bladegps.conf`; `run_bladegps.sh` launches;
`bladegps.c` controls the hardware; `gpssim.c` computes the signal itself; the
ephemeris `*.26n` gives the satellite orbits. The rest of the folders are
auxiliary and not needed for this scenario.
