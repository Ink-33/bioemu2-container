# BioEmu2 轻量容器 —— 供 apptainer sandbox 使用（独立于 af3-container）
#
# 设计要点：
#   1. 为什么单独出镜像：BioEmu2 是 PyTorch 栈，与 AF3 镜像的 jax[cuda12] 在
#      nvidia-*-cu12 pip 包上有版本锁冲突；拆开后 AF3 镜像完全不动
#   2. V100 (sm_70) 走 cuda12 安装路径：torch==2.13.0+cu126 + cuequivariance cu12。
#      CUDA 13 的 cuda extra 要求 sm_75+，V100 不能用，所以本镜像只提供 cuda12
#   3. Triton JIT 在运行时编译 C helper 需要 Python.h → runtime 阶段也要 python3-dev
#   4. checkpoint 不进镜像：运行时从 Hugging Face 缓存或挂载目录加载
#
# 本地构建：
#   podman build --squash -t bioemu2:latest -f Dockerfile .
#   podman save -o bioemu2.tar docker-archive:bioemu2:latest
# 集群转 sandbox：
#   apptainer build --fakeroot --sandbox bioemu2.sandbox docker-archive:bioemu2.tar

# ---------- 阶段 1：构建 venv ----------
FROM ubuntu:24.04 AS builder
ENV DEBIAN_FRONTEND=noninteractive
ENV VIRTUAL_ENV=/opt/venv
ENV PATH=/opt/venv/bin:$PATH

RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-venv python3-dev \
        build-essential ca-certificates \
    && rm -rf /var/lib/apt/lists/* \
    && python3 -m venv /opt/venv \
    && pip install --upgrade pip setuptools wheel

# bioemu2 源码（钉在 commit 8d4a2b72，见 README）；cuda12 extra = V100 路径，
# 内部锁定 torch==2.13.0+cu126，需显式给 cu126 索引（pip 不认 tool.uv.sources）
COPY src/bioemu2-main.tar.gz /tmp/bioemu2.tar.gz
RUN mkdir -p /opt/bioemu2 \
    && tar -xzf /tmp/bioemu2.tar.gz -C /opt/bioemu2 --strip-components=1 \
    && rm /tmp/bioemu2.tar.gz \
    && pip install --prefer-binary "/opt/bioemu2[cuda12]" \
         --extra-index-url https://download.pytorch.org/whl/cu126

# ---------- 阶段 2：轻量运行时 ----------
FROM ubuntu:24.04 AS runtime
ENV DEBIAN_FRONTEND=noninteractive
ENV VIRTUAL_ENV=/opt/venv
ENV PATH=/opt/venv/bin:$PATH
ENV PYTHONUNBUFFERED=1

# python3-dev：Triton JIT 编译要 Python.h
# libgl/xrender/glib：rdkit；libgomp：torch/numba
RUN apt-get update && apt-get install -y --no-install-recommends \
        python3 python3-dev libpython3.12 \
        libgomp1 libglib2.0-0 \
        libgl1 libxrender1 libxext6 \
        ca-certificates \
    && rm -rf /var/lib/apt/lists/*

# 从 builder 拷 venv
COPY --from=builder /opt/venv /opt/venv

# 自检（import + CLI）
RUN python -c "import importlib;\
mods=['bioemu2','torch','rdkit','mdtraj','openmm','cuequivariance'];\
[print('OK', m, getattr(importlib.import_module(m),'__version__','')) for m in mods];\
import torch; print('torch cuda build:', torch.version.cuda)" \
    && bioemu2 --help > /tmp/bioemu_help.txt \
    && head -5 /tmp/bioemu_help.txt

WORKDIR /work
CMD ["bioemu2", "--help"]
