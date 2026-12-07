# Sourced in an Arch Linux ARM container: pacman cannot set up its download sandbox or measure free space inside Docker.
sed -i -e '/^\[options\]/a DisableSandbox' -e 's/^CheckSpace/#CheckSpace/' /etc/pacman.conf
pacman-key --init >/dev/null 2>&1
pacman-key --populate archlinuxarm >/dev/null 2>&1
