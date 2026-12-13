# Open WebUI com Ollama local

Interface oficial do Open WebUI em Docker Compose, conectada ao Ollama nativo no Linux. O Ollama utiliza os modelos locais e faz a inferência na GPU do host.

## Iniciar

Em Fedora, Debian 12/13 ou RHEL 8/9/10 com systemd e arquitetura x86-64, execute como seu usuário normal:

```bash
bash install-linux.sh
```

O script instala o que falta e verifica o driver aberto NVIDIA, os módulos do kernel, o initramfs gerado pelas ferramentas da distribuição, Docker, Ollama, Qwen3 4B e 8B, o Open WebUI e o SQLite. Se a instalação do driver pedir reinicialização, faça o reboot e execute o mesmo comando. Com Secure Boot ativo, conclua o cadastro da chave MOK na tela do próximo boot quando solicitado.

Use `bash install-linux.sh --check` para diagnosticar sem instalar componentes. Para reconstruir explicitamente o initramfs com os módulos NVIDIA do kernel ativo, use `bash install-linux.sh --rebuild-initramfs`.

Abra [Open WebUI](http://127.0.0.1:3000), crie o primeiro administrador e escolha um modelo no seletor. A interface e a API do Ollama escutam apenas em localhost.

## Modelos disponíveis

O instalador baixa `qwen3:4b` e `qwen3:8b`. Para adicionar o **Gemma 4 E4B** como opção multimodal:

```bash
ollama pull gemma4:e4b
```

Quando o download terminar, recarregue o Open WebUI e selecione `gemma4:e4b` no chat. [Gemma 4 E4B no Ollama](https://ollama.com/library/gemma4:e4b)

Se um cliente OpenAI-compatível, como a Cindy, exceder a janela de contexto, veja [como criar o perfil Gemma de 16.384 tokens](docs/INSTALACAO-LINUX.md#contexto-do-gemma-em-clientes-openai-compatíveis).

Usuários, chats e configurações ficam no SQLite em `/app/backend/data/webui.db`, dentro do volume `webui-data`. Use `docker compose stop` para parar a interface. `docker compose down -v` remove o volume e seus dados.

- [Instalação no Linux e diagnóstico](docs/INSTALACAO-LINUX.md)
- [Prompt de contexto para o LLM local](CONTEXTO-LLM.md)
