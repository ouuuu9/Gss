-- ======================================================================
-- GSS 建表 + 种子数据（幂等版，可重复执行）
--   CREATE TABLE IF NOT EXISTS  -> 已存在的表跳过，只补建缺的
--   INSERT IGNORE INTO          -> 主键已存在的种子行跳过，不产生重复
-- 用法：mysql -h <host> -u <user> -p <库名> < schema_rds_idempotent.sql
-- ======================================================================

SET NAMES utf8mb4;

-- ======================================================================
-- 集装箱码头闸口预约与办单管理系统 建库脚本
-- 数据库：MySQL 8.x，字符集 utf8mb4
-- 说明：系统账号（sys_user）由后端首次启动时自动初始化（BCrypt 加密）
--       默认账号见 backend 的 DataInitializer，密码均为 123456
-- ======================================================================

-- ----------------------------------------------------------------------
-- 1. 运输公司表
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS transport_company (
    id          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '公司ID',
    code        VARCHAR(20)  NOT NULL COMMENT '公司编码（唯一）',
    name        VARCHAR(100) NOT NULL COMMENT '公司名称',
    contact     VARCHAR(50)  DEFAULT NULL COMMENT '联系人',
    phone       VARCHAR(20)  DEFAULT NULL COMMENT '联系电话',
    status      TINYINT      NOT NULL DEFAULT 1 COMMENT '状态：1正常 0停用',
    create_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    UNIQUE KEY uk_code (code)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='运输公司表';

-- ----------------------------------------------------------------------
-- 2. 系统用户表
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS sys_user (
    id          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '用户ID',
    username    VARCHAR(50)  NOT NULL COMMENT '登录用户名（唯一）',
    password    VARCHAR(100) NOT NULL COMMENT '登录密码（BCrypt加密）',
    name        VARCHAR(50)  NOT NULL COMMENT '真实姓名',
    role        VARCHAR(20)  NOT NULL COMMENT '角色：ADMIN码头管理员/GATE闸口办单员/COMPANY运输公司用户/DRIVER司机',
    company_id  BIGINT       DEFAULT NULL COMMENT '所属运输公司ID（码头端用户为空）',
    driver_id   BIGINT       DEFAULT NULL COMMENT '关联司机ID（仅DRIVER角色，用于数据权限过滤）',
    status      TINYINT      NOT NULL DEFAULT 1 COMMENT '状态：1正常 0禁用',
    create_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    UNIQUE KEY uk_username (username),
    KEY idx_company (company_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='系统用户表';

-- ----------------------------------------------------------------------
-- 3. 拖车表
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS tractor (
    id          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '拖车ID',
    plate_no    VARCHAR(20)  NOT NULL COMMENT '拖头车牌号',
    frame_no    VARCHAR(50)  DEFAULT NULL COMMENT '车架号',
    ic_card_no  VARCHAR(30)  NOT NULL COMMENT 'IC卡编号（模拟刷卡，唯一）',
    company_id  BIGINT       NOT NULL COMMENT '所属公司ID',
    axle_num    INT          NOT NULL DEFAULT 4 COMMENT '轴数',
    status      TINYINT      NOT NULL DEFAULT 1 COMMENT '状态：1正常 0停用',
    create_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    UNIQUE KEY uk_ic_card_no (ic_card_no),
    KEY idx_company (company_id),
    KEY idx_plate (plate_no)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='拖车表';

-- ----------------------------------------------------------------------
-- 4. 司机表
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS driver (
    id          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '司机ID',
    name        VARCHAR(50)  NOT NULL COMMENT '司机姓名',
    phone       VARCHAR(20)  NOT NULL COMMENT '手机号（司机账号用户名与手机号一致）',
    license_no  VARCHAR(50)  DEFAULT NULL COMMENT '驾驶证号',
    tractor_id  BIGINT       DEFAULT NULL COMMENT '绑定拖车ID',
    company_id  BIGINT       NOT NULL COMMENT '所属公司ID',
    status      TINYINT      NOT NULL DEFAULT 1 COMMENT '状态：1正常 0停用',
    create_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    KEY idx_company (company_id),
    KEY idx_tractor (tractor_id),
    KEY idx_phone (phone)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='司机表';

-- ----------------------------------------------------------------------
-- 5. EIR单证表
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS eir_order (
    id             BIGINT       NOT NULL AUTO_INCREMENT COMMENT '单证ID',
    eir_no         VARCHAR(50)  NOT NULL COMMENT '单证编号（唯一）',
    business_type  VARCHAR(10)  NOT NULL COMMENT '业务类型：PI-F提重/PI-E提空/GR-E还空/GR-F还重',
    container_no   VARCHAR(30)  NOT NULL COMMENT '集装箱号',
    container_size INT          NOT NULL COMMENT '箱尺寸：20/40',
    container_type VARCHAR(10)  NOT NULL COMMENT '箱型：GP/HQ',
    company_id     BIGINT       NOT NULL COMMENT '作业公司ID',
    tractor_id     BIGINT       DEFAULT NULL COMMENT '派单拖车ID',
    driver_id      BIGINT       DEFAULT NULL COMMENT '派单司机ID',
    status         VARCHAR(20)  NOT NULL DEFAULT 'CREATED'
                   COMMENT '单证状态：CREATED已录入(兼容)/SUBMITTED待审核/APPROVED审核通过/REJECTED已驳回/DISPATCHED已派单/APPOINTED已预约/GATE_IN已进闸/GATE_OUT已出闸/DONE已完成/CANCELLED已作废',
    gate_in_time   DATETIME     DEFAULT NULL COMMENT '进闸时间',
    gate_out_time  DATETIME     DEFAULT NULL COMMENT '出闸时间',
    dispatch_time  DATETIME     DEFAULT NULL COMMENT '派单时间（取消派单时清空）',
    audit_time     DATETIME     DEFAULT NULL COMMENT '审单时间（审单完成时记录）',
    remark         VARCHAR(255) DEFAULT NULL COMMENT '备注',
    apply_by       BIGINT       DEFAULT NULL COMMENT '办单申请人用户ID（客户提交申请时写入）',
    apply_time     DATETIME     DEFAULT NULL COMMENT '办单申请时间（重新提交时刷新）',
    review_status  VARCHAR(20)  NOT NULL DEFAULT 'APPROVED'
                   COMMENT '办单审核状态：PENDING待审核/APPROVED已通过/REJECTED已驳回（历史数据视为APPROVED）',
    review_by      BIGINT       DEFAULT NULL COMMENT '办单审核人用户ID',
    review_time    DATETIME     DEFAULT NULL COMMENT '办单审核时间（与闸口审单时间 audit_time 语义不同）',
    reject_reason  VARCHAR(200) DEFAULT NULL COMMENT '驳回原因（驳回必填，重新提交时清空）',
    create_time    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time    DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    UNIQUE KEY uk_eir_no (eir_no),
    KEY idx_company (company_id),
    KEY idx_status (status),
    KEY idx_review_status (review_status),
    KEY idx_tractor (tractor_id),
    KEY idx_driver (driver_id)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='EIR单证表';

-- ----------------------------------------------------------------------
-- 6. 进港预约表
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS appointment (
    id          BIGINT      NOT NULL AUTO_INCREMENT COMMENT '预约ID',
    eir_id      BIGINT      NOT NULL COMMENT '关联单证ID',
    plate_no    VARCHAR(20) NOT NULL COMMENT '预约车牌号',
    appt_date   DATE        NOT NULL COMMENT '预约日期',
    time_slot   VARCHAR(20) DEFAULT NULL COMMENT '预约时段（8个两小时时段，如 08:00-10:00）',
    status      VARCHAR(20) NOT NULL DEFAULT 'ACTIVE'
                COMMENT '状态：ACTIVE有效/VERIFIED已核验/RELEASED已放行/CANCELLED已取消/NO_SHOW失约',
    driver_id   BIGINT      NOT NULL COMMENT '司机ID',
    lane_id     BIGINT      NOT NULL COMMENT '预约车道ID（M3）',
    voucher_no  VARCHAR(24) DEFAULT NULL COMMENT '预约凭证号（APT+yyyyMMdd+6位当日序列，唯一）',
    verify_time DATETIME    DEFAULT NULL COMMENT '闸口核验时间（为空表示未核验，失约判定依赖它）',
    release_time DATETIME   DEFAULT NULL COMMENT '放行时间（出闸释放时写入）',
    create_time DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    UNIQUE KEY uk_voucher_no (voucher_no),
    KEY idx_eir (eir_id),
    KEY idx_driver (driver_id),
    KEY idx_appt_date (appt_date)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='进港预约表';

-- ----------------------------------------------------------------------
-- 7. 收费记录表
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS fee_record (
    id          BIGINT        NOT NULL AUTO_INCREMENT COMMENT '收费记录ID',
    eir_id      BIGINT        NOT NULL COMMENT '关联单证ID',
    plate_no    VARCHAR(20)   DEFAULT NULL COMMENT '车牌号',
    company_id  BIGINT        NOT NULL COMMENT '缴费公司ID',
    amount      DECIMAL(10,2) NOT NULL COMMENT '应收金额（固定50元/单，仅GR-F还重单生成）',
    pay_status  TINYINT       NOT NULL DEFAULT 0 COMMENT '缴费状态：0未缴 1已缴 2已退',
    pay_time    DATETIME      DEFAULT NULL COMMENT '缴费时间',
    operator    VARCHAR(50)   DEFAULT NULL COMMENT '操作人',
    refund_time DATETIME      DEFAULT NULL COMMENT '退款时间',
    refund_operator VARCHAR(50) DEFAULT NULL COMMENT '退款操作人',
    create_time DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    KEY idx_eir (eir_id),
    KEY idx_company (company_id),
    KEY idx_pay_status (pay_status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='收费记录表';

-- ----------------------------------------------------------------------
-- 7.1 退款记录表（已缴费单证作废：申请 → ADMIN 审批 → 退款 + 作废）
--   pending_eir_id / refunded_fee_id 为生成列，仅用于唯一约束：
--   · 同一单证同时只能有一条 PENDING 申请
--   · 同一收费记录只能有一条 APPROVED 退款
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS refund_record (
    id              BIGINT        NOT NULL AUTO_INCREMENT COMMENT '退款记录ID',
    refund_no       VARCHAR(32)   DEFAULT NULL COMMENT '退款编号（审批通过时生成）',
    fee_record_id   BIGINT        NOT NULL COMMENT '关联收费记录ID',
    eir_id          BIGINT        NOT NULL COMMENT '关联单证ID',
    company_id      BIGINT        NOT NULL COMMENT '缴费公司ID',
    amount          DECIMAL(10,2) NOT NULL COMMENT '退款金额（按单证整笔退）',
    status          VARCHAR(20)   NOT NULL DEFAULT 'PENDING' COMMENT '状态：PENDING待审批/APPROVED已退款/REJECTED已驳回',
    applicant       VARCHAR(50)   NOT NULL COMMENT '申请人',
    applied_at      DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '申请时间',
    approver        VARCHAR(50)   DEFAULT NULL COMMENT '审批人',
    approved_at     DATETIME      DEFAULT NULL COMMENT '审批/处理时间',
    reject_reason   VARCHAR(255)  DEFAULT NULL COMMENT '驳回原因',
    remark          VARCHAR(255)  DEFAULT NULL COMMENT '备注',
    create_time     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time     DATETIME      NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    pending_eir_id  BIGINT GENERATED ALWAYS AS (IF(status = 'PENDING', eir_id, NULL)) STORED COMMENT '待审批唯一键（非 PENDING 为 NULL）',
    refunded_fee_id BIGINT GENERATED ALWAYS AS (IF(status = 'APPROVED', fee_record_id, NULL)) STORED COMMENT '已退款唯一键（非 APPROVED 为 NULL）',
    PRIMARY KEY (id),
    UNIQUE KEY uk_refund_no (refund_no),
    UNIQUE KEY uk_pending_eir (pending_eir_id),
    UNIQUE KEY uk_refunded_fee (refunded_fee_id),
    KEY idx_fee (fee_record_id),
    KEY idx_eir (eir_id),
    KEY idx_status (status)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='退款记录表';

-- ----------------------------------------------------------------------
-- 8. 预约时段容量表（每时段最大预约数，创建预约时 CAS 防超约）
-- ----------------------------------------------------------------------
-- M3：车道表（容量按车道隔离）
CREATE TABLE IF NOT EXISTS gate_lane (
    id                BIGINT      NOT NULL AUTO_INCREMENT COMMENT '车道ID',
    gate_no           VARCHAR(20) NOT NULL COMMENT '闸口号，如 GATE-1',
    lane_no           VARCHAR(20) NOT NULL COMMENT '车道号，如 LANE-1',
    capacity_per_slot INT         NOT NULL DEFAULT 10 COMMENT '单时段默认容量',
    status            VARCHAR(20) NOT NULL DEFAULT 'ENABLED' COMMENT '状态：ENABLED启用/DISABLED停用',
    remark            VARCHAR(255) DEFAULT NULL COMMENT '备注',
    create_time       DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '创建时间',
    update_time       DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP ON UPDATE CURRENT_TIMESTAMP COMMENT '更新时间',
    PRIMARY KEY (id),
    UNIQUE KEY uk_gate_lane (gate_no, lane_no)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='闸口车道表';

CREATE TABLE IF NOT EXISTS appt_slot_capacity (
    id           BIGINT      NOT NULL AUTO_INCREMENT COMMENT '容量ID',
    lane_id      BIGINT      NOT NULL COMMENT '闸口车道ID（M3：容量按车道隔离）',
    appt_date    DATE        NOT NULL COMMENT '预约日期',
    time_slot    VARCHAR(20) NOT NULL COMMENT '预约时段（如 08:00-10:00）',
    capacity     INT         NOT NULL DEFAULT 10 COMMENT '该车道该时段最大预约数',
    booked_count INT         NOT NULL DEFAULT 0 COMMENT '已预约数',
    PRIMARY KEY (id),
    UNIQUE KEY uk_lane_date_slot (lane_id, appt_date, time_slot),
    KEY idx_date_slot (appt_date, time_slot)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='预约时段容量表（按车道）';

-- ----------------------------------------------------------------------
-- 8.1 闸口核验留痕表（M2：每次核验尝试都落一条，PASS/FAIL 均留痕）
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS gate_check_log (
    id             BIGINT      NOT NULL AUTO_INCREMENT COMMENT '主键',
    voucher_no     VARCHAR(24) DEFAULT NULL COMMENT '凭证号（IC 卡核验时回填对应预约凭证号）',
    eir_id         BIGINT      DEFAULT NULL COMMENT '关联单证ID（查不到预约时为空）',
    appointment_id BIGINT      DEFAULT NULL COMMENT '关联预约ID（查不到预约时为空）',
    check_time     DATETIME    NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '核验时间',
    result         VARCHAR(10) NOT NULL COMMENT '结果：PASS通过/FAIL失败',
    abnormal_type  VARCHAR(30) DEFAULT NULL COMMENT '异常类型：NO_APPOINTMENT/CANCELLED/EXPIRED/DOC_MISMATCH/EARLY/LATE',
    operator_id    BIGINT      DEFAULT NULL COMMENT '操作人用户ID',
    remark         VARCHAR(255) DEFAULT NULL COMMENT '备注（IC卡、车道号、多预约提示等）',
    PRIMARY KEY (id),
    KEY idx_voucher (voucher_no),
    KEY idx_eir (eir_id),
    KEY idx_check_time (check_time)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='闸口核验留痕表';

-- ----------------------------------------------------------------------
-- 9. 操作审计日志表（AOP 自动记录，谁/何时/从哪个IP/干了什么/结果）
-- ----------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS audit_log (
    id          BIGINT       NOT NULL AUTO_INCREMENT COMMENT '日志ID',
    username    VARCHAR(50)  DEFAULT NULL COMMENT '操作人用户名',
    role        VARCHAR(20)  DEFAULT NULL COMMENT '操作人角色',
    operation   VARCHAR(100) DEFAULT NULL COMMENT '操作描述（注解value）',
    method      VARCHAR(10)  DEFAULT NULL COMMENT 'HTTP方法',
    uri         VARCHAR(200) DEFAULT NULL COMMENT '请求URI',
    params      TEXT         COMMENT '请求参数（JSON，截断至500字符）',
    ip          VARCHAR(50)  DEFAULT NULL COMMENT '客户端IP',
    success     TINYINT      NOT NULL DEFAULT 1 COMMENT '是否成功：1成功 0失败',
    error_msg   VARCHAR(500) DEFAULT NULL COMMENT '失败原因',
    cost_ms     INT          DEFAULT NULL COMMENT '耗时（毫秒）',
    create_time DATETIME     NOT NULL DEFAULT CURRENT_TIMESTAMP COMMENT '操作时间',
    PRIMARY KEY (id),
    KEY idx_username (username),
    KEY idx_create_time (create_time)
) ENGINE=InnoDB DEFAULT CHARSET=utf8mb4 COMMENT='操作审计日志表';

-- ======================================================================
-- 种子数据（均为通用虚构命名）
-- ======================================================================

-- 运输公司
INSERT IGNORE INTO transport_company (id, code, name, contact, phone) VALUES
(1, 'COMP001', '第一运输有限公司', '王经理', '13900000001'),
(2, 'COMP002', '第二运输有限公司', '赵经理', '13900000002');

-- 拖车（IC卡为模拟刷卡编号）
INSERT IGNORE INTO tractor (id, plate_no, frame_no, ic_card_no, company_id, axle_num) VALUES
(1, '粤A10001', 'FRAME0000000001', 'IC0001', 1, 4),
(2, '粤A10002', 'FRAME0000000002', 'IC0002', 1, 4),
(3, '粤A20001', 'FRAME0000000003', 'IC0003', 2, 6);

-- 司机（司机登录账号用户名 = 手机号）
INSERT IGNORE INTO driver (id, name, phone, license_no, tractor_id, company_id) VALUES
(1, '张伟', '13800000001', 'LIC00000001', 1, 1),
(2, '陈强', '13800000002', 'LIC00000002', 2, 1),
(3, '李明', '13800000003', 'LIC00000003', 3, 2);

-- 闸口车道（M3：默认一条，历史容量与预约都挂到这条）
INSERT IGNORE INTO gate_lane (id, gate_no, lane_no, capacity_per_slot, status, remark)
VALUES (1, 'GATE-1', 'LANE-1', 10, 'ENABLED', '默认车道（M3 迁移基线）');

-- 示例单证：一张已录入状态，方便直接体验派单流程
INSERT IGNORE INTO eir_order (id, eir_no, business_type, container_no, container_size, container_type,
                       company_id, status, review_status, review_time, remark)
VALUES (1, 'EIR20261011001', 'GR-F', 'CSNU1000001', 40, 'HQ', 1, 'APPROVED', 'APPROVED', NOW(),
        '初始化示例单证（还重，需缴费后进闸；已审核通过可直接派单）');

INSERT IGNORE INTO eir_order (id, eir_no, business_type, container_no, container_size, container_type,
                       company_id, status, review_status, review_time, remark)
VALUES (2, 'EIR20261011002', 'PI-E', 'CSNU1000002', 20, 'GP', 2, 'APPROVED', 'APPROVED', NOW(),
        '初始化示例单证（提空，无需缴费；已审核通过可直接派单）');
