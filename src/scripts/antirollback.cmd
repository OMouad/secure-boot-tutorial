# antirollback.cmd - the SIGNED counter script. Compiled into the kernel FIT as a
# signature-covered `type = "script"` subimage; run via `source` AFTER `bootm start #conf-1` has
# verified the config signature (which covers this script's hash). Every line here is authenticated.
#
# WHY THE SCRIPT LOADS THE COUNTER ITSELF: the bootcmd's own import is joined with `;`, so a
# missing/broken store leaves rollback_min UNSET and the boot proceeds - and a zero default would
# re-open every ratcheted version. The bootcmd import is ADVISORY; this signed load is the
# authoritative one, clearing the variable first so only its own import is validated.
#
# THE authenticated version is this baked-in setenv (NOT the decorative .its firmware-version):
setenv fw_version ${FWVER}

# --- 1. the counter store must be present, must import, and must actually carry a floor -----------
# Three distinct failures, three verdicts - one is silent:
#   store deleted     -> `fatload` FAILS
#   store CRC broken  -> `env import -c` FAILS (bad CRC)
#   floor is "+2"     -> import SUCCEEDS but the decimal-typed variable is DROPPED (flags type
#                        check), so only asking whether the floor arrived catches it.
env set rollback_min
if fatload virtio 1:1 0x83000000 uboot.env; then
  if env import -c 0x83000000 0x20000; then
    echo "Anti-rollback: counter store imported from virtio 1:1"
  else
    echo "ROLLBACK FAIL-CLOSED: counter store did not import (bad CRC) -- refusing to boot"
    reset
  fi
else
  echo "ROLLBACK FAIL-CLOSED: no counter store on virtio 1:1 -- refusing to boot"
  reset
fi
# The image is provisioned with rollback_min=0, so "imported cleanly but no floor" is not a first
# boot - it is a removed or rejected floor, and inventing a zero would replace it.
if test -z "${rollback_min}"; then
  echo "ROLLBACK FAIL-CLOSED: store imported but carries no usable rollback_min -- refusing to boot"
  reset
fi
# FAIL CLOSED on an unparsable floor: U-Boot `test` reads non-numeric operands as 0, so a stored
# "ab" would silently re-open every version. Defence in depth beside the import-time typing - a
# build without the env-flags list would carry the value through intact.
if test "${rollback_min}" != "0"; then
if test "${rollback_min}" -gt 0; then echo "Anti-rollback: floor ${rollback_min}"; else echo "ROLLBACK FAIL-CLOSED: stored counter ${rollback_min} is not a usable version -- refusing to boot"; reset; fi
fi

# --- 2. freshness: refuse an image older than the ratchet -- THE BRICK ----------------------------
if test ${fw_version} -lt ${rollback_min}; then
  echo "ROLLBACK BLOCKED: image v${fw_version} < counter v${rollback_min} -- device refuses to downgrade"
  reset
fi

# --- 3. ratchet forward, ONLY after the verify above, and COMMIT BEFORE bootm go (never returns) ---
# An unpersisted ratchet is not a ratchet; failing to write the floor forward is a refusal.
if test ${fw_version} -gt ${rollback_min}; then
  echo "Ratcheting anti-rollback counter: ${rollback_min} -> ${fw_version}"
  env set rollback_min ${fw_version}
  if env export -c -s 0x20000 0x83000000 rollback_min; then
    if fatwrite virtio 1:1 0x83000000 uboot.env 0x20000; then
      echo "Anti-rollback: counter committed at ${rollback_min}"
    else
      echo "ROLLBACK FAIL-CLOSED: counter ratchet could not be written to virtio 1:1 -- refusing to boot"
      reset
    fi
  else
    echo "ROLLBACK FAIL-CLOSED: counter ratchet could not be exported -- refusing to boot"
    reset
  fi
fi
echo "Anti-rollback OK: booting firmware v${fw_version} (counter=${rollback_min})"

# --- 4. hand over, one chained phase at a time ----------------------------------------------------
# LOAD before handing over: `bootm start` + `bootm go` alone omit BOOTM_STATE_LOADOS, transferring
# control to an address nothing wrote. Chained with && so a failed phase stops the boot; `bootm go`
# does not return on success, so reaching the next line means a phase refused.
# HONEST STATUS: this guard is defence in depth and has NOT been shown to change a verdict - every
# probed phase failure is refused upstream of it. Kept because falling through a failed phase is
# indefensible; do not cite it as demonstrated behaviour.
bootm loados && bootm ramdisk && bootm fdt && bootm go
echo "ROLLBACK FAIL-CLOSED: bootm handoff did not complete -- refusing to boot"
reset
