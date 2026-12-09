package com.gss.task;

import com.gss.common.Constants;
import com.gss.entity.Appointment;
import com.gss.entity.EirOrder;
import com.gss.mapper.ApptSlotCapacityMapper;
import com.gss.mapper.AppointmentMapper;
import com.gss.mapper.EirOrderMapper;
import com.gss.statemachine.AppointmentEvent;
import com.gss.statemachine.AppointmentStateMachine;
import com.gss.statemachine.EirEvent;
import com.gss.statemachine.EirStateMachine;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.context.annotation.Lazy;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.util.StringUtils;

import java.util.List;

/**
 * 预约超时自动释放定时任务：
 * 每 60 秒扫描一次，将已过时段仍未进闸的有效预约置为 EXPIRED、
 * 归还时段容量，并将关联单证从已预约回退到已派单，释放资源供重新预约。
 * 单条处理异常不阻塞整批；CAS 门槛保证与取消/进闸操作并发时不会重复释放。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class ApptReleaseTask {

    private final AppointmentMapper appointmentMapper;
    private final ApptSlotCapacityMapper slotCapacityMapper;
    private final EirOrderMapper eirMapper;
    private final EirStateMachine stateMachine;
    private final AppointmentStateMachine apptStateMachine;

    /**
     * 自注入代理：releaseOne 需经 Spring 代理调用，@Transactional 才会生效，
     * 保证「预约置失约 → 归还容量 → 回退单证」三步同事务提交或回滚。
     */
    @Lazy
    @Autowired
    private ApptReleaseTask self;

    @Scheduled(fixedDelay = 60000)
    public void releaseExpiredAppointments() {
        List<Appointment> expiredList;
        try {
            expiredList = appointmentMapper.selectExpired();
        } catch (Exception e) {
            log.error("扫描过期预约失败", e);
            return;
        }
        for (Appointment appt : expiredList) {
            try {
                self.releaseOne(appt);
            } catch (Exception e) {
                log.error("释放过期预约失败, appointmentId={}", appt.getId(), e);
            }
        }
    }

    @Transactional
    public void releaseOne(Appointment appt) {
        // 前置：单证仍在「已预约」状态才允许释放。
        // 若车辆恰好并发进闸（单证已变 GATE_IN），不能把这条预约判成失约、更不能归还名额。
        EirOrder eir = eirMapper.selectById(appt.getEirId());
        if (eir == null || !Constants.ST_APPOINTED.equals(eir.getStatus())) {
            return;
        }
        // 状态机校验（ACTIVE → NO_SHOW）+ CAS：仅仍为 ACTIVE 才置为失约，防并发重复处理。
        // selectExpired 已过滤 verify_time 非空的记录，按时到港的车辆不会被判失约。
        String noShow = apptStateMachine.validateAndTransition(appt.getStatus(), AppointmentEvent.EXPIRE);
        int rows = appointmentMapper.updateStatusIf(appt.getId(), noShow, Constants.APPT_ACTIVE);
        if (rows == 0) {
            return;
        }
        if (StringUtils.hasText(appt.getTimeSlot())) {
            slotCapacityMapper.release(appt.getLaneId(), appt.getApptDate(), appt.getTimeSlot());
        }
        String targetStatus = stateMachine.validateAndTransition(eir.getStatus(), EirEvent.EXPIRE_APPOINT);
        EirOrder update = new EirOrder();
        update.setId(eir.getId());
        update.setStatus(targetStatus);
        update.setTractorId(eir.getTractorId());
        update.setDriverId(eir.getDriverId());
        update.setExpectedStatus(eir.getStatus());
        // CAS 落空说明单证在本次释放途中被并发修改（如刚进闸），抛异常回滚前两步，避免数据不一致
        if (eirMapper.updateStatus(update) == 0) {
            throw new IllegalStateException("单证状态被并发修改，回滚本次预约释放, eirId=" + eir.getId());
        }
    }
}
