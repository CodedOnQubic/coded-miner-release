# EP244 Linux desktop receiver

This candidate handles the explicit App contract on Linux x86-64. The App chooses Beta or Latest and checks the signed launcher catalog and the public package digest. The installed receiver only stages the named public offer. The user process owns the running miner. A request to stage another generation leaves the active owner and its state in place.

## Prepare and install

1. On a clean checkout of this release commit, run `python3 -I -B runtime/desktop/prepare.py /path/to/coded-miner /path/to/new-payload` as a regular user. The producer reads the exact reviewed miner commit and compares the SHA-256 of every reader. Check the SHA-256 of the resulting `SHA256SUMS` against the independently reviewed release input.
2. On the managed Linux host, verify the installer separately. The host needs Python 3.10 or later, curl, systemd, and a local `coded-miner` group containing the intended user. The admin runs `bash runtime/desktop/install.sh /path/to/new-payload VERIFIED_MANIFEST_SHA256` for an initial install. It refuses to overwrite an existing receiver. No wallet or worker identity goes to the staging socket.
3. The socket accepts exactly the effective channel and a lowercase SHA-256. It fetches the fixed HTTPS offer, uses the verified download and installation reader and reopens the protected origin. Three already public JSON inputs become readable to the local user. They remain root-owned and read-only. Each generation lives in its own directory. A failed stage leaves the previous generation available.

## App handoff

The App uses `/bin/bash run.sh --stage-only --beta --expect-archive-sha256 HASH` or the equivalent with `--latest`. A successful stage writes one line beginning with `LINUX_STAGE_READY=`. Match all five JSON fields against the selected channel, archive, version, commit and installation path. The launch uses the same arguments without `--stage-only`, plus the chosen CPU, CUDA or hybrid flags and any CPU width. The App passes WALLET and WORKER in the private environment and uses its existing HOME. The default pool is fixed. No shell evaluates environment data from the package.

After verified child creation the owner writes one `LINUX_RUN_READY=` JSON line with the run ID, native PID, absolute log path, archive digest and channel. The App must bind the log to this session and its private worker directory, reject symlinks, and verify that the process is still alive. The line only confirms process creation. Count work only from authenticated native frames and server records.

For a switch, send TERM once to the owner PID. Wait for `LINUX_STOP_READY=bank`, exit zero and an empty process group. A cold stop with `LINUX_STOP_READY=cold` can confirm a manual stop before the first job. It never authorizes an automatic switch. On timeout, unknown status, mismatched progress, pending intent or any failure, preserve state and the prior package. No second process may take over. Launch only the previously selected digest after another public offer check.

## Isolated qualification

Use a disposable amd64 Linux environment under a separate test account. Block external miner and analytics traffic independently of the launcher. Allow authenticated HTTPS metadata and package reads for staging. The operator creates a protected `/run/coded-desktop-qualification` directory and a root-owned, read-only `scope.json` inside it. The canonical JSON contains `schema` equal to `coded.desktop.local-no-submit.v1`, the exact effective `channel`, `archive_sha256`, numeric `uid`, `source_commit`, `permitted` equal to `loopback-only` and `submit` equal to false. Use sorted keys, compact separators and one trailing LF.

Pass `--probe-no-submit` for the isolated session. A missing or mismatched scope blocks it. The owner uses a separate worker directory, requires submit disabled in the verified activation and forces loopback endpoints. A normal start is refused on this qualification host. A cold stop in this environment gives no evidence of live work or an update. Discard the isolated environment after verifying shutdown.

The installed readers in this revision cover EP244. A later Core profile needs a separately authenticated and tested receiver and a matching launcher before enabling automatic handoff.

## Release evidence still required

Run stage, start, stop and update in an assigned Linux environment. Test a revoked offer, one cold stop and an active bank stop against the exact release. Verify the approved worker, exclusive lease, effective CPU allocation, GPU identity where applicable, sidecar ownership, sustained work and Search handoff. The argument limit test only verifies CPU width selection. It does not measure auxiliary threads or qualify a total thread bound. The App release and starter catalog require separate approval evidence.
