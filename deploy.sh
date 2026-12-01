#!/usr/bin/env bash
# 재우 AI 오피스 — GitHub Pages 배포 스크립트 (비밀번호 잠금판)
# 사용: bash deploy.sh
#
# 흐름:
#   0) 저장소 밖 평문 원본(../jaeu-office-src/index.html)을 AES-256-GCM으로 암호화해
#      이 저장소의 index.html(잠금 페이지)을 새로 만든다.  ← 평문은 절대 커밋되지 않는다
#   1) 저장소 확인  2) 커밋  3) push  4) Pages 활성화  5) 빌드 대기
#
# 전제: 저장소 Njww1732/jaeu-office 가 존재해야 합니다.
#       GitHub App 토큰으로는 저장소를 새로 만들 수 없어(403 Resource not accessible by integration),
#       저장소는 GitHub 웹에서 1회 만들어 두어야 합니다.
#
# 비밀번호는 이 파일에 적지 않습니다. ../jaeu-office-src/.lock-password 파일이나
# 환경변수 JAEU_OFFICE_PASSWORD 로 전달합니다.

set -euo pipefail

OWNER="Njww1732"
REPO="jaeu-office"
BRANCH="main"
DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC_DIR="$(cd "$DIR/../jaeu-office-src" 2>/dev/null && pwd || true)"

cd "$DIR"

echo "== 0) 평문 원본 → 암호화 잠금 페이지 =========================="
if [ -z "$SRC_DIR" ] || [ ! -f "$SRC_DIR/index.html" ]; then
  echo "✗ 평문 원본을 찾지 못했습니다: $DIR/../jaeu-office-src/index.html"
  echo "  대시보드 내용은 그 파일에서만 고칩니다. 원본 없이 배포하면 화면이 비게 되므로 중단합니다."
  exit 3
fi
PW_FILE="$SRC_DIR/.lock-password"
if [ -z "${JAEU_OFFICE_PASSWORD:-}" ]; then
  if [ ! -f "$PW_FILE" ]; then
    echo "✗ 비밀번호가 없습니다. $PW_FILE 에 한 줄로 적거나 JAEU_OFFICE_PASSWORD 로 넘기세요."
    exit 3
  fi
  JAEU_OFFICE_PASSWORD="$(tr -d '\r\n' < "$PW_FILE")"
  export JAEU_OFFICE_PASSWORD
fi
python3 "$SRC_DIR/encrypt.py" \
  --src "$SRC_DIR/index.html" \
  --template "$SRC_DIR/lock-template.html" \
  --out "$DIR/index.html"

# 안전장치: 커밋 대상 index.html 이 정말 잠금 페이지만 담고 있는지 확인
if ! grep -q 'name="jaeu-office" content="encrypted"' "$DIR/index.html"; then
  echo "✗ index.html 이 잠금 페이지가 아닙니다. 커밋을 중단합니다."
  exit 4
fi
if grep -qE 'class="pillbar"|data-tab="home"|id="p-gift"' "$DIR/index.html"; then
  echo "✗ index.html 에 대시보드 평문이 섞여 있습니다. 커밋을 중단합니다."
  exit 4
fi
# 저장소 안에 다른 평문 HTML 이 남아 있으면 알린다 (커밋 전 사람이 확인)
EXTRA_HTML="$(find "$DIR" -maxdepth 2 -name '*.html' ! -path "$DIR/.git/*" ! -name 'index.html' -print || true)"
if [ -n "$EXTRA_HTML" ]; then
  echo "⚠ index.html 외 HTML 파일이 저장소 안에 있습니다 — 평문이 아닌지 확인하세요:"
  echo "$EXTRA_HTML"
fi

echo "== 1) 저장소 확인 =============================================="
if ! gh api "repos/$OWNER/$REPO" --jq '.full_name' >/dev/null 2>&1; then
  echo "✗ 저장소 $OWNER/$REPO 가 없습니다."
  echo "  github.com/new 에서 이름 $REPO, Public, 빈 저장소(README 없이)로 만든 뒤 다시 실행하세요."
  exit 2
fi
gh api "repos/$OWNER/$REPO" --jq '"저장소: \(.full_name) · visibility=\(.visibility) · 기본브랜치=\(.default_branch // "없음")"'

echo "== 2) 커밋 ====================================================="
git config user.name  "$OWNER"
git config user.email "$OWNER@users.noreply.github.com"
git symbolic-ref HEAD "refs/heads/$BRANCH" 2>/dev/null || true
git add -A
if git diff --cached --quiet; then
  echo "변경 없음 — 커밋 생략"
else
  git commit -q -m "재우 AI 오피스 대시보드 갱신 (암호화 배포) ($(date '+%Y-%m-%d %H:%M KST'))"
  git log --oneline -1
fi

echo "== 3) push ====================================================="
if git remote get-url origin >/dev/null 2>&1; then
  git remote set-url origin "https://github.com/$OWNER/$REPO.git"
else
  git remote add origin "https://github.com/$OWNER/$REPO.git"
fi
git push -u origin "$BRANCH"

echo "== 4) GitHub Pages 활성화 ======================================"
if gh api "repos/$OWNER/$REPO/pages" >/dev/null 2>&1; then
  echo "Pages 이미 활성화됨 — 빌드 재요청"
  gh api -X POST "repos/$OWNER/$REPO/pages/builds" >/dev/null 2>&1 || true
else
  gh api -X POST "repos/$OWNER/$REPO/pages" \
    -f build_type=legacy \
    -f 'source[branch]='"$BRANCH" \
    -f 'source[path]=/' >/dev/null
  echo "Pages 활성화 요청 완료"
fi
gh api "repos/$OWNER/$REPO/pages" --jq '"Pages: \(.html_url) · 상태=\(.status // "빌드 중")"' || true

echo "== 5) 빌드 대기 ================================================"
for i in $(seq 1 20); do
  st=$(gh api "repos/$OWNER/$REPO/pages/builds/latest" --jq '.status' 2>/dev/null || echo "unknown")
  echo "  [$i] build=$st"
  [ "$st" = "built" ] && break
  sleep 10
done

echo "== 완료: https://$(echo "$OWNER" | tr '[:upper:]' '[:lower:]').github.io/$REPO/ ========"
echo "   잠금 화면이 뜨면 비밀번호(../jaeu-office-src/.lock-password)로 열립니다."
