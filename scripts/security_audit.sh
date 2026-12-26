#!/bin/zsh
set -euo pipefail

TARGET_DIR="${1:-.}"
cd "$TARGET_DIR"

FAIL=0
echo "=== OSS Preflight Security & Privacy Audit: $(pwd) ==="

echo "[1/5] Checking symlinks..."
SYMLINKS=$(find . -maxdepth 6 -not -path './.git/*' -not -path './build/*' -not -path './node_modules/*' -type l)
if [[ -n "$SYMLINKS" ]]; then
  echo "FAIL: Symlink(s) detected:"
  echo "$SYMLINKS"
  FAIL=1
else
  echo "PASS"
fi

echo "[2/5] Scanning files for personal/secret patterns..."
FILES=($(find . -type f \
  -not -path './.git/*' \
  -not -path './build/*' \
  -not -path './node_modules/*' \
  -not -name '.gitleaks.toml' \
  -not -name 'security_audit.sh' \
  -not -name 'oss_preflight_audit.sh'))

scan() {
  local label="$1"
  local regex="$2"
  local hits
  hits=$(grep -EnI "$regex" "${FILES[@]}" 2>/dev/null || true)
  if [[ -n "$hits" ]]; then
    echo "FAIL: [$label] matched at (values redacted):"
    echo "$hits" | cut -d: -f1-2 | sort -u
    FAIL=1
  else
    echo "PASS: $label"
  fi
}

scan "Hardcoded macOS home path" '/Users/[A-Za-z0-9._-]+/'
scan "Personal email address" '[A-Za-z0-9._%+-]+@(gmail|icloud|me|yahoo|outlook|hotmail)\.[A-Za-z]{2,}'
scan "Private key material" 'BEGIN (RSA |EC |OPENSSH |DSA )?PRIVATE KEY'
scan "Common API token prefix" '(sk-[A-Za-z0-9]{16,}|ghp_[A-Za-z0-9]{20,}|gho_[A-Za-z0-9]{20,}|AIza[0-9A-Za-z_-]{30,}|AKIA[0-9A-Z]{16})'
scan "Tailscale CGNAT IP" '\b100\.(6[4-9]|[7-9][0-9]|1[0-1][0-9]|12[0-7])\.[0-9]{1,3}\.[0-9]{1,3}\b'

echo "[3/5] Checking forbidden file types..."
FORBIDDEN=$(find . -type f -not -path './.git/*' -not -path './build/*' -not -path './node_modules/*' \( \
  -name '.env' -o -name '*.log' -o -name '*.sqlite*' -o -name '*.db' -o -name '.DS_Store' -o -name '*.pem' -o -name '*.key' \
\))
if [[ -n "$FORBIDDEN" ]]; then
  echo "FAIL: Forbidden file(s) found:"
  echo "$FORBIDDEN"
  FAIL=1
else
  echo "PASS"
fi

echo "[4/5] Checking Git author email (if git repo)..."
if [[ -d .git ]]; then
  EMAIL=$(git config user.email || true)
  if [[ "$EMAIL" == *"@users.noreply.github.com" ]]; then
    echo "PASS: noreply email configured."
  else
    echo "WARN: Git user.email is not a GitHub noreply address."
  fi
fi

echo "[5/5] Checking Gitleaks availability..."
if command -v gitleaks >/dev/null 2>&1; then
  gitleaks detect --source . --redact --no-banner || FAIL=1
else
  echo "INFO: gitleaks CLI not installed locally (will run in GitHub Actions CI)."
fi

if (( FAIL != 0 )); then
  echo "=== AUDIT FAILED ==="
  exit 1
fi
echo "=== AUDIT PASSED ==="
