# example
every single vm need install k3s

ip addr:
192.168.5.147
192.168.5.148
192.168.5.149
192.168.5.150

```bash
# no files
for ip in 192.168.5.147 192.168.5.148 192.168.5.149 192.168.5.150; do
  echo "===== $ip ====="
  ssh -o StrictHostKeyChecking=no root@$ip 'bash -s' < install-k3s.sh || { echo "$ip FAILED"; break; }
done

# has files
for ip in 192.168.5.147 192.168.5.148 192.168.5.149 192.168.5.150; do
  echo "===== $ip ====="
  scp -o StrictHostKeyChecking=no install-k3s.sh root@$ip:/root/install-k3s.sh || { echo "$ip SCP FAILED"; continue; }
  ssh -o StrictHostKeyChecking=no root@$ip 'bash /root/install-k3s.sh' || { echo "$ip RUN FAILED"; continue; }
done
```

or use scripts
```bash
#!/usr/bin/env bash
set -uo pipefail

SCRIPT="./install-k3s.sh"
IPS=(192.168.5.147 192.168.5.148 192.168.5.149 192.168.5.150)
REMOTE="/tmp/install-k3s.sh"
SSH_OPTS="-o StrictHostKeyChecking=no -o ConnectTimeout=5"

for ip in "${IPS[@]}"; do
  echo "===== $ip ====="
  if ! scp $SSH_OPTS "$SCRIPT" "root@$ip:$REMOTE"; then
    echo "[$ip] scp failed"; continue
  fi
  if ! ssh $SSH_OPTS "root@$ip" "bash $REMOTE"; then
    echo "[$ip] exec failed"; continue
  fi
  echo "[$ip] done"
done
```