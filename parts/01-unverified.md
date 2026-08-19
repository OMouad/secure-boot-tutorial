# Part 1 - Boot it, unverified (5 min)

**Goal:** establish the integrity-only baseline and watch control reach the payload.

```bash
run/01-boot-unverified.sh
```

This boots `images/u-boot-nosign` - a U-Boot built without `CONFIG_FIT_SIGNATURE` - and hands it
an **unsigned** kernel FIT (`images/kernel-unsigned.itb`). Before booting, the runner uses
`mkimage -l` to show the input anatomy: the challenge has no listed `Sign algo:`, while a signed
canary does. This is structural FIT listing; U-Boot's runtime decision happens later.

**Expected (abbreviated):**

```
OpenSBI <your QEMU's version> ...
U-Boot 2026.04 ...
   Loading Kernel Image
Starting kernel ...
```

> **That first line is your QEMU's, not this repository's.** Flow A takes OpenSBI from QEMU's
> built-in `-bios`, so the banner tracks the emulator you installed. Nothing in `run/` asserts a
> particular OpenSBI banner. The `U-Boot 2026.04` line is this repository's artifact and does not
> vary. (`VERSIONS` records the QEMU versions observed for this tutorial.)

> **Expected observation:** the payload is a 16 KiB synthetic stub, so right after
> `Starting kernel ...` you will see `Unhandled exception: Illegal instruction` and `resetting`.
> That trace shows that U-Boot crossed the hand-off boundary for this input. The trap frame carries
> the evidence:
> ```
> EPC: 0000000088000000  ...  TVAL: 000000005f544253
> ```
> `TVAL` is the instruction word the CPU refused to decode, and `0x5f544253` is `"SBT_"` - the
> first four bytes of the stub payload, fetched as its first instruction. The fault proves control
> reached the payload's own bytes at their declared address, not merely that control left U-Boot;
> no payload instruction executed. `EPC` is the load address declared by the FIT.

The console's positive hand-off is the lesson. The structurally unsigned challenge reaches
`Starting kernel`, showing that this execution did not require a valid configuration signature
before hand-off. The FIT still carries hashes, so the baseline demonstrates integrity separately
from authenticity.

*Next: [Part 2 - Keys and signing](02-keys-and-signing.md).*
