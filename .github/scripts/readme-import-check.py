#!/usr/bin/env python
# README 自带 import 块的自洽闸：代码块里用到的 `@alias.` 必须在那份 import 块里声明过。
#
# 为什么单独一条：readme-check.sh 为了让抽出来的代码能编译，会按用法自己补 import
# （ALIASES + RUNTIME）。那一步一旦自补，README 少写哪一行就永远测不出来——2026-12-10
# 的 `@utf8` 缺口就是这么从两道闸底下漏过去的：包面用户照抄 §装法 的 import 块 +
# §对象操作 的代码块，`moon check` 报 5 个 `Cannot use @utf8: package utf8 is not imported`。
#
# 判据：
#   声明面 = 整份 README 里出现的 `"<包路径>" @<别名>`（「装法」的 moon.pkg 块，
#            以及别的节里"把 … 加进你 moon.pkg"那句话都算）。
#   使用面 = 所有 ```moonbit 代码块里出现的 `@<别名>.`。
#   使用面 ⊆ 声明面 才通过；只声明不使用不算错（文档里可以给出可选项）。
import io
import os
import re
import sys

repo = sys.argv[1] if len(sys.argv) > 1 else "."
src = io.open(os.path.join(repo, "README.md"), encoding="utf-8").read()

blocks = re.findall(r"```moonbit\n(.*?)\n```", src, re.S)
if not blocks:
    raise SystemExit("README has no moonbit code block; this gate would check nothing")
code = "\n".join(blocks)

declared = set(re.findall(r'"[\w/.\-]+"\s+@(\w+)', src))
used = set(re.findall(r"@(\w+)\.", code))
missing = sorted(used - declared)
if missing:
    # 输出保持 ASCII：Windows 的 python 按本地码页打 stdout，中文会变成非 UTF-8 字节，
    # 调用方（bash 闸、CI 日志、mbtx）会因为解码失败看不到真正原因。
    sys.stderr.write(
        "README code blocks use packages not declared in the import block: %s\n"
        "Add them to the moon.pkg block under '## install', or write a line "
        "`\"<package path>\" @<alias>,` in the section that uses them.\n"
        % ", ".join("@" + m for m in missing)
    )
    raise SystemExit(1)
print(
    "README import self-check: %d alias(es) used, all declared (blocks: %d)"
    % (len(used), len(blocks))
)
