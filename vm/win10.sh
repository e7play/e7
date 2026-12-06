#!/usr/bin/env bash
# Windows 10 LTSC eval VM for testing the e7 Windows build.
# First run: unattended install from ISO (a QEMU window opens on your desktop, ~15 min, hands-off).
# Later runs: boot the installed disk. Stop it with "Machine -> Power Down" in the GTK menu (ACPI shutdown) or
#   python3 vm/qmon.py mon system_powerdown      (the window has no close button on purpose)
# A QMP socket is exposed on ./win10-qmp.sock for scripting (vm/qmon.py: sendkey, screendump).
set -euo pipefail
cd "$(dirname "$0")"
ISO=win10-ltsc-eval.iso
DISK=win10.qcow2
UNATTEND=autounattend.iso
[ -s "$ISO" ] || { echo "missing $ISO (download still running?)"; exit 1; }
[ -f "$UNATTEND" ] || xorriso -as mkisofs -quiet -o "$UNATTEND" -volid UNATTEND -J -r autounattend.xml
[ -f "$DISK" ] || qemu-img create -f qcow2 "$DISK" 64G
if [ ! -f .installed ]; then
  BOOT="-boot d"
  INSTALL_CD="-device ich9-ahci,id=ahci1 -device ide-cd,bus=ahci1.0,drive=cd0 -drive id=cd0,if=none,format=raw,media=cdrom,file=$ISO"
  echo "First run: installing Windows. When the desktop appears, run:  touch $PWD/.installed"
else
  BOOT="-boot c"
  INSTALL_CD=""
fi
exec qemu-system-x86_64 \
  -enable-kvm -cpu host -m 3072 -smp 4 -rtc base=localtime \
  -device ich9-ahci,id=ahci0 -device ide-hd,bus=ahci0.0,drive=d0 -drive id=d0,if=none,format=qcow2,file=$DISK \
  $INSTALL_CD \
  -device ich9-ahci,id=ahci2 -device ide-cd,bus=ahci2.0,drive=cd1 -drive id=cd1,if=none,format=raw,media=cdrom,file=$UNATTEND \
  -device e1000e,netdev=n0 -netdev user,id=n0 \
  -device qemu-xhci -device usb-tablet \
  -display gtk,window-close=off \
  -qmp unix:win10-qmp.sock,server,nowait \
  $BOOT
