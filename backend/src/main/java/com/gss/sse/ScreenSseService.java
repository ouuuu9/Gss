package com.gss.sse;

import com.fasterxml.jackson.databind.ObjectMapper;
import com.gss.service.DashboardService;
import lombok.RequiredArgsConstructor;
import lombok.extern.slf4j.Slf4j;
import org.springframework.http.MediaType;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Component;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

import java.util.List;
import java.util.concurrent.CopyOnWriteArrayList;
import java.util.concurrent.atomic.AtomicInteger;

/**
 * 数据大屏 SSE 推送服务。
 *
 * 大屏只需服务端单向推送统计快照，因此采用 SSE（text/event-stream）而非 WebSocket：
 * 复用 HTTP 通道与现有鉴权/CORS 配置，浏览器 EventSource 自带断线重连，
 * 无需协议升级，也不必自己维护会话保活与重连逻辑。
 */
@Slf4j
@Component
@RequiredArgsConstructor
public class ScreenSseService {

    /** 连接不设超时（0 表示永不超时），由心跳与客户端自动重连共同维持 */
    private static final long NO_TIMEOUT = 0L;

    /** 心跳周期：每 30 秒一次；每 10 个周期（5 分钟）补推一次全量快照兜底 */
    private static final long HEARTBEAT_DELAY_MS = 30_000L;
    private static final int HEARTBEAT_TICKS_PER_SNAPSHOT = 10;

    private final DashboardService dashboardService;
    private final ObjectMapper objectMapper;

    /** 在线大屏连接：遍历期间可能增删，使用写时复制列表 */
    private final List<SseEmitter> emitters = new CopyOnWriteArrayList<>();

    /** 心跳计数，用于按周期触发全量兜底推送 */
    private final AtomicInteger heartbeatTicks = new AtomicInteger();

    /**
     * 建立一条大屏数据流：注册连接并立即推送一次全量快照。
     */
    public SseEmitter subscribe() {
        SseEmitter emitter = new SseEmitter(NO_TIMEOUT);
        emitters.add(emitter);

        emitter.onCompletion(() -> remove(emitter, "连接已关闭"));
        emitter.onTimeout(() -> remove(emitter, "连接超时"));
        emitter.onError(e -> remove(emitter, "连接异常：" + e.getMessage()));

        String payload = buildPayload();
        if (payload != null) {
            trySend(emitter, payload);
        }
        return emitter;
    }

    /**
     * 向全部在线大屏广播最新统计数据（由 {@code @RefreshScreen} 标注的写操作触发）。
     */
    public void broadcast() {
        if (emitters.isEmpty()) {
            return;
        }
        String payload = buildPayload();
        if (payload == null) {
            return;
        }
        for (SseEmitter emitter : emitters) {
            // 发送失败说明连接已不可用，直接剔除，避免下次继续无效发送
            if (!trySend(emitter, payload)) {
                emitters.remove(emitter);
            }
        }
    }

    /**
     * 定时心跳：发注释行保活（不触发前端 message 事件，也不查库），
     * 每 10 个周期补推一次全量快照，保证长时间无写入时大屏数据仍然刷新。
     */
    @Scheduled(fixedDelay = HEARTBEAT_DELAY_MS)
    public void heartbeat() {
        if (emitters.isEmpty()) {
            return;
        }
        for (SseEmitter emitter : emitters) {
            try {
                synchronized (emitter) {
                    emitter.send(SseEmitter.event().comment("ping"));
                }
            } catch (Exception e) {
                emitters.remove(emitter);
            }
        }
        if (heartbeatTicks.incrementAndGet() % HEARTBEAT_TICKS_PER_SNAPSHOT == 0) {
            broadcast();
        }
    }

    /**
     * 当前在线大屏数量，便于排查连接问题
     */
    public int onlineCount() {
        return emitters.size();
    }

    private void remove(SseEmitter emitter, String reason) {
        if (emitters.remove(emitter)) {
            log.debug("大屏连接移除（{}），剩余 {}", reason, emitters.size());
        }
    }

    /**
     * 推送一帧快照。SseEmitter 的发送需串行化，
     * 失败（连接已断开或已 complete）返回 false 交由调用方剔除。
     */
    private boolean trySend(SseEmitter emitter, String payload) {
        try {
            synchronized (emitter) {
                emitter.send(SseEmitter.event().data(payload, MediaType.TEXT_PLAIN));
            }
            return true;
        } catch (Exception e) {
            return false;
        }
    }

    private String buildPayload() {
        try {
            return objectMapper.writeValueAsString(dashboardService.screen());
        } catch (Exception e) {
            log.error("序列化大屏数据失败", e);
            return null;
        }
    }
}
