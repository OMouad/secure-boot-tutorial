# Demonstration keys

These four files are the public teaching fixtures used by the local Docker build:

* `dev.key` and `dev.crt` are the development signing pair;
* `attacker.key` and `attacker.crt` create the wrong-key comparison.

The build stages exactly this set, checks the expected regular-file modes, and injects only the
development public key into the generated control device tree. Both `.key` files are public teaching
credentials. **Never reuse `dev.key` or `attacker.key` in a product, release, provisioning system, or trust store.**

For a fresh local experiment, make a disposable copy of the source, replace the development pair,
and rebuild. The resulting control DTB and FIT files are generated inputs for the experiments. The
build then creates and checks distinct keyless and development-key DTBs; the runners expose the
key-delivery differential in runtime behavior.
