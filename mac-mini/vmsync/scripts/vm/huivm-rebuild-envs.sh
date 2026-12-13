#!/bin/bash
# Rebuild HuiVM's x86 python envs as arm64 on HuiVM-Mac, same package versions (from staged dist-info / pipx metadata).
set -uo pipefail
S=/var/lib/huivm-sync/stage; exec >>/var/log/huivm-rebuild-envs.log 2>&1; echo "== $(date)"
req(){ ls -d "$1"/lib/python3*/site-packages/*.dist-info 2>/dev/null | sed -E 's#.*/##; s/\.dist-info$//; s/-([^-]+)$/==\1/' | grep -viE '^(pip|setuptools|wheel|pkg_resources)=='; }
for rel in angus/Scripts/venv angus/Scripts/SLM/myenv angus/Scripts/MVCleanUp/myenv angus/Grok/my_selenium_project/venv; do
  src="$S/home/$rel"; dst="/home/$rel"; [[ -d $src ]] || continue
  req "$src" > "/var/lib/huivm-sync/req-$(echo $rel | tr / _).txt"
  rm -rf "$dst"; sudo -u angus python3 -m venv "$dst"
  sudo -u angus "$dst/bin/pip" install -q -r "/var/lib/huivm-sync/req-$(echo $rel | tr / _).txt" && echo "ENV-OK $dst" || {
    echo "ENV-RETRY-unpinned $dst"; sed 's/==.*//' "/var/lib/huivm-sync/req-$(echo $rel | tr / _).txt" | sudo -u angus xargs "$dst/bin/pip" install -q && echo "ENV-OK-unpinned $dst" || echo "ENV-FAIL $dst"; }
done
pipxre(){ user=$1 home=$2
  for m in "$S/$3"/.local/share/pipx/venvs/*/pipx_metadata.json; do [[ -f $m ]] || continue
    spec=$(python3 -c 'import json,sys;d=json.load(open(sys.argv[1]))["main_package"];print(d.get("package_or_url") or d["package"])' "$m")
    ver=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["main_package"].get("package_version",""))' "$m")
    inc=$(python3 -c 'import json,sys;print("--include-deps" if json.load(open(sys.argv[1]))["main_package"].get("include_dependencies") else "")' "$m")
    sudo -u $user -H pipx install --force $inc "$spec${ver:+==$ver}" >/dev/null 2>&1 && echo "PIPX-OK $user $spec==$ver" || { sudo -u $user -H pipx install --force $inc "$spec" >/dev/null 2>&1 && echo "PIPX-OK-unpinned $user $spec" || echo "PIPX-FAIL $user $spec"; }
  done; }
pipxre angus /home/angus home/angus
pipxre root /root root
echo "== done $(date)"
