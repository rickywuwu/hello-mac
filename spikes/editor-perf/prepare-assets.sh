#!/usr/bin/env bash
# 把锁定版本的 wangEditor 5 UMD 资源复制到 Spike 的本地资源目录。
# 运行前需要当前仓库已安装 node_modules（@wangeditor/editor 5.1.23）。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SRC="$ROOT/node_modules/@wangeditor/editor/dist"
DST="$ROOT/spikes/editor-perf/Sources/EditorPerfSpike/Resources/vendor"

if [[ ! -f "$SRC/index.js" ]]; then
  echo "找不到 $SRC/index.js，请先在仓库根目录执行 npm install" >&2
  exit 1
fi

mkdir -p "$DST"
cp "$SRC/index.js" "$DST/index.js"
cp "$SRC/css/style.css" "$DST/style.css"
echo "已复制 wangEditor 资源到 $DST"
