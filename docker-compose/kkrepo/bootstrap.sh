#!/usr/bin/env bash
# One-shot bootstrap for the kkrepo stack:
#   - initial Local/admin account
#   - anonymous read toggle
#   - default file blob store
#   - npm / PyPI / Maven hosted + proxy + group repositories (CN mirrors)
#   - cleanup policies for proxy caches (retention acts as a soft quota)
#   - a dedicated publisher account for pushes
# Idempotent: existing resources are reconciled.
# Run on the Docker host from this directory: ./bootstrap.sh
set -euo pipefail
cd "$(dirname "$0")"

# shellcheck disable=SC1091
set -a; . ./.env; set +a

BASE_URL="${KKREPO_URL:-http://127.0.0.1:${KKREPO_HTTP_PORT:-19090}}"
PUBLIC_URL="${KKREPO_PUBLIC_URL:-$BASE_URL}"
ADMIN_USER="${KKREPO_ADMIN_USER:-admin}"
ADMIN_PASS="${KKREPO_ADMIN_PASSWORD:-Admin123}"
BLOB_STORE="${KKREPO_BLOB_STORE:-default}"
BLOB_PATH="${KKREPO_BLOB_STORE_PATH:-default}"
NPM_REMOTE="${KKREPO_NPM_REMOTE_URL:-https://registry.npmmirror.com/}"
PYPI_REMOTE="${KKREPO_PYPI_REMOTE_URL:-https://mirrors.aliyun.com/pypi/}"
PYPI_INDEX_PATH="${KKREPO_PYPI_INDEX_PATH:-/simple}"
MAVEN_REMOTE="${KKREPO_MAVEN_REMOTE_URL:-https://maven.aliyun.com/repository/public}"
GRADLE_REMOTE="${KKREPO_GRADLE_REMOTE_URL:-https://maven.aliyun.com/repository/gradle-plugin}"
TTL="${KKREPO_PROXY_CACHE_TTL_MINUTES:-1440}"
RETAIN="${KKREPO_CLEANUP_RETAIN_COUNT:-5}"
MAX_AGE_DAYS="${KKREPO_CLEANUP_MAX_AGE_DAYS:-30}"
PUBLISHER_USER="${KKREPO_PUBLISHER_USER:-publisher}"
PUBLISHER_PASS="${KKREPO_PUBLISHER_PASSWORD:-Admin123}"
case "${KKREPO_ANONYMOUS_ACCESS:-false}" in
  true|1|yes) ANON=true ;;
  *) ANON=false ;;
esac

COOKIE_JAR="$(mktemp)"
HEADERS="$(mktemp)"
trap 'rm -f "$COOKIE_JAR" "$HEADERS"' EXIT

wait_ready() {
  for _ in $(seq 1 60); do
    if [[ "$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 \
        "$BASE_URL/internal/security/bootstrap" || true)" == "200" ]]; then
      return 0
    fi
    sleep 2
  done
  echo "[!] kkrepo not ready: $BASE_URL" >&2
  return 1
}

# The UI obtains its CSRF token from a 401 session probe, which still creates
# the SESSION cookie and exposes the token in X-Nexus-Plus-CSRF-Token.
open_session() {
  curl -sS -c "$COOKIE_JAR" -D "$HEADERS" -o /dev/null \
    "$BASE_URL/internal/security/session" || true
  CSRF_TOKEN="$(awk -F': ' 'tolower($1)=="x-nexus-plus-csrf-token" {print $2}' \
    "$HEADERS" | tr -d '\r' | tail -1)"
  if [[ -z "$CSRF_TOKEN" ]]; then
    echo "[!] failed to obtain a CSRF token from $BASE_URL" >&2
    exit 1
  fi
}

api() {
  curl -sS -b "$COOKIE_JAR" -c "$COOKIE_JAR" \
    -H "X-Nexus-Plus-CSRF-Token: $CSRF_TOKEN" "$@"
}

# api_json METHOD PATH JSON -> prints body, returns non-zero on non-2xx
api_json() {
  local method=$1 path=$2 body=$3 out code
  out="$(api -X "$method" "$BASE_URL$path" \
    -H 'Content-Type: application/json' -H 'Accept: application/json' \
    -d "$body" -w $'\n%{http_code}')"
  code="${out##*$'\n'}"
  out="${out%$'\n'*}"
  if [[ ! "$code" =~ ^2 ]]; then
    echo "[!] $method $path failed ($code): $out" >&2
    return 1
  fi
  printf '%s' "$out"
}

repo_exists() {
  [[ "$(api -o /dev/null -w '%{http_code}' "$BASE_URL/internal/repositories/$1")" == "200" ]]
}

repo_id() {
  api "$BASE_URL/internal/repositories" | grep -o "\"id\":[0-9]*,\"name\":\"$1\"" \
    | head -1 | sed -E 's/^"id":([0-9]+).*/\1/'
}

ensure_anonymous() {
  local current
  current="$(api "$BASE_URL/internal/security/anonymous")"
  if printf '%s' "$current" | grep -Eq "\"enabled\"[[:space:]]*:[[:space:]]*$ANON"; then
    echo "[i] anonymous reads already $ANON, skip"
    return
  fi
  api_json PUT /internal/security/anonymous "{\"enabled\":$ANON}" >/dev/null
  echo "[+] anonymous repository reads: $ANON"
}

ensure_blob_store() {
  local stores
  stores="$(api "$BASE_URL/internal/blob-stores")"
  if printf '%s' "$stores" | grep -Eq "\"name\"[[:space:]]*:[[:space:]]*\"$BLOB_STORE\""; then
    echo "[i] blob store '$BLOB_STORE' exists, skip"
    return
  fi
  api_json POST /internal/blob-stores \
    "{\"name\":\"$BLOB_STORE\",\"type\":\"file\",\"path\":\"$BLOB_PATH\"}" >/dev/null
  echo "[+] created blob store '$BLOB_STORE' (file, path '$BLOB_PATH')"
}

ensure_proxy_repo() {
  local name=$1 recipe=$2 remote=$3 extra=${4:-}
  local body="\"proxy\":{\"remoteUrl\":\"$remote\",\"contentMaxAgeMinutes\":$TTL,
    \"metadataMaxAgeMinutes\":$TTL,\"autoBlock\":true}$extra"
  if repo_exists "$name"; then
    api_json PUT "/internal/repositories/$name" "{$body}" >/dev/null
    echo "[i] repository '$name' exists, upstream reconciled -> $remote"
    return
  fi
  api_json POST /internal/repositories \
    "{\"name\":\"$name\",\"recipe\":\"$recipe\",\"online\":true,
      \"blobStoreName\":\"$BLOB_STORE\",\"strictContentTypeValidation\":false,$body}" >/dev/null
  echo "[+] created proxy repository '$name' -> $remote (cache TTL ${TTL}m)"
}

ensure_hosted_repo() {
  local name=$1 recipe=$2 hosted='{"writePolicy":"ALLOW_ONCE"'
  # Maven hosted repositories additionally require version and layout policy.
  [[ "$recipe" == maven2-* ]] && hosted="$hosted,\"versionPolicy\":\"MIXED\",\"layoutPolicy\":\"PERMISSIVE\""
  hosted="$hosted}"
  if repo_exists "$name"; then
    echo "[i] repository '$name' exists, skip"
    return
  fi
  api_json POST /internal/repositories \
    "{\"name\":\"$name\",\"recipe\":\"$recipe\",\"online\":true,
      \"blobStoreName\":\"$BLOB_STORE\",\"strictContentTypeValidation\":false,
      \"hosted\":$hosted}" >/dev/null
  echo "[+] created hosted repository '$name' (write policy ALLOW_ONCE)"
}

ensure_group_repo() {
  local name=$1 recipe=$2 members=$3
  if repo_exists "$name"; then
    api_json PUT "/internal/repositories/$name/members" \
      "{\"memberNames\":$members}" >/dev/null
    echo "[i] repository '$name' exists, members reconciled"
    return
  fi
  api_json POST /internal/repositories \
    "{\"name\":\"$name\",\"recipe\":\"$recipe\",\"online\":true,
      \"blobStoreName\":\"$BLOB_STORE\",\"strictContentTypeValidation\":false,
      \"group\":{\"memberNames\":$members}}" >/dev/null
  echo "[+] created group repository '$name' with members $members"
}

# Creates a policy, then flips the schedule on (new policies start PAUSED).
ensure_cleanup_policy() {
  local name=$1 format=$2 repos=$3
  if api "$BASE_URL/internal/cleanup/policies?limit=100" \
      | grep -q "\"name\":\"$name\""; then
    echo "[i] cleanup policy '$name' exists, skip"
    return
  fi
  local ids="" repo id
  for repo in $repos; do
    id="$(repo_id "$repo")"
    [[ -n "$id" ]] || { echo "[!] repository id not found: $repo" >&2; exit 1; }
    ids="${ids:+$ids,}$id"
  done
  # kkrepo 1.5.2 supports "keep newest N" only for some formats (Maven does,
  # npm/PyPI do not), so fall back to pure age-based expiry there.
  local criteria
  if [[ "$format" == "MAVEN2" ]]; then
    criteria="{\"retainCount\":$RETAIN,\"publishedOlderThanDays\":$MAX_AGE_DAYS}"
  else
    criteria="{\"publishedOlderThanDays\":$MAX_AGE_DAYS}"
  fi
  local body="{\"name\":\"$name\",\"format\":\"$format\",
    \"notes\":\"expire cached versions unused for ${MAX_AGE_DAYS}d\",
    \"criteria\":$criteria,
    \"repositoryIds\":[$ids],
    \"schedule\":{\"cronExpression\":\"0 0 2 * * ?\",\"timeZone\":\"Asia/Shanghai\",\"enabled\":true}}"
  local resp policy_id revision
  resp="$(api_json POST /internal/cleanup/policies "$body")"
  policy_id="$(printf '%s' "$resp" | sed -n 's/.*"policy":{"id":\([0-9][0-9]*\).*/\1/p' | head -1)"
  revision="$(printf '%s' "$resp" | grep -o '"revision":[0-9]*' | head -1 | cut -d: -f2)"
  api_json PUT "/internal/cleanup/policies/$policy_id" \
    "${body%?},\"revision\":$revision}" >/dev/null
  echo "[+] created cleanup policy '$name' (daily 02:00 Asia/Shanghai)"
}

ensure_publisher() {
  local privs=() fmt repo action priv_json roles_body user_body
  for entry in npm:npm-hosted npm:npm-proxy npm:npm-group \
               pypi:pypi-hosted pypi:pypi-proxy pypi:pypi-group \
               maven2:maven-hosted maven2:maven-proxy maven2:maven-group \
               maven2:gradle-plugin-proxy; do
    fmt="${entry%%:*}"
    repo="${entry#*:}"
    for action in browse read; do
      privs+=("nx-repository-view-$fmt-$repo-$action")
    done
    if [[ "$repo" == *-hosted ]]; then
      privs+=("nx-repository-view-$fmt-$repo-add" "nx-repository-view-$fmt-$repo-edit")
    fi
  done
  priv_json="$(printf '"%s",' "${privs[@]}")"
  priv_json="[${priv_json%,}]"
  roles_body="{\"roleId\":\"nx-publisher\",\"name\":\"Publisher\",
    \"description\":\"Read all mirrors and publish to hosted repositories\",
    \"privileges\":$priv_json}"
  if api "$BASE_URL/internal/security/roles" | grep -q '"roleId":"nx-publisher"'; then
    api_json PUT /internal/security/roles/nx-publisher "$roles_body" >/dev/null
    echo "[i] role 'nx-publisher' exists, privileges reconciled"
  else
    api_json POST /internal/security/roles "$roles_body" >/dev/null
    echo "[+] created role 'nx-publisher'"
  fi
  user_body="{\"source\":\"Local\",\"userId\":\"$PUBLISHER_USER\",
    \"firstName\":\"Publisher\",\"lastName\":\"User\",
    \"email\":\"$PUBLISHER_USER@example.invalid\",\"password\":\"$PUBLISHER_PASS\",
    \"status\":\"ACTIVE\",\"roles\":[\"nx-publisher\"]}"
  if api "$BASE_URL/internal/security/users?source=Local&userId=$PUBLISHER_USER" \
      | grep -q "\"userId\":\"$PUBLISHER_USER\""; then
    api_json PUT "/internal/security/users/Local/$PUBLISHER_USER" "$user_body" >/dev/null
    echo "[i] user 'Local/$PUBLISHER_USER' exists, password/roles reconciled"
  else
    api_json POST /internal/security/users "$user_body" >/dev/null
    echo "[+] created user 'Local/$PUBLISHER_USER'"
  fi
}

echo "[1/7] wait for kkrepo"
wait_ready

echo "[2/7] open session"
open_session

echo "[3/7] ensure initial admin"
status="$(curl -sS "$BASE_URL/internal/security/bootstrap")"
if printf '%s' "$status" | grep -Eq '"required"[[:space:]]*:[[:space:]]*true'; then
  api_json POST /internal/security/bootstrap/admin \
    "{\"password\":\"$ADMIN_PASS\",\"passwordConfirm\":\"$ADMIN_PASS\",\"anonymousAccessEnabled\":$ANON}" >/dev/null
  echo "[+] created Local/$ADMIN_USER"
else
  echo "[i] admin already initialized, skip"
fi

echo "[4/7] login as Local/$ADMIN_USER"
LOGIN_USER="$ADMIN_USER"
[[ "$LOGIN_USER" == */* ]] || LOGIN_USER="Local/$LOGIN_USER"
if ! api_json POST /internal/security/login \
    "{\"username\":\"$LOGIN_USER\",\"password\":\"$ADMIN_PASS\",\"returnTo\":\"/admin/\"}" >/dev/null; then
  echo "[!] login failed; if admin already existed, set KKREPO_ADMIN_PASSWORD in .env" >&2
  exit 1
fi

echo "[5/7] ensure anonymous read setting"
ensure_anonymous

echo "[6/7] ensure blob store, repositories and cleanup policies"
ensure_blob_store
ensure_hosted_repo npm-hosted npm-hosted
ensure_proxy_repo npm-proxy npm-proxy "$NPM_REMOTE"
ensure_group_repo npm-group npm-group '["npm-hosted","npm-proxy"]'
ensure_hosted_repo pypi-hosted pypi-hosted
ensure_proxy_repo pypi-proxy pypi-proxy "$PYPI_REMOTE" \
  ",\"pypi\":{\"indexPath\":\"$PYPI_INDEX_PATH\"}"
ensure_group_repo pypi-group pypi-group '["pypi-hosted","pypi-proxy"]'
ensure_hosted_repo maven-hosted maven2-hosted
ensure_proxy_repo maven-proxy maven2-proxy "$MAVEN_REMOTE"
ensure_proxy_repo gradle-plugin-proxy maven2-proxy "$GRADLE_REMOTE"
ensure_group_repo maven-group maven2-group \
  '["maven-hosted","maven-proxy","gradle-plugin-proxy"]'
ensure_cleanup_policy npm-cache-retention NPM "npm-proxy"
ensure_cleanup_policy pypi-cache-retention PYPI "pypi-proxy"
ensure_cleanup_policy maven-cache-retention MAVEN2 "maven-proxy gradle-plugin-proxy"

echo "[7/7] ensure publisher account"
ensure_publisher

echo
echo "[done] npm read (group):   $PUBLIC_URL/repository/npm-group/"
echo "[done] npm publish:        $PUBLIC_URL/repository/npm-hosted/"
echo "[done] pip index (group):  $PUBLIC_URL/repository/pypi-group${PYPI_INDEX_PATH}"
echo "[done] pip publish:        $PUBLIC_URL/repository/pypi-hosted/"
echo "[done] maven group:        $PUBLIC_URL/repository/maven-group/"
echo
echo "npm client:"
echo "  npm config set registry $PUBLIC_URL/repository/npm-group/"
echo "  npm login --auth-type=legacy --registry $PUBLIC_URL/repository/npm-hosted/"
echo "pip client:"
echo "  pip config set global.index-url $PUBLIC_URL/repository/pypi-group${PYPI_INDEX_PATH}"
echo "  twine upload --repository-url $PUBLIC_URL/repository/pypi-hosted/ dist/*"
echo "maven client (settings.xml mirror):"
echo "  <mirror><id>kkrepo</id><mirrorOf>*</mirrorOf>"
echo "    <url>$PUBLIC_URL/repository/maven-group/</url></mirror>"
echo "gradle client (repositories block):"
echo "  maven { url = uri(\"$PUBLIC_URL/repository/maven-group/\"); allowInsecureProtocol = true }"
echo
echo "[i] admin:     Local/$ADMIN_USER"
echo "[i] publisher: Local/$PUBLISHER_USER (password in .env)"
echo "[i] anonymous reads: $ANON. Cleanup expires cache older than ${MAX_AGE_DAYS}d"
echo "    daily at 02:00; Maven additionally keeps the newest $RETAIN versions."
