# bioemu2-container

**BioEmu2**（Microsoft Research AI for Science）轻量容器镜像，供 HPC 环境的
`apptainer` sandbox 使用。独立构建、独立发布。

BioEmu2 做三件事：预测折叠结构、采样平衡构象系综、按时间向前传播结构
（`bioemu2 predict-structure` / `sample-equilibrium` / `propagate`）。

## 为什么单独出一个镜像

BioEmu2 是 **PyTorch 栈**（torch 2.13 + cuEquivariance），与基于 jax 的结构
预测镜像（如 AlphaFold3 的 jax + cuda12）不同栈：两边都要装 `nvidia-*-cu12`
系 pip 包且版本锁不同，塞同一个镜像/venv 会冲突，因此独立成镜像、互不影响。

## 轻量化设计

| 组件 | 占用（约） | 说明 |
|------|-----------|------|
| `ubuntu:24.04` 基底 | 150 MB | 含 python3-dev（Triton JIT 要 Python.h） |
| torch 2.13.0+cu126 + NVIDIA pip 库 | ~3 GB | V100 专用构建（sm_70） |
| bioemu2 + cuequivariance cu12 | ~300 MB | 源码钉在 commit `8d4a2b72` |
| openmm / rdkit / mdtraj / biotite 等 | ~500 MB | 系统依赖含 libgl（rdkit） |
| **合计** | **约 4–5 GB** | checkpoint 不在镜像内 |

多阶段构建：`builder` → `runtime`，最终镜像不含编译工具链。

## 构建

由 GitHub Actions 自动构建并推到 `ghcr.io`，同时导出 tar 包 artifact
（保留 7 天）给集群离线用。

## 集群上使用

若宿主禁用了 user namespace（如 sysctl `max_user_namespaces=0`），
`apptainer exec` / `run` 不可用。`bioemu-exec.sh` 绕过这个限制：直接调用
sandbox 里的 `ld-linux-x86-64.so.2` 启动容器内程序——容器自带 glibc 自己
加载自己，宿主 glibc 再老也不参与，不需要 namespace、不需要 root。

```bash
# 转 sandbox
apptainer build --fakeroot --sandbox bioemu2.sandbox docker-archive:bioemu2.tar

# 运行（先改 bioemu-exec.sh 里的 SB 路径）
./bioemu-exec.sh bioemu2 --help
./bioemu-exec.sh bioemu2 sample-equilibrium --pdb-id 1AKE --out out/adk
./bioemu-exec.sh bioemu2 predict-structure --pdb-id 1UBQ --num-samples 1 --out out/ubq
```

### checkpoint（不进镜像）

默认从 Hugging Face 缓存下载 `bioemu2-preview`
（[microsoft/bioemu2](https://huggingface.co/microsoft/bioemu2)）。集群上
把缓存放到大盘并挂载，三选一：

```bash
# 1. CLI 参数
./bioemu-exec.sh bioemu2 sample-equilibrium ... --checkpoint-cache-dir /path/to/hf_cache

# 2. 环境变量（挂载目录后设好）
export HF_HUB_CACHE=/path/to/hf_cache    # 或 HF_HOME

# 3. 完全离线：预先放好本地 checkpoint
./bioemu-exec.sh bioemu2 sample-equilibrium ... --checkpoint-path /path/to/model.ckpt
```

### MSA

BioEmu2 用 ColabFold 的 MSA 或自备 A3M 文件做序列比对条件，
数据库/比对文件一律外置，不进镜像。

## GPU 与版本注意

- **V100（sm_70）必须走 cuda12 路径**——本镜像就是按此构建的
  （`torch==2.13.0+cu126` + `cuequivariance-ops-torch-cu12`）。
  官方 CUDA 13 安装（`cuda` extra）要求 sm_75+，V100 不支持，本镜像不提供。
- context-parallel 采样（大体系）需要 **≥4 块 GPU**（`torchrun` + `bioemu2.cp`）。
- Python 3.12：官方 benchmark 用的版本（3.13/3.14 过测试但未评测）。
- 显存不足时看官方 `docs/speed-and-capacity.md`（batch size / 精度选项）。

## 关键实现细节

- **Triton JIT 需要 Python.h**：Triton 运行时编译 C helper，system 解释器
  没有头文件会挂，所以 runtime 阶段仍装 `python3-dev`（pyproject 注释明确
  要求，不是可选项）。
- **cuda12 extra 自带 torch 版本锁**：`torch==2.13.0+cu126`，且 pip 不认
  `tool.uv.sources`，构建时必须显式给 `--extra-index-url
  https://download.pytorch.org/whl/cu126`。
- **bioemu-exec.sh 的 `bioemu2` 分支**：console script 的 shebang 指向
  `/opt/venv/bin/python3`（容器内路径），宿主上不存在，不能直接 exec，
  要借 sandbox 的 `python3.12` 解释脚本文件。
- **源码钉版**：`src/bioemu2-main.tar.gz` = microsoft/bioemu2 @
  `8d4a2b7238716a94543ceaf411dfe32f99c1ae7c`。升级时替换 tar 包并同步
  本文档与 Dockerfile 注释里的 commit。

## License

BioEmu2 以 [MIT](https://github.com/microsoft/bioemu2/blob/main/LICENSE)
发布；checkpoint 见其 Hugging Face 仓库与 MODEL_CARD 说明。
