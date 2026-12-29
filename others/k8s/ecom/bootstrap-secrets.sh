#!/usr/bin/env bash
# 在 ECS 上执行：创建命名空间，生成并创建 Secret（Secret 不进仓库）。
# 用法：bash ~/k8s/ecom/bootstrap-secrets.sh
# 凭据文件保存在 ~/ecom-secrets/（权限 600）；cloudflared token 需先放入 ~/ecom-secrets/cloudflared-token。
set -euo pipefail

export KUBECONFIG="${KUBECONFIG:-$HOME/.kube/config}"
umask 077
SECRETS_DIR="$HOME/ecom-secrets"
mkdir -p "$SECRETS_DIR"

gen() { { LC_ALL=C tr -dc 'A-Za-z0-9' < /dev/urandom || true; } | head -c "${1:-24}"; }
ensure() { [ -s "$1" ] || gen "${2:-24}" > "$1"; }
apply_secret() {
  local ns=$1 name=$2
  shift 2
  kubectl -n "$ns" create secret generic "$name" "$@" --dry-run=client -o yaml | kubectl apply -f -
}

echo "== namespaces =="
kubectl apply -f "$(dirname "$0")/00-namespaces.yaml"

echo "== postgres secrets =="
for n in a b c d; do
  f="$SECRETS_DIR/postgres-$n-password"
  ensure "$f"
  apply_secret ecom-db "postgres-$n-secret" --from-file=password="$f"
done

echo "== keycloak secret =="
f="$SECRETS_DIR/keycloak-admin-password"
ensure "$f"
apply_secret ecom-platform keycloak-secret \
  --from-file=admin-password="$f" \
  --from-file=db-password="$SECRETS_DIR/postgres-d-password"

echo "== grafana secret =="
f="$SECRETS_DIR/grafana-admin-password"
ensure "$f"
apply_secret ecom-platform grafana-secret --from-file=admin-password="$f"

echo "== seaweedfs s3 config =="
if [ ! -s "$SECRETS_DIR/seaweedfs-s3.json" ]; then
  ak=$(gen 20)
  sk=$(gen 40)
  printf '%s' "$ak" > "$SECRETS_DIR/seaweedfs-access-key"
  printf '%s' "$sk" > "$SECRETS_DIR/seaweedfs-secret-key"
  cat > "$SECRETS_DIR/seaweedfs-s3.json" <<EOF
{
  "identities": [
    {
      "name": "anonymous",
      "actions": ["Read:frontend", "Read:images"]
    },
    {
      "name": "ecom-backend",
      "credentials": [
        { "accessKey": "$ak", "secretKey": "$sk" }
      ],
      "actions": ["Read:frontend", "Write:frontend", "List:frontend", "Read:images", "Write:images", "List:images"]
    }
  ]
}
EOF
fi
apply_secret ecom-platform seaweedfs-s3 --from-file=s3.json="$SECRETS_DIR/seaweedfs-s3.json"

echo "== cloudflared token =="
if [ -s "$SECRETS_DIR/cloudflared-token" ]; then
  apply_secret ecom-platform cloudflared-token --from-file=token="$SECRETS_DIR/cloudflared-token"
else
  echo "跳过：未找到 $SECRETS_DIR/cloudflared-token"
fi

echo "== secrets =="
kubectl -n ecom-db get secret
kubectl -n ecom-platform get secret
echo "凭据文件保存在 $SECRETS_DIR（权限 600）"
