#!/usr/bin/env bash
# 只拿 README 当安装说明：在一个空工程里照抄 `moon add` 清单、`moon.pkg` import 块与
# 「最小用法」代码块，从注册表装、真编译、真跑。
#
# 与 readme-check.sh 的分工：那个把代码块灌进指向本仓源码的 workspace，验的是"代码形状"；
# 这个不引用本仓源码，验的是"照注册表页面抄能不能用起来"。发布后的 consumer 腿跑这一条，
# 安装清单少一件、别名对不上、代码块引用了没装的包，都会在这里红。
set -euo pipefail
: "${MOON_HOME:?需要先 export MOON_HOME}"
cd "$(dirname "$0")/../.."
REPO=$(pwd -W 2>/dev/null || pwd)
WORK=$(mktemp -d "${TMPDIR:-/tmp}/moonoss-pkg-check.XXXXXX")
trap 'rm -rf "$WORK"' EXIT

# 与 readme-check.sh 同一条闸：消费方最先抄的就是「装法」的 import 块，
# 少了哪一行，包面用户第一步就撞 `package ... is not imported`。
python "$REPO/.github/scripts/readme-import-check.py" "$REPO"

python - "$REPO" "$WORK" <<'PY'
import io, os, re, sys

repo, work = sys.argv[1], sys.argv[2]
src = io.open(os.path.join(repo, "README.md"), encoding="utf-8").read()

adds = re.findall(r"^moon add .+$", src, re.M)
if not adds:
    raise SystemExit("README 里没有 moon add 清单，安装面这条腿等于没跑")
section = src.split("## 装法", 1)
if len(section) != 2:
    raise SystemExit("README 里没有「装法」节，安装面这条腿等于没跑")
pkg = re.search(r"```moonbit\n(.*?)\n```", section[1], re.S)
usage = re.search(r"## 最小用法\s+```moonbit\n(.*?)\n```", src, re.S)
if not pkg:
    raise SystemExit("「装法」节里没有 moonbit 的 moon.pkg import 块")
if not usage:
    raise SystemExit("README 里没有「最小用法」的 moonbit 代码块")

os.makedirs(os.path.join(work, "lib"))
io.open(os.path.join(work, "moon.mod"), "w", encoding="utf-8").write(
    'name = "mldong/readme_pkg_check"\nversion = "0.0.0"\npreferred_target = "wasm"\n'
)
io.open(os.path.join(work, "lib", "moon.pkg"), "w", encoding="utf-8").write(
    pkg.group(1) + "\n"
)
# 用普通 .mbt 而不是 *_test.mbt：黑盒测试包里的 import 会被判成 unused_package，
# 而 README 是给普通消费代码抄的。
#
# 同时灌「最小用法」与「对象操作（离线可跑）」两块：只灌前一块时，「装法」里声明的包
# （@utf8 等）会有一半用不到，日志里就是一片 unused_package 警告；两块一起灌才是消费方
# 真会抄的那一套，也让零警告口径可以挂到这条腿上。
objects = re.search(r"## 对象操作（离线可跑）.*?```moonbit\n(.*?)\n```", src, re.S)
blocks = [usage.group(1)]
if objects:
    blocks.append(objects.group(1))
io.open(os.path.join(work, "lib", "readme.mbt"), "w", encoding="utf-8").write(
    "\n".join(blocks) + "\n"
)
io.open(os.path.join(work, "adds.sh"), "w", encoding="utf-8").write(
    "\n".join(adds) + "\n"
)
PY

cd "$WORK"
moon update >/dev/null 2>&1 || true
bash adds.sh
echo "解析到的版本：$(grep -oE 'mldong/moon-oss@[0-9.]+' moon.mod | head -1)"
moon check --target wasm --no-render
moon test --target wasm --no-render
echo "README PACKAGE CHECK PASS（按 README 清单装到、真编译、真跑）"
