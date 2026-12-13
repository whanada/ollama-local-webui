# Instalação do Open WebUI com Ollama no Linux

Aplicação local em `http://127.0.0.1:3000`, com Open WebUI em Docker, Ollama como serviço nativo e inferência na NVIDIA do host.

## Fluxo da GPU ao chat

```mermaid
flowchart LR
    subgraph HW["Hardware"]
        direction TB
        GPU["GPU NVIDIA"] <--> VRAM["VRAM"]
    end

    subgraph OS["Sistema operacional · Linux"]
        direction TB
        subgraph KERNEL["Kernel"]
            direction TB
            DRIVER["Módulos NVIDIA"] --> PCI["Barramento PCIe"]
        end
        subgraph USERSPACE["Espaço de usuário"]
            CUDA["Bibliotecas CUDA"]
        end
        USERSPACE -->|acesso à GPU| KERNEL
    end

    subgraph APP["Aplicação"]
        direction TB
        USER["Navegador"] <-->|pergunta e resposta| WEB["Open WebUI"]
        PROMPT["System prompt"] --> WEB
        SKILL["Skills"] -.-> WEB
        KNOW["Knowledge · RAG"] -.-> WEB
        WEB <-.->|chamadas e resultados| TOOL["Tooling · MCP, OpenAPI e ferramentas internas"]
        WEB <-->|contexto e resposta| RUN["Ollama"]
        RUN <-->|inferência| MODEL["Model · LLM local"]
        WEB <--> HISTORY["SQLite"]
    end

    HW -->|dispositivo PCIe| OS
    OS -->|aceleração via CUDA| APP
```

O **system prompt** define papel e regras gerais. As **skills** acrescentam procedimentos para tarefas específicas. **Knowledge** fornece trechos relevantes dos documentos por RAG. **Tooling** dá acesso a ferramentas, como um servidor MCP. O **modelo** recebe o contexto pelo Ollama e devolve texto ou solicita uma ferramenta. Nesse caso, o Open WebUI faz a chamada e inclui o resultado na próxima rodada. [Skills](https://docs.openwebui.com/features/skills/) · [Ferramentas](https://docs.openwebui.com/features/tools/)

As linhas pontilhadas mostram extensões opcionais, ainda sem configuração nesta instalação. O system prompt, as skills, o conhecimento recuperado e os resultados de ferramentas entram no contexto da conversa e preservam os pesos do modelo.

## Instalação em um comando

```bash
bash install-linux.sh
```

Execute como usuário normal, com acesso a `sudo`. O script detecta a distribuição e reaproveita instalações existentes. Requer systemd, Linux x86-64 e uma GPU compatível com o módulo aberto da NVIDIA.

| Distribuição | Driver NVIDIA | Gerador do initramfs |
| --- | --- | --- |
| Fedora | RPM Fusion e `akmods` | `dracut` |
| Debian 12 e 13 | Repositório oficial NVIDIA, APT e DKMS | `update-initramfs` ou `dracut` se este já for o gerador instalado |
| RHEL 8, 9 e 10 | Repositório oficial NVIDIA, DNF e DKMS | `dracut` |

Em todas essas rotas, o instalador verifica `nvidia`, `nvidia_modeset`, `nvidia_drm` e `nvidia_uvm` antes e depois de gerar a imagem. Se o driver precisar de um reboot, o script sai com código 10 e informa o kernel esperado. Após reiniciar, execute o mesmo comando. Se o Secure Boot pedir a inscrição MOK, faça a confirmação no firmware durante esse reboot.

Com o driver operacional, o script prepara Docker Compose e Ollama, baixa o Qwen3 4B e 8B se necessário, inicia o Open WebUI e valida SQLite e inferência com uso da GPU. O teste de cada modelo usa 4.096 tokens de contexto. O modo `--check` retorna código 2 se houver verificações pendentes. A opção `--rebuild-initramfs` força a reconstrução do initramfs para o kernel em execução quando o driver já está funcionando.

As etapas abaixo servem de referência para diagnóstico e reprodução manual.

Em Debian e RHEL, os headers do kernel em execução precisam estar disponíveis nos repositórios da distribuição. Em RHEL, a instalação do driver usa BaseOS, AppStream, CodeReady Builder e EPEL. Os caminhos Debian e RHEL foram implementados a partir dos guias oficiais e ainda precisam de teste em hosts dessas distribuições. [NVIDIA para Debian](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/debian.html) · [NVIDIA para RHEL](https://docs.nvidia.com/datacenter/tesla/driver-installation-guide/latest/red-hat-enterprise-linux.html)

## 1. Conferir Linux e NVIDIA

O ambiente verificado foi Fedora 44 Workstation x86-64, kernel `7.3.8-200.fc44.x86_64` e módulo aberto NVIDIA 620.85.02. Docker Engine 29.10.1, Compose v5.8.1 e NVIDIA Container Toolkit 1.20.2 já estavam instalados.

```bash
cat /etc/os-release
uname -r
nvidia-smi
cat /proc/driver/nvidia/version
mokutil --sb-state
docker version
docker compose version
```

Se o driver estiver faltando em outra máquina, consulte o procedimento de instalação do RPM Fusion e siga as instruções correspondentes ao kernel e ao Secure Boot dessa máquina. Na máquina validada, o Secure Boot já estava desativado e o módulo aberto NVIDIA já estava carregado. O container do Open WebUI só precisa acessar a API do Ollama. O driver do host atende a inferência nativa.

[Guia NVIDIA do RPM Fusion](https://rpmfusion.org/Howto/NVIDIA)

## 2. Iniciar Ollama e baixar os modelos

Se Ollama estiver ausente, siga a instalação oficial para Linux. Com a instalação nativa, habilite o serviço e confira se a API está disponível:

```bash
sudo systemctl enable --now ollama
ollama --version
curl -fsS http://127.0.0.1:11434/api/version
```

Na máquina validada, o Ollama 0.40.22 já rodava pelo systemd como usuário `ollama`. A porta 11434 atende apenas em loopback.

```bash
ollama pull qwen3:4b
ollama pull qwen3:8b
ollama list
```

| Modelo | Uso neste projeto |
| --- | --- |
| `qwen3:4b` | Modelo base pequeno, aproximadamente 2,5 GB em disco no ambiente verificado. |
| `qwen3:8b` | Modelo de 8,19 bilhões de parâmetros, quantizado em Q4_K_M, aproximadamente 5,2 GB no catálogo do Ollama. O contexto e a memória consumida em execução devem ser medidos com `ollama ps`. |
| `gemma4:e4b` | Opção local multimodal. Baixe separadamente para adicioná-la ao seletor do Open WebUI. |

O `qwen3:8b` já apareceu em `ollama list` no ambiente verificado. O teste de geração e a medição da GPU para o 8B ainda estão pendentes.

Para adicionar o **Gemma 4 E4B**:

```bash
ollama pull gemma4:e4b
ollama list
```

Depois que `gemma4:e4b` aparecer na lista, recarregue o Open WebUI e selecione o modelo. [Gemma 4 E4B no Ollama](https://ollama.com/library/gemma4:e4b)

Para testar o 8B a partir do terminal e confirmar o uso da GPU, rode `ollama run qwen3:8b`, envie uma mensagem curta e execute `ollama ps` em outro terminal. O tamanho dos pesos em disco e o uso de VRAM em execução são medidas diferentes.

[Instalação do Ollama para Linux](https://docs.ollama.com/linux) · [Modelo Qwen3 8B](https://ollama.com/library/qwen3:8b)

## 3. Subir o Open WebUI

Na raiz deste projeto:

```bash
(umask 077; test -e .env || printf 'WEBUI_SECRET_KEY=%s\n' "$(openssl rand -hex 32)" > .env)
docker compose config --quiet
docker compose up -d
curl -fsS http://127.0.0.1:3000/health
```

Abra [Open WebUI](http://127.0.0.1:3000), crie o primeiro administrador local e selecione o modelo no chat. Depois de um novo `ollama pull` aparecer em `ollama list`, recarregue a página para atualizar o seletor.

O Compose usa a imagem oficial `ghcr.io/open-webui/open-webui:slim` e a rede do host no Linux para alcançar o serviço Ollama em `http://127.0.0.1:11434`. O listener web fica em `127.0.0.1:3000`. A imagem baixada reportou Open WebUI 0.14.0, arquitetura linux/amd64 e digest `sha256:3b7c536d0441ffe9fe38f214f371d294e62e67d1d3dd8fe85bfda2a6379cfbe4`. A tag `slim` pode apontar para outra versão depois de um novo pull.

[Guia oficial do Open WebUI](https://docs.openwebui.com/getting-started/quick-start/)

### Conectar um servidor MCP

1. Inicie o servidor MCP e confirme qual URL ele expõe para o transporte **Streamable HTTP**. Com a rede do host usada por este projeto, um servidor no mesmo computador pode usar, por exemplo, `http://127.0.0.1:8000/mcp`. Use a porta e o caminho do servidor escolhido.
2. Como administrador do Open WebUI, abra **Settings → Integrations → Tools → Connectors**, clique em **+** e escolha **MCP (Streamable HTTP)**. Preencha a URL, a autenticação e um identificador, por exemplo `hora-local`. Clique em **Verify Connection** e salve.
3. Abra uma conversa com um modelo que suporte chamadas de ferramentas. No menu **+ → Tools**, ative o servidor e peça uma ação que uma das ferramentas ofereça, por exemplo, consultar a hora de São Paulo. Veja na conversa se houve uma chamada e se chegou um resultado.

O Open WebUI executa as chamadas e envia os resultados ao modelo pelo Ollama. Para um servidor que só ofereça `stdio` ou o transporte SSE legado, use o proxy `mcpo` e cadastre a URL do proxy como **OpenAPI**. [Guia de servidores MCP do Open WebUI](https://docs.openwebui.com/features/tools/mcp/)

### Contexto do Gemma em clientes OpenAI-compatíveis

Um agente como a Cindy pode enviar, junto com uma pergunta curta, instruções de sistema, definições de ferramentas, histórico e arquivos. A entrada completa e os tokens gerados compartilham a mesma janela de contexto. Em um teste com a Cindy, o Ollama retornou HTTP 400 em `/v1/chat/completions`. O Gemma base havia sido carregado com 4.096 tokens no ambiente verificado. O erro não informa quantos tokens a Cindy enviou.

A API compatível com OpenAI do Ollama não oferece um campo para configurar essa janela. Para ajustar apenas o Gemma, crie um perfil derivado de **16.384 tokens**:

```bash
ollama pull gemma4:e4b
ollama create gemma4:e4b-16k -f /dev/stdin <<'EOF'
FROM gemma4:e4b
PARAMETER num_ctx 16384
EOF
```

O novo perfil reutiliza os pesos já baixados e define o contexto para esse ID de modelo. Em **Settings → Model Providers → Ollama** na Cindy, selecione `gemma4:e4b-16k` em uma tarefa nova. Para uma conexão personalizada na mesma máquina, use URL base `http://127.0.0.1:11434/v1` e o ID `gemma4:e4b-16k`.

Verifique o perfil com `ollama show gemma4:e4b-16k --parameters`. Depois de uma resposta, use `ollama ps` para conferir a coluna `CONTEXT`. O teste local pela API `/v1/chat/completions` recebeu **9.221 tokens de entrada** e retornou `OK`, com contexto de **16.384** e **100% GPU** reportados pelo Ollama. A janela maior consome mais memória. Ela dá espaço para a conversa e as ferramentas, enquanto os pesos do modelo permanecem os mesmos. [Contexto na API do Ollama](https://docs.ollama.com/api/openai-compatibility#setting-the-local-context-size) · [Conectar modelos na Cindy](https://www.cindy.app/docs/en/models/overview/)

## 4. Persistência e operação

O SQLite em `/app/backend/data/webui.db` guarda contas, chats e configurações. O Compose monta `webui-data` nesse diretório de dados, que também guarda os uploads. Na instalação validada, o volume Docker se chama `ollama-local-webui_webui-data`. Use `docker compose stop` para parar o serviço e `docker compose up -d` para voltar usando o mesmo volume. `docker compose down -v` apaga os dados do volume.

```bash
docker compose ps
docker compose logs --tail=80 open-webui
curl -fsS http://127.0.0.1:3000/health
ollama list
ollama ps
ss -ltn | grep -E ':(3000|11434)\b'
```

[Documentação do banco do Open WebUI](https://docs.openwebui.com/reference/database-schema/)
