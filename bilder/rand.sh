#!/bin/bash
# Maus ganz am oberen Rand, waehrend eine Meldung steht: erst das Release, dann der Stand aus dem Repo. Nur fuer frische Test-Macs.
exec bash "$(dirname "$0")/notch.sh" rand
