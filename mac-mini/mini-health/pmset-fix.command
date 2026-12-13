#!/bin/bash
sudo pmset -a powernap 0 autorestart 1; pmset -g | egrep 'powernap|autorestart'; read -p 'Done, press Enter'
