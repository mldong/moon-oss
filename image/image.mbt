///|
/// mldong/moon-oss/image —— `x-oss-process` 图片处理的参数构造器（Issues #3）。
///
/// 立场：只做"拼处理参数"，不做本地图像编解码；拼好的串交给 `oss` 包的
/// `get_object(process~)` 或 `presigned_get_url(process~)`，处理在 OSS 服务端实时发生。
///
/// 动作串语法（官方文档钉形）：动作以 `/` 连接，动作内参数以 `,` 连接，参数形如
/// `key_value`——例：`image/resize,w_100/format,webp`。`style` 是**独立的顶层前缀**
/// （`style/<名>`），样式本身就是一条完整处理链，不与 image/ 动作混排。
///
/// 参数范围按官方文档钉死，越界与未知值在构造期就拒（`BadParam`），不替服务端猜：
/// · resize：`w`/`h`/`l`/`s` ∈ [1,16384]，`p` ∈ [1,1000]，模式 ∈ lfit/mfit/fill/pad/fixed，
///   `limit` 默认 true（放大要显式关），`color` 是 pad 填充色的 6 位 RGB（默认 FFFFFF）；
/// · crop：`w`/`h` ∈ [0,16384]（超出原图服务端自动裁到边界），`x`/`y` ≥ 0，`g` 取九宫格
///   九个方位（`g_face`/`g_auto` 需要 IMM 绑定，本包不支持、构造期拒绝）；
/// · rotate：[0,360]，顺时针；quality：`q` ∈ [0,100]（绝对质量；相对质量这一档不做）；
/// · format：官方全集 jpg/png/bmp/webp/gif/tiff/heic/avif；auto-orient：0/1。
/// 明确不做：LiveChannel、文档处理、水印、二维码等其它 x-oss-process 族；crop 的
/// 位移参数（dx/dy）与智能裁剪（g_face/g_auto/ratio）。

///|
pub struct ImageProcess {
  priv parts : Array[String]
}

///|
pub fn ImageProcess::new() -> ImageProcess {
  { parts: [], }
}

///|
/// 拼出最终的 `x-oss-process` 值。至少要有一个动作；`style` 若出现必须独占；
/// image 动作链整体挂官方的 `image/` 前缀，style 用自己的 `style/` 前缀。
pub fn ImageProcess::text(self : ImageProcess) -> String raise @error.OssError {
  if self.parts.is_empty() {
    raise @error.BadParam("image process is empty")
  }
  let mut has_style = false
  let mut all_style = true
  for part in self.parts {
    if part.has_prefix("style/") {
      has_style = true
    } else {
      all_style = false
    }
  }
  if has_style && !all_style {
    raise @error.BadParam(
      "style is a standalone process and cannot be combined with actions",
    )
  }
  let joined = join_parts(self.parts)
  if all_style {
    joined
  } else {
    "image/" + joined
  }
}

///|
fn join_parts(parts : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for part in parts {
    if !first {
      out = out + "/"
    }
    out = out + part
    first = false
  }
  out
}

///|
fn join_pairs(pairs : Array[String]) -> String {
  let mut out = ""
  let mut first = true
  for pair in pairs {
    if !first {
      out = out + ","
    }
    out = out + pair
    first = false
  }
  out
}

///|
/// 缩放。五个尺寸参数（`w`/`h`/`l`/`s`/`p`）至少给一个；`w`/`h`/`l`/`s` ∈ [1,16384]、
/// `p` ∈ [1,1000]；`mode` 给定值大小写不敏感，钉成官方小写拼写；`limit=false` 才会
/// 发出 `limit_0`（放大必须显式关掉这一档）；`color` 只在 pad 填充时有意义，给 6 位
/// RGB（不区分大小写，落串转小写）。
pub fn ImageProcess::resize(
  self : ImageProcess,
  w~ : Int32? = None,
  h~ : Int32? = None,
  l~ : Int32? = None,
  s~ : Int32? = None,
  p~ : Int32? = None,
  mode~ : String = "",
  limit~ : Bool = true,
  color~ : String = "",
) -> ImageProcess raise @error.OssError {
  let pairs : Array[String] = []
  match w {
    Some(v) => {
      check_range(v, 1, 16384, "resize w")
      pairs.push("w_" + v.to_string())
    }
    None => ()
  }
  match h {
    Some(v) => {
      check_range(v, 1, 16384, "resize h")
      pairs.push("h_" + v.to_string())
    }
    None => ()
  }
  match l {
    Some(v) => {
      check_range(v, 1, 16384, "resize l")
      pairs.push("l_" + v.to_string())
    }
    None => ()
  }
  match s {
    Some(v) => {
      check_range(v, 1, 16384, "resize s")
      pairs.push("s_" + v.to_string())
    }
    None => ()
  }
  match p {
    Some(v) => {
      check_range(v, 1, 1000, "resize p")
      pairs.push("p_" + v.to_string())
    }
    None => ()
  }
  if !mode.is_empty() {
    let m = mode.to_lower()
    if m != "lfit" && m != "mfit" && m != "fill" && m != "pad" && m != "fixed" {
      raise @error.BadParam(
        "resize mode must be lfit/mfit/fill/pad/fixed, got: " + mode,
      )
    }
    pairs.push("m_" + m)
  }
  if !limit {
    pairs.push("limit_0")
  }
  if !color.is_empty() {
    pairs.push("color_" + rgb6(color))
  }
  if pairs.is_empty() {
    raise @error.BadParam("resize needs one of w/h/l/s/p")
  }
  self.parts.push("resize," + join_pairs(pairs))
  self
}

///|
/// 裁剪。`w`/`h` ∈ [0,16384]（0 与缺省都是"到边界"）、`x`/`y` ≥ 0；`gravity` 给九宫格
/// 方位（nw/north/ne/west/center/east/sw/south/se，大小写不敏感）。`g_face`/`g_auto`
/// 需要绑定 IMM Project，不在本包支持面里，构造期拒绝。
pub fn ImageProcess::crop(
  self : ImageProcess,
  w~ : Int32? = None,
  h~ : Int32? = None,
  x~ : Int32? = None,
  y~ : Int32? = None,
  gravity~ : String = "",
) -> ImageProcess raise @error.OssError {
  let pairs : Array[String] = []
  match w {
    Some(v) => {
      check_range(v, 0, 16384, "crop w")
      pairs.push("w_" + v.to_string())
    }
    None => ()
  }
  match h {
    Some(v) => {
      check_range(v, 0, 16384, "crop h")
      pairs.push("h_" + v.to_string())
    }
    None => ()
  }
  match x {
    Some(v) => {
      check_range(v, 0, 16384, "crop x")
      pairs.push("x_" + v.to_string())
    }
    None => ()
  }
  match y {
    Some(v) => {
      check_range(v, 0, 16384, "crop y")
      pairs.push("y_" + v.to_string())
    }
    None => ()
  }
  if !gravity.is_empty() {
    let g = gravity.to_lower()
    if g == "face" || g == "auto" {
      raise @error.BadParam(
        "crop gravity face/auto needs an IMM project binding and is not supported here",
      )
    }
    let known : Array[String] = [
      "nw", "north", "ne", "west", "center", "east", "sw", "south", "se",
    ]
    let mut hit = false
    for k in known {
      if g == k {
        hit = true
      }
    }
    if !hit {
      raise @error.BadParam(
        "crop gravity must be one of the nine-grid positions, got: " + gravity,
      )
    }
    pairs.push("g_" + g)
  }
  if pairs.is_empty() {
    raise @error.BadParam("crop needs one of w/h/x/y/g")
  }
  self.parts.push("crop," + join_pairs(pairs))
  self
}

///|
/// 旋转，顺时针，度数 ∈ [0,360]。
pub fn ImageProcess::rotate(
  self : ImageProcess,
  degree : Int32,
) -> ImageProcess raise @error.OssError {
  check_range(degree, 0, 360, "rotate degree")
  self.parts.push("rotate," + degree.to_string())
  self
}

///|
/// 质量变换，绝对质量 `q` ∈ [0,100]（JPG/WebP）。相对质量这一档不做（明确切割）。
pub fn ImageProcess::quality(
  self : ImageProcess,
  q : Int32,
) -> ImageProcess raise @error.OssError {
  check_range(q, 0, 100, "quality q")
  self.parts.push("quality,q_" + q.to_string())
  self
}

///|
/// 格式转换。官方全集 jpg/png/bmp/webp/gif/tiff/heic/avif，值大小写不敏感。
pub fn ImageProcess::format(
  self : ImageProcess,
  target : String,
) -> ImageProcess raise @error.OssError {
  let f = target.to_lower()
  let known : Array[String] = [
    "jpg", "png", "bmp", "webp", "gif", "tiff", "heic", "avif",
  ]
  let mut hit = false
  for k in known {
    if f == k {
      hit = true
    }
  }
  if !hit {
    raise @error.BadParam(
      "format target must be jpg/png/bmp/webp/gif/tiff/heic/avif, got: " +
      target,
    )
  }
  self.parts.push("format," + f)
  self
}

///|
/// 自动方向：先按 EXIF 旋转信息转正再做其它处理。`enable=false` 发 `auto-orient,0`。
pub fn ImageProcess::auto_orient(
  self : ImageProcess,
  enable~ : Bool = true,
) -> ImageProcess {
  self.parts.push(if enable { "auto-orient,1" } else { "auto-orient,0" })
  self
}

///|
/// 样式：控制台里配好的处理链，走 `style/<名>` 顶层前缀。名字不能为空、不能带
/// `/`、`?` 或空白——那类字符是把它当独立参数拼坏的前兆。
pub fn ImageProcess::style(
  self : ImageProcess,
  name : String,
) -> ImageProcess raise @error.OssError {
  if name.is_empty() {
    raise @error.BadParam("style name is empty")
  }
  if name.contains("/") || name.contains("?") || name.contains(" ") {
    raise @error.BadParam("style name must be a bare name, got: " + name)
  }
  self.parts.push("style/" + name)
  self
}

///|
fn check_range(
  value : Int32,
  lo : Int32,
  hi : Int32,
  name : String,
) -> Unit raise @error.OssError {
  if value < lo || value > hi {
    raise @error.BadParam(
      name +
      " must be in [" +
      lo.to_string() +
      "," +
      hi.to_string() +
      "], got: " +
      value.to_string(),
    )
  }
}

///|
/// 6 位 RGB：不区分大小写，落串转小写（官方示例值就是小写十六进制）。
fn rgb6(color : String) -> String raise @error.OssError {
  let c = color.to_lower()
  if c.length() != 6 {
    raise @error.BadParam("color must be a 6-digit RGB hex, got: " + color)
  }
  for ch in c {
    let ok = (ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')
    if !ok {
      raise @error.BadParam("color must be a 6-digit RGB hex, got: " + color)
    }
  }
  c
}
