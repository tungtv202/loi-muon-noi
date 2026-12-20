# Setup

## Gateway

Use a dedicated Python 3.12 environment on a server you control. For GPU inference, install NVIDIA drivers and CUDA/cuDNN versions compatible with the pinned CTranslate2 package; follow [faster-whisper's GPU instructions](https://github.com/SYSTRAN/faster-whisper#gpu). NVIDIA runtime libraries are not installed or changed by the setup script.

From the checkout on that machine:

```sh
PYTHON_BIN=python3.12 scripts/setup-gateway.sh
.venv/bin/python scripts/download-model.py
mkdir -p "$HOME/.config/loi-community"
cp gateway/gateway.env.example "$HOME/.config/loi-community/gateway.env"
chmod 600 "$HOME/.config/loi-community/gateway.env"
```

Install [Ollama](https://ollama.com/) separately and explicitly download the default text model:

```sh
ollama pull qwen3.5:9b
scripts/start-gateway.sh
```

This starts a foreground service at loopback port 18910. Keep Ollama on loopback port 11434. To run unattended, configure your own service manager with this checkout's absolute start-script path; no machine-specific service unit is bundled.

The environment example lists model root, token path, Ollama URL, inference device, compute type and port. Defaults use the home directory of the account running the gateway. For a CPU experiment set `LOI_ASR_DEVICE=cpu` and `LOI_ASR_COMPUTE_TYPE=int8`. System GPU metrics are unavailable without `nvidia-smi`. Models are not silently downloaded when opening the app.

## Mac connection

Build with `scripts/package-app.sh`, open `dist/Lời Community.app`, then open Settings. The community app uses separate storage and Keychain identifiers and does not import another installation's history or credentials.

For SSH:

1. Configure your own host or alias in `~/.ssh/config`; verify its host key using `ssh user@speech-server` yourself. Key-based noninteractive authentication must work.
2. Set gateway URL to `http://127.0.0.1:18910/v1` and SSH host to your destination, for example `user@speech-server`. Enable the SSH tunnel.
3. The app forwards that local port to the server's loopback port 18910. It can read the token from `~/.config/loi-community/gateway-token` through SSH. If you chose another token path, enter its contents manually into the app's secure token field.

For an existing HTTPS reverse proxy, disable the tunnel and enter `https://speech.example.org/v1` and your token. Plain HTTP is accepted only for loopback. Configure WebSocket proxying and authentication forwarding. Do not put credentials in the URL. When changing token, save it in Settings; never paste it in a public report.

## Permissions and first use

The user grants Microphone access for dictation, Accessibility for global key handling and input insertion, and Screen & System Audio Recording for meeting system audio. Restart after a permission change if macOS asks. Login startup is optional in Settings.

Opening the app prepares the selected models through the configured gateway. Confirm it reports ready, then test in a disposable text document. Right Command toggles speech capture; a second press finalizes and inserts. Context Menu keys depend on keyboard firmware and macOS key mapping; customize bindings when needed.

Keep large-v3 selected for the reference quality setting. Server hardware, competing GPU workloads and model download/install state affect readiness and latency. No live server has been preconfigured in this snapshot.
