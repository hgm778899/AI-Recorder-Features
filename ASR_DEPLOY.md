# 自部署方言识别引擎指南

App 设置 → 转写 → 转写引擎，现有 4 个选项：

| 引擎 | 说明 | 黄山话 |
|---|---|---|
| Apple 本地 | 系统端侧，离线，普通话/粤语 | ✗ 不支持徽语 |
| 讯飞方言 | 云端，202 方言含黄山 | ✓ 当前最佳 |
| **自建服务器** | 连你自己的服务，可选 SenseVoice / Fun-ASR-Nano / Dolphin | 取决于模型/微调 |
| **端侧离线** | SenseVoice-Small CoreML，本机推理 | 有限（需微调） |

---

## 实测：Fun-ASR-Nano 对比讯飞（黄山话）

**准备**（你本机执行）：

```bash
cd 录音app
bash run_funasr_nano.sh        # 一键装依赖+下模型+起服务
ipconfig getifaddr en0         # 查本机 IP（Mac）
```

等终端出现 `Uvicorn running on http://0.0.0.0:7860` 即就绪。

**App 设置**：
1. 设置 → 转写 → 转写引擎 → **自建服务器**
2. 服务器地址填 `http://<本机IP>:7860/api/transcribe`
3. 识别模型选 **Fun-ASR-Nano（7方言）**

**对比步骤**（同一段录音，双引擎各转一次）：
1. 用 App 录一段黄山话（或导入现成黄山话音频），时长建议 10–30 秒、口齿清晰、环境安静
2. 引擎切回 **讯飞方言** → 转写 → 记录结果 A
3. 引擎切 **自建服务器** → 转写 → 记录结果 B
4. 对比：

| 句子 | 讯飞（A） | Fun-ASR-Nano（B） | 谁对 |
|---|---|---|---|
| 示例：我明早去屯溪买茶叶 | | | |

**判定**：若 B 多数句子可读、关键地名（屯溪/歙县/黟县…）和常用词能对上，说明 Fun-ASR-Nano 对黄山话「意外还行」，本地部署就值了；若 B 大面积乱码，则徽语仍需讯飞或微调。

> 注意：Fun-ASR-Nano 的 26 地区口音里含「安徽」，但「安徽口音」≠「徽语（黄山话）」，实测结果以你录音为准。

---

## 路径 B：自建服务器（推荐，最灵活）

App 通过 HTTP 把录音 POST 到你的服务器，接口约定：

- `POST <你的地址>`，`multipart/form-data`
- 字段 `file`：16kHz 单声道 WAV；字段 `language`：`auto`
- 可选请求头 `Authorization: Bearer <key>`
- 返回 JSON：`{"text": "识别结果"}`（也兼容 `result`/`transcript` 字段或纯文本）

### 最小可运行服务（支持 SenseVoice / Fun-ASR-Nano / Dolphin 三模型）

```bash
pip install funasr fastapi uvicorn python-multipart soundfile
```

`server.py`：

```python
import os, tempfile
from fastapi import FastAPI, UploadFile, File, Form
from funasr import AutoModel
from funasr.utils.postprocess_utils import rich_transcription_postprocess

app = FastAPI()

# 三个模型（首次启动自动下载；按需注释掉不用的，节省内存/显存）
MODELS = {
    "sensevoice": AutoModel(model="iic/SenseVoiceSmall", vad_model="fsmn-vad",
                            vad_kwargs={"max_single_segment_time": 30000}, device="cpu"),
    "funasr-nano": AutoModel(model="FunAudioLLM/Fun-ASR-Nano-2512", hub="hf",
                             trust_remote_code=True, vad_model="fsmn-vad",
                             vad_kwargs={"max_single_segment_time": 30000}, device="cuda:0"),
    # Dolphin：先 pip install funasr 并确认模型可用
    # "dolphin": AutoModel(model="iic/speech_dolphin2_topk_8k_cn_zh-cn_16k-common-vocab5200", device="cpu"),
}

@app.post("/api/transcribe")
async def transcribe(file: UploadFile = File(...), language: str = Form("auto"), model: str = Form("auto")):
    m = MODELS.get(model) or MODELS.get("sensevoice")
    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tmp:
        tmp.write(await file.read())
        path = tmp.name
    try:
        res = m.generate(input=path, language="auto", use_itn=True, batch_size_s=60)
        text = rich_transcription_postprocess(res[0]["text"])
    finally:
        os.unlink(path)
    return {"text": text}
```

```bash
uvicorn server:app --host 0.0.0.0 --port 7860
```

App 里填 `http://<服务器IP>:7860/api/transcribe`，并在「识别模型」选择要用的模型。手机与服务器需同网段（或服务器有公网/内网穿透）。

**模型选择建议**：黄山话属于徽语，三个开源模型均无专门徽语训练；要更广方言覆盖优先 **Fun-ASR-Nano**（吴/粤/闽/客家/赣/湘/晋 7 方言 + 26 地区口音，含安徽口音）或 **Dolphin**（22 方言）。要普通话/粤语高精度选 **SenseVoice**。

---

## 路径 A：端侧离线（SenseVoice CoreML）

- 设置 → 转写引擎 → **端侧离线** → **下载模型**（约 230MB，从 HuggingFace 下载到本机 Documents/sensevoice）。
- 下载后离线推理，音频不出设备，Apple Neural Engine 加速。
- 支持普通话/粤语/英/日/韩。
- ⚠️ **需真机验证**：模拟器无 ANE；推理管线（CTC 解码）首次在真机跑可能需要微调。模型来自 `FluidInference/sensevoice-small-coreml`。

---

## 关于黄山话（徽语）的现实

徽语是**低资源方言**，上述开源模型默认都**没有专门的黄山话训练**，纯黄山话准确率大概率不如讯飞云端。要真正提升，需**微调**：

1. 收集黄山话音频 + 对应文本（参考四川话案例需 200+ 小时标注数据；徽语数据更稀缺，可自录自标）。
2. 用 FunASR 微调 SenseVoice/Paraformer（官方提供 finetune 脚本）。
3. 把微调后的模型部署到路径 B 的服务器，或转 CoreML 走路径 A。

微调是 ML 工程，不是简单部署；但这是本地超越讯飞黄山话精度的唯一正路。