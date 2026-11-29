# BladeGNSS

Real-time GPS L1 C/A signal generator and transmitter for the **Nuand bladeRF 2.0**.
It computes a GPS signal mathematically on the fly (no pre-recorded IQ file) and streams
it straight to the bladeRF, so a GNSS receiver under test reports the position you set in
the config.

<p align="center">
  <img src="pic/bladerf.png" alt="bladeRF" width="640">
</p>

Built on top of [gps-sdr-sim](https://github.com/osqzss/gps-sdr-sim) and
[bladeGPS](https://github.com/osqzss/bladeGPS).

> 📖 **How the program works (deep dive):**
> [English](README_src_eng.md) · [Українською](README_src_ukr.md)

---

```
bladeRF TX  ->  attenuator (30-60 dB)  ->  coax  ->  receiver RF input
```

**No antennas.** Broadcasting GPS over the air interferes with every receiver in range
(phones, cars, aviation, emergency services) and is illegal in most countries on the
protected L1 band. Use a cable and an attenuator, or a shielded enclosure. This project
is for bench testing your own receiver only.

---

## What it does

1. Reads a GPS broadcast ephemeris file (RINEX 2) to know where the satellites are.
2. For the position/time you configure, it computes pseudoranges, Doppler and the
   navigation message for every satellite in view.
3. It generates the C/A spread-spectrum baseband (1.023 Mcps code, ~2 MHz wide) in
   real time and transmits it on **1575.42 MHz** through the bladeRF.
4. A receiver connected by cable acquires the satellites, decodes the nav message and
   computes a position fix at the configured coordinates.

Everything is computed live each run from the config — nothing is cached.

---

## Requirements

- Nuand **bladeRF 2.0** + bladeRF software (`libbladeRF`, drivers)
- A GNSS receiver with an RF input (u-blox board, RTL-SDR + GNSS-SDR, etc.)
- An **RF attenuator** (30-60 dB) and coax cable
- Windows (Git Bash) or Linux to run the launcher script

---

## Quick start

1. Connect **bladeRF TX -> attenuator -> receiver** by cable (no antennas).
2. Edit `bladegps.conf` (coordinates, gain, etc.).
3. Run the launcher:

```bash
# Linux / Git Bash
./run_bladegps.sh
```

```powershell
# Windows PowerShell (if 'bash' is not on PATH)
& "C:\Program Files\Git\bin\bash.exe" run_bladegps.sh
```

Add `--dry-run` to print the command without transmitting.
Or run the binary directly from the `SRC` folder:

```
SRC/bladegps.exe -e brdc3310.26n -l 48.188351,16.376741,150 -t 2026/11/27,10:00:00 -a 45 -d 3600
```

Stop with **`q`** or **Ctrl+C**.

---

## Configuration (`bladegps.conf`)

| Key          | Meaning                                              | Example               |
|--------------|------------------------------------------------------|-----------------------|
| `LAT`        | Latitude, WGS84 degrees                              | `48.188351`           |
| `LON`        | Longitude, WGS84 degrees                             | `16.376741`           |
| `HEIGHT`     | Height above ellipsoid, metres                       | `150`                 |
| `EPHEMERIS`  | RINEX 2 GPS nav file                                 | `SRC/brdc3310.26n`    |
| `START_TIME` | Scenario start `YYYY/MM/DD,hh:mm:ss`                 | `2026/11/27,10:00:00` |
| `TX_GAIN`    | bladeRF TX gain, dB (-23.75 .. 66; ~35-50 is clean)  | `45`                  |
| `DURATION`   | Static run length, seconds                           | `3600`                |
| `INTERACTIVE`| `1` = move with N/S/E/W keys, `0` = static           | `0`                   |
| `FREQUENCY`  | TX carrier, Hz (GPS L1 = 1575420000)                 | `1575420000`          |
| `SAMPLERATE` | Sample rate, Hz (GPS standard 2600000)               | `2600000`             |
| `BANDWIDTH`  | TX analog bandwidth, Hz                              | `2500000`             |

Tip on gain: more is **not** better. Near 66 dB the TX amplifier distorts the wideband
signal and the receiver can see satellites but fails to synchronise. Stay around 35-50
and raise the level by **lowering the attenuator** instead.

---

## Example run and log

Command (gain 35, Vienna, 1 hour):

```
.\bladegps.exe -e brdc3310.26n -l 48.188351,16.376741,150 -t 2026/11/27,10:00:00 -a 35 -d 3600
```

Output:

```
Opening and initializing device...
TX frequency: 1575420000 Hz
TX sample rate: 2600000 sps
TX bandwidth: 2500000 Hz
TX gain range: [-23.75 dB, 66 dB]
TX gain: 35 dB
Creating GPS task...
Using static location mode.
xyz =   4087387.1,   1201180.7,   4730976.2
llh =   48.188351,   16.376741,       150.0
     1.118e-08   -1.490e-08   -5.960e-08    1.192e-07     <- ionosphere alpha
     9.830e+04   -1.147e+05   -1.966e+05    7.209e+05     <- ionosphere beta
     9.31322574620e-10   1.77635683900e-15   589824  2446 <- UTC correction
    18                                                     <- leap seconds
Start time = 2026/11/27,10:00:00 (2446:468000)
Duration = 3600.0 [sec]
05  210.4  16.2  24085596.5   5.7     PRN  azimuth  elevation  range(m)  C/N0-ish
10  339.7   2.4  25832502.2   6.1
12  216.9   5.5  25245591.4   6.9
14   61.5  50.1  21480355.7   3.1
15  280.2  62.8  20325043.2   2.6
17  113.0  29.0  22816998.4   4.8
19  141.4  16.5  24354112.9   6.6
20  179.0  73.0  20438175.3   2.5
22   88.1  69.2  20641944.9   2.6
23  314.6  22.0  23559606.6   4.4
24  279.6  31.1  22225444.7   3.8
30   85.6  25.6  23174429.3   5.2
GPS signal generator is ready!
Creating TX task...
Running...
Press 'q' to quit.
Time into run = 30.0
2026/11/27,10:00:30 (2446:468030)
...                                   <- satellite table refreshes every ~30 s
Done!
Abort.
Closing device...
```

### How to read the log

- **TX frequency / sample rate / bandwidth / gain** - the RF settings actually applied
  to the bladeRF (come from the config). `TX gain: 35 dB` confirms the gain took effect.
- **xyz / llh** - the transmitted position in ECEF metres and in lat/lon/height. It must
  match your `LAT,LON,HEIGHT`.
- **ionosphere / UTC / leap seconds** - correction parameters read from the ephemeris
  file and embedded in the signal.
- **Satellite table** - one row per satellite in view:
  `PRN | azimuth(deg) | elevation(deg) | range(m) | relative level`.
  More rows with higher elevation = easier fix. 12 satellites here is a healthy sky.
- **Time into run** + timestamp - the scenario clock advancing in real time. The table
  refreshes roughly every 30 s as the geometry changes.
- **Done / Abort / Closing device** - clean shutdown after `q`, Ctrl+C, or the duration
  elapsing; the TX module is disabled and the device is released.

On the receiver side you should then see those PRNs acquired and, once 4+ are tracked
with enough C/N0, a position fix at the configured coordinates.

---

## Results

The ~2 MHz wide GPS signal from the bladeRF, seen in SDR++ centered on 1575.42 MHz
(broad hump above the noise floor, bright waterfall):

<img src="pic/sdrpp.png" alt="GPS signal in SDR++" width="640">

Receiver GNSS status - **3D fix**, 9 satellites in use with strong SNR. The PRNs match
the simulated constellation:

A **3D fix** on the receiver (left, PRNs matching the simulated constellation),
the reported position **48°11'17.9" N, 16°22'36.1" E (Vienna)** (center), and
Google Maps placing the device at those coordinates (right):

<p align="center">
  <img src="pic/01.png" alt="Receiver GNSS status, 3D fix" height="600">
  <img src="pic/02.png" alt="Reported position: Vienna" height="600">
  <img src="pic/03.png" alt="Google Maps shows Vienna" height="600">
</p>

---

## Building from source

Sources (with local patches: runtime gain/frequency/samplerate/bandwidth, Ctrl+C
handling) are in `SRC/_bladegps_src/bladeGPS-master`.

**Windows (MinGW):**
```bash
gcc bladegps.c gpssim.c getopt.c \
    -I"C:/Program Files/bladeRF/include" -O3 \
    -L"C:/Program Files/bladeRF/x64" -lbladeRF -lm -lpthread \
    -o bladegps.exe
```

**Linux:**
```bash
sudo apt install libbladerf-dev
gcc bladegps.c gpssim.c getopt.c -O3 -lm -lpthread -lbladeRF -o bladegps
```

---

## Layout

```
C:\github\BladeGNSS\
  run_bladegps.sh        launcher (reads the config, runs bladeGPS; Linux + Git Bash)
  bladegps.conf          all runtime parameters
  README.md              this file
  SRC\
    bladegps.exe         real-time generator/transmitter (+ runtime DLLs)
    brdc3310.26n         GPS broadcast ephemeris (RINEX 2)
    gps-sdr-sim.exe      offline IQ-file generator (optional)
    _bladegps_src\       patched bladeGPS source
```

# Similar projects & alternatives

BladeGNSS (this repo) is built on top of **gps-sdr-sim** and **bladeGPS**. Below are
the main open-source projects in the same family — GNSS signal *generators* that
feed a software-defined radio — plus a couple of related tools. Most of them share
the same `gps-sdr-sim` core and mainly differ in **which SDR they target**, whether
they transmit **in real time** or only to a file, and **how many constellations**
they support.

## At a glance

| Project | Hardware | Real-time? | Constellations |
|---------|----------|-----------|----------------|
| **▶ CAN TRANSMIT DIRECTLY (real-time to SDR)** | | | |
| **bladeGPS** (this) | bladeRF | ✅ yes | GPS L1 |
| [**bladeGPS**](https://github.com/osqzss/bladeGPS) (upstream) | bladeRF | ✅ yes | GPS L1 |
| [**multi-sdr-gps-sim**](https://github.com/Mictronics/multi-sdr-gps-sim) | HackRF, ADALM-Pluto | ✅ yes | GPS L1 |
| [**LimeGPS**](https://github.com/bkerler/LimeGPS) | LimeSDR | ✅ yes | GPS L1 |
| [**LimeGPSRemote**](https://github.com/tseiman/LimeGPSRemote) | LimeSDR | ✅ + HTTP control | GPS L1 |
| [**gps-sdr-sim-realtime**](https://github.com/shengbinzhou/gps-sdr-sim-realtime) | like base, but realtime | ✅ yes | GPS L1 |
| **Galileo-SDR-SIM** | HackRF / LimeSDR / USRP | ✅ yes | Galileo only |
| **⛔ CANNOT TRANSMIT BY ITSELF (file only, or a receiver)** | | | |
| [**gps-sdr-sim**](https://github.com/osqzss/gps-sdr-sim) (base) | file → any SDR (external player) | ❌ file only | GPS L1 |
| [**SignalSim**](https://github.com/ffnull/SignalSim) | file (IQ `.bin`) → HackRF / Pluto / USRP (external player) | ❌ file only (realtime on roadmap) | GPS (32 SV): L1CA/L1C/L2C/L5<br>BeiDou (63 SV): B1C/B1I/B2a/B2b/B3I<br>Galileo (36 SV): E1/E5a/E5b/E6<br>GLONASS (24 SV): G1/G2<br>Bands: L1/L2/L5, B1/B2/B3, E1/E5/E6, G1/G2<br>QZSS/IRNSS reserved; some signals (L1P/L2P, E5 AltBOC…) need a commercial license |
| other forks ([Mictronics](https://github.com/Mictronics/gps-sdr-sim), [FrankBuss](https://github.com/FrankBuss/gps-sdr-sim), [dcaruso](https://github.com/dcaruso/gps-sdr-sim), [gps-sim](https://gitee.com/spdh/gps-sim)) | various | varies (mostly file) | GPS L1 |
| [**gnss-sdr**](https://github.com/gnss-sdr/gnss-sdr) | any SDR as RX input | — (a *receiver*, not a generator) | GPS + GLONASS + Galileo + BeiDou (decodes, does not transmit) |