#!/usr/bin/env bash
# 在 ECS 上执行：把 site/ 下的静态文件上传到 SeaweedFS 的 frontend / images 桶。
# 用法：bash ~/k8s/ecom/site/upload.sh
# 桶如果是新建的，上传后需要重启网关：kubectl -n ecom-platform rollout restart deploy/seaweedfs
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config}"
DIR="$(cd "$(dirname "$0")" && pwd)"
AK=$(cat "$HOME/ecom-secrets/seaweedfs-access-key")
SK=$(cat "$HOME/ecom-secrets/seaweedfs-secret-key")

kubectl -n ecom-platform port-forward svc/seaweedfs 8333:8333 >/tmp/pf-s3.log 2>&1 &
PF=$!
trap 'kill "$PF" 2>/dev/null || true' EXIT
sleep 3

put() {
  local code
  code=$(curl -s -o /dev/null -w '%{http_code}' --aws-sigv4 "aws:amz:us-east-1:s3" --user "$AK:$SK" \
    -X PUT -H "Content-Type: $3" --data-binary "@$4" "http://localhost:8333/$1/$2")
  echo "$1/$2 -> $code"
}

put frontend index.html text/html "$DIR/index.html"
for f in "$DIR"/img/*.svg; do
  put images "$(basename "$f")" image/svg+xml "$f"
done
