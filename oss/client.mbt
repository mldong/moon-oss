///|
pub struct Client {
  config : @config.Config
  transport : &@transport.Transport
  /// `None` ＝ 请求层不重试（默认）。经 `Client::with_retry` 配置。
  priv retry : RetryPlan?
}

///|
/// 传输层是注入的（与 moon-s3／moon-kodo 同一套端口）：业务侧可以换成带连接池、
/// 带自定义超时的实现，测试侧可以塞假端点。
pub fn Client::new(
  config : @config.Config,
  transport : &@transport.Transport,
) -> Client {
  Client::{ config, transport, retry: None, }
}
