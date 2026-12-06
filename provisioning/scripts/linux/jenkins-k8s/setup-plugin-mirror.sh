#!/usr/bin/env bash
# 让 Jenkins Web UI 的"可用插件"走国内镜像（默认链路会被 geo 重定向到不可达镜像）。
#
# 原理：Jenkins 启动阶段自身 Web 端口返回 503，Service/NodePort 也无端点，
#       所以任何"指向自己"的站点 URL 在启动时都拉不到。
#       正确做法是预置站点缓存 $JENKINS_HOME/updates/default.json（启动直接读缓存），
#       同时把 UpdateSite 指向 userContent 里的同一份文件，供后续定时刷新。
#
# 用法：在装有 kubectl 的机器上执行
#   ./setup-plugin-mirror.sh                 # 使用默认 context/namespace
#   KUBE_CONTEXT=vm-shared NS=infra-jenkins ./setup-plugin-mirror.sh

set -euo pipefail

KUBE_CONTEXT=${KUBE_CONTEXT:-vm-shared}
NS=${NS:-infra-jenkins}
POD=${POD:-jenkins-0}
CONTAINER=${CONTAINER:-jenkins}
MIRROR=${MIRROR:-https://mirrors.tuna.tsinghua.edu.cn/jenkins/plugins}
SITE_URL="http://127.0.0.1:8080/userContent/update-center.json"

TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT

echo "[1/5] 下载插件索引"
if ! curl -fsSL --retry 3 --max-time 60 https://updates.jenkins.io/update-center.json -o "$TMP/raw.json"; then
  echo "   官方源失败，改用 freedif 镜像"
  curl -fsSL --retry 3 --max-time 60 \
    https://mirror.freedif.org/jenkins/updates/current/update-center.json -o "$TMP/raw.json"
fi

echo "[2/5] 改写插件下载地址 -> $MIRROR"
python3 - "$TMP/raw.json" "$TMP/uc.json" "$MIRROR" <<'PY'
import json, sys
src, dst, mirror = sys.argv[1], sys.argv[2], sys.argv[3]
raw = open(src, encoding="utf-8").read().strip()
# 官方返回 JSONP: updateCenter.post({...})，缓存文件必须是纯 JSON
raw = raw[raw.index("{"):raw.rindex("}") + 1]
d = json.loads(raw)
d.pop("signature", None)          # 内容已改写，签名必然失效
d["connectionCheckUrl"] = "http://192.168.5.147:30083"   # 官方指向 Google，国内会挂
for p in d["plugins"].values():
    u = p.get("url", "")
    if u.startswith("https://updates.jenkins.io/download/plugins"):
        p["url"] = u.replace("https://updates.jenkins.io/download/plugins", mirror)
json.dump(d, open(dst, "w", encoding="utf-8"), separators=(",", ":"), ensure_ascii=False)
print("     plugins:", len(d["plugins"]), "size:", len(open(dst).read()))
PY

echo "[3/5] 写入缓存与 userContent"
kubectl exec "$POD" -n "$NS" --context "$KUBE_CONTEXT" -c "$CONTAINER" \
  -- sh -c 'mkdir -p /var/jenkins_home/userContent'
kubectl cp "$TMP/uc.json" "$NS/$POD:/var/jenkins_home/updates/default.json" \
  -c "$CONTAINER" --context "$KUBE_CONTEXT"
kubectl cp "$TMP/uc.json" "$NS/$POD:/var/jenkins_home/userContent/update-center.json" \
  -c "$CONTAINER" --context "$KUBE_CONTEXT"
kubectl exec "$POD" -n "$NS" --context "$KUBE_CONTEXT" -c "$CONTAINER" \
  -- sh -c 'chmod 644 /var/jenkins_home/updates/default.json /var/jenkins_home/userContent/update-center.json'

echo "[4/5] 指向 userContent（供定时刷新），重启 Pod 加载缓存"
kubectl exec "$POD" -n "$NS" --context "$KUBE_CONTEXT" -c "$CONTAINER" -- sh -c "
  [ -f /var/jenkins_home/hudson.model.UpdateCenter.xml ] && \
  cp -n /var/jenkins_home/hudson.model.UpdateCenter.xml /var/jenkins_home/hudson.model.UpdateCenter.xml.bak
  printf '%s\n' \"<?xml version='1.1' encoding='UTF-8'?>\" '<sites>' '  <site>' '    <id>default</id>' \
    '    <url>$SITE_URL</url>' '  </site>' '</sites>' > /var/jenkins_home/hudson.model.UpdateCenter.xml
"
kubectl delete pod "$POD" -n "$NS" --context "$KUBE_CONTEXT" --grace-period=20 >/dev/null 2>&1 || true
for _ in $(seq 1 50); do
  ready=$(kubectl get pod "$POD" -n "$NS" --context "$KUBE_CONTEXT" --no-headers 2>/dev/null | awk '{print $2}')
  [ "$ready" = "2/2" ] && break
  sleep 10
done

echo "[5/5] 验证"
kubectl get pod "$POD" -n "$NS" --context "$KUBE_CONTEXT" --no-headers
echo "在 Web UI 打开 Manage Jenkins -> Plugins -> Available，下载地址应指向 $MIRROR"
