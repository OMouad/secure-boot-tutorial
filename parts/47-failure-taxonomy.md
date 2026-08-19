# Part 4.7 - failure taxonomy

Run:

```sh
run/47-failure-taxonomy.sh
```

The live taxonomy keeps each result tied to one source-built runtime input:

| Attack | Input | Expected result | Lesson |
| --- | --- | --- | --- |
| 1 | one byte changed in a signed FIT | `Bad Data Hash`, no kernel start | integrity |
| 2 | FIT signed by the attacker key | required-key refusal | authenticity |
| 3 | signed v1 after signed v2 | `ROLLBACK BLOCKED` | freshness |
| 4 | forged version metadata without re-signing | `Bad Data Hash` | freshness input must be authenticated |
| 5 | the unsigned legacy uImage | no-signature lane prints `Booting kernel from Legacy Image`, validates CRC, reaches `Loading Kernel Image`, reports `Device tree not found or missing FDT support`, and prints `Please RESET the board`; signed lane refuses because legacy support is disabled | parser/policy comparison |
| 6 | a valid prior environment state replayed after v2 | v1 can ratchet and boot | CRC is not replay protection |

## Attack 5: parser and policy comparison

Attack 5 deliberately uses the same `u-boot-nosign` binary as Part 1. Its boot command recognizes
the legacy container, prints `Booting kernel from Legacy Image`, validates its CRC, and reaches
`Loading Kernel Image`. Because the synthetic legacy input has no device tree, U-Boot reports
`Device tree not found or missing FDT support`, prints `Please RESET the board`, and the runner
times out without reaching `Starting kernel`.

The signed lane receives the identical input and refuses it because legacy image support is disabled.
This is a parser/configuration comparison, not FIT signature verification: the legacy input never
enters the FIT signature path. The runner also checks that no FIT hash-integrity diagnostic appears.

## Attacks 4 and 6: authenticated freshness state

Attack 4 shows why a version field inside the signature-covered script matters. Editing the version
changes the script hash, so the signed lane catches the edit before the freshness decision can be
laundered.

Attack 6 starts from a signed v2 boot, makes three scratch copies, and compares their outcomes. The
intact CRC-valid state refuses v1. A one-byte edit that leaves the CRC stale fails closed. Replacing
the state with the pristine valid prior blob lets signed v1 ratchet and boot, demonstrating replay
against mutable storage rather than a break in the FIT signature.

## #7: CVE-2020-10648 and explicit configuration selection

The runner's summary prints one non-attack note. The boot command names its FIT configuration
explicitly (`#conf-1`). Explicit selection is defense in depth for the default-configuration
selection vector described by CVE-2020-10648; it does not replace the upstream verifier fix. The
full rationale sits beside the boot command in `src/configs/frag-verify.config`.

Together these arms give one observed result for integrity, authenticity, freshness, parser policy,
and mutable storage. The read-only storage boundary and lower-stage design question are described
at their point of use in [Part 4.6](46-chain-and-immutable.md).

*Next: [Part 5 - From toy to real](05-toy-to-real.md).*
