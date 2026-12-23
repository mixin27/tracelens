# M0 feasibility probes

Throwaway programs that answer the M0 questions in
[docs/adr/0005-m0-findings.md](../docs/adr/0005-m0-findings.md). They are
**not** part of the workspace and are not published. Each one was created with
`dart create -t console` and uses synthetic data only.

| Probe | Run |
|---|---|
| `probe_drift` | `cd probe_drift && dart run` |
| `probe_sqflite` | `cd probe_sqflite && dart run` |
| `probe_vm_extension` | `cd probe_vm_extension && dart run --enable-vm-service=0 bin/probe_vm_extension.dart` |
| `probe_release_guard` | `cd probe_release_guard && dart run`, then `dart compile exe bin/probe_release_guard.dart -o build/guard && ./build/guard` |

Delete this folder once M1 has replaced the probes with real tests.
