///|
/// moon-oss/oss —— 请求层重试（Issues #1）。
///
/// 立场与传输端口同一条：库内不碰 OS 能力。等待与随机都由 `Client::with_retry` 显式注入
/// （生产件默认走 hutool/sched 的事件循环定时器，测试注入只记账的实现，单测不真睡）；
/// 不配 `with_retry` 就是一次性发送，行为与没有这一层时逐字节一致。
///
/// 可重试的失败（两族）：
/// · 传输层 `Network` / `Timeout`——"没拿到应答"才值得再问一次；`InvalidRequest` /
///   `InvalidResponse` 是请求本身发不出去或应答没法解析，多发几次治不了；
/// · HTTP 408 / 429 / 5xx——服务端明示"这次没办成，再试试有意义"；其余状态码（含 3xx
///   与 4xx）是最终读数，重发只会得到同一个答案。
///
/// 永不重试（与档位无关）：
/// · `POST`——SelectObject / PostObject 在它上面，不是幂等动词，超时后不知道服务端办没办；
/// · 流式请求体——读一次就没了，原样重发发不出去。
///
/// 每次重发都重新读时钟并重签，不复用上一次的 Authorization；重发前的等待按指数退避
/// （第 n 次重发 = base × 2^(n-1)），封顶 `max_delay_ms`，可选抖动。耗尽的最终错误文案带
/// 尝试次数；错误与等待都不含签名或密钥（签名只在 `request` 里活一轮，等待只拿毫秒数）。

///|
/// 重试策略的数值面。
pub(all) struct RetryPolicy {
  /// 含首发在内的最大尝试次数；<1 按 1 处理（等于不重试）
  max_attempts : Int32
  /// 第 1 次重发前的延迟（毫秒）
  base_delay_ms : Int64
  /// 单次延迟上限（毫秒）
  max_delay_ms : Int64
  /// 是否叠加随机抖动（落点取 [裸延迟/2, 裸延迟)，下限留一半固定成分，上限不越过封顶）
  jitter : Bool
}

///|
/// 策略 + 两个注入口的运行时形态。`Client` 上那一格，经 `with_retry` 落进去。
priv struct RetryPlan {
  policy : RetryPolicy
  /// 重发前的等待。默认走 hutool/sched 的事件循环定时器（`event_loop_sleep`）；
  /// 测试注入只记账的同步闭包——同步闭包可隐式协变到 `async noraise`。
  sleep : async (Int32) -> Unit noraise
  /// 抖动的随机源。缺省时 `with_retry` 显式取一次 `Rand::Rand()`，此后整条链复用它，
  /// 不在请求路径上摸熵。
  rng : @random.Rand
}

///|
/// 配上请求层重试策略。默认（不配）保持一次性发送，这是公开面里唯一要学的开关。
///
/// - `sleep`：重发前的等待，毫秒，不抬错（等待失败＝没等，链路照走）。默认走
///   hutool/sched 的事件循环定时器；测试注入只记账的同步闭包。
/// - `rng`：抖动随机源（hutool/rand 同一条纪律：显式注入）。缺省时这里取一次真熵。
pub fn Client::with_retry(
  self : Client,
  policy : RetryPolicy,
  sleep~ : async (Int32) -> Unit noraise = event_loop_sleep,
  rng~ : @random.Rand? = None,
) -> Client {
  let attempts = if policy.max_attempts < 1 { 1 } else { policy.max_attempts }
  let plan = RetryPlan::{
    policy: { ..policy, max_attempts: attempts, },
    sleep,
    rng: rng.unwrap_or(@random.Rand::Rand()),
  }
  { ..self, retry: Some(plan), }
}

///|
/// 真等的一件：走 hutool/sched 的事件循环定时器。`default_sleeper` 没标 noraise
/// （async 无标注默认抬泛型 `Error`），等被打断就当"没等"，在这里就地吞掉——
/// 这一档的合同是不抬错，别把等待器的账算进重试裁决里。
async fn event_loop_sleep(ms : Int32) -> Unit noraise {
  @sched.default_sleeper(ms) catch {
    _ => ()
  }
}

///|
/// 能不能原样重发：`POST` 不是幂等动词；流式体读一次就没了。这两类与策略档位无关，
/// 一次都不重发。
fn replayable(verb : String, body : @transport.RequestBody) -> Bool {
  if verb == "POST" {
    return false
  }
  match body {
    @transport.RequestBody::Stream(_, _) => false
    _ => true
  }
}

///|
/// 可重试判定（传输层档）：只有"没拿到应答"的两档才重发。
fn transport_retryable(err : @transport.TransportError) -> Bool {
  match err {
    @transport.TransportError::Network(_) => true
    @transport.TransportError::Timeout => true
    @transport.TransportError::InvalidRequest(_) => false
    @transport.TransportError::InvalidResponse(_) => false
  }
}

///|
/// 可重试判定（状态码档）：408（请求超时）/ 429（限流）/ 5xx。
fn status_retryable(status : Int32) -> Bool {
  status == 408 || status == 429 || (status >= 500 && status <= 599)
}

///|
/// 第 `retry_no` 次重发前的延迟（毫秒，`retry_no` 从 1 计）：
/// 裸延迟 = base × 2^(retry_no-1) 封顶 max_delay；开抖动在 [裸/2, 裸) 里取。
/// 返回值已收敛进 Int32——等待注入口的形参就是这一档。
fn backoff_ms(plan : RetryPlan, retry_no : Int32) -> Int32 {
  let base = if plan.policy.base_delay_ms < 0L {
    0L
  } else {
    plan.policy.base_delay_ms
  }
  let cap = if plan.policy.max_delay_ms < base {
    base
  } else {
    plan.policy.max_delay_ms
  }
  // 逐次翻倍，越过封顶即停；raw <= 2^61 的守卫让下一拍乘 2 不会溢出 Int64
  let mut raw = base
  let mut left = retry_no - 1
  while left > 0 && raw < cap && raw <= 2305843009213693951L {
    raw = raw * 2L
    left -= 1
  }
  if raw > cap {
    raw = cap
  }
  if raw > 2147483647L {
    raw = 2147483647L
  }
  if !plan.policy.jitter || raw <= 1L {
    return raw.to_int()
  }
  let half = raw / 2L
  let upper = if half > 2147483647L { 2147483647L } else { half }
  (half + plan.rng.int(limit=upper.to_int()).to_int64()).to_int()
}

///|
/// 重发前的等待。调用点已判过 `may_retry`，None 不会走到；匹配补全是替类型收口。
/// async 帮助函数不标账默认抬泛型 `Error`，进不了只认 `OssError` 的 `request`，
/// 这里整条链必须显式 `noraise`。
async fn wait_before_retry(plan : RetryPlan?, retry_no : Int32) -> Unit noraise {
  match plan {
    Some(p) => (p.sleep)(backoff_ms(p, retry_no))
    None => ()
  }
}

///|
/// 尝试次数写进最终文案，只在真重发过（attempt > 1）时加：默认关闭的链路一个字都不能改
/// 既有错误形状——这条由既有用例看守。
fn attempts_note(text : String, attempt : Int32) -> String {
  if attempt > 1 {
    text + " (after " + attempt.to_string() + " attempts)"
  } else {
    text
  }
}
