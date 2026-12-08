#!/usr/bin/env bash
# ======================================================================
# GSS 部署脚本（Ubuntu 22.04）
#
# 用法：
#   1) 把产物上传到服务器同一目录（默认 /root/gss-upload）：
#        gss-backend-1.0.0.jar、dist/、schema_rds.sql
#   2) 二选一执行：
#        A. 用本机 MySQL（脚本自动装库、建库、建账号、导表）：
#             rm -f /etc/gss/gss.env
#             WITH_MYSQL=1 bash deploy.sh
#        B. 用云数据库 RDS（先手工填 /etc/gss/gss.env）：
#             bash deploy.sh
#
# 特性：可重复执行；已存在的 gss.env 不会被覆盖；任一步失败即退出。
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
WITH_MYSQL="${WITH_MYSQL:-0}"
JAVA_HEAP="${JAVA_HEAP:--Xms512m -Xmx1024m}"

say() { printf "\n\033[1;36m==> %s\033[0m\n" "$*"; }
die() { printf "\n\033[1;31m[失败] %s\033[0m\n" "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "请用 root 执行"

say "1/10 检查上传的产物"
[ -f "$SRC_DIR/$JAR_NAME" ] || die "缺少 $SRC_DIR/$JAR_NAME"
[ -d "$SRC_DIR/dist" ] || die "缺少 $SRC_DIR/dist/"
ls -lh "$SRC_DIR/$JAR_NAME" | awk '{print "   jar:", $5, $9}'

say "2/10 安装/校验依赖"
need_java=1
if command -v java >/dev/null 2>&1; then
  jv=$(java -version 2>&1 | head -1 | grep -oE '"[0-9]+' | tr -d '"' || echo 0)
  [ "${jv:-0}" -ge 17 ] && { need_java=0; echo "   Java $jv 已就绪"; }
fi
apt-get update -y -qq || echo "   [警告] apt update 失败，若依赖已装可继续"
[ "$need_java" -eq 1 ] && apt-get install -y -qq openjdk-17-jre-headless
command -v nginx >/dev/null 2>&1 || apt-get install -y -qq nginx

if [ "$WITH_MYSQL" = "1" ]; then
  echo "   模式：本机 MySQL"
  command -v mysqld >/dev/null 2>&1 || DEBIAN_FRONTEND=noninteractive apt-get install -y -qq mysql-server
else
  echo "   模式：云数据库 RDS"
  command -v mysql >/dev/null 2>&1 || apt-get install -y -qq mysql-client || true
fi
java -version 2>&1 | head -1

say "3/10 建目录"
mkdir -p "$APP_DIR" "$WEB_DIR" "$ENV_DIR" "$LOG_DIR"
chmod 755 "$LOG_DIR"

say "4/10 放置 jar 与前端静态文件"
install -m 644 "$SRC_DIR/$JAR_NAME" "$APP_DIR/gss.jar"
rm -rf "${WEB_DIR:?}"/*
cp -r "$SRC_DIR/dist/." "$WEB_DIR"/
chown -R root:root "$WEB_DIR"
echo "   jar  -> $APP_DIR/gss.jar"
echo "   dist -> $WEB_DIR ($(du -sh "$WEB_DIR" | cut -f1))"

if [ "$WITH_MYSQL" = "1" ]; then
  say "5/10 初始化本机 MySQL（4G 内存档参数）"
  cat > /etc/mysql/mysql.conf.d/gss.cnf <<'CNF'
[mysqld]
innodb_buffer_pool_size = 768M
max_connections         = 120
character-set-server    = utf8mb4
collation-server        = utf8mb4_general_ci
CNF
  systemctl enable --now mysql >/dev/null 2>&1 || systemctl restart mysql
  systemctl restart mysql
  echo "   MySQL 已启动：$(mysqladmin --version 2>/dev/null || echo 8.x)"

  DB_PASS="$(openssl rand -base64 24 | tr -d '/+=' | cut -c1-24)"
  mysql -e "CREATE DATABASE IF NOT EXISTS gss DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;"
  mysql -e "CREATE USER IF NOT EXISTS 'gss'@'localhost' IDENTIFIED BY '${DB_PASS}';"
  mysql -e "ALTER USER 'gss'@'localhost' IDENTIFIED BY '${DB_PASS}';"
  mysql -e "GRANT ALL PRIVILEGES ON gss.* TO 'gss'@'localhost'; FLUSH PRIVILEGES;"
  echo "   已建库 gss 与账号 gss（密码随机生成，写入 $ENV_FILE）"

  if [ -f "$SRC_DIR/schema_rds.sql" ]; then
    tbl=$(mysql -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='gss';")
    if [ "${tbl:-0}" -eq 0 ]; then
      mysql gss < "$SRC_DIR/schema_rds.sql"
      echo "   已导入 $(mysql -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='gss';") 张表 + 种子数据"
    else
      echo "   库中已有 $tbl 张表，跳过导入"
    fi
  else
    echo "   [提示] 未找到 schema_rds.sql，表结构需另行导入"
  fi
else
  say "5/10 跳过数据库初始化（使用 RDS）"
fi

say "6/10 准备环境变量文件"
if [ -f "$ENV_FILE" ]; then
  echo "   已存在 $ENV_FILE，未覆盖"
else
  if [ "$WITH_MYSQL" = "1" ]; then
    JWT="$(openssl rand -base64 48 | tr -d '\n')"
    {
      echo "# GSS 运行环境（本机 MySQL，权限 600，勿提交仓库）"
      printf 'DB_%s=%s\n' USERNAME gss
      printf 'DB_%s=%s\n' PASSWORD "$DB_PASS"
      printf 'SPRING_DATASOURCE_URL=%s\n' "jdbc:mysql://127.0.0.1:3306/gss?useUnicode=true&characterEncoding=utf8&useSSL=false&serverTimezone=Asia/Shanghai&allowPublicKeyRetrieval=true"
      printf 'JWT_SECRET=%s\n' "$JWT"
    } > "$ENV_FILE"
    chmod 600 "$ENV_FILE"
    echo "   已生成 $ENV_FILE（数据库密码与 JWT 密钥已自动填充）"
  else
    {
      echo "# GSS 运行环境（云数据库 RDS，权限 600，勿提交仓库）"
      echo "# 1) 数据库账号"
      echo "DB_USERNAME="
      echo "# 2) 数据库密码"
      echo "DB_PASSWORD=CHANGE_ME"
      echo "# 3) 连接串：把 RDS_HOST 换成内网或公网地址"
      printf 'SPRING_DATASOURCE_URL=%s\n' "jdbc:mysql://RDS_HOST:3306/gss?useUnicode=true&characterEncoding=utf8&useSSL=false&serverTimezone=Asia/Shanghai&allowPublicKeyRetrieval=true"
      echo "# 4) JWT 密钥：openssl rand -base64 48 生成"
      echo "JWT_SECRET=CHANGE_ME"
    } > "$ENV_FILE"
    chmod 600 "$ENV_FILE"
    echo "   已生成 $ENV_FILE（需手工填写）"
  fi
fi

if [ "$WITH_MYSQL" != "1" ]; then
  if grep -q "CHANGE_ME\|RDS_HOST" "$ENV_FILE" || grep -qE '^DB_USERNAME=[[:space:]]*$' "$ENV_FILE"; then
    printf "\n\033[1;33m请先编辑 %s 填入数据库地址、账号、密码与 JWT 密钥，然后重新执行本脚本。\033[0m\n" "$ENV_FILE"
    printf "    sudo vi %s\n" "$ENV_FILE"
    exit 1
  fi
fi

say "7/10 写入 systemd 服务"
cat > /etc/systemd/system/gss.service <<EOF
[Unit]
Description=GSS 集装箱码头闸口预约与办单管理系统
After=network.target mysql.service

[Service]
Type=simple
User=root
EnvironmentFile=$ENV_FILE
ExecStart=/usr/bin/java $JAVA_HEAP -Duser.timezone=Asia/Shanghai -jar $APP_DIR/gss.jar
SuccessExitStatus=143
Restart=on-failure
RestartSec=5
StandardOutput=append:$LOG_DIR/app.log
StandardError=append:$LOG_DIR/app.log

[Install]
WantedBy=multi-user.target
EOF
systemctl daemon-reload
echo "   /etc/systemd/system/gss.service（JVM: $JAVA_HEAP）"

say "8/10 写入 Nginx 站点配置"
cat > /etc/nginx/sites-available/gss <<EOF
server {
    listen 80 default_server;
    listen [::]:80 default_server;
    server_name _;

    root $WEB_DIR;
    index index.html;
    client_max_body_size 20m;

    location / {
        try_files \$uri \$uri/ /index.html;
    }

    # 大屏 SSE：必须单独匹配并关闭缓冲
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

say "9/10 启动服务"
systemctl enable gss >/dev/null 2>&1
systemctl restart gss
systemctl reload nginx
if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  ufw allow 80/tcp >/dev/null 2>&1 || true
  echo "   ufw 已放行 80"
fi
sleep 5
systemctl --no-pager --lines=0 status gss | head -4 || true

say "10/10 自检"
code_api=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1:$PORT/api/auth/login" -X POST -H 'Content-Type: application/json' -d '{"username":"admin","password":"123456"}' || true)
code_web=$(curl -s -o /dev/null -w '%{http_code}' "http://127.0.0.1/" || true)
echo "   后端 :$PORT  -> HTTP $code_api   （200 = 数据库连通且 admin 登录成功）"
echo "   Nginx 首页   -> HTTP $code_web   （200 = 前端静态资源正常）"
[ "$code_api" = "200" ] || echo "   [提示] 非 200 请看：tail -50 $LOG_DIR/app.log"

cat <<EOF

------------------------------------------------------------------
部署完成。还需在阿里云控制台确认一件外部操作：
  安全组入方向放行 80/TCP，然后访问 http://<公网IP>/
  默认账号：admin / 123456（登录后请改密码）

常用命令：
  systemctl status gss        # 服务状态
  systemctl restart gss       # 改完 gss.env 后重启
  tail -f $LOG_DIR/app.log    # 实时日志
  mysql gss -e 'show tables'  # 查看表
------------------------------------------------------------------
EOF
