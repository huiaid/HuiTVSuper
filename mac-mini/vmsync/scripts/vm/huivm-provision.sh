#!/bin/bash
# First build of HuiVM-Mac (run as root inside the VM once, after first push to /var/lib/huivm-sync/stage).
set -euo pipefail
S=/var/lib/huivm-sync/stage; exec > >(tee -a /var/log/huivm-provision.log) 2>&1
export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y --no-install-recommends cloud-guest-utils curl ffmpeg git language-pack-en language-pack-en-base \
  libfreetype-dev libjpeg-dev libpng-dev zlib1g-dev net-tools nfs-common node-playwright pipx \
  python3-bs4 python3-libtorrent python3-mutagen python3-numpy python3-pandas python3-pydub python3-requests \
  python3-venv python3-virtualenv python3-brotli python3-pip python3-dev build-essential rtorrent unzip vim yt-dlp \
  sysstat cron anacron rsync avahi-daemon libnss-mdns chromium-browser chromium-chromedriver
# pup: x86-64 on HuiVM; arm64 replacement needs approval (golang not on HuiVM list) - NOT installed
# /usr/local pip packages: reinstall same versions for arm64
ls -d $S/usr_local/lib/python3.12/dist-packages/*.dist-info | sed -E 's#.*/##; s/\.dist-info$//; s/-([^-]+)$/==\1/' > /root/huivm-usrlocal-pip.txt
pip3 install --break-system-packages -r /root/huivm-usrlocal-pip.txt || pip3 install --break-system-packages $(sed 's/==.*//' /root/huivm-usrlocal-pip.txt)
# venvs: recreate with same package versions (x86 wheels inside)
for cfg in $(find /home/angus /root -name pyvenv.cfg -not -path '*/pipx/*' -not -path '*/.cache/*'); do
  v=$(dirname "$cfg"); own=$(stat -c %U "$v")
  ls -d "$v"/lib/python3*/site-packages/*.dist-info 2>/dev/null | sed -E 's#.*/##; s/\.dist-info$//; s/-([^-]+)$/==\1/' | grep -viE '^(pip|setuptools|wheel)==' > "$v.requirements-huivm.txt"
  mv "$v" "$v.x86-orig"; sudo -u "$own" python3 -m venv "$v"
  sudo -u "$own" "$v/bin/pip" install -r "$v.requirements-huivm.txt" || echo "VENV-WARN $v"
done
sudo -u angus pipx reinstall-all || true; pipx reinstall-all || true
/usr/local/sbin/huivm-postsync
# final hardening for IT access: no root SSH (sshd drop-in), angus sudo password-gated (no NOPASSWD for angus)
