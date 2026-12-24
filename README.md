# CODED MINER 1.0 — because $0.01 IS CODED

The official Qubic Miner for the CODED mining pool.

---

## 👁️🔥 Latest Release

* Latest packages are offered for Linux, Windows, Apple Silicon and HiveOS as they become available.
* Auto CPU prefers AVX512, then AVX2. Apple Silicon uses NEON.
* CUDA support: ✓ Ampere, ✓ Blackwell, Ada updating.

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

| Mode | Description |
| --- | --- |
| **Auto CPU** | CPU-only mining with automatic backend selection. |
| **Auto CPU + CUDA** | Hybrid mining with CPU and CUDA. |
| **AVX512** | CPU-only mining with AVX512. |
| **AVX2** | CPU-only mining with AVX2. |
| **CUDA** | NVIDIA GPU-only mining. |

Start Mining shows availability for each mode.

---

# 🖥️ Windows

* Press **Win + R**
* Type `cmd.exe`
* Paste the one-liner
* Set your own Qubic Wallet and worker name

## Auto Optimization Mode

Auto CPU uses the available CPU threads minus one, with a minimum of one. The Windows launcher selects Latest by default.

```cmd
powershell -NoP -EP Bypass -C "[Net.ServicePointManager]::SecurityProtocol=3072;iwr -UseB https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.ps1 -OutFile $env:TEMP\r.ps1;& $env:TEMP\r.ps1 -Wallet YOUR_QUBIC_WALLET -Worker YOUR_WORKER_NAME -Backend auto -Threads ([Math]::Max(1,[Math]::Min(1024,[Environment]::ProcessorCount - 1)))"
```

## Manual Mode

Optional backend and thread control.

Example: force AVX2 and use 10 threads.

```cmd
powershell -NoP -EP Bypass -C "[Net.ServicePointManager]::SecurityProtocol=3072;iwr -UseB https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.ps1 -OutFile $env:TEMP\r.ps1;& $env:TEMP\r.ps1 -Wallet YOUR_QUBIC_WALLET -Worker YOUR_WORKER_NAME -Backend avx2 -Threads 10"
```

## Optional Parameters

```text
-Backend auto|avx512|avx2|cuda
-Threads N
```

### Thread Control

| Value | Behavior                             |
| ----- | ------------------------------------ |
| Auto CPU example | Available CPU threads minus one |
| `-Threads 4`     | Use 4 CPU threads               |
| `-Threads 10`    | Use 10 CPU threads              |
| `-Threads 32`    | Use 32 CPU threads              |

### Backend Control

| Value     | Behavior                            |
| --------- | ----------------------------------- |
| `-Backend auto`   | Auto CPU: AVX512 → AVX2                 |
| `-Backend avx512` | Force AVX512 if supported               |
| `-Backend avx2`   | Force AVX2 if supported                 |
| `-Backend cuda`   | CUDA only. Omit `-Threads` for this mode. |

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

The x86-64 installer requires a root-owned installation. Use a root shell for the commands below. The launcher checks the selected channel every 60 seconds. A running Beta installation follows a confirmed global promotion to Latest even when both channels use the same archive. The new channel takes effect after a verified clean stop.

* Open a terminal
* Paste the one-liner
* Set your own Qubic Wallet and worker name

## Auto Optimization Mode

Auto CPU uses the available CPU threads minus one, with a minimum of one.

```bash
WALLET=YOUR_QUBIC_WALLET WORKER=YOUR_WORKER_NAME bash -c "$(curl -fsSL https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.sh)" -- --latest --threads "$(nproc 2>/dev/null | awk '{ n=$1-1; print (n < 1 ? 1 : (n > 1024 ? 1024 : n)); found=1 } END { if (!found) print 1 }')"
```

## Manual Mode

Optional backend and thread control.

Example: force AVX2 and use 10 threads.

```bash
WALLET=YOUR_QUBIC_WALLET WORKER=YOUR_WORKER_NAME bash -c "$(curl -fsSL https://raw.githubusercontent.com/CodedOnQubic/coded-miner-release/main/run.sh)" -- --latest -avx2 --threads 10
```

## Optional Parameters

```text
--latest
-avx512, -avx2 or -cuda
--threads N
```

### Thread Control

| Value | Behavior                             |
| ----- | ------------------------------------ |
| Auto CPU example | Available CPU threads minus one |
| `--threads 4`    | Use 4 CPU threads               |
| `--threads 10`   | Use 10 CPU threads              |
| `--threads 32`   | Use 32 CPU threads              |

### Backend Control

| Value     | Behavior                            |
| --------- | ----------------------------------- |
| No backend flag | Auto CPU: AVX512 → AVX2                  |
| `-avx512`       | Force AVX512 if supported                |
| `-avx2`         | Force AVX2 if supported                  |
| `-cuda`         | CUDA only. Omit `--threads` for this mode. |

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
