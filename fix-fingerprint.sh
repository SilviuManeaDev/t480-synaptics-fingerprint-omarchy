#!/bin/bash
# Fix for Synaptics 06cb:009a "Metallica MIS" fingerprint reader (ThinkPad T480
# and similar) not being detected by Omarchy's fingerprint wizard.
#
# See README.md for background. This script covers everything that can be
# automated; it pauses where you need to physically touch the sensor.

set -e

SENSOR_ID="06cb:009a"

echo "Checking for sensor $SENSOR_ID..."
if ! lsusb | grep -qi "$SENSOR_ID"; then
  echo "Sensor $SENSOR_ID not found on this machine. This script is specific"
  echo "to that hardware ID — check 'lsusb | grep -i synaptics' and see the"
  echo "README before proceeding on different hardware."
  exit 1
fi
echo "Found it."

echo
echo "== Step 1: remove stock fprintd (conflicts with fprintd-clients-git) =="
if pacman -Q fprintd &>/dev/null; then
  sudo pacman -R fprintd
else
  echo "fprintd not installed, skipping."
fi

echo
echo "== Step 2: install driver stack from AUR =="
omarchy pkg aur add python-validity

echo
echo "== Step 3: start driver service and upload firmware =="
sudo systemctl enable --now python3-validity
sudo validity-sensors-firmware

echo
echo "== Step 4: confirm the sensor is now visible to fprintd =="
fprintd-list "$USER" || true

echo
echo "== Step 5: enroll your finger =="
echo "Keep moving your finger on the sensor until this completes."
sudo fprintd-enroll "$USER"

echo
echo "== Step 6: verify =="
echo "Touch the sensor again to verify the enrollment matches."
if ! fprintd-verify; then
  echo "First verify attempt didn't match (common) — trying once more..."
  fprintd-verify
fi

echo
echo "== Step 7: wire fingerprint auth into PAM (sudo, polkit, lock screen) =="
# Mirrors /usr/bin/omarchy-setup-security-fingerprint's setup_pam_config and
# setup_lock_fingerprint_pam, minus the package-install step that conflicts
# with fprintd-clients-git.

fprintd_gate="auth      [success=1 default=ignore] pam_exec.so quiet /usr/bin/omarchy-hw-laptop-closed"

if ! grep -q pam_fprintd.so /etc/pam.d/sudo; then
  sudo sed -i '1i auth      sufficient pam_fprintd.so' /etc/pam.d/sudo
fi
if ! grep -q 'omarchy-hw-laptop-closed' /etc/pam.d/sudo; then
  sudo sed -i "/pam_fprintd\.so/i $fprintd_gate" /etc/pam.d/sudo
fi

if [[ -f /etc/pam.d/polkit-1 ]]; then
  if ! grep -q 'pam_fprintd.so' /etc/pam.d/polkit-1; then
    sudo sed -i '1i auth      sufficient pam_fprintd.so' /etc/pam.d/polkit-1
  fi
  if ! grep -q 'omarchy-hw-laptop-closed' /etc/pam.d/polkit-1; then
    sudo sed -i "/pam_fprintd\.so/i $fprintd_gate" /etc/pam.d/polkit-1
  fi
else
  sudo tee /etc/pam.d/polkit-1 >/dev/null <<EOF
$fprintd_gate
auth      sufficient pam_fprintd.so
auth      required pam_unix.so

account   required pam_unix.so
password  required pam_unix.so
session   required pam_unix.so
EOF
fi

sudo tee /etc/pam.d/omarchy-lock-fingerprint >/dev/null <<'EOF'
#%PAM-1.0
auth       required                    pam_fprintd.so
account    include                     system-local-login
EOF

echo
echo "Done. Test with: sudo -k && sudo true"
echo "And lock screen with Super + Ctrl + L."
echo
echo "NOTE: Don't re-run 'omarchy setup security fingerprint' after this —"
echo "its package-install step will try to reinstall stock fprintd and"
echo "conflict with fprintd-clients-git. Use 'fprintd-enroll' directly to"
echo "add more fingers."
