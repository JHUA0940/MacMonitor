# Performance

`scripts/measure.sh` runs the signed Release app in six closed-panel configurations. The sampler in `scripts/measure.c` collects per-process CPU time, physical footprint, wakeups, and disk I/O. Each configuration warms up for five seconds. Output stays in the local `build.nosync/measurements/` directory.

To reproduce the samples, set `MACMONITOR_SIGN_IDENTITY` to a valid local signing identity and run:

```sh
./scripts/build.sh
./scripts/measure.sh 10
```

## Observed on 6 December 2026

An Apple M5 Pro running macOS 27.2.1 ran an Apple Development-signed Release built with Xcode 27.2. Each row covers 10 seconds after the warm-up. CPU is weighted by elapsed time and normalized to one logical core. Physical footprint uses decimal MB.

| Enabled modules | Mean CPU | Peak physical footprint | Interrupt wakes/s |
| --- | ---: | ---: | ---: |
| None | 0.000% | 15.98 MB | 0.50 |
| Network | 0.013% | 18.20 MB | 4.89 |
| CPU | 0.008% | 17.07 MB | 3.19 |
| Memory | 0.001% | 16.58 MB | 0.60 |
| Thermal state | 0.000% | 16.27 MB | 0.70 |
| All four | 0.017% | 20.01 MB | 5.18 |

The sampled intervals recorded zero process disk-I/O deltas. The end-of-run checks found no network sockets or child processes. Extended soak, startup spikes under load, and controlled network throughput remain separate checks in the [verification report](TEST_REPORT.md).
