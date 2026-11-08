#!/bin/bash
# 一键部署 Fun-ASR-Nano 方言识别服务器（自用实测）
# 用法：bash run_funasr_nano.sh
set -e
cd "$(dirname "$0")"

echo "==> 1/5 创建 Python 虚拟环境"
python3 -m venv .venv
source .venv/bin/activate

echo "==> 2/5 安装依赖（首次约 3-10 分钟）"
pip install -q --upgrade pip
pip install -q torch torchaudio
pip install -q funasr fastapi uvicorn python-multipart soundfile

echo "==> 3/5 生成服务脚本"
cat > server_funasr.py <<'PY'
import os, tempfile
from fastapi import FastAPI, UploadFile, File, Form
from funasr import AutoModel
from funasr.utils.postprocess_utils import rich_transcription_postprocess

app = FastAPI()

# 设备自动检测：有 NVIDIA 卡用 cuda，否则 CPU（短音频可接受，稍慢）
import torch
device = "cuda:0" if torch.cuda.is_available() else "cpu"
print(f"[server] 设备: {device}")

# Fun-ASR-Nano-2512：中文/英文/日文 + 7大方言 + 26地区口音（含安徽）
model = AutoModel(
    model="FunAudioLLM/Fun-ASR-Nano-2512",
    hub="hf",
    trust_remote_code=True,
    vad_model="fsmn-vad",
    vad_kwargs={"max_single_segment_time": 30000},
    device=device,
)

@app.post("/api/transcribe")
async def transcribe(file: UploadFile = File(...), language: str = Form("auto"), model: str = Form("auto")):
    # Fun-ASR-Nano 的 language 取 中文/英文/日文；App 传 auto，这里统一按中文
    lang = "中文"
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        tmp.write(await file.read())
        path = tmp.name
    try:
        res = model.generate(input=path, language=lang, use_itn=True, batch_size_s=60)
        text = rich_transcription_postprocess(res[0]["text"])
    finally:
        os.unlink(path)
    return {"text": text}
PY

echo "==> 4/5 启动服务器（首次会自动下载模型，约 1-2GB，耐心等）"
echo ""
echo "    ************************************************************"
echo "    服务器地址（App 里填这个）：http://<本机IP>:7860/api/transcribe"
echo "    查本机 IP：终端输入  ipconfig getifaddr en0    （Mac）"
echo "    手机和电脑需连同一个 WiFi"
echo "    ************************************************************"
echo ""
uvicorn server_funasr:app --host 0.0.0.0 --port 7860