#!/usr/bin/env bash
# ======================================================================
# GSS 云端部署脚本（Ubuntu 22.04 + 云数据库 RDS）
#
# 用法：
#   1) 本地把三样东西上传到服务器同一目录（默认 /root/gss-upload）：
#        gss-backend-1.0.0.jar
#        dist/（前端构建产物，整个目录）
#        schema_rds.sql
#   2) 在服务器执行： sudo bash deploy.sh
#
# 特性：可重复执行；已存在的 gss.env 不会被覆盖；失败即退出。
# ======================================================================
set -euo pipefail

SRC_DIR="${SRC_DIR:-/root/gss-upload}"
APP_DIR=/opt/gss
WEB_DIR=/var/www/gss
ENV_DIR=/etc/gss
ENV_FILE="$ENV_DIR/gss.env"
LOG_DIR=/var/log/gss
PORT="${PORT:-8080}"
JAR_NAME="gss-backend-1.0.0.jar"

say() { printf "\n\033[1;36m==> %s\033[0m\n" "$*"; }
die() { printf "\n\033[1;31m[失败] %s\033[0m\n" "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "请用 root 执行：sudo bash deploy.sh"

say "1/9 检查上传的产物"
[ -f "$SRC_DIR/$JAR_NAME" ] || die "缺少 $SRC_DIR/$JAR_NAME"
[ -d "$SRC_DIR/dist" ] || die "缺少 $SRC_DIR/dist/ 目录"
ls -lh "$SRC_DIR/$JAR_NAME" | awk '{print "   jar:", $5, $9}'

say "2/9 安装/校验依赖（Java 17、Nginx、mysql 客户端）"
need_java=1
if command -v java >/dev/null 2>&1; then
  jv=$(java -version 2>&1 | head -1 | grep -oE '"[0-9]+' | tr -d '"' || echo 0)
  [ "${jv:-0}" -ge 17 ] && { need_java=0; echo "   已装 Java $jv"; }
fi
apt-get update -y -qq || echo "   [警告] apt update 失败，若已装好依赖可继续"
[ "$need_java" -eq 1 ] && apt-get install -y -qq openjdk-17-jre-headless
command -v nginx >/dev/null 2>&1 || apt-get install -y -qq nginx
command -v mysql >/dev/null 2>&1 || apt-get install -y -qq mysql-client || true
java -version 2>&1 | head -1

say "3/9 建目录"
mkdir -p "$APP_DIR" "$WEB_DIR" "$ENV_DIR" "$LOG_DIR"
chmod 755 "$LOG_DIR"

say "4/9 放置 jar 与前端静态文件"
install -m 644 "$SRC_DIR/$JAR_NAME" "$APP_DIR/gss.jar"
rm -rf "$WEB_DIR"/*
cp -r "$SRC_DIR/dist/." "$WEB_DIR"/
chown -R root:root "$WEB_DIR"
echo "   jar -> $APP_DIR/gss.jar"
echo "   dist -> $WEB_DIR ($(du -sh "$WEB_DIR" | cut -f1))"

say "5/9 准备环境变量文件"
if [ ! -f "$ENV_FILE" ]; then
  cat > "$ENV_FILE" <<EOF
# ===== GSS 运行环境（仅 root 可读，勿提交到仓库）=====
# 1) 数据库账号
DB_USERNAME=
DB_PASSWORD=CHANGE_ME
# 2) 云数据库连接串：把 RDS_HOST 换成内网或公网地址
SPRING_DATASOURCE_URL=jdbc:mysql://RDS_HOST:3306/gss?useUnicode=true&characterEncoding=utf8&useSSL=false&serverTimezone=Asia/Shanghai&allowPublicKeyRetrieval=true
# 3) JWT 密钥：必须 >= 32 字节，用 openssl rand -base64 48 生成
JWT_SECRET=CHANGE_ME
EOF
  chmod 600 "$ENV_FILE"
  echo "   已生成 $ENV_FILE（需手工填写）"
else
  echo "   已存在 $ENV_FILE，未覆盖"
fi
if grep -q "CHANGE_ME\|RDS_HOST" "$ENV_FILE" || grep -qE '^DB_USERNAME=[[:space:]]*$' "$ENV_FILE"; then
  printf "\n\033[1;33m请先编辑 %s 填入数据库地址、密码与 JWT 密钥，然后重新执行本脚本。\033[0m\n" "$ENV_FILE"
  printf "  示例：\n    sudo vi %s\n    openssl rand -base64 48   # 生成 JWT_SECRET\n" "$ENV_FILE"
  exit 1
fi

say "6/9 写入 systemd 服务"
cat > /etc/systemd/system/gss.service <<EOF
[Unit]
Description=GSS 集装箱码头闸口预约与办单管理系统
After=network.target

[Service]
Type=simple
User=root
EnvironmentFile=$ENV_FILE
# 2C2G 机器：堆上限 512m 足够，留内存给 Nginx 与系统
ExecStart=/usr/bin/java -Xms256m -Xmx512m -Duser.timezone=Asia/Shanghai -jar $APP_DIR/gss.jar
SuccessExitStatus=143
Restart=on-failure
RestartSec=5
StandardOutput=append:$LOG_DIR/app.log
StandardError=append:$LOG_DIR/app.log

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
echo "   /etc/systemd/system/gss.service"

say "7/9 写入 Nginx 站点配置"
cat > /etc/nginx/sites-available/gss <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;

    root $WEB_DIR;
    index index.html;
    client_max_body_size 20m;

    # 前端（Vue history 模式回落）
    location / {
        try_files \$uri \$uri/ /index.html;
    }

    # 大屏 SSE：必须在 /api/ 之前，且关闭缓冲
    location = /api/screen/stream {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_http_version 1.1;
        proxy_set_header Host \$host;
        proxy_set_header Connection "";
        proxy_buffering off;
        proxy_cache off;
        proxy_read_timeout 3600s;
        add_header X-Accel-Buffering no;
    }

    # 业务接口
    location /api/ {
        proxy_pass http://127.0.0.1:$PORT;
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_read_timeout 60s;
    }

    location ~* \.(js|css|png|jpg|svg|woff2?)\$ {
        expires 30d;
        add_header Cache-Control "public, immutable";
    }
}
EOF
ln -sf /etc/nginx/sites-available/gss /etc/nginx/sites-enabled/gss
rm -f /etc/nginx/sites-enabled/default
nginx -t

say "8/9 启动服务"
systemctl enable --now gss
systemctl reload nginx
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 80/tcp || true
  echo "   ufw 已放行 80"
fi
sleep 3
systemctl --no-pager --lines=0 status gss | head -4

say "9/9 自检"
code_local=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/api/auth/login" -X POST -H 'Content-Type: application/json' -d '{"username":"admin","password":"123456"}' || true)
code_nginx=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1/" || true)
echo "   后端直连 :$PORT  -> HTTP $code_local   （200 表示数据库连通、登录成功）"
echo "   Nginx 首页        -> HTTP $code_nginx   （200 表示静态文件正常）"
[ "$code_local" = "200" ] || echo "   [提示] 非 200 时看日志：tail -50 $LOG_DIR/app.log"

cat <<EOF

------------------------------------------------------------------
部署完成。最后两步需要你在阿里云控制台确认：
  1) 安全组入方向放行 80 端口（TCP）
  2) 浏览器打开 http://<公网IP>/ ，用 admin / 123456 登录

常用命令：
  systemctl status gss          # 服务状态
  systemctl restart gss         # 改完 gss.env 后重启
  tail -f $LOG_DIR/app.log      # 实时日志
  journalctl -u gss -n 100      # systemd 日志
------------------------------------------------------------------
EOF
