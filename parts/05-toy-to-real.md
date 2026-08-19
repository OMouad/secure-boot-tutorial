# Part 5 - from toy to real

This is a reading Part, not another lab. The source-built tutorial demonstrates one software
verification link, a storage model, and a mutable freshness model. This Part turns those
observations into the next product design questions.

## Evidence from the lab

* U-Boot proper verifies a FIT configuration against a public key delivered through the QEMU
  control device tree.
* The signed lane rejects unsigned, wrong-key, tampered, and stale inputs along the demonstrated
  paths. Its legacy image parser is disabled; the Part 4.7 legacy comparison is a parser/policy
  experiment rather than a FIT-signature rejection test.
* The nosign lane gives an integrity-only baseline for comparison.
* Read-only pflash models an unwritable medium; Part 4.6 records the guest and host read-back that
  make this storage property visible.
* `rollback_min` models a freshness policy in mutable FAT environment state; Part 4.5 shows the
  ratchet and the availability lockout that can follow it.

The source, Docker acquisition pin, build contract, generated-output contract, and seven runners
make these local claims inspectable. The two independent three-lane firmware builds compare their
exact five outputs, and the two complete 14-entry demo generations compare byte- and mode-for-byte;
those comparisons establish repeatability only for these outputs within the pinned environment. The
important outcome is the evidence map: a hash observation, a key differential, a freshness decision,
and a storage boundary each answer a different question.

## Extend the design

| Tutorial concept | Product addition to design | Typical evidence owner |
| --- | --- | --- |
| FIT signature verification | An immutable or authenticated root that delivers the key and resists replacement | silicon and platform integrator |
| Required configuration | A boot-path inventory showing every path verifies the exact configuration it executes | bootloader integrator |
| Legacy format disabled | Parser and recovery-path review demonstrating that alternate formats preserve policy | bootloader and system integrator |
| Read-only pflash model | An immutable first stage and a replacement/recovery strategy | silicon/platform owner |
| Mutable freshness counter | Monotonic, power-loss-safe, tamper-evident state protected from replay | silicon, storage, and update owners |
| Demonstration key | Production key generation, protection, rotation, revocation, and audit controls | product security owner |

Flow B is the lower-stage design question discussed in [Part 4.6](46-chain-and-immutable.md): an
SPL or ROM verifier needs its own key delivery, board policy, and negative verification evidence.
The executable experiment measures pflash while keeping that additional link explicit.

## Build the assurance case

An assurance case connects each requirement to an argument and evidence: resolved configuration,
source and tool provenance, negative tests, fault-injection results, review records, update and
recovery analysis, and the applicable safety/security process. "We used OpenSSL" or "the code is
open" names an input; the runner differentials and review evidence explain what the input did.

The conclusion is practical: a reader can inspect and locally rebuild the mechanism, observe
where each decision succeeds or refuses, and identify the product additions required before making a
stronger device claim.
