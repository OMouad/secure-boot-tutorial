# Part 4.6 - read-only first-stage storage

Run the implemented pflash experiment:

```sh
run/46-chain-and-immutable.sh
```

The pflash lane uses XIP, `TEXT_BASE=0x20000000`, rejects oversized input, and pads the accepted
raw image to exactly 32 MiB. QEMU receives it as a read-only pflash device. The runner boots a copy,
attempts a guest-side write, checks the guest-visible bytes, and hashes the host backing file after
the attempt.

The result establishes a guest write boundary: the running system cannot rewrite the pflash
medium. Read-only pflash is a storage model, not ROM, a trust anchor, or host replacement
protection. A product still pairs that storage boundary with an initial trust decision and a
recovery strategy.

## Flow B boundary

`FLOW-B-STATUS: NOT DEMONSTRATED; NO ENFORCEMENT VERDICT IS CLAIMED`

The source-only build has no SPL output. A verifying link below U-Boot proper would need a board
ROM/SPL configuration, key delivery into the SPL control device tree, board code that refuses a bad
verification, and negative arms that demonstrate the refusal. The fragment in
`src/configs/frag-spl-verify.config` is a reading exhibit; this Part grades the pflash storage
experiment and keeps the lower verification link as a design boundary.
