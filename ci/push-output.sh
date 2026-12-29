#!/bin/bash
# Đẩy kết quả build ra nhánh ci-output/<tên> để xem lại (nhánh tạm, xoá được bất cứ lúc nào).
set -euo pipefail
name="$1"; shift
dir="$(mktemp -d)"
for f in "$@"; do [ -e "$f" ] && cp -R "$f" "$dir/" || true; done
echo "$GITHUB_SHA $GITHUB_RUN_ID" > "$dir/run.txt"
cd "$dir"
git init -q
git checkout -q -b out
git -c user.name=ci -c user.email=ci@users.noreply.github.com add -A
git -c user.name=ci -c user.email=ci@users.noreply.github.com commit -qm "Kết quả $name"
git push -qf "https://x-access-token:${GITHUB_TOKEN}@github.com/${GITHUB_REPOSITORY}.git" "out:refs/heads/ci-output/$name"
