# Part 4.5 - anti-rollback and availability lockout

Anti-rollback adds a freshness decision to signature verification. Run the generated experiment
with:

```sh
run/45-rollback-brick.sh
```

The signed firmware carries the environment flags declared by the source patch:

```text
bootcmd:sr,rollback_min:dw
```

The local FAT environment starts with `rollback_min=0`. The runner boots a signed v1 FIT, then a
signed v2 FIT whose version advances the minimum and commits the new environment, and finally tries
v1 again. The last boot presents a valid signature and a stale version, so the freshness policy
refuses it. If no acceptable recovery path exists after a newer image is accepted, that policy
creates an availability lockout; this is the hazard shape the lab lets you inspect.

`rollback_min` is mutable FAT environment state. It models the freshness logic, while a product
would add hardware-backed, tamper-evident, replay-resistant storage such as a fuse, RPMB, or
TPM-NV counter. A raw edit damages the environment CRC and fails closed; replaying a valid prior
environment is a separate storage experiment in Part 4.7.

The source build creates the environment image deterministically with U-Boot's locally built
`mkenvimage` and a small FAT12 container. The generated file is a runtime input for the experiment.
