# FIT payload inputs

These source inputs make each experiment deterministic. `build-demo-images.sh` compiles
`dummy.dts`, stages the two 16 KiB payloads, and embeds them in freshly generated FIT and legacy
images.

| File | Size | Purpose |
|---|---:|---|
| `kernel-v1.bin` | 16384 bytes | v1 demonstration payload |
| `kernel-v2.bin` | 16384 bytes | v2 demonstration payload |
| `dummy.dts` | source | minimal device tree compiled during the build |

Both `.bin` payloads are plain ASCII rather than opaque machine code: each is exactly 512
repetitions of one 32-byte record, the 31 characters `SBT_DEMO_KERNEL_PAYLOAD_vN_0123` followed by
one newline, so `od -c` shows the complete content. The leading `SBT_` bytes are the
`TVAL: 000000005f544253` trap marker the runners assert after the hand-off.

The same two payloads are the reproducible input behind the image-selection, signature, tamper,
and anti-rollback observations. The authenticated anti-rollback script is generated
from `src/scripts/antirollback.cmd` for each firmware version during the build.
