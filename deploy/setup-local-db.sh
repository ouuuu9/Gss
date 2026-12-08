#!/usr/bin/env bash
# ======================================================================
# 在云服务器本机初始化 MySQL 并生成 GSS 配置（不使用 RDS）
#
# 用法：
#   scp deploy/setup-local-db.sh root@<IP>:/root/
#   ssh root@<IP> "bash /root/setup-local-db.sh"
#   ssh root@<IP> "cd /root/gss-upload && bash deploy.sh"
#
# 做的事：装 mysql-server → 4G 内存档调参 → 建库建账号 →
#        空库时导入 schema → TCP 连接自检 → 写 /etc/gss/gss.env
# ======================================================================
set -euo pipefail

DB_NAME=gss
DB_USER=gss-dev
DB_PASS='Hzqxm0618'
SCHEMA="${SCHEMA:-/root/gss-upload/schema_rds.sql}"
ENV_FILE=/etc/gss/gss.env

say() { printf "\n\033[1;36m==> %s\033[0m\n" "$*"; }
[ "$(id -u)" -eq 0 ] || { echo "请用 root 执行"; exit 1; }

say "1/6 安装 MySQL 服务端"
if ! command -v mysqld >/dev/null 2>&1; then
  DEBIAN_FRONTEND=noninteractive apt-get update -qq
  DEBIAN_FRONTEND=noninteractive apt-get install -y -qq mysql-server
fi
systemctl enable --now mysql >/dev/null 2>&1 || systemctl restart mysql

say "2/6 写入 4G 内存档参数"
cat > /etc/mysql/mysql.conf.d/gss.cnf <<'CNF'
[mysqld]
innodb_buffer_pool_size = 768M
max_connections         = 120
character-set-server    = utf8mb4
collation-server        = utf8mb4_general_ci
CNF
systemctl restart mysql
systemctl is-active mysql

say "3/6 建库与账号"
mysql <<SQL
CREATE DATABASE IF NOT EXISTS ${DB_NAME} DEFAULT CHARACTER SET utf8mb4 COLLATE utf8mb4_general_ci;
CREATE USER IF NOT EXISTS '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
CREATE USER IF NOT EXISTS '${DB_USER}'@'127.0.0.1' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'localhost' IDENTIFIED BY '${DB_PASS}';
ALTER USER '${DB_USER}'@'127.0.0.1' IDENTIFIED BY '${DB_PASS}';
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'localhost';
GRANT ALL PRIVILEGES ON ${DB_NAME}.* TO '${DB_USER}'@'127.0.0.1';
FLUSH PRIVILEGES;
SQL

say "4/6 导入表结构与种子数据"
tbl=$(mysql -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';")
if [ "${tbl:-0}" -eq 0 ]; then
  [ -f "$SCHEMA" ] || { echo "找不到 $SCHEMA，请先上传 schema_rds.sql"; exit 1; }
  mysql "$DB_NAME" < "$SCHEMA"
  echo "   已导入 $(mysql -N -B -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema='${DB_NAME}';") 张表"
else
  echo "   库中已有 $tbl 张表，跳过导入"
fi

say "5/6 连接自检（走 TCP，与 JDBC 一致）"
mysql -h 127.0.0.1 -u "$DB_USER" -p"$DB_PASS" "$DB_NAME" -e "SELECT COUNT(*) AS sys_user_rows FROM sys_user;"

say "6/6 生成 ${ENV_FILE}"
mkdir -p /etc/gss
JWT="$(openssl rand -base64 48 | tr -d '\n')"
cat > "$ENV_FILE" <<ENV
# 本机 MySQL（生成于 $(date '+%F %T')）
DB_USERNAME=${DB_USER}
DB_PASSWORD=${DB_PASS}
SPRING_DATASOURCE_URL=jdbc:mysql://127.0.0.1:3306/${DB_NAME}?useUnicode=true&characterEncoding=utf8&useSSL=false&serverTimezone=Asia/Shanghai&allowPublicKeyRetrieval=true
JWT_SECRET=${JWT}
ENV
chmod 600 "$ENV_FILE"
echo "   已写入 $ENV_FILE"

cat <<'TIP'

------------------------------------------------------------------
数据库就绪。接着执行：
  cd /root/gss-upload && bash deploy.sh
------------------------------------------------------------------
TIP
