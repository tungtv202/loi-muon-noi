# Third-party components

Dependencies are installed separately; this source archive does not vendor their source or model weights. Consult each project's license and notices for the version you distribute.

| Component | Upstream | License reference |
| --- | --- | --- |
| FastAPI | https://github.com/fastapi/fastapi | MIT |
| Starlette | https://github.com/Kludex/starlette | BSD-3-Clause |
| Uvicorn | https://github.com/Kludex/uvicorn | BSD-3-Clause |
| HTTPX | https://github.com/encode/httpx | BSD-3-Clause |
| python-multipart | https://github.com/Kludex/python-multipart | Apache-2.0 |
| NumPy | https://github.com/numpy/numpy | BSD-3-Clause |
| faster-whisper | https://github.com/SYSTRAN/faster-whisper | MIT |
| CTranslate2 | https://github.com/OpenNMT/CTranslate2 | MIT |
| websockets | https://github.com/python-websockets/websockets | BSD-3-Clause |
| Ollama (separate service) | https://github.com/ollama/ollama | MIT |

This is not an exhaustive inventory of transitive dependencies. Generate and review the installed inventory before distributing a gateway environment. Apple SDKs and frameworks are supplied separately under Apple's terms.

Whisper weights, the selected Ollama model, CUDA and cuDNN have separate terms. Check their upstream model cards and runtime licenses before downloading or redistributing. The model downloader retrieves converted weights from Hugging Face; no weights are included here.

The application icon was generated during product design. Its original-file metadata has been removed. The owner's license decision must also cover the original project branding; no third-party trademark permission is implied.
