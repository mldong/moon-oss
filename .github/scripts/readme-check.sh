#!/usr/bin/env bash
# 把 README 的「最小用法」代码块逐字抽出来，灌进一个指向本仓源码的独立工程，真编译真跑。
#
# 判的是"文档写的形状就是用户抄了能跑的东西"。发布之后这份门禁不改口径：workspace 的 member
# 仍指本仓源码，pin 从 moon.mod 现读，不写死版本号。
#
# 通过 = 零警告 + failed: 0。警告不许豁免：抽出来的代码是真代码，报警告就是真问题。
set -euo pipefail
: "${MOON_HOME:?需要先 export MOON_HOME}"
cd "$(dirname "$0")/../.."
REPO=$(pwd -W 2>/dev/null || pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/moonoss-readme-check.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# README 自带 import 块的自洽闸（12-10）：代码块用到的 @alias 必须在「装法」块里声明过。
# 下面那段 python 为了让抽出来的代码能编译，会按用法自己补 import——先不跑这一条，
# README 少写哪一行就永远测不出来（@utf8 的缺口正是这么漏的）。
python "$REPO/.github/scripts/readme-import-check.py" "$REPO"

CHECK="$WORK/readme_check"
ENTRY="$WORK/readme_entry"
mkdir -p "$CHECK" "$ENTRY"

VERSION=$(sed -nE 's/^version = "([^"]+)".*/\1/p' moon.mod | head -1)
ASYNC=$(sed -nE 's/.*"moonbitlang\/async@([^"]+)".*/\1/p' moon.mod | head -1)
HUTOOL=$(sed -nE 's/.*"mldong\/moon-hutool@([^"]+)".*/\1/p' moon.mod | head -1)
for pair in "readme_check:$CHECK" "readme_entry:$ENTRY"; do
  name=${pair%%:*}; dir=${pair#*:}
  {
    echo "name = \"mldong/$name\""
    echo 'version = "0.0.0"'
    echo 'preferred_target = "wasm"'
    echo 'import {'
    echo "  \"mldong/moon-oss@$VERSION\","
    echo "  \"moonbitlang/async@$ASYNC\","
    echo "  \"mldong/moon-hutool@$HUTOOL\","
    echo '}'
  } > "$dir/moon.mod"
done

python - "$REPO" "$CHECK" <<'PY'
import io, os, re, sys

repo, check = sys.argv[1], sys.argv[2]
# alias -> 包路径；抽出来的代码里出现过 @alias. 才引，多引一个包对包本身就是 unused_package。
ALIASES = [
    ("sdk", "mldong/moon-oss/oss"),
    ("ossauth", "mldong/moon-oss/auth"),
    ("ossconfig", "mldong/moon-oss/config"),
    ("osserror", "mldong/moon-oss/error"),
    ("transport", "mldong/moon-hutool/http"),
    ("xml", "mldong/moon-oss/oss"),
    ("image", "mldong/moon-oss/image"),
]
RUNTIME = [
    ("utf8", "moonbitlang/core/encoding/utf8"),
    ("env", "moonbitlang/core/env"),
]

src = io.open(os.path.join(repo, "README.md"), encoding="utf-8").read()
found = re.search(r"## 最小用法\s+```moonbit\n(.*?)\n```", src, re.S)
if not found:
    raise SystemExit("README 里没有「最小用法」的 moonbit 代码块，这条门禁等于没跑")
code = found.group(1)
# 图片处理节（Issues #3）：有就一起抽出来真编译真跑——文档块不进门禁就会烂
blocks = [code]
objects = re.search(r"## 对象操作（离线可跑）.*?```moonbit\n(.*?)\n```", src, re.S)
if objects:
    blocks.append(objects.group(1))
image = re.search(r"## 图片处理（x-oss-process）.*?```moonbit\n(.*?)\n```", src, re.S)
if image:
    blocks.append(image.group(1))
all_code = "\n".join(blocks)
if "async test" not in all_code and "test \"" not in all_code:
    raise SystemExit("README 的代码块里没有 test：它不会被执行，门禁就只剩编译")
io.open(os.path.join(check, "readme_oss_test.mbt"), "w",
        encoding="utf-8", newline="\n").write(all_code + "\n")

entries = []
for alias, pkg in ALIASES + RUNTIME:
    if ("@" + alias + ".") in all_code:
        entries.append('  "%s" @%s,' % (pkg, alias))
# async 运行时只在抽出来的代码真用得上时才引：文档块可能是纯同步的（例如只算签名与 URL），
# 无条件引就是 unused_package 警告，零警告口径下会把门禁永久钉红。
if any(tok in all_code for tok in ("async test", "await ", "@async.")):
    entries.append('  "moonbitlang/async",')
Q = chr(34)
text = (
    "import {" + "\n" + "\n".join(entries) + "\n"
    + "} for " + Q + "test" + Q + "\n\n"
    + "supported_targets = " + Q + "wasm+native" + Q + "\n"
)
io.open(os.path.join(check, "moon.pkg"), "w", encoding="utf-8", newline="\n").write(text)
print("extracted %d block(s), imports %d" % (len(blocks), len(entries)))

# 「最小用法」里的 async 入口骨架（0.25.3 补的可执行入口形状）也真编译：
# 只进 import 自洽闸、不进编译闸的话，文档块会烂在先。
entry = next((b for b in re.findall(r"```moonbit\n(.*?)\n```", src, re.S)
              if b.lstrip().startswith("async fn main")), None)
edir = os.path.join(os.path.dirname(check), "readme_entry")
if entry and os.path.isdir(edir):
    io.open(os.path.join(edir, "main.mbt"), "w",
            encoding="utf-8", newline="\n").write(entry + "\n")
    eentries = []
    for alias, pkg in ALIASES + RUNTIME:
        if ("@" + alias + ".") in entry:
            eentries.append('  "%s" @%s,' % (pkg, alias))
    if any(tok in entry for tok in ("async test", "await ", "@async.")):
        eentries.append('  "moonbitlang/async",')
    etext = (
        "import {" + "\n" + "\n".join(eentries) + "\n"
        + "}\n\n"
        + "pkgtype(kind: " + Q + "executable" + Q + ")\n\n"
        + "supported_targets = " + Q + "wasm+native" + Q + "\n"
    )
    io.open(os.path.join(edir, "moon.pkg"), "w", encoding="utf-8", newline="\n").write(etext)
    print("entry block: async fn main, imports %d" % len(eentries))
PY

{
  echo 'members = ['
  echo "  \"$REPO\","
  echo '  "./readme_check",'
  if [ -f "$ENTRY/main.mbt" ]; then echo '  "./readme_entry",'; fi
  echo ']'
} > "$WORK/moon.work"

cd "$WORK"
log=$(moon test --target wasm -j 1 ./readme_check 2>&1) || true
printf '%s\n' "$log" | tail -5
if [ "$(printf '%s\n' "$log" | bash "$REPO/.github/scripts/own-warn.sh")" != "0" ]; then
  printf '%s\n' "$log" | grep -B2 -A 8 "Warning" | head -40
  echo "README CHECK FAIL: 抽出来的代码有本仓警告（零警告口径下这是错误）" >&2
  exit 1
fi
if printf '%s' "$log" | grep -q "failed: 0"; then
  echo "README CHECK PASS（零警告，真编译真跑）"
else
  echo "README CHECK FAIL" >&2
  exit 1
fi

# 入口骨架块：真编译（不跑，跑起来会打公网端点）
if [ -f "$ENTRY/main.mbt" ]; then
  elog=$(moon build --target wasm ./readme_entry 2>&1) || {
    printf '%s\n' "$elog" | tail -20
    echo "README CHECK FAIL: 「最小用法」的 async 入口骨架编译不过" >&2
    exit 1
  }
  if [ "$(printf '%s\n' "$elog" | bash "$REPO/.github/scripts/own-warn.sh")" != "0" ]; then
    printf '%s\n' "$elog" | grep -B2 -A 8 "Warning" | head -40
    echo "README CHECK FAIL: async 入口骨架有本仓警告（零警告口径下这是错误）" >&2
    exit 1
  fi
  echo "README ENTRY PASS（async 入口骨架真编译）"
fi
