# Rewrites extlinux.conf with DEFAULT set to the label in `def`, and an "update" entry: the DuoDeck entry with the
# update installer as its initramfs. Used by duodeck-update and by the installer itself (busybox awk).
/^DEFAULT[ \t]/ { print "DEFAULT " def; next }
/^LABEL[ \t]/ { label = $2 }
label == "update" { next }
{ print }
label == "DuoDeck" && /^[ \t]*(LINUX|KERNEL|FDT|FDTDIR|APPEND)[ \t]/ { entry = entry $0 "\n" }
END {
  if (entry == "") exit 1
  printf "LABEL update\n%s  INITRD /update/initrd\n", entry
}
