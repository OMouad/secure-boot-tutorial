# Security

This repository teaches verified-boot decisions with source-built QEMU inputs. The committed
credentials are public fixtures; their handling guidance is in [`keys/README.md`](keys/README.md).

## Scope

The demonstrations cover one U-Boot-proper FIT verification link, a mutable freshness model, and a
read-only pflash storage model. The README's [Tutorial scope](README.md#tutorial-scope) collects the
acquisition, platform, and teaching boundaries so this file can focus on reporting.

## Known upstream advisories

As of 2026-08-15, the pinned U-Boot v2026.04 is affected by six published FIT-verification flaws,
Binarly BRLY-2026-037 through BRLY-2026-042 (no CVE assigned to any of the six at that date). All
are reachable while U-Boot parses an untrusted image before its signature check; two enable memory
corruption and four are denial-of-service. Upstream merged the fixes on 2026-06-12; v2026.07
shipped without them, and v2026.10 is the first version due to carry them. Two adjacent
identifiers are distinct from the six and easily conflated with them: CVE-2026-46728 names a FIT
verification bypass affecting U-Boot before 2026.04, so the pinned version already carries its
fix, and BRLY-2026-044 (disclosed 2026-08-06) concerns FIT loading in the SPL, for which this
tutorial's builds produce no output. The labs run offline in the hardened container
against locally generated inputs, so this exposure is part of the lesson rather than an attack
surface here; still, treat the pin as an affected version when reusing any part of this
configuration, and consult the upstream advisories for remediation.

## Reporting

For a non-sensitive defect in a script, configuration, source claim, or demonstration, use the
associated issue tracker when one is available. Keep reports privacy-safe: include the source
revision, command, runner, and relevant output, while omitting credentials, personal data, and
other sensitive material.

This standalone tutorial does not designate a private tutorial disclosure channel. For an
embargoed U-Boot or dependency vulnerability, use that upstream project's security process and
advisories. The source pin and attribution help identify the dependency version; the upstream
maintainers coordinate dependency vulnerability response.
