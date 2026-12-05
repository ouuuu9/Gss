package com.gss.controller;

import com.gss.security.RequireRole;
import com.gss.sse.ScreenSseService;
import io.swagger.v3.oas.annotations.Operation;
import io.swagger.v3.oas.annotations.tags.Tag;
import lombok.RequiredArgsConstructor;
import org.springframework.http.CacheControl;
import org.springframework.http.MediaType;
import org.springframework.http.ResponseEntity;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;
import org.springframework.web.servlet.mvc.method.annotation.SseEmitter;

/**
 * 数据大屏实时推送端点（SSE）。
 *
 * 走通用 JWT 拦截器与 {@link RequireRole} 鉴权：请求头携带 Bearer token，
 * 仅 ADMIN / GATE 可订阅（公司/司机无权查看全码头实时数据）。
 * 浏览器原生 EventSource 无法自定义请求头，因此前端用 fetch + ReadableStream
 * 消费 text/event-stream，既保留请求头鉴权，也不必把 JWT 放进 URL。
 */
@RestController
@RequestMapping("/api/screen")
@RequiredArgsConstructor
@Tag(name = "数据大屏", description = "大屏实时数据流")
public class ScreenController {

    private final ScreenSseService screenSseService;

    /**
     * 大屏实时数据流：长连接，建连即推送一次全量快照，
     * 之后由业务写操作（@RefreshScreen）触发推送，30 秒一次注释心跳保活。
     */
    @GetMapping(value = "/stream", produces = MediaType.TEXT_EVENT_STREAM_VALUE)
    @RequireRole({"ADMIN", "GATE"})
    @Operation(summary = "大屏实时数据流（SSE）")
    public ResponseEntity<SseEmitter> stream() {
        return ResponseEntity.ok()
                // 长连接不可被中间层缓存；X-Accel-Buffering 关闭 Nginx 缓冲，避免消息被攒批
                .cacheControl(CacheControl.noStore())
                .header("X-Accel-Buffering", "no")
                .body(screenSseService.subscribe());
    }
}
