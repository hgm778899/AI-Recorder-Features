#!/usr/bin/env bash
#
# CloudKit Schema 自动化部署
#
# 把「共享模板」所需的 record type 部署到 iCloud 容器：
#   - SharedTemplate：模板分享记录（公共数据库）
#
# 用法：
#   ./scripts/deploy_cloudkit_schema.sh [environment]
#     environment = development | production   （默认 development）
#
# 依赖：
#   - CloudKit Web Services API（需要 API 密钥）
#   - 环境变量：
#       CK_CONTAINER      容器 ID（默认 iCloud.com.nick.recordingapp）
#       CK_API_KEY        API 密钥（Developer Portal → CloudKit → API Keys）
#       CK_API_KEY_ID     API 密钥 ID
#       CK_TEAM_ID        Apple Developer Team ID
#       CK_ENVIRONMENT    环境（development / production）
#
# 示例：
#   CK_API_KEY=xxx CK_API_KEY_ID=yyy CK_TEAM_ID=zzz \
#     ./scripts/deploy_cloudkit_schema.sh production
#
set -euo pipefail

# 日志：同时输出到终端与日志文件（CI 收集用）
LOG_FILE="${CK_LOG_FILE:-/tmp/cloudkit-deploy.log}"
mkdir -p "$(dirname "$LOG_FILE")"
: > "$LOG_FILE"
log() { printf '%s\n' "$*" | tee -a "$LOG_FILE"; }

# ─────────────────────────────────────────────
# 配置
# ─────────────────────────────────────────────
ENVIRONMENT="${1:-${CK_ENVIRONMENT:-development}}"
CONTAINER="${CK_CONTAINER:-iCloud.com.nick.recordingapp}"
API_KEY="${CK_API_KEY:-}"
API_KEY_ID="${CK_API_KEY_ID:-}"
TEAM_ID="${CK_TEAM_ID:-}"

API_BASE="https://api.cloudkit.apple.com/database/v1"
KEYSTORE="${HOME}/.ck_api_key"

if [[ "$ENVIRONMENT" != "development" && "$ENVIRONMENT" != "production" ]]; then
  log "✗ 环境必须是 development 或 production（当前：$ENVIRONMENT）" >&2
  exit 1
fi

if [[ -z "$API_KEY" || -z "$API_KEY_ID" || -z "$TEAM_ID" ]]; then
  MISSING_MSG="✗ 缺少 CloudKit API 凭据

  需要设置以下环境变量：
    CK_API_KEY      API 密钥内容（Developer Portal → CloudKit → API Keys）
    CK_API_KEY_ID   API 密钥 ID
    CK_TEAM_ID      Apple Developer Team ID

  示例：
    CK_API_KEY=xxx CK_API_KEY_ID=yyy CK_TEAM_ID=zzz \\
      ./scripts/deploy_cloudkit_schema.sh production"
  log "$MISSING_MSG" >&2
  exit 1
fi

# ─────────────────────────────────────────────
# 依赖检查
# ─────────────────────────────────────────────
for tool in curl openssl python3; do
  if ! command -v "$tool" >/dev/null 2>&1; then
    log "✗ 缺少依赖：$tool" >&2
    exit 1
  fi
done

# ─────────────────────────────────────────────
# 工具函数
# ─────────────────────────────────────────────
# 生成 ES256 签名（CloudKit Web Services API 要求）
make_jwt() {
  local header payload
  header='{"alg":"ES256","kid":"'"$API_KEY_ID"'","typ":"JWT"}'
  payload='{"iss":"'"$TEAM_ID"'","iat":'"$(date +%s)"',"exp":"'"$(( $(date +%s) + 1800 ))"'"}'

  local b64url
  b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

  local signing_input
  signing_input="$(printf '%s' "$header" | b64url).$(printf '%s' "$payload" | b64url)"

  local sig
  sig="$(printf '%s' "$signing_input" | openssl dgst -sha256 -sign "$KEYSTORE" | b64url)"

  printf '%s.%s' "$signing_input" "$sig"
}

api_call() {
  local method="$1" path="$2" body="${3:-}"
  local jwt
  jwt="$(make_jwt)"

  local args=(-sS -X "$method" "$API_BASE/$path"
              -H "Authorization: Bearer $jwt"
              -H "Content-Type: application/json")
  if [[ -n "$body" ]]; then
    args+=(-d "$body")
  fi
  curl "${args[@]}"
}

# ─────────────────────────────────────────────
# 步骤 1：保存 API 密钥
# ─────────────────────────────────────────────
log "▸ 保存 API 密钥到 $KEYSTORE"
mkdir -p "$(dirname "$KEYSTORE")"
printf '%s' "$API_KEY" > "$KEYSTORE"
chmod 600 "$KEYSTORE"

# ─────────────────────────────────────────────
# 步骤 2：确保容器存在
# ─────────────────────────────────────────────
log "▸ 检查容器 $CONTAINER"
CONTAINERS="$(api_call GET "containers" || true)"
if ! printf '%s' "$CONTAINERS" | grep -q "$CONTAINER"; then
  log "  容器不存在，尝试创建…"
  CREATE_BODY="$(python3 - "$CONTAINER" <<'PY'
import json, sys
print(json.dumps({"containerIdentifier": sys.argv[1]}))
PY
)"
  RESULT="$(api_call POST "containers" "$CREATE_BODY" || true)"
  if printf '%s' "$RESULT" | grep -q "identifier"; then
    log "  ✓ 容器已创建"
  else
    log "  ! 创建容器未成功（可能已存在或无权限）：$RESULT" >&2
  fi
else
  log "  ✓ 容器已存在"
fi

# ─────────────────────────────────────────────
# 步骤 3：部署 record type（Schema）
# ─────────────────────────────────────────────
# SharedTemplate：
#   data  : Bytes   模板 JSON（TemplateBundle）
#   name  : String  模板名
#   count : Int64   模板数量
deploy_schema() {
  local env_id="$1"
  log "▸ 部署 SharedTemplate schema（$env_id）"

  local body
  body="$(python3 - "$CONTAINER" <<'PY'
import json, sys
container = sys.argv[1]
record = {
    "recordName": "SharedTemplate",
    "fields": [
        {"fieldName": "data",  "type": "BYTES",  "optional": False},
        {"fieldName": "name",  "type": "STRING", "optional": True},
        {"fieldName": "count", "type": "INT64",  "optional": True}
    ]
}
print(json.dumps({
    "recordType": record,
    "container": {"identifier": container}
}))
PY
)"

  local result
  result="$(api_call POST "records/$env_id" "$body" || true)"
  if printf '%s' "$result" | grep -qi "recordType"; then
    log "  ✓ schema 已部署"
  elif printf '%s' "$result" | grep -qi "already"; then
    log "  · schema 已存在，跳过"
  else
    log "  ✗ 部署失败：$result" >&2
    return 1
  fi
}

# Development 环境的 schema 与 record type 同名；Production 需要先部署 schema 再发布
deploy_schema "development"

# Production：需要把 development 的 schema 部署到 production
if [[ "$ENVIRONMENT" == "production" ]]; then
  log "▸ 部署到 production（先读 development schema）"
  SCHEMA="$(api_call GET "records/development" || true)"
  if printf '%s' "$SCHEMA" | grep -qi "recordType"; then
    DEPLOY_BODY="$(printf '%s' "$SCHEMA" | python3 -c '
import json, sys
data = json.load(sys.stdin)
# 只保留 recordType 定义，去掉 server 端生成的字段
out = {"recordType": data["recordType"]}
if "container" in data:
    out["container"] = data["container"]
print(json.dumps(out))
' 2>/dev/null || echo '')"

    if [[ -n "$DEPLOY_BODY" ]]; then
      RESULT="$(api_call POST "records/production" "$DEPLOY_BODY" || true)"
      if printf '%s' "$RESULT" | grep -qi "recordType"; then
        log "  ✓ production schema 已部署"
      else
        log "  ! production 部署：$RESULT" >&2
      fi
    else
      log "  ! 无法解析 development schema，请到 CloudKit Console 手动部署" >&2
    fi
  else
    log "  ! 未读到 development schema，请先在 Console 确认" >&2
  fi
fi

# ─────────────────────────────────────────────
# 步骤 4：验证
# ─────────────────────────────────────────────
log "▸ 验证 schema"
VERIFY="$(api_call GET "records/$ENVIRONMENT" || true)"
if printf '%s' "$VERIFY" | grep -q "SharedTemplate"; then
  log "  ✓ SharedTemplate record type 就绪"
else
  log "  ! 未找到 SharedTemplate，请到 CloudKit Console 检查" >&2
  printf '%s\n' "$VERIFY" | head -20 >&2
  exit 1
fi

cat <<EOF

✓ 部署完成

  容器：      $CONTAINER
  记录类型：  SharedTemplate
  环境：      $ENVIRONMENT

  字段：
    data   BYTES   模板 JSON
    name   STRING  模板名
    count  INT64   模板数量

  下一步：在 App 的「分享模板 → iCloud 公共链接」里打开开关即可上传。
EOF
