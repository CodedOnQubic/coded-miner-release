# CODED MINER 1.0 — because $0.01 IS CODED

The official Qubic Miner for the CODED mining pool.

---

## 👁️🔥 Latest Release

* Latest packages are offered for Linux, Windows, Apple Silicon and HiveOS as they become available.
* Auto CPU prefers AVX512, then AVX2. Apple Silicon uses NEON.
* The EP243 Native2 packages target NVIDIA SM86, SM89 and SM120. Check availability for your channel before starting.

---

# 🚀 Quick Start

Open [Start Mining](https://codedonqubic.com/pool/onboarding) to check package availability and copy the setup for your operating system.

Replace:

```text
YOUR_QUBIC_WALLET
YOUR_WORKER_NAME
```

Use a public worker name for your machine, for example:

```text
Rig1
OfficePC
MacMini
WinAVX2
```

## Linux and Windows backend settings

The Miner App and Start Mining use the same five choices. Choose a channel and a backend, then use automatic or manual CPU threads. The launcher checks compatibility on the mining host.

| Backend | Linux | Windows | What runs |
| --- | --- | --- | --- |
| **Auto CPU** | Omit backend flags | `-Backend auto` | AVX512 if supported, then AVX2. CPU only. |
| **Auto CPU + CUDA** | `--backend=hybrid` | `-Backend hybrid` | AVX512 + CUDA if supported for hybrid mining, then AVX2 + CUDA. |
| **AVX512** | `-avx512` | `-Backend avx512` | AVX512 only. |
| **AVX2** | `-avx2` | `-Backend avx2` | AVX2 only. |
| **CUDA** | `-cuda` | `-Backend cuda` | NVIDIA GPU only. Omit CPU threads. |

**Auto CPU + CUDA** requires a compatible NVIDIA GPU and driver. The EP243 Windows launcher checks the hybrid instructions in the verified Native2 package. If AVX512 is available only for CPU mining, the launcher checks AVX2 for hybrid mining. If the GPU check or the detector fails, the miner stays stopped. Choose **Auto CPU** to mine without CUDA.

With **CPU threads** set to **Auto**, Start Mining and the Miner App use one fewer than the available logical CPUs for **Auto CPU**, **AVX512** and **AVX2**, limited to 1–1,024. A 32-thread host uses 31 CPU workers. If you call the Windows script directly with no thread count, the package may use all logical CPUs. Use the generated one-liner for the same setting as the app.

For manual CPU mining use 1–1,024 threads, subject to the host limit in the app. In hybrid mode the manual number selects **1–512 CPU threads**. The EP243 package supplies 512 additional CUDA workers. Leave the thread setting on Auto to use the package's hybrid default. The Windows package caps the default 24 CPU workers at the available CPU count. Existing saved layouts still require a compatible restart.

Existing scripts can also select explicit pairs. Use `-avx512 -cuda` or `-avx2 -cuda` on Linux and `-Backend avx512+cuda` or `-Backend avx2+cuda` on Windows. These choices require the specified CPU backend.

Check the selected channel for a compatible package before starting.

---

# 🖥️ Windows

* Press **Win + R**
* Type `cmd.exe`
* Paste the one-liner
* Set your own Qubic Wallet and worker name

## Auto Optimization Mode

This example requests one fewer than the available CPU threads, with a minimum of one. The Windows launcher selects Latest by default. Add `-Beta` to request the Beta channel.

```cmd
powershell -NoP -EP Bypass -C "[Net.ServicePointManager]::SecurityProtocol=3072;iwr -UseB https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.ps1 -OutFile $env:TEMP\r.ps1;& $env:TEMP\r.ps1 -Wallet YOUR_QUBIC_WALLET -Worker YOUR_WORKER_NAME -Backend auto -Threads ([Math]::Max(1,[Math]::Min(1024,[Environment]::ProcessorCount - 1)))"
```

## EP243 Beta · Auto CPU + CUDA

```cmd
powershell -NoP -EP Bypass -C "[Net.ServicePointManager]::SecurityProtocol=3072;iwr -UseB https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.ps1 -OutFile $env:TEMP\r.ps1;& $env:TEMP\r.ps1 -Wallet YOUR_QUBIC_WALLET -Worker YOUR_WORKER_NAME -Beta -Backend hybrid"
```

To select the CPU share manually, add `-Threads 15` after `-Backend hybrid` inside the quotes. Without a number, the starter passes the automatic setting to the package.

## Manual Mode

Force AVX2 and use 10 threads.

```cmd
powershell -NoP -EP Bypass -C "[Net.ServicePointManager]::SecurityProtocol=3072;iwr -UseB https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.ps1 -OutFile $env:TEMP\r.ps1;& $env:TEMP\r.ps1 -Wallet YOUR_QUBIC_WALLET -Worker YOUR_WORKER_NAME -Backend avx2 -Threads 10"
```

### Thread Control

Use `-Threads N` for a manual CPU count. When `-Threads` is omitted, the Windows runtime uses the existing compatible CPU layout or up to 1,024 logical CPUs on a fresh CPU-only start.

### Backend Control

See [Linux and Windows backend settings](#linux-and-windows-backend-settings) for all five options.

---

# 🍎 Mac ARM

For Apple Silicon.

* Open the Terminal app
* Paste the one-liner
* Set your own Qubic Wallet and worker name

## Auto Optimization Mode

```bash
WALLET=YOUR_QUBIC_WALLET WORKER=YOUR_WORKER_NAME bash -c "$(curl -fsSL https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.sh)" -- --latest --backend=neon
```

Threads are automatic by default. Add `--threads 8` to use eight CPU threads.

---

# 🐧 Linux

**EP243 desktop prerequisite** · The official installer must verify the archive and record its origin in a protected installation for the selected channel. A user-owned archive copy alone cannot start the miner. If the launcher reports `protected canonical published-install ancestry`, keep the existing miner state and wait for the compatible desktop installer.

* Open a terminal
* Paste the one-liner
* Set your own Qubic Wallet and worker name

## Auto Optimization Mode

Auto CPU uses the available CPU threads minus one, with a minimum of one.

```bash
WALLET=YOUR_QUBIC_WALLET WORKER=YOUR_WORKER_NAME bash -c "$(curl -fsSL https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.sh)" -- --latest --threads "$(nproc 2>/dev/null | awk '{ n=$1-1; print (n < 1 ? 1 : (n > 1024 ? 1024 : n)); found=1 } END { if (!found) print 1 }')"
```

## EP243 Beta · Auto CPU + CUDA

```bash
WALLET=YOUR_QUBIC_WALLET WORKER=YOUR_WORKER_NAME bash -c "$(curl -fsSL https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.sh)" -- --beta --backend=hybrid
```

Use the equals sign in `--backend=hybrid`. To select the CPU share manually, append `--threads 15`. Replace `--beta` with `--latest` when the corresponding package is available on Latest.

## Manual Mode

Optional backend and thread control.

Example: force AVX2 and use 10 threads.

```bash
WALLET=YOUR_QUBIC_WALLET WORKER=YOUR_WORKER_NAME bash -c "$(curl -fsSL https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.sh)" -- --latest -avx2 --threads 10
```

### Thread Control

Use `--threads N` for a manual CPU count. Omit the option for automatic selection.

### Backend Control

See [Linux and Windows backend settings](#linux-and-windows-backend-settings) for all five options.

---

# 🐝 HiveOS Flight Sheet Setup

HiveOS → **Flight Sheet** → **Custom Miner** → **Expert Section**

Use the following values:

| Field                      | Value                                                                                                    |
| -------------------------- | -------------------------------------------------------------------------------------------------------- |
| Miner name                 | `coded-miner`                                                                                            |
| Installation URL           | Copy the Latest archive URL from [Start Mining](https://codedonqubic.com/pool/onboarding) |
| Hash algorithm             | `----`                                                                                                   |
| Wallet and worker template | `%WAL%-%WORKER_NAME%`                                                                                    |
| Pool URL                   | `pool.codedonqubic.com:7777`                                                                             |
| Pass                       | leave empty                                                                                              |
| Extra config arguments     | `{"amountOfThreads":0}` for Auto CPU, or copy your selected configuration from Start Mining |

## Thread Control in HiveOS

```json
{"amountOfThreads":32}
```

| Value | Behavior                             |
| ----- | ------------------------------------ |
| `0`   | Auto detect: all CPU threads minus 1, minimum one |
| `4`   | Use 4 threads                        |
| `16`  | Use 16 threads                       |
| `32`  | Use 32 threads                       |

## Backend Control in HiveOS

```json
{"backend":"avx2","amountOfThreads":16}
```

```json
{"backend":"avx512","amountOfThreads":16}
```

```json
{"backend":"cuda"}
```

| Value    | Behavior                            |
| -------- | ----------------------------------- |
| Omit `backend` | Auto CPU: AVX512 → AVX2                         |
| `avx512`       | Force AVX512 if supported                       |
| `avx2`         | Force AVX2 if supported                         |
| `cuda`         | CUDA only. Omit `amountOfThreads` for this mode. |

---

# 📡 Dashboard

Connect the same wallet in the [Dashboard](https://codedonqubic.com/pool/dashboard) to see your workers:

* Worker name
* Status
* Throughput (IT/s)
* Solutions

👉 [Mining Pool](https://codedonqubic.com/pool)

---

# Feedback

Report issues, bugs, or performance results.
