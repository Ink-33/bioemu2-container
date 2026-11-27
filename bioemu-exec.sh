#!/bin/bash
# bioemu-exec.sh — 用容器自己的 ld-linux + glibc 直接跑 BioEmu2 容器内命令
# 绕过 apptainer user namespace 限制（如宿主 max_user_namespaces=0）：
# 直接调用 sandbox 里的 ld-linux-x86-64.so.2 启动容器内程序，
# 容器 glibc 自加载，不需要 namespace / root
#
# 用法: bioemu-exec.sh <command> [args...]
#   bioemu-exec.sh python --version
#   bioemu-exec.sh bioemu2 sample-equilibrium --pdb-id 1AKE --out out/adk
#   bioemu-exec.sh bioemu2 predict-structure --pdb-id 1UBQ --num-samples 1 --out out/ubq

set -e

SB=/path/to/bioemu2.sandbox        # ← 改成你的 sandbox 路径
LD=$SB/lib64/ld-linux-x86-64.so.2

# 容器内共享库搜索路径（按优先级）：
# torch/cuequivariance 的 NVIDIA pip 库 → torch 本体 → venv → sandbox 系统库
NVIDIA_LIBS=""
for d in "$SB"/opt/venv/lib/python3.12/site-packages/nvidia/*/lib; do
  [ -d "$d" ] || continue
  NVIDIA_LIBS="${NVIDIA_LIBS:+$NVIDIA_LIBS:}$d"
done
LIBPATH="$NVIDIA_LIBS:$SB/opt/venv/lib/python3.12/site-packages/torch/lib"
LIBPATH="$LIBPATH:$SB/opt/venv/lib"
LIBPATH="$LIBPATH:$SB/usr/lib/x86_64-linux-gnu"
LIBPATH="$LIBPATH:$SB/lib/x86_64-linux-gnu"
LIBPATH="$LIBPATH:$SB/usr/lib:$SB/lib"

# 环境变量
export VIRTUAL_ENV=/opt/venv
export PATH="$SB/opt/venv/bin:$SB/usr/bin:$SB/bin:$PATH"
export PYTHONUNBUFFERED=1
export PYTHONHOME=$SB/usr
export PYTHONPATH="$SB/opt/venv/lib/python3.12/site-packages"

# 解析命令
case "$1" in
  python|python3|python3.12)
    shift
    exec "$LD" --library-path "$LIBPATH" "$SB/usr/bin/python3.12" "$@"
    ;;
  bioemu2)
    # console script 带 shebang（指向 /opt/venv），宿主上不存在该路径，
    # 不能直接 exec，借 sandbox 的 python 解释器跑脚本文件
    shift
    exec "$LD" --library-path "$LIBPATH" "$SB/usr/bin/python3.12" \
      "$SB/opt/venv/bin/bioemu2" "$@"
    ;;
  *)
    CMD="$SB/usr/bin/$1"
    if [ ! -f "$CMD" ]; then
      CMD="$SB/bin/$1"
    fi
    shift
    exec "$LD" --library-path "$LIBPATH" "$CMD" "$@"
    ;;
esac
