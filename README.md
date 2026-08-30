# ThinkPad T480 Fingerprint Reader on Omarchy

Fix for `omarchy setup security fingerprint` failing with `NoSuchDevice` on a
ThinkPad T480 (and likely T480s, X1 Carbon 6th gen, and other Lenovo models
from that generation) with a **Synaptics "Metallica MIS" (`06cb:009a`)**
touch fingerprint reader.

## Symptom

Running `omarchy setup security fingerprint` gets as far as asking you to
enroll a finger, then fails:

```
Let's setup your right index finger as the first fingerprint.
Keep moving the finger around on sensor until the process completes.

Impossible to enroll: GDBus.Error:net.reactivated.Fprint.Error.NoSuchDevice: No devices available

Enrollment failed. Please try again.
```

`fprintd-list "$USER"` also reports `No devices available`.

## Diagnosis

```
$ lsusb
Bus 001 Device 004: ID 06cb:009a Synaptics, Inc. Metallica MIS Touch Fingerprint Reader
```

This specific Synaptics sensor is **not supported by mainline `libfprint`**,
which is the only backend `fprintd` (and therefore Omarchy's fingerprint
wizard) ships. The device shows up on the USB bus, the kernel sees it, but
`libfprint` has no driver for it, so `fprintd` never finds a usable device.

## Fix

The [python-validity](https://github.com/uunicorn/python-validity) project
reverse-engineered these Synaptics/Validity "match-on-chip" sensors and
exposes them to `fprintd`'s D-Bus API through a companion daemon
(`open-fprintd`) and a patched client package (`fprintd-clients-git`) that
doesn't conflict with it. All three are on the AUR.

See [`fix-fingerprint.sh`](./fix-fingerprint.sh) for the full sequence, or
follow the steps below manually.

### 1. Install the driver stack

```bash
omarchy pkg aur add python-validity
```

`fprintd-clients-git` conflicts with the stock `fprintd` package (they both
ship `fprintd-enroll`, `pam_fprintd.so`, etc.), and pacman's conflict prompt
tends to default to "No" and abort mid-transaction when yay batches multiple
package installs. Avoid the whole mess by removing `fprintd` **first**:

```bash
sudo pacman -R fprintd
omarchy pkg aur add python-validity
```

### 2. Start the driver and upload firmware

```bash
sudo systemctl enable --now python3-validity
sudo validity-sensors-firmware
```

### 3. Confirm the sensor is now visible

```bash
fprintd-list "$USER"
# found 1 devices
# Device at /net/reactivated/Fprint/Device/0
```

### 4. Enroll and verify

```bash
sudo fprintd-enroll "$USER"
fprintd-verify
```

A `verify-no-match` result on the very first try is common (bad swipe) —
just run `fprintd-verify` again.

### 5. Wire it into PAM (sudo, polkit, lock screen)

Omarchy's own wizard does this automatically once enrollment succeeds, but
you can no longer run the wizard end-to-end (see caveat below), so do it
by hand — this is copied verbatim from
`/usr/bin/omarchy-setup-security-fingerprint`:

```bash
sudo sed -i '1i auth      sufficient pam_fprintd.so' /etc/pam.d/sudo
sudo sed -i "/pam_fprintd\.so/i auth      [success=1 default=ignore] pam_exec.so quiet /usr/bin/omarchy-hw-laptop-closed" /etc/pam.d/sudo

sudo tee /etc/pam.d/polkit-1 >/dev/null <<'EOF'
auth      [success=1 default=ignore] pam_exec.so quiet /usr/bin/omarchy-hw-laptop-closed
auth      sufficient pam_fprintd.so
auth      required pam_unix.so

account   required pam_unix.so
password  required pam_unix.so
session   required pam_unix.so
EOF

sudo tee /etc/pam.d/omarchy-lock-fingerprint >/dev/null <<'EOF'
#%PAM-1.0
auth       required                    pam_fprintd.so
account    include                     system-local-login
EOF
```

Skip the `polkit-1` block if that file already exists and already has
`pam_fprintd.so` in it — check first with `cat /etc/pam.d/polkit-1`.

### 6. Test it

```bash
sudo -k && sudo true          # should prompt for your finger
```

And lock the screen with **Super + Ctrl + L** — it should prompt for a
fingerprint there too, with your normal password still working as a
fallback.

## Caveat: the Omarchy wizard breaks after this

Once `fprintd-clients-git` replaces stock `fprintd`, re-running
`omarchy setup security fingerprint` will fail immediately:

```
:: fprintd-1.94.5-2 and fprintd-clients-git-1.90.1.r2.g54e56d6-10 are in conflict. Remove fprintd-clients-git? [y/N]
```

The wizard's package-install step (`omarchy-pkg-add libfprint fprintd
usbutils`) always wants stock `fprintd` back. Decline it (default), and
don't re-run the full wizard — use `fprintd-enroll` / `fprintd-delete`
directly if you need to enroll more fingers later, e.g.:

```bash
fprintd-enroll -f left-index-finger "$USER"
```

## Why not fix this in Omarchy itself?

`python-validity` is a third-party, community-maintained reverse-engineered
driver with its own open reliability issues on this exact hardware (see
[uunicorn/python-validity#231](https://github.com/uunicorn/python-validity/issues/231)).
Baking it into Omarchy's core fingerprint wizard as an automatic dependency
doesn't fit a curated, minimal-surface distro — it's a reasonable manual
workaround, not something that should silently happen on everyone's machine.

This is documented here for anyone who searches their exact hardware ID
after hitting the same `NoSuchDevice` error. See also the related threads
on the Omarchy repo:

- [Discussion #3980 — Fingerprint Support](https://github.com/basecamp/omarchy/discussions/3980)
- [Issue #2046 — Cannot Enroll Fingerprint – NoSuchDevice Error](https://github.com/basecamp/omarchy/issues/2046)

## Hardware this applies to

- Confirmed: Lenovo ThinkPad T480, `06cb:009a` "Synaptics Metallica MIS
  Touch Fingerprint Reader"
- Likely applicable: other Lenovo models from the same era shipping the same
  sensor (T480s, X1 Carbon 6th gen, X280, etc.) — check your ID with
  `lsusb | grep -i synaptics` first.

## References

- [python-validity](https://github.com/uunicorn/python-validity)
- [python-validity AUR package](https://aur.archlinux.org/packages/python-validity)
- [uunicorn/python-validity#231 — T480 (06cb:009a) issues](https://github.com/uunicorn/python-validity/issues/231)
- [basecamp/omarchy Discussion #3980 — Fingerprint Support](https://github.com/basecamp/omarchy/discussions/3980)
- [basecamp/omarchy Issue #2046 — Cannot Enroll Fingerprint – NoSuchDevice Error](https://github.com/basecamp/omarchy/issues/2046)
