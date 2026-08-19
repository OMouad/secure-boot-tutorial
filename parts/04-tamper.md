# Part 4 - tamper with a valid FIT

Run:

```sh
run/04-tamper.sh
```

The runner copies the generated development-signed FIT into scratch storage and flips one byte in
the kernel payload. U-Boot recomputes the payload hash and compares the changed bytes with the
authenticated metadata, so the signed lane refuses the copy, reports the verification/reset path,
and never prints `Starting kernel`.

This is the integrity arm. A hash check can detect a damaged payload even when a signature policy is
absent; Part 3's wrong-key and unsigned differentials show that the required development key is
involved in the boot decision.

The source-built `mkimage` is available inside the image for FIT inspection and temporary
construction. All mutations happen on copies, leaving the generated inputs intact.

The result gives you a hash-to-payload observation to pair with the signature differential in
Part 3.
