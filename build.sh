#!/usr/bin/env bash
# Build the altimit ISOs (GNOME and niri) into ./out. Needs an x86_64 machine with ~30 GB free disk.
# Add gnome or niri to build just one.
#   sudo ./build.sh          on Arch Linux
#   ./build.sh --docker      on any x86_64 Linux with Docker
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
work=$here/work  # on disk: /tmp is often a small RAM disk and the build needs ~20 GB

if [[ ${1:-} == --docker ]]; then
  exec docker run --rm --privileged -v "$here:/src" archlinux:latest /src/build.sh "${@:2}"
fi
variants=("$@"); (( $# )) || variants=(gnome niri)
for v in "${variants[@]}"; do [[ -d $here/variants/$v ]] || { echo "No such variant: $v" >&2; exit 1; }; done
[[ $EUID == 0 ]] || { echo "Run as root (sudo ./build.sh) or use ./build.sh --docker" >&2; exit 1; }

pacman -Syu --needed --noconfirm archiso grub git base-devel sudo nodejs npm
rm -rf "$work"; mkdir -p "$work/repo"
prof=$work/profile repo=$work/repo

# 1. Official baseline profile (boot loaders matching this archiso version) + our files on top.
cp -r /usr/share/archiso/configs/baseline "$prof"
rm -rf "$prof/airootfs"
cp -r "$here/profile/." "$prof"
sed -i -e 's|archisobasedir=%INSTALL_DIR%|& cow_spacesize=4G|' -e 's|Arch Linux|altimit|g' \
  "$prof"/efiboot/loader/entries/*.conf "$prof"/syslinux/*.cfg "$prof"/grub/*.cfg

# 2. AUR packages into a local repo (makepkg refuses to run as root).
id builder &> /dev/null || useradd -m builder
echo 'builder ALL=(ALL) NOPASSWD: /usr/bin/pacman' > /etc/sudoers.d/builder
chown builder "$repo"
while read -r pkg; do
  [[ -z $pkg || $pkg == \#* ]] && continue
  sudo -u builder bash -euc '
    cd ~ && rm -rf "$1" && git clone -q --depth 1 "https://aur.archlinux.org/$1.git" && cd "$1"
    for k in keys/pgp/*.asc; do [[ -f $k ]] && gpg -q --import "$k"; done
    for k in $(sed -n "s/^\s*validpgpkeys = //p" .SRCINFO); do
      gpg -q --list-keys "$k" &> /dev/null || gpg -q --keyserver hkps://keyserver.ubuntu.com --recv-keys "$k"
    done
    if [[ $1 == 1password ]]; then
      # Its group would take GID 1000, and its unlock policy would name the build user; both belong to ender.
      sed -i "s/groupadd \"/groupadd -g 1500 \"/" 1password.install
      sed -i "s/^\( *POLICY_OWNERS\)=.*/\1=unix-user:ender/" PKGBUILD
      grep -q "groupadd -g 1500" 1password.install && grep -q "POLICY_OWNERS=unix-user:ender" PKGBUILD
    elif [[ $1 == 1password-cli ]]; then
      sed -i "s/groupadd onepassword-cli/groupadd -g 1501 onepassword-cli/" 1password-cli.install
      grep -q "groupadd -g 1501" 1password-cli.install
    elif [[ $1 == claude-desktop ]]; then
      # Without the virtual machine for Cowork: it would need several GB of RAM and disk, and here disk is RAM.
      sed -i "s/^depends_x86_64=.*/depends_x86_64=()/; /^ *.virtiofsd.$/d" PKGBUILD
      ! grep -Eq "^depends_x86_64=.*qemu|^ *.virtiofsd.$" PKGBUILD
    fi
    makepkg -s --noconfirm --needed
    cp ./*.pkg.tar.zst "$2/"' _ "$pkg" "$repo"
done < "$here/aur-packages.txt"
repo-add -q "$repo/altimit.db.tar.gz" "$repo"/*.pkg.tar.zst
printf '\n[altimit]\nSigLevel = Optional TrustAll\nServer = file://%s\n' "$repo" >> "$prof/pacman.conf"

# 3. Claude Code and EAS CLI, baked into the read-only system.
npm install -g --allow-scripts=@anthropic-ai/claude-code --prefix "$prof/airootfs/usr/local" @anthropic-ai/claude-code eas-cli
# mkarchiso copies airootfs with modes reset and only restores paths listed in file_permissions,
# so list every executable npm installed (plus the command targets, which npm may leave 644).
for l in "$prof"/airootfs/usr/local/bin/*; do [[ -L $l ]] && chmod 755 "$(readlink -f "$l")"; done
find "$prof/airootfs/usr/local/lib/node_modules" -type f -perm /111 -printf '/usr/local/lib/node_modules/%P\n' |
  sed 's/.*/file_permissions+=(["&"]="0:0:755")/' >> "$prof/profiledef.sh"
# `yarn` goes through Corepack, so each project gets the version it pins (pnpm does this by itself).
# Added after the loop above: these links only resolve inside the ISO.
for c in yarn yarnpkg; do ln -s "/usr/lib/node_modules/corepack/dist/$c.js" "$prof/airootfs/usr/local/bin/$c"; done

# 4. Build each image: the shared profile with the variant's packages and files on top.
for v in "${variants[@]}"; do
  cp -r "$prof" "$prof-$v"
  cat "$here/variants/$v/packages" >> "$prof-$v/packages.x86_64"
  cp -r "$here/variants/$v/airootfs/." "$prof-$v/airootfs/"
  ALTIMIT_VARIANT=$v mkarchiso -v -r -w "$work/mkarchiso-$v" -o "$here/out" "$prof-$v"
done
chown -R --reference="$here" "$here/out"
rm -rf "$work"
ls -lh "$here"/out/*.iso
