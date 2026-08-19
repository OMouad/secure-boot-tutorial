# Part 2 - keys, signing, and key delivery

This Part is exercised by `run/02-keys-and-signing.sh` inside the Docker image. The image supplies
the source-built `mkimage`, OpenSSL, and the local payload and control-DTB inputs; acquisition details
are collected in the README's [Tutorial scope](../README.md#tutorial-scope).

## 1. Start with a fresh teaching key

The four files under [`keys/`](../keys/README.md) are public fixtures for the generated lanes. Read
that page before handling them; it explains how these fixtures support your experiment.

The runner creates a fresh RSA-2048 pair in scratch storage for this Part. It signs with that pair,
injects the public half into the control DTB, and keeps every generated file in the disposable
workspace.

## 2. A FIT is a signed configuration

The generated FITs contain a kernel payload, its hash, a configuration, and (for signed cases) an
RSA signature over the selected configuration and the nodes it names. `mkimage -l` reads that
structure; U-Boot makes the boot decision while loading the FIT with the control DTB.

The runner makes four comparisons:

1. the QEMU control DTB before and after injecting the fresh public key;
2. signed and unsigned FIT listings built from the same staged inputs;
3. the signed FIT booted with its matching fresh-key DTB; and
4. the same signed FIT booted with the generated comparison DTB carrying a different key.

Run/02 creates the signed and unsigned FITs for structural comparison, then boots only the signed
FIT with the matching and comparison DTBs. `run/03-enforce.sh` owns the generated unsigned,
wrong-key, and no-key runtime cases with the signed firmware; `run/04-tamper.sh` adds a one-byte
payload mutation so the hash path is visible separately.

## 3. Run the generated experiment

```sh
run/02-keys-and-signing.sh
```

The runner stages the `/incbin/` inputs, signs temporary FITs, boots the signed FIT with the matching
and comparison control DTBs, and reports those differential observations. It then checks that the
protected source and runtime trees retain their original paths, modes, and content.

> **Host prerequisites outside the container.** The supported execution environment is the
> Linux/amd64 Docker image; native execution is outside the support contract. Outside the
> container, this Part needs a runnable `mkimage` (resolved from `SBT_MKIMAGE`, then
> `images/mkimage`, then PATH) and `openssl` on PATH, and records an explicit skip without them.
> `images/mkimage` is a Linux x86-64 binary; on another architecture, build a host `mkimage` in
> the pinned U-Boot tree with `NO_PYTHON=1 make tools-only_defconfig` followed by
> `NO_PYTHON=1 make tools-only`, or point `SBT_MKIMAGE` at an existing build. The boot arms
> additionally need `dtc`, QEMU at or above the floor pinned in `VERSIONS`, and the standard host
> tools `run/lib.sh` checks (mtools plus common core utilities); a missing tool there is a fatal
> error rather than a skip.

## What you established

The experiment gives four concrete links to follow in the next Parts:

1. your fresh private key produced the FIT signature;
2. its public key reached the control FDT used by U-Boot;
3. the matching FIT verified and transferred control to the payload; and
4. a different key produced a refusal for the same FIT.

Together these observations connect key generation, key delivery, signature verification, and
runtime hand-off.
