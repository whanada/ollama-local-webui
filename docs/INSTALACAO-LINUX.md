# Installing Open WebUI with Ollama on Linux

Open WebUI runs in Docker at `http://127.0.0.1:3000`. Ollama runs as a native Linux service and uses the host’s NVIDIA GPU for inference.

## From GPU to chat
```mermaid
flowchart LR
    subgraph HW["Hardware"]
        direction TB
        GPU["NVIDIA GPU"] <--> VRAM["VRAM"]
    end

    subgraph OS["Operating system · Linux"]
        direction TB
        subgraph KERNEL["Kernel"]
            direction TB
            DRIVER["NVIDIA modules"] --> PCI["PCIe bus"]
        end
        subgraph USERSPACE["User space"]
            CUDA["CUDA libraries"]
        end
        USERSPACE -->|GPU access| KERNEL
    end

    subgraph APP["Application"]
        direction TB
        USER["Browser"] <-->|question and answer| WEB["Open WebUI"]
        PROMPT["System prompt"] --> WEB
        SKILL["Skills"] -.-> WEB
        KNOW["Knowledge · RAG"] -.-> WEB
        WEB <-.->|calls and results| TOOL["Tooling · MCP, OpenAPI, and built-in tools"]
        WEB <-->|context and response| RUN["Ollama"]
        RUN <-->|inference| MODEL["Model · local LLM"]
        WEB <--> HISTORY["SQLite"]
    end

    HW -->|PCIe device| OS
    OS -->|CUDA acceleration| APP
```
The **system prompt** defines the assistant’s role and general rules. [Skills](https://docs.openwebui.com/features/skills/) provide task-specific procedures. **Knowledge** uses retrieval-augmented generation (RAG) to supply relevant document excerpts. [Tools](https://docs.openwebui.com/features/tools/) let the assistant use services such as MCP servers.

Ollama passes the context to the **model**, which returns text or requests a tool call. Open WebUI executes the call and includes the result in the next turn. Dotted lines indicate optional extensions that are unconfigured in this installation. The system prompt, skills, retrieved passages, and tool results contribute to the conversation context without changing the model weights.

## One-command installation
```bash
bash install-linux.sh
```
Run the installer as a regular user with `sudo` access. It detects your distribution and reuses existing installations. You need x86-64 Linux, systemd, and a GPU supported by NVIDIA’s open kernel modules.

| Distribution | NVIDIA driver | initramfs generator |
| --- | --- | --- |
| Fedora | RPM Fusion and `akmods` | `dracut` |
| Debian 12 and 13 | Official NVIDIA repository, APT, and DKMS | `update-initramfs` or `dracut` if already configured |
| RHEL 8, 9, and 10 | Official NVIDIA repository, DNF, and DKMS | `dracut` |

On all distributions, the installer checks `nvidia`, `nvidia_modeset`, `nvidia_drm`, and `nvidia_uvm` before and after generating the image. If the driver requires a reboot, the script reports the expected kernel and exits with code 10. Reboot, confirm MOK enrollment in the firmware if Secure Boot prompts you, and run the command again.

Once the driver works, the installer sets up Docker Compose and Ollama, downloads Qwen3 4B and 8B as needed, starts Open WebUI, and checks SQLite and GPU inference. Each model test uses a 4,096-token context window.

- `--check` returns exit code 2 if any checks remain pending.
- `--rebuild-initramfs` forces a rebuild for the running kernel when the driver is already working.

Debian and RHEL require the distribution repositories to provide headers for the running kernel. RHEL driver installation uses BaseOS, AppStream, CodeReady Builder, and EPEL. The installer follows NVIDIA’s official guides for [Debian](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/debian.html) and [RHEL](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/red-hat-enterprise-linux.html). Both installation paths still need testing on those distributions.

Use the following steps for troubleshooting or manual setup.

## 1. Check Linux and the NVIDIA driver

The test system ran Fedora 44 Workstation x86-64 with kernel `7.3.8-200.fc44.x86_64` and NVIDIA open kernel module 620.85.02. Docker Engine 29.10.1, Compose v5.8.1, and NVIDIA Container Toolkit 1.20.2 were already installed.
```bash
cat /etc/os-release
uname -r
nvidia-smi
cat /proc/driver/nvidia/version
mokutil --sb-state
docker version
docker compose version
```
If the driver is missing on another Fedora host, follow the [RPM Fusion NVIDIA guide](https://rpmfusion.org/Howto/NVIDIA) for that kernel and Secure Boot configuration. On the test host, Secure Boot was disabled and the open NVIDIA module was already loaded. The Open WebUI container only needs access to the Ollama API. Ollama uses the host driver for inference.

## 2. Start Ollama and download the models

If needed, follow the [Ollama Linux installation guide](https://docs.ollama.com/linux). Enable the native service and check the API.
```bash
sudo systemctl enable --now ollama
ollama --version
curl -fsS http://127.0.0.1:11434/api/version
```
On the test system, Ollama 0.40.22 was already running under systemd as the `ollama` user. Port 11434 listens only on the loopback interface.
```bash
ollama pull qwen3:4b
ollama pull qwen3:8b
ollama list
```
| Model | Use in this project |
| --- | --- |
| `qwen3:4b` | Small baseline model. It used about 2.5 GB of disk space on the test system. |
| `qwen3:8b` | [8.19-billion-parameter model](https://ollama.com/library/qwen3:8b) with Q4_K_M quantization. Ollama lists the download at about 5.2 GB. Check runtime memory and context with `ollama ps`. |
| `gemma4:e4b` | Optional local multimodal model. Download it separately to add it to the Open WebUI model menu. |

The test system listed `qwen3:8b` in `ollama list`. Generation and GPU measurements for the 8B model are still pending.

Run these commands to add **Gemma 4 E4B**.
```bash
ollama pull gemma4:e4b
ollama list
```
Once [`gemma4:e4b`](https://ollama.com/library/gemma4:e4b) appears in the list, refresh Open WebUI and select the model.

To verify GPU use with the 8B model, run `ollama run qwen3:8b`, send a short message, and run `ollama ps` in another terminal. The disk space used by the weights can differ from runtime VRAM usage.

## 3. Start Open WebUI

Run these commands from the repository root.
```bash
(umask 077; test -e .env || printf 'WEBUI_SECRET_KEY=%s\n' "$(openssl rand -hex 32)" > .env)
docker compose config --quiet
docker compose up -d
curl -fsS http://127.0.0.1:3000/health
```
Open [Open WebUI](http://127.0.0.1:3000), create the first local administrator account, and select a model in the chat. After pulling another model, wait until it appears in `ollama list` and refresh the page to update the menu.

Compose uses the official `ghcr.io/open-webui/open-webui:slim` image and Linux host networking to reach Ollama at `http://127.0.0.1:11434`. The web interface listens on `127.0.0.1:3000`. The downloaded image reported Open WebUI 0.14.0 for linux/amd64 with digest `sha256:3b7c536d0441ffe9fe38f214f371d294e62e67d1d3dd8fe85bfda2a6379cfbe4`. Future pulls of the `slim` tag may return a different version.

[Official Open WebUI quick start](https://docs.openwebui.com/getting-started/quick-start/)

### Connect an MCP server

1. Start the MCP server and check its **Streamable HTTP** endpoint. With host networking, a server on the same computer can use an address such as `http://127.0.0.1:8000/mcp`. Use your server’s port and path.
2. As an Open WebUI administrator, open **Settings → Integrations → Tools → Connectors**, click **+**, and select **MCP (Streamable HTTP)**. Enter the URL, authentication details, and an identifier such as `local-time`. Click **Verify Connection** and save.
3. Start a chat with a model that supports tool calls. Enable the server under **+ → Tools** and request an action it supports, such as checking the time in São Paulo. Check the chat for the tool call and its result.

Open WebUI executes tool calls and passes the results to the model through Ollama. If the server supports only `stdio` or legacy SSE, use the `mcpo` proxy and register its URL as **OpenAPI**. See the [Open WebUI MCP server guide](https://docs.openwebui.com/features/tools/mcp/).

### Gemma context window for OpenAI-compatible clients

An agent such as Cindy may send system instructions, tool definitions, chat history, and files alongside a short question. The full input and generated tokens share one context window. During a Cindy test, Ollama returned HTTP 400 on `/v1/chat/completions`. The base Gemma model had loaded with a 4,096-token window. The error did not indicate how many tokens Cindy sent.

Ollama’s OpenAI-compatible API has no field for setting the context window. To change it for Gemma alone, create a derived profile with a **16,384-token window**.
```bash
ollama pull gemma4:e4b
ollama create gemma4:e4b-16k -f /dev/stdin <<'EOF'
FROM gemma4:e4b
PARAMETER num_ctx 16384
EOF
```
The profile reuses the downloaded weights and sets the context window for this model ID. In Cindy, open **Settings → Model Providers → Ollama** and select `gemma4:e4b-16k` for a new task. For a custom connection on the same host, use `http://127.0.0.1:11434/v1` as the base URL and `gemma4:e4b-16k` as the model ID.

Verify the profile with `ollama show gemma4:e4b-16k --parameters`. After a response, run `ollama ps` and check the `CONTEXT` column. A local test sent **9,221 input tokens** to `/v1/chat/completions` and received `OK`. Ollama reported a **16,384-token window** and **100% GPU**. The larger window uses more memory and leaves more room for chat history and tools without changing the weights.

[Ollama context settings](https://docs.ollama.com/api/openai-compatibility#setting-the-local-context-size) · [Connecting models in Cindy](https://www.cindy.app/docs/en/models/overview/)

## 4. Storage and operations

Open WebUI stores accounts, chats, and settings in SQLite at `/app/backend/data/webui.db`. Compose mounts `webui-data` at the data directory, which also holds uploads. On the test system, Docker named the volume `ollama-local-webui_webui-data`.

Use `docker compose stop` to stop the service and `docker compose up -d` to restart it with the same volume. **Running `docker compose down -v` deletes the volume and its data.**
```bash
docker compose ps
docker compose logs --tail=80 open-webui
curl -fsS http://127.0.0.1:3000/health
ollama list
ollama ps
ss -ltn | grep -E ':(3000|11434)\b'
```
[Open WebUI database documentation](https://docs.openwebui.com/reference/database-schema/)
