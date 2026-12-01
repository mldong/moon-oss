///|
/// SelectObject event-stream 的解码用例（Issues #2）。夹具按官方帧协议构造：
/// `[Version(1)|Frame-Type(3)][Payload-Length][Header-Checksum][Payload][Payload-Checksum]`。
/// CRC 参照不循环自证：先钉 IEEE 官方检查向量（"123456789" → 0xCBF43926），
/// 夹具的 server 值由测试内独立的位翻转实现算出。

///|
/// 独立的 CRC32（IEEE，反射多项式 0xEDB88320）参照实现。
fn reference_crc32(data : Array[Byte]) -> Int64 {
  let mut crc = 4294967295L
  for byte in data {
    crc = crc ^ (byte.to_int() & 0xFF).to_int64()
    let mut bit = 0
    while bit < 8 {
      crc = if (crc & 1L) == 1L { (crc >> 1) ^ 0xEDB88320L } else { crc >> 1 }
      bit += 1
    }
  }
  crc ^ 4294967295L
}

///|
/// 按官方形状造一帧。server_crc 传 Payload 的 CRC32 读数（传 0 表示无校验值帧）。
fn oss_frame(
  frame_type : Int32,
  payload : Array[Byte],
  server_crc : Int32,
) -> Bytes {
  let payload_len = payload.length()
  let out : Array[Byte] = []
  let head = (1 << 24) + frame_type
  push_u32(out, head)
  push_u32(out, payload_len)
  push_u32(out, 0)
  out.append(payload)
  push_u32(out, server_crc)
  Bytes::from_array(out)
}

///|
fn push_u32(out : Array[Byte], value : Int32) -> Unit {
  out.push(((value >> 24) & 0xFF).to_byte())
  out.push(((value >> 16) & 0xFF).to_byte())
  out.push(((value >> 8) & 0xFF).to_byte())
  out.push((value & 0xFF).to_byte())
}

///|
fn push_i64(out : Array[Byte], value : Int64) -> Unit {
  let mut shift = 56
  while shift >= 0 {
    out.push(((value >> shift) & 0xFF).to_byte())
    shift -= 8
  }
}

///|
fn payload_with_offset(offset : Int64, data : String) -> Array[Byte] {
  let out : Array[Byte] = []
  push_i64(out, offset)
  out.append(@utf8.encode(data.clamped_view()).to_array())
  out
}

///|
test "hutool 的 crc32 与独立参照都钉在 IEEE 官方检查向量上" {
  let vector = @utf8.encode("123456789")
  assert_eq(@hash.crc32_of_bytes(vector), 0xCBF43926)
  assert_eq(reference_crc32(vector.to_array()), 0xCBF43926)
}

///|
test "Data/Continuous/End 三帧解出拼接、进展与终态" {
  let data_payload = payload_with_offset(0, "alice,30\n")
  let cont_payload = payload_with_offset(1024, "")
  let end_payload = payload_with_offset(2048, "")
  push_i64(end_payload, 2048L)
  push_u32(end_payload, 206)
  end_payload.append(@utf8.encode("done").to_array())
  let stream = oss_frame(8388609, data_payload, 0) +
    oss_frame(8388612, cont_payload, 0) +
    oss_frame(8388613, end_payload, 0)
  let decoded = select_decode(stream)
  assert_eq(@utf8.decode_lossy(decoded.payload), "alice,30\n")
  assert_eq(decoded.progress_offset, 2048L)
  assert_eq(decoded.scanned_bytes, 2048L)
  assert_eq(decoded.end_status, 206)
  assert_eq(decoded.end_message, "done")
}

///|
test "空流解出空读数" {
  let decoded = select_decode(Bytes::from_array([]))
  assert_eq(decoded.payload.length(), 0)
  assert_eq(decoded.scanned_bytes, -1L)
  assert_eq(decoded.end_status, -1)
  assert_eq(decoded.end_message, "")
}

///|
test "尾部截断的帧不产出数据：帧体缺校验段就整帧不认" {
  let full = oss_frame(8388609, payload_with_offset(0, "a,b\n"), 0)
  let truncated = full[0:full.length() - 3].to_owned()
  let decoded = select_decode(truncated)
  assert_eq(decoded.payload.length(), 0)
}

///|
test "帧尾乱数当流结束：不再往下走" {
  let good = oss_frame(8388609, payload_with_offset(0, "a,b\n"), 0)
  let junk : Array[Byte] = [
    1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16,
  ]
  let stream = good + Bytes::from_array(junk)
  let decoded = select_decode(stream)
  assert_eq(@utf8.decode_lossy(decoded.payload), "a,b\n")
}

///|
test "CRC 命中：verify 不报错" {
  let data_payload = payload_with_offset(0, "alice,30\n")
  let crc = reference_crc32(data_payload)
  let stream = oss_frame(8388609, data_payload, crc.to_int())
  select_verify_crc(stream)
}

///|
test "CRC 不符：报 BadResponse，两边读数都带在文案里" {
  let data_payload = payload_with_offset(0, "alice,30\n")
  let wrong : Int64 = 12345L
  let stream = oss_frame(8388609, data_payload, wrong.to_int())
  try {
    select_verify_crc(stream)
    fail("crc mismatch must raise")
  } catch {
    @error.BadResponse(text) => {
      assert_true(text.find("crc mismatch") is Some(_))
      assert_true(text.find("server 12345") is Some(_))
    }
    _other => fail("wrong error arm")
  }
}

///|
test "server 读数为 0 的帧跳过校验" {
  let stream = oss_frame(8388609, payload_with_offset(0, "a,b\n"), 0)
  select_verify_crc(stream)
}

///|
test "选过的帧型之外一概当流结束" {
  // Version 之外的帧型（如 0x02 800002）不认，整个流按结束处理
  let out : Array[Byte] = []
  push_u32(out, (2 << 24) + 8388609)
  push_u32(out, 8)
  push_u32(out, 0)
  out.append([0, 0, 0, 0, 0, 0, 0, 0])
  push_u32(out, 0)
  let decoded = select_decode(Bytes::from_array(out))
  assert_eq(decoded.payload.length(), 0)
}
