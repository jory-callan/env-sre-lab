#!/usr/bin/env bash
for h in 10 20 30 40;
  do
  ssh-keygen -R 192.168.5.$h;
  ssh-copy-id -f -i ~/.ssh/id_ed25519.pub root@192.168.5.$h;
done
