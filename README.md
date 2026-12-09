# CODED MINER — $0.01 IS CODED

Public onboarding and launchers for mining Qubic with the CODED Mining Pool.

---

## 👁️🔥 Latest Release

The setup uses the **Latest** release. Start Mining shows availability for each operating system. When a package is updating, you can configure your worker and return for the download once it is ready.

---

## 🚀 Quick Start

Open [Start Mining](https://beta.codedonqubic.com/pool/onboarding), select your operating system, and enter your **public Qubic wallet identity** and a unique worker name for the machine. Keep your wallet seed and private key in your wallet app.

### Backend and threads

| Selection | Configuration |
| --- | --- |
| **Auto CPU** | Uses AVX512 when supported by the CPU and package, with AVX2 as the fallback. Auto threads use the available CPU threads minus one, with a minimum of one. |
| **Auto CPU + CUDA** | Updating. |
| **AVX512** | CPU-only mining with AVX512. |
| **AVX2** | CPU-only mining with AVX2. |
| **CUDA** | NVIDIA GPU-only mining. ✓ Ampere, ✓ Blackwell, Ada updating. |
| **Apple Silicon** | Uses CPU-only NEON. |

For CPU modes, leave threads on **Auto** or enter a manual CPU thread count. The CUDA package manages its GPU workers.

---

## 🖥️ Windows

Download **CODED MINER.exe** or paste the generated command into **Command Prompt (cmd.exe)**. Keep the mining window open. To switch between launch methods, stop the first instance with **Ctrl+C** and let it shut down cleanly.

---

## 🍎 macOS (Apple Silicon)

Download **CODED MINER.app** or copy the generated command into Terminal. Keep the mining window open.

---

## 🐧 Linux

Download the Linux launcher or copy the generated command from Start Mining. Run one launcher per worker.

---

## 🐝 HiveOS Flight Sheet Setup

In HiveOS, open **Flight Sheet → Custom Miner → Expert Section** and use the values from Start Mining.

| Field | Value |
| --- | --- |
| Miner name | `coded-miner` |
| Installation URL | Copy the Latest archive URL from Start Mining |
| Hash algorithm | `----` |
| Wallet and worker template | `%WAL%-%WORKER_NAME%` |
| Pool URL | `pool.codedonqubic.com:7777` |
| Pass | Leave empty |
| Extra config arguments | Copy the JSON from Start Mining |

Auto CPU with automatic threads uses `{"amountOfThreads":0}`. For a manual CPU thread count, the Auto CPU JSON uses `{"amountOfThreads":8}` as an example for eight threads.

---

## 📡 Dashboard

Connect the same wallet in the [Mining Dashboard](https://beta.codedonqubic.com/pool/dashboard) to see your workers.

---

## Feedback

Keep the same wallet, worker name and persistent state when updating. If a change of mode is held for migration, keep the current configuration and report the error.

When reporting an issue, include the OS, package version, selected mode and relevant log lines. HiveOS logs are at `/var/log/miner/coded-miner/coded-miner.log`. On Windows and macOS, check the mining window. Share only the log lines needed to explain the issue.
