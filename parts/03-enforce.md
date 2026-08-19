# Part 3 - enforce the signed configuration

Part 2 signed one FIT of your own and watched the same U-Boot lane accept it under your key and
refuse it under another. This Part widens that to the generated unsigned and wrong-key images, and
adds the control Part 2 does not run: the same images with the key removed. Run it inside the
Docker image:

```sh
run/03-enforce.sh
```

The signed lane is built from `qemu-riscv64_smode_defconfig`, the verification fragments, and the
source patch in `src/patches/0001-qemu-riscv-env-flags.patch`. The build contract checks the final
resolved Kconfig symbols and boot command, then separately checks the exact board-header string
`bootcmd:sr,rollback_min:dw` in the signed output. Legacy image support is disabled for this lane,
giving the tutorial one explicit signed FIT policy.

## The positive arm

With the generated development control DTB and a development-signed FIT, U-Boot validates the
configuration, loads the payload, and reaches the expected kernel marker. The control DTB supplies
the verification key before the boot decision begins.

## The negative arms

The runner boots temporary copies of three local outputs:

* an unsigned FIT whose payload hash is valid;
* a FIT signed by the attacker key; and
* the same inputs with a control DTB that contains no development key.

The development-key control DTB refuses the first two and prints the required failure/reset path.
The keyless control DTB provides the contrasting configuration result: without a delivered required
key, there is no signature policy to enforce. A keyless result therefore has a different meaning
from a successful verified hand-off.

The runner interprets exact console evidence. A refusal includes the verification failure and reset
behavior, while a successful arm includes the expected kernel marker.

## What this establishes

This Part establishes the U-Boot-proper → FIT verification link and its key-present differential.
The control DTB is a QEMU lab delivery input, so earlier hand-offs and anchor provisioning remain
separate design links. [Part 4.6](46-chain-and-immutable.md) places the read-only storage model at
its point of use, and Part 5 maps these links to product evidence.
