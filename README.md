# 基于 Spring Boot 的集装箱码头闸口预约与办单管理系统

B/S 架构 Web 信息管理系统，模拟集装箱码头闸口无纸化作业全流程：

**单证录入 → 派单 → 司机预约 → 刷卡进闸 → 办单放行 → 出闸 → 收费结算 → 审单完成**

## 一、技术栈

| 端 | 技术 |
|---|---|
| 后端 | Java 17、Spring Boot 3.2.x、MyBatis-Plus 3.5.7、MySQL 8、JWT（jjwt 0.12.x）、BCrypt |
| 前端 | Vue 3、Vite 5、Element Plus、Axios、Pinia、Vue Router |
| 架构 | 前后端分离，后端单体应用；无 Redis / 消息队列等中间件 |

## 二、环境要求

- JDK 17 及以上
- Maven 3.8 及以上
- Node.js 18 及以上（含 npm）
- MySQL 8.x

## 三、数据库初始化

1. 登录 MySQL，执行建库脚本（自动建库 `gss`、9 张表、种子数据）：

```bash
mysql -u root -p < sql/gss.sql
```

也可使用 Navicat / DataGrip 等工具打开 [sql/gss.sql](sql/gss.sql) 直接运行。

2. 所有字段均带中文 COMMENT 注释。种子数据包含 2 家运输公司、3 台拖车、3 名司机、2 张示例单证。

## 四、后端启动

1. 修改数据库连接配置 [backend/src/main/resources/application.yml](backend/src/main/resources/application.yml)：

```yaml
spring:
  datasource:
    url: jdbc:mysql://localhost:3306/gss?useUnicode=true&characterEncoding=utf8&useSSL=false&serverTimezone=Asia/Shanghai&allowPublicKeyRetrieval=true
    username: root
    password: ${DB_PASSWORD:123456}
```

数据库密码与 JWT 密钥均通过环境变量注入（`DB_PASSWORD` / `JWT_SECRET`），配置文件中不再明文存储；不设环境变量时数据库密码默认 `123456`。Windows PowerShell 设置示例：`$env:DB_PASSWORD='你的密码'`

2. 启动（任选一种方式）：

```bash
# 方式一：Maven 命令
cd backend
mvn spring-boot:run

# 方式二：IDE 中运行启动类
com.gss.GssApplication
```

后端启动成功后地址：`http://localhost:8080`，接口统一前缀 `/api`。

3. **首次启动自动初始化系统账号**（见 DataInitializer），密码使用 BCrypt 加密入库。

## 五、前端启动

```bash
cd frontend
npm install        # 安装依赖
npm run dev        # 启动开发服务器 -host
```

浏览器自动打开 `http://localhost:5173`。开发环境已配置代理：`/api` → `http://localhost:8080`，无需处理跨域。

生产构建：`npm run build`，产物在 `frontend/dist`。

## 六、默认账号（密码均为 123456）

| 角色 | 用户名 | 说明 |
|---|---|---|
| 码头管理员 ADMIN | admin | 录入单证、用户管理、审单、全部报表 |
| 闸口办单员 GATE | gate | 刷卡进闸/出闸办单 |
| 运输公司用户 COMPANY | company1 | 第一运输有限公司：派单、预约、缴费 |
| 运输公司用户 COMPANY | company2 | 第二运输有限公司 |
| 司机 DRIVER | 13800000001 | 司机张伟（IC 卡 IC0001） |
| 司机 DRIVER | 13800000002 | 司机陈强（IC 卡 IC0002） |
| 司机 DRIVER | 13800000003 | 司机李明（IC 卡 IC0003） |

## 七、业务流程体验路径

建议按以下顺序走完整条链路：

1. **admin 登录** → 「EIR单证管理」→ 录入单证（选择业务类型与作业公司；或直接使用列表中初始单证）
2. **company1 登录** → 「EIR单证管理」→ 对单证点【派单】，选择本公司司机与拖车
   - 若单证为 **GR-F 还重单**，派单后自动生成一笔 50 元未缴费收费记录；**PI-F 提重单**生成 80 元提重费
3. **company1 / 司机** → 「进港预约」→ 创建预约（选择已派单单证、预约日期与时段）
4. **company1**（仅收费单证需要）→ 「收费管理」→ 单笔或勾选多笔【批量缴费】
5. **gate 登录** → 「闸口办单」→ 输入 IC 卡号（如 IC0001）点【进闸办单】
   - 无有效预约 → 系统拦截并提示具体原因
6. 作业完成后输入同一 IC 卡号点【出闸办单】
   - 费用未缴清 → 系统拦截，提示缴费后再放行
7. **admin 登录** → EIR 列表点【审单】→ 单证完成
8. 「收费报表」可按公司查看缴费笔数、金额与收缴率；「首页看板」查看统计

## 八、核心设计说明

- **统一响应**：`Result<T>` 包装，格式 `{ code, msg, data }`；分页使用 `PageResult`
- **JWT 认证**：请求头 `Authorization: Bearer <token>`；JwtInterceptor 完成认证与 `@RequireRole` 角色校验
- **数据权限（后端强制，不依赖前端）**：
  - COMPANY 只能查询/操作本公司的单证、拖车、司机、收费数据
  - DRIVER 只能查询本人单证、创建/取消本人预约
- **状态机校验**：`EirStateMachine` 以状态转移表集中管理 7 状态 9 事件，所有写操作先经状态机校验，禁止越级；配套 57 个单元测试（状态机 + 数据权限 + 角色矩阵 + 收费 + 软删除）
- **并发防护**：`@Idempotent` 幂等注解（3 秒窗口）+ 全链路 CAS 条件更新（`WHERE status = 前置状态`），防止重复派单/重复刷卡/重复缴费
- **预约防超约**：时段容量通过 `UPDATE ... WHERE booked_count < capacity` 单语句原子扣减，InnoDB 行锁保证并发正确
- **AOP 三件套**：`@AuditLog` 操作审计（参数脱敏落库）、`@Idempotent` 防重复提交、`@RefreshScreen` 大屏实时刷新
- **大屏实时推送（SSE）**：`GET /api/screen/stream` 以 `text/event-stream` 单向推送，`SseEmitter` 维护在线连接；写操作经 `@RefreshScreen` 切面触发广播，30 秒注释心跳保活兼防代理断连；前端用 `fetch` + `ReadableStream` 消费，JWT 仍走 `Authorization` 头
- **定时任务**：每 60 秒扫描超时未进闸的预约，自动释放名额并将单证回退为已派单
- **数据完整性**：删除公司/司机/拖车前校验关联记录，有历史单证的改软删除（停用保留档案），历史数据可正常展示
- **收费规则**：GR-F 还重单 50 元/单、PI-F 提重单 80 元/单（`application.yml` 可配），派单时生成收费记录，取消派单、撤销审核均回滚未缴记录（已缴需先走退款）；**出闸前须缴清**

## 九、目录结构

```
Gss/
├── sql/gss.sql                 # 建库脚本（9 表 + 注释 + 种子数据）
├── backend/                    # Spring Boot 后端（包名 com.gss）
│   ├── pom.xml
│   └── src/main/
│       ├── java/com/gss/
│       │   ├── GssApplication.java
│       │   ├── common/         # Result / PageResult / Constants / EirStatus / CompanyScope / 异常 / 全局异常处理 / Excel导出
│       │   ├── config/         # WebConfig / DataInitializer / SecurityConfig / SwaggerConfig
│       │   ├── security/       # JwtUtil / JwtInterceptor / RequireRole / UserContext
│       │   ├── annotation/     # @AuditLog / @Idempotent / @RefreshScreen
│       │   ├── aspect/         # 审计 / 幂等 / 大屏刷新 三个切面
│       │   ├── statemachine/   # EirEvent / EirStateMachine 状态机引擎
│       │   ├── task/           # ApptReleaseTask 预约超时释放定时任务
│       │   ├── sse/            # ScreenSseService 大屏 SSE 推送
│       │   ├── entity/         # 实体
│       │   ├── mapper/         # Mapper 接口
│       │   ├── dto/            # 请求 DTO
│       │   ├── service/        # 业务逻辑（状态机/数据权限/收费/CAS）
│       │   └── controller/     # REST 接口
│       └── resources/
│           ├── application.yml
│           └── mapper/         # MyBatis XML（复杂查询）+ BaseMapper（单表 CRUD）
└── frontend/                   # Vue3 前端
    └── src/
        ├── api/                # axios 封装与接口定义
        ├── router/ store/ utils(含 useCrudPage)/ layout/ components(含 AppPager)/
        └── views/              # 13 个业务页面
```

## 十、更多文档

系统设计说明书（架构、数据库、核心模块、并发设计、答辩演示脚本与常见问题）见 [docs/01-系统设计/系统设计说明.md](docs/01-系统设计/系统设计说明.md)。

部署相关两份：通用流程见 [docs/02-部署运维/部署手册.md](docs/02-部署运维/部署手册.md)（WSL2 / 云服务器 / Nginx / systemd / 数据库迁移）；
2026-12-08 阿里云 ECS 的实际部署过程与 7 个坑见 [docs/02-部署运维/部署实录-20261208.md](docs/02-部署运维/部署实录-20261208.md)，文档总索引见 [docs/README.md](docs/README.md)；配套脚本在 [deploy/](deploy/)（`deploy.sh` 应用部署、`setup-local-db.sh` 本机 MySQL 初始化、`schema_rds.sql` 建表）。


## 十一、一键启停与打包（推荐）

```powershell
# 起整套（数据库 → 后端 → 前端）
.\scripts\start-db.ps1
.\scripts\start-backend.ps1        # 默认连 gss_demo；测试库用 -DbName gss
.\scripts\start-frontend.ps1

# 停整套（前端 → 后端 → 数据库优雅关闭，数据保留）
.\scripts\stop-all.ps1

# 打包（后端 jar + 前端 dist）
.\scripts\package.ps1
```

- 数据库：3307 独立实例，数据目录 `work/mysql-data`，root 密码 `123456`
- 前端固定 5173（`strictPort`），端口占用会直接报错而不是跳 5174
- 脚本细节与常见故障见 `scripts/README.md`

## 十二、数据库迁移顺序（老库升级）

```
06018c7 版本 sql/gss.sql（基线）
  → sql/20261114_eir_approval_migration.sql   （M1 办单审核闭环）
  → sql/20261115_m2_voucher_migration.sql     （M2 预约凭证与核验留痕）
  → sql/20261115_m3_lane_migration.sql        （M3 车道与配额）
```

三个迁移脚本都是幂等的，末尾带回滚段；执行方式：

```powershell
mysql -h 127.0.0.1 -P 3307 -u root -p123456 -D gss < sql/20261115_m3_lane_migration.sql
```

## 十三、测试

| 命令 | 内容 | 是否需数据库 |
|---|---|---|
| `mvn -o test` | 138 个 Mockito 单测 | 否 |
| `mvn -o test -Pintegration` | 4 条 M1–M4 真库集成 + 并发用例 | 是（3307） |

默认 `mvn test` 通过 `@Tag("integration")` + surefire `excludedGroups` 排除集成测试，换机器/CI 无库也能全绿。
