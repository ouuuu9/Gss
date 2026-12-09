#!/usr/bin/env bash
# ======================================================================
# GSS 发布脚本：以 GitHub 仓库为准，拉取最新 → 构建 → 上传 → 重启
#
# 前置：本机能 ssh 到服务器
# 用法：
#   bash deploy/release.sh                     # 直接构建当前代码并发布（不校验远端）
#   SERVER=root@1.2.3.4 bash deploy/release.sh # 临时指定服务器
#   SKIP_BUILD=1 bash deploy/release.sh        # 只上传+重启，不重新构建
#   PULL=1 bash deploy/release.sh              # 发布前先 git pull
# ======================================================================
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

# 服务器地址：环境变量 > deploy/server.conf > 报错
if [ -z "${SERVER:-}" ] && [ -f deploy/server.conf ]; then
  # shellcheck disable=SC1091
  . deploy/server.conf
fi
[ -n "${SERVER:-}" ] || { echo "[失败] 未指定服务器：设置 SERVER=root@ip 或写 deploy/server.conf"; exit 1; }

JAR=backend/target/gss-backend-1.0.0.jar
DIST=frontend/dist
REMOTE_DIR=/root/gss-upload

say() { printf "\n\033[1;36m==> %s\033[0m\n" "$*"; }

say "1/6 工作区状态（仅提示，不做任何拦截）"
# 历史上这一步用 git status 判断是否干净，在 Windows 上会误报：
#   - core.autocrlf=true 时 Java 等文件工作区为 CRLF、index 为 LF
#   - 若 bash 落到 WSL 的 bash，用的是 Linux git（autocrlf=false），看到的
#     差异与 Windows git 完全不同，同一份代码一边干净一边脏
# 因此改为只打印、不拦截。真正的发布版本以「第 2 步拉取到的 origin/main」为准。
if grep -qi microsoft /proc/version 2>/dev/null; then
  echo "   [注意] 当前是 WSL 的 bash，git 与换行符行为与 Windows 不同；"
  echo "          构建建议改用 Git Bash（见部署手册）。"
fi

git update-index -q --refresh >/dev/null 2>&1 || true
sub=$(git status --porcelain 2>/dev/null | wc -l | tr -d ' ')
if [ "$sub" = "0" ]; then
  echo "   工作区干净"
else
  echo "   有 $sub 个文件在 git 看来有差异（换行符噪声很常见，不影响发布）："
  git status --short 2>/dev/null | head -5 | sed 's/^/     /'
  [ "$sub" -gt 5 ] && echo "     ...（其余 $((sub - 5)) 个略）"
fi
echo "   发布内容 = 下面第 2 步打印的那个提交，不再与远端比对"

say "2/6 当前提交（不校验远端）"
# 不再 fetch/pull，也不再因「本地领先/落后」拒绝发布。
# 直接用当前检出的代码构建，发布完打印提交号，出问题按这个号回溯。
if [ "${PULL:-0}" = "1" ]; then
  echo "   PULL=1：先拉取最新"
  git fetch --prune origin
  git pull --ff-only origin main
fi
echo "   当前提交：$(git log --oneline -1)"
echo "   分支：$(git rev-parse --abbrev-ref HEAD)"

if [ "${SKIP_BUILD:-0}" != "1" ]; then
  say "3/6 构建后端（跳过测试）"
  # 先试离线（快），本地仓库缺插件时自动回退在线
  if ! ( cd backend && mvn -o clean package -DskipTests -q ); then
    echo "   [提示] 离线构建失败（可能缺插件），改为在线构建"
    ( cd backend && mvn clean package -DskipTests -q )
  fi
  [ -f "$JAR" ] || { echo "[失败] 未生成 $JAR，见上方 Maven 输出"; exit 1; }
  ls -lh "$JAR" | awk '{print "   jar:", $5}'

  say "4/6 构建前端"
  if ! ( cd frontend && npm run build ); then
    echo "[失败] 前端构建失败，见上方输出"
    exit 1
  fi
  [ -d "$DIST" ] || { echo "[失败] 未生成 $DIST"; exit 1; }
  echo "   dist: $(du -sh "$DIST" | cut -f1)"
else
  say "3-4/6 跳过构建（SKIP_BUILD=1）"
  [ -f "$JAR" ] || { echo "[失败] 找不到 $JAR"; exit 1; }
  [ -d "$DIST" ] || { echo "[失败] 找不到 $DIST"; exit 1; }
fi

say "5/6 上传到 $SERVER:$REMOTE_DIR"
ssh "$SERVER" "mkdir -p $REMOTE_DIR"
scp -q "$JAR" "$SERVER:$REMOTE_DIR/"
scp -qr "$DIST" "$SERVER:$REMOTE_DIR/"
echo "   上传完成"

say "6/6 替换并重启"
ssh "$SERVER" 'bash -s' <<'REMOTE'
set -e
install -m 644 /root/gss-upload/gss-backend-1.0.0.jar /opt/gss/gss.jar
rm -rf /var/www/gss/*
cp -r /root/gss-upload/dist/* /var/www/gss/
systemctl reload nginx
systemctl restart gss
for i in $(seq 1 30); do ss -lnt | grep -q ':8080' && break; sleep 1; done
sleep 3
echo -n "   gss 状态: "; systemctl is-active gss
# 只探测“接口是否可达”：用假账号也能拿到 HTTP 200（业务错误在响应体里），
# 000=端口不通，502=后端未起，500=数据库/代码异常
code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 8 -X POST \
  http://127.0.0.1:8080/api/auth/login -H 'Content-Type: application/json' \
  -d '{"username":"__probe__","password":"__probe__"}')
echo "   登录接口可达性: HTTP $code"
case "$code" in
  000|502|500)
    echo "   [失败] 后端未就绪，见日志：tail -50 /var/log/gss/app.log"
    exit 1 ;;
  *) echo "   后端已就绪（业务返回码见响应体，与部署无关）" ;;
esac
REMOTE

printf "\n\033[1;32m发布完成：%s\033[0m\n" "$(git log --oneline -1)"
echo "浏览器打开 http://${SERVER#*@}/ 后按 Ctrl+F5 强刷"
