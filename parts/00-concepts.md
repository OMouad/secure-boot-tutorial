# Part 0 - Concepts (5 min)

*No commands here. This Part gives you the mental model; every later Part lets you build and
observe one piece with your own hands.*

## Secure boot as an evidence-producing chain

Secure boot turns trust assumptions into enforced verification links. Open source makes those links
inspectable; the experiments in this tutorial supply console evidence for how the links behave. Read
the source, build the inputs, and compare a successful hand-off with its deliberately different
counterparts.

A **chain of trust** is a sequence of stages where each stage verifies the next *before* handing
control to it. Every link checks the one below it, so trust is transitive: when the first link is
trusted and each following link verifies the next, the whole chain has a reasoned basis.

The **root of trust** is the initially trusted set: hardware behaviour, code, key or policy
material, and lifecycle state that nothing earlier in the boot process vouches for. It therefore has
to be trustworthy by construction. A mask-programmed boot ROM is a common part of that set, while
real roots can also combine ROM code with OTP/eFuse key hashes or policy, lifecycle state, and
hardware enforcement. Their common property is that later, less-trusted code cannot substitute the
basis on which verification begins. Immutable verifier code is often mask ROM and an authentic key
or key digest may live in ROM, OTP/eFuse, or another protected store; boot policy and hardware
lifecycle enforcement are separate properties.

On the RISC-V machine we emulate (`qemu-system-riscv64 -M virt`), the boot chain is:

```
  <------------------( M-mode )------------------><----------( S-mode )---------->
  +---------------------+     +-----------------+     +-----------------+     +--------+
  | QEMU built-in       |--?->| OpenSBI         |--?->| U-Boot proper   |--V->| kernel |
  | reset vector        |     | (fw_dynamic)    |     | (verifies FIT)  |     | (FIT)  |
  +---------------------+     +-----------------+     +-----------------+     +--------+
                                                            |
       --?->  UNVERIFIED hand-off                   signature check on the
       --V->  verified, and refused on failure      signed FIT configuration
```

Read the arrows before you read anything else. **One of the three is a verification link.** The
other two are hand-offs that check nothing: this deliberately gives you a short chain whose one
enforced link is easy to isolate. [Part 4.6](46-chain-and-immutable.md) explains the additional
lower-stage link a product could add, while the lab measures its read-only storage model.

QEMU supplies no factory ROM or OTP, so this lab uses a host-provisioned public-key trust anchor
delivered through the control FDT. The signature check is real; authentic anchor provisioning is a
separate design question for a product.

### Four things that are not the same thing

Keep these four apart and the rest of the tutorial reads correctly:

| | What it is | Where in this repo | Is it a trust anchor? |
|---|---|---|---|
| **Trust anchor** | the public key material a verifier checks against, delivered authentically and resistant to substitution by the code being checked | the public modulus in the control FDT - **host-provisioned through QEMU's `-dtb`**, so this toy uses an explicit lab delivery assumption | this is the only one that is |
| **Enforced verification link** | a stage that checks the next stage's signature and refuses to proceed on failure | **exactly one**: U-Boot proper → the kernel FIT (Parts 3, 4). Nothing verifies U-Boot itself here | no - it *uses* an anchor |
| **Immutable storage** | a medium the running system cannot rewrite | read-only pflash (Part 4.6) | no - it is a property of a *medium* |
| **Protected freshness state** | a monotonic value saying "nothing older than this may run", kept where the running system cannot lower it | `rollback_min` (Part 4.5) - in this toy it is a file, so the protection step remains a product addition | no - freshness is not authenticity |

The last distinction matters most often. **A rollback counter is not a trust anchor.** It answers
"is this version fresh enough?", while a signature check answers "is this image authentic?" Part
4.5 shows the freshness half and its storage model; it depends on the anchor rather than becoming
one.

The one-line summary of Flow A, the flow you will run: **one enforced verification link, whose
anchor is host-provisioned through QEMU, plus a separate read-only storage model and a separate
model of freshness state.** Part 5 maps these models to the evidence a real device adds.

## Three verbs: measure, verify, protect

Secure boot is built from three distinct operations that are useful to separate:

- **Measure** - compute a hash of a stage and *record* it (for example into a TPM). Measuring tells
  you *what* ran; it is the basis of attestation.
- **Verify** - check a stage's signature against a trusted public key *before* running it, then
  refuse to proceed if it fails. This is what Parts 2-4 build.
- **Protect** - keep the private signing key off the device; deliver the public verification key
  authentically; and keep anti-rollback state where the running system cannot lower it.

This tutorial focuses on **verify**, with **protect** as the recurring design question and
**measure** noted where it belongs (Part 5).

## The differential that proves signature enforcement

A signed **FIT** image carries both cryptographic **signatures** and plain **hashes**. If you corrupt
the payload, the hash check catches it even when signature verification is disabled. That observation
proves integrity checking; it does not isolate the signature policy.

The decisive test is differential: use an image with perfectly valid hashes but no valid signature
(unsigned or signed by the wrong key), then run it with the trusted key present and with that key
removed. A refusal with the key present and a contrasting result with the key removed show that the
key participates in the boot decision. Part 3 runs this discriminator. The Docker build prepares
and structurally validates its input set; the runner supplies the boot-time verdicts.

At every green result, ask what changed between the accepted and refused inputs. That habit turns a
console trace into evidence rather than a generic success message.

---

*Next: [Part 1 - Boot it, unverified](01-unverified.md). A machine that trusts every input.*
