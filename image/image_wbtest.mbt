///|
/// 图片处理构造器的钉形用例（Issues #3 验收）：每个构造器的输出逐字对齐官方文档
/// 示例；组合与非法参数（空值、越界、未知值）走错误分支。

///|
test "resize 逐字对齐官方示例：p_50 与组合串" {
  let p = ImageProcess::new().resize(p=Some(50)).text()
  assert_eq(p, "image/resize,p_50")
  let sized = ImageProcess::new().resize(w=Some(150), h=Some(80)).text()
  assert_eq(sized, "image/resize,w_150,h_80")
}

///|
test "resize 的 pad 模式带填充色与放大开关" {
  let p = ImageProcess::new()
    .resize(w=Some(150), h=Some(80), mode="pad", color="FF0000", limit=false)
    .text()
  assert_eq(p, "image/resize,w_150,h_80,m_pad,limit_0,color_ff0000")
  // 默认档不发声：limit=true 与 color 缺省都不出现在串里
  let plain = ImageProcess::new().resize(w=Some(150), h=Some(80)).text()
  assert_true(plain.find("limit_0") is None)
  assert_true(plain.find("color_") is None)
}

///|
test "crop 逐字对齐官方示例：起点裁剪与右下角九宫格" {
  let from_xy = ImageProcess::new().crop(x=Some(800), y=Some(500)).text()
  assert_eq(from_xy, "image/crop,x_800,y_500")
  let se = ImageProcess::new()
    .crop(w=Some(900), h=Some(900), gravity="SE")
    .text()
  assert_eq(se, "image/crop,w_900,h_900,g_se")
}

///|
test "rotate/quality/format/auto-orient 逐字对齐官方拼写" {
  assert_eq(ImageProcess::new().rotate(90).text(), "image/rotate,90")
  assert_eq(ImageProcess::new().quality(90).text(), "image/quality,q_90")
  assert_eq(ImageProcess::new().format("WebP").text(), "image/format,webp")
  assert_eq(ImageProcess::new().auto_orient().text(), "image/auto-orient,1")
  assert_eq(
    ImageProcess::new().auto_orient(enable=false).text(),
    "image/auto-orient,0",
  )
}

///|
test "组合串：动作按 / 连接、动作内参数按 , 连接" {
  let combo = ImageProcess::new()
    .auto_orient()
    .resize(w=Some(100))
    .quality(90)
    .format("jpg")
    .text()
  assert_eq(combo, "image/auto-orient,1/resize,w_100/quality,q_90/format,jpg")
}

///|
test "style 走独立前缀，且必须独占" {
  assert_eq(ImageProcess::new().style("thumb").text(), "style/thumb")
  try {
    let _ = ImageProcess::new().style("thumb").resize(w=Some(100)).text()
    fail("style must not combine with actions")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
}

///|
test "resize 非法参数走错误分支" {
  try {
    let _ = ImageProcess::new().resize(w=Some(0))
    fail("resize w=0 must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().resize(w=Some(20000))
    fail("resize w=20000 must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().resize(p=Some(0))
    fail("resize p=0 must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().resize(p=Some(1500))
    fail("resize p=1500 must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().resize(w=Some(100), mode="zoom")
    fail("resize unknown mode must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().resize(w=Some(100), color="FF00")
    fail("resize short color must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().resize(w=Some(100), color="GGGGGG")
    fail("resize non-hex color must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().resize()
    fail("resize without any size must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
}

///|
test "crop/rotate/quality/format/style 的非法参数走错误分支" {
  try {
    let _ = ImageProcess::new().crop(gravity="face")
    fail("crop face must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().crop(gravity="middle")
    fail("crop unknown gravity must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  try {
    let _ = ImageProcess::new().crop()
    fail("crop needs one param")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  for degree in [-1, 361, 450] {
    try {
      let _ = ImageProcess::new().rotate(degree)
      fail("rotate out of range must raise")
    } catch {
      @error.BadParam(_) => ()
      _other => fail("wrong error arm")
    }
  }
  for q in [-1, 101] {
    try {
      let _ = ImageProcess::new().quality(q)
      fail("quality out of range must raise")
    } catch {
      @error.BadParam(_) => ()
      _other => fail("wrong error arm")
    }
  }
  try {
    let _ = ImageProcess::new().format("raw")
    fail("unknown format must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
  for name in ["", "a/b", "a b", "a?b"] {
    try {
      let _ = ImageProcess::new().style(name)
      fail("bad style name must raise")
    } catch {
      @error.BadParam(_) => ()
      _other => fail("wrong error arm")
    }
  }
  try {
    let _ = ImageProcess::new().text()
    fail("empty process must raise")
  } catch {
    @error.BadParam(_) => ()
    _other => fail("wrong error arm")
  }
}
