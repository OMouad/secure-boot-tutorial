# U-Boot source attribution

The Docker build acquires the Das U-Boot v2026.04 source archive from the pinned HTTPS URL, checks
its SHA-256 before extraction, validates the archive paths and expected root, extracts it, and checks
the Makefile version before building. The exact URL, digest, root, version, and recorded tag/commit
metadata are in `src/upstream/u-boot.env`. See the README's [Tutorial scope](../README.md#tutorial-scope)
for the acquisition and teaching boundary.

Das U-Boot is distributed under the GNU General Public License, version 2 or later.
The corresponding notice is retained in `gpl-2.0.txt`. Project-owned code, scripts, and
configuration are Apache-2.0 except the local U-Boot-context patch, which declares
GPL-2.0-or-later. The tutorial's lane fragments and one small board-header patch are applied
locally as part of the source build.
