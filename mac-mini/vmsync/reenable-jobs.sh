#!/bin/bash
# /usr/local/sbin/huivm-reenable-jobs - undo huivm-disable-jobs (run as root by Angus only).
set -uo pipefail
sed -i -E 's/^#HUIVM-DISABLED# //' /var/spool/cron/crontabs/* /etc/crontab /etc/cron.d/* 2>/dev/null
for d in hourly daily weekly monthly; do grep "^cron-$d " /root/disabled-jobs.txt | awk '{print $2}' | xargs -r chmod a+x; done
grep '^timer ' /root/disabled-jobs.txt | awk '{print $2}' | xargs -r systemctl unmask
grep '^timer ' /root/disabled-jobs.txt | awk '{print $2}' | xargs -r systemctl enable --now
echo "re-enabled. NOTE: the next vmsync postsync will disable them again unless /var/lib/huivm-sync/KEEP-JOBS exists."
