#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C
trap 'printf "Falha na linha %s. Corrija a causa acima e execute o script novamente.\n" "$LINENO" >&2' ERR

cd -- "$(dirname -- "${BASH_SOURCE[0]}")"
check_only=false
force_initramfs=false
for option in "$@"; do
  case "$option" in
    --check) check_only=true ;;
    --rebuild-initramfs) force_initramfs=true ;;
    -h|--help)
      printf 'Uso: bash install-linux.sh [--check | --rebuild-initramfs]\n'
      exit 0 ;;
    *) printf 'Opção desconhecida: %s\n' "$option" >&2; exit 2 ;;
  esac
done

fail() {
  printf '%s\n' "$*" >&2
  exit 1
}

$check_only && $force_initramfs && fail 'Escolha --check ou --rebuild-initramfs.'
(( EUID != 0 )) || fail 'Execute como usuário normal. O script usa sudo nas etapas administrativas.'

source /etc/os-release
version=${VERSION_ID:-}
major=${version%%.*}
[[ "$(uname -m)" == x86_64 ]] || fail 'Este instalador requer Linux x86_64.'
[[ -d /run/systemd/system ]] || fail 'Este instalador requer systemd.'
case "$ID" in
  fedora) distro=fedora ;;
  debian)
    [[ "$major" == 12 || "$major" == 13 ]] || fail 'Os repositórios de driver integrados cobrem Debian 12 e 13.'
    distro=debian ;;
  rhel)
    [[ "$major" =~ ^(8|9|10)$ ]] || fail 'Os repositórios de driver integrados cobrem RHEL 8, 9 e 10.'
    distro=rhel ;;
  *) fail "Instalação automática não disponível para ${PRETTY_NAME:-$ID}." ;;
esac
running_kernel=$(uname -r)
printf '%s | kernel %s\n' "${PRETTY_NAME:-$ID}" "$running_kernel"
pending=0
report_pending() {
  printf 'Pendente: %s\n' "$*" >&2
  pending=1
}

gpu_ready() {
  command -v nvidia-smi >/dev/null &&
    nvidia-smi --query-gpu=name,driver_version,memory.total --format=csv,noheader &&
    grep -q 'Open Kernel Module' /proc/driver/nvidia/version
}

list_initramfs() {
  local image=$1
  local reader=(lsinitrd)
  if [[ "$distro" == debian ]] && command -v lsinitramfs >/dev/null; then
    reader=(lsinitramfs)
  fi
  if [[ -r "$image" ]]; then
    "${reader[@]}" "$image"
  elif $check_only; then
    sudo -n "${reader[@]}" "$image"
  else
    sudo "${reader[@]}" "$image"
  fi
}

initramfs_path() {
  if [[ "$distro" == debian ]]; then
    printf '/boot/initrd.img-%s\n' "$1"
  else
    printf '/boot/initramfs-%s.img\n' "$1"
  fi
}

initramfs_has_modules() {
  local image listing
  image=$(initramfs_path "$1")
  listing=$(list_initramfs "$image") || return 1
  local module
  for module in nvidia nvidia_modeset nvidia_drm nvidia_uvm; do
    if ! grep -Eq "/${module//_/[-_]}\.ko(\.[[:alnum:]]+)?([[:space:]]|$)" <<< "$listing"; then
      printf 'Módulo %s ausente em %s\n' "$module" "$image" >&2
      return 1
    fi
  done
}

build_initramfs() {
  local kernel=$1 module
  for module in nvidia nvidia_modeset nvidia_drm nvidia_uvm; do
    modinfo -k "$kernel" -F filename "$module" >/dev/null
  done
  [[ "$(modinfo -k "$kernel" -F license nvidia)" == 'Dual MIT/GPL' ]] ||
    fail "O módulo NVIDIA encontrado para $kernel não é o módulo aberto esperado."
  if [[ "$distro" == debian ]] && command -v update-initramfs >/dev/null; then
    for module in nvidia nvidia_modeset nvidia_drm nvidia_uvm; do
      if ! grep -Eq "^${module}([[:space:]]|$)" /etc/initramfs-tools/modules; then
        printf '%s\n' "$module" | sudo tee -a /etc/initramfs-tools/modules >/dev/null
      fi
    done
    if [[ -e "$(initramfs_path "$kernel")" ]]; then
      sudo update-initramfs -u -k "$kernel"
    else
      sudo update-initramfs -c -k "$kernel"
    fi
  else
    sudo dracut --force --kver "$kernel" --add-drivers 'nvidia nvidia_modeset nvidia_drm nvidia_uvm' "$(initramfs_path "$kernel")"
  fi
  initramfs_has_modules "$kernel"
  printf 'Initramfs verificado para %s.\n' "$kernel"
}

install_fedora_driver() {
  if ! rpm -q rpmfusion-free-release rpmfusion-nonfree-release >/dev/null; then
    sudo dnf install -y \
      "https://mirrors.rpmfusion.org/free/fedora/rpmfusion-free-release-$VERSION_ID.noarch.rpm" \
      "https://mirrors.rpmfusion.org/nonfree/fedora/rpmfusion-nonfree-release-$VERSION_ID.noarch.rpm"
  fi
  sudo dnf install -y akmods kernel-devel-matched

  local key=/etc/pki/akmods/certs/public_key.der secure_boot
  secure_boot=$(secure_boot_state)
  if [[ "$secure_boot" == *'SecureBoot enabled'* ]] && ! sudo test -s "$key"; then
    sudo kmodgenca -a
  fi

  sudo dnf install -y akmod-nvidia-open xorg-x11-drv-nvidia-cuda
  local kernel
  kernel=$(rpm -q --qf '%{VERSION}-%{RELEASE}.%{ARCH}\n' kernel-core | sort -V | tail -n 1)
  [[ -d "/usr/src/kernels/$kernel" ]] ||
    fail "Instale kernel-devel para $kernel e execute o script novamente."
  sudo akmods --force --rebuild --kernels "$kernel" --akmod nvidia-open
  build_initramfs "$kernel"

  finish_driver_install "$kernel" "$key"
}

secure_boot_state() {
  local state
  if state=$(mokutil --sb-state 2>&1); then
    printf '%s\n' "$state"
  elif [[ -d /sys/firmware/efi ]]; then
    fail "Não foi possível determinar o estado do Secure Boot: $state"
  fi
}

finish_driver_install() {
  local kernel=$1 key=$2 secure_boot
  secure_boot=$(secure_boot_state)
  if [[ "$secure_boot" == *'SecureBoot enabled'* ]]; then
    sudo test -s "$key" || fail "Secure Boot ativo. A chave de assinatura esperada não existe: $key."
    if ! sudo mokutil --test-key "$key"; then
      sudo mokutil --import "$key"
      printf 'No próximo boot, conclua Enroll MOK na tela de firmware.\n'
    fi
  fi
  printf 'Reinicie no kernel %s e execute este mesmo script para continuar.\n' "$kernel"
  exit 10
}

install_debian_driver() {
  local keyring repo
  repo="https://developer.download.nvidia.com/compute/cuda/repos/debian${major}/x86_64"
  sudo apt-get install -y "linux-headers-$running_kernel" dkms
  if ! dpkg-query -W -f='${db:Status-Status}' cuda-keyring 2>/dev/null | grep -Fx installed >/dev/null; then
    keyring=$(mktemp --suffix=.deb)
    curl -fsSL "$repo/cuda-keyring_1.1-1_all.deb" -o "$keyring"
    chmod a+r "$keyring"
    sudo dpkg -i "$keyring"
    rm -f -- "$keyring"
  fi
  if ! apt-cache policy | grep -F "n=${VERSION_CODENAME}," | grep -F 'c=contrib' >/dev/null; then
    printf 'deb [signed-by=/usr/share/keyrings/debian-archive-keyring.gpg] https://deb.debian.org/debian %s contrib\n' "$VERSION_CODENAME" |
      sudo tee /etc/apt/sources.list.d/local-llm-debian-contrib.list >/dev/null
  fi
  sudo apt-get update
  sudo apt-get install -y nvidia-open
  sudo dkms autoinstall -k "$running_kernel"
  build_initramfs "$running_kernel"
  finish_driver_install "$running_kernel" /var/lib/dkms/mok.pub
}

install_rhel_driver() {
  local repo="rhel$major"
  if command -v subscription-manager >/dev/null; then
    sudo subscription-manager repos \
      --enable="rhel-$major-for-x86_64-baseos-rpms" \
      --enable="rhel-$major-for-x86_64-appstream-rpms" \
      --enable="codeready-builder-for-rhel-$major-x86_64-rpms" ||
      fail 'Habilite BaseOS, AppStream e CodeReady Builder do RHEL antes de continuar.'
  fi
  if ! rpm -q epel-release >/dev/null; then
    sudo dnf install -y "https://dl.fedoraproject.org/pub/epel/epel-release-latest-$major.noarch.rpm"
  fi
  if [[ ! -e "/etc/yum.repos.d/cuda-$repo.repo" ]]; then
    curl -fsSL "https://developer.download.nvidia.com/compute/cuda/repos/$repo/x86_64/cuda-$repo.repo" |
      sudo tee "/etc/yum.repos.d/cuda-$repo.repo" >/dev/null
  fi
  sudo dnf install -y "kernel-devel-$running_kernel" dkms
  if [[ "$major" != 10 ]]; then
    sudo dnf module enable -y nvidia-driver:open-dkms
  fi
  sudo dnf install -y nvidia-open
  sudo dkms autoinstall -k "$running_kernel"
  build_initramfs "$running_kernel"
  finish_driver_install "$running_kernel" /var/lib/dkms/mok.pub
}

install_driver() {
  lspci -n -d 10de: | grep -E ' (0300|0302): ' >/dev/null ||
    fail 'Nenhuma GPU NVIDIA foi encontrada pelo lspci.'
  case "$distro" in
    fedora) install_fedora_driver ;;
    debian) install_debian_driver ;;
    rhel) install_rhel_driver ;;
  esac
}

install_base_packages() {
  local package packages=()
  if [[ "$distro" == debian ]]; then
    for package in pciutils mokutil kmod curl ca-certificates openssl python3; do
      if ! dpkg-query -W -f='${db:Status-Status}' "$package" 2>/dev/null | grep -Fx installed >/dev/null; then
        packages+=("$package")
      fi
    done
    if ! command -v update-initramfs >/dev/null && ! command -v dracut >/dev/null; then
      packages+=(initramfs-tools)
    fi
    if (( ${#packages[@]} )); then
      sudo apt-get update
      sudo apt-get install -y "${packages[@]}"
    fi
  else
    for package in pciutils mokutil dracut kmod openssl python3; do
      rpm -q "$package" >/dev/null || packages+=("$package")
    done
    command -v curl >/dev/null || packages+=(curl)
    if (( ${#packages[@]} )); then
      sudo dnf install -y "${packages[@]}"
    fi
  fi
}

install_docker() {
  case "$distro" in
    debian)
      if [[ ! -e /etc/apt/sources.list.d/docker.sources ]]; then
        sudo install -d -m 0755 /etc/apt/keyrings
        curl -fsSL https://download.docker.com/linux/debian/gpg |
          sudo tee /etc/apt/keyrings/docker.asc >/dev/null
        sudo chmod a+r /etc/apt/keyrings/docker.asc
        sudo tee /etc/apt/sources.list.d/docker.sources >/dev/null <<DOCKER
Types: deb
URIs: https://download.docker.com/linux/debian
Suites: $VERSION_CODENAME
Components: stable
Architectures: amd64
Signed-By: /etc/apt/keyrings/docker.asc
DOCKER
      fi
      sudo apt-get update
      if command -v docker >/dev/null; then
        sudo apt-get install -y docker-compose-plugin
      else
        sudo apt-get install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
      fi ;;
    rhel)
      if [[ ! -e /etc/yum.repos.d/docker-ce.repo ]]; then
        curl -fsSL https://download.docker.com/linux/rhel/docker-ce.repo |
          sudo tee /etc/yum.repos.d/docker-ce.repo >/dev/null
      fi
      if command -v docker >/dev/null; then
        sudo dnf install -y docker-compose-plugin
      else
        sudo dnf install -y docker-ce docker-ce-cli containerd.io docker-compose-plugin
      fi ;;
    fedora)
      if rpm -q docker-ce-cli >/dev/null; then
        sudo dnf install -y docker-compose-plugin
      else
        sudo dnf install -y moby-engine docker-compose
      fi ;;
  esac
}

if ! $check_only; then
  install_base_packages
fi

printf '\n[1/4] Driver NVIDIA e initramfs\n'
if gpu_ready; then
  for module in nvidia nvidia_modeset nvidia_drm nvidia_uvm; do
    modinfo -k "$running_kernel" -F filename "$module"
  done
  if $force_initramfs; then
    build_initramfs "$running_kernel"
  elif $check_only; then
    if [[ -r "$(initramfs_path "$running_kernel")" ]] || sudo -n true 2>/dev/null; then
      initramfs_has_modules "$running_kernel" || report_pending 'validação do initramfs NVIDIA'
    else
      report_pending 'a leitura do initramfs exige sudo. Execute o instalador no terminal local.'
    fi
  else
    if [[ ! -r "$(initramfs_path "$running_kernel")" ]]; then
      sudo -v
    fi
    if ! initramfs_has_modules "$running_kernel"; then
      build_initramfs "$running_kernel"
    fi
  fi
elif $check_only; then
  report_pending 'driver NVIDIA aberto carregado e nvidia-smi funcionando'
else
  install_driver
fi

printf '\n[2/4] Docker, Compose e Ollama\n'
if ! $check_only; then
  if ! command -v docker >/dev/null || ! docker compose version >/dev/null 2>&1; then
    install_docker
  fi
  if ! systemctl is-active --quiet docker || ! systemctl is-enabled --quiet docker; then
    sudo systemctl enable --now docker
  fi
  if ! command -v ollama >/dev/null; then
    installer=$(mktemp)
    trap 'rm -f -- "$installer"' EXIT
    curl -fsSL --retry 3 https://ollama.com/install.sh -o "$installer"
    sh "$installer"
  fi
  if ! systemctl is-active --quiet ollama || ! systemctl is-enabled --quiet ollama; then
    sudo systemctl enable --now ollama
  fi
fi

for service in docker ollama; do
  systemctl is-active --quiet "$service" || fail "O serviço $service está inativo."
  if ! systemctl is-enabled --quiet "$service"; then
    report_pending "serviço $service não está habilitado no boot"
  fi
done

docker_cli=(docker)
if ! docker info >/dev/null 2>&1; then
  if $check_only; then
    fail 'Docker está indisponível para este usuário.'
  fi
  docker_cli=(sudo docker)
fi
"${docker_cli[@]}" compose version
curl -fsS --retry 8 --retry-connrefused --max-time 5 http://127.0.0.1:11434/api/version
printf '\n'

printf '\n[3/4] Modelos locais\n'
models=(qwen3:4b qwen3:8b)
for model in "${models[@]}"; do
  if ! ollama show "$model" >/dev/null 2>&1; then
    if $check_only; then
      report_pending "$model ainda não apareceu no Ollama"
    else
      ollama pull "$model"
    fi
  fi
done
ollama list

printf '\n[4/4] Open WebUI, SQLite e inferência\n'
if ! $check_only; then
  (umask 077; set -o noclobber; if [[ ! -e .env ]]; then
    secret=$(openssl rand -hex 32)
    printf 'WEBUI_SECRET_KEY=%s\n' "$secret" > .env
  fi)
  "${docker_cli[@]}" compose config --quiet
  "${docker_cli[@]}" compose up -d --wait --wait-timeout 180
fi
curl -fsS --max-time 10 http://127.0.0.1:3000/health
printf '\n'
container=$("${docker_cli[@]}" compose ps -q open-webui)
mounts=$("${docker_cli[@]}" inspect --format '{{range .Mounts}}{{.Type}} {{.Destination}}{{println}}{{end}}' "$container")
grep -Fx 'volume /app/backend/data' <<< "$mounts" >/dev/null ||
  fail 'O diretório de dados do Open WebUI não está em um volume Docker.'
"${docker_cli[@]}" compose exec -T open-webui python - <<'PY'
import json
import sqlite3
from urllib.request import urlopen

with sqlite3.connect("file:/app/backend/data/webui.db?mode=ro", uri=True) as db:
    tables = {row[0] for row in db.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if not {"user", "chat", "config"} <= tables:
        raise SystemExit("Tabelas esperadas não encontradas no SQLite do Open WebUI.")
with urlopen("http://127.0.0.1:11434/api/tags", timeout=10) as response:
    print("SQLite verificado. Modelos visíveis para o Open WebUI:",
          ", ".join(model["name"] for model in json.load(response)["models"]))
PY
for model in "${models[@]}"; do
  if ! ollama show "$model" >/dev/null 2>&1; then
    continue
  fi
  python3 - "$model" <<'PY'
import json
import sys
from urllib.request import Request, urlopen

base = "http://127.0.0.1:11434"
model = sys.argv[1]
payload = {
    "model": model, "messages": [{"role": "user", "content": "/no_think\nReply only OK."}],
    "think": False, "stream": False, "options": {"num_ctx": 4096, "num_predict": 64},
}
request = Request(base + "/api/chat", json.dumps(payload).encode(), {"Content-Type": "application/json"})
with urlopen(request, timeout=180) as response:
    result = json.load(response)
if not result.get("done") or not result.get("message", {}).get("content", "").strip():
    raise SystemExit(f"{model}: o Ollama não retornou uma resposta completa com texto.")
with urlopen(base + "/api/ps", timeout=10) as response:
    active = next((item for item in json.load(response)["models"] if item["name"] == model), {})
if not active.get("size_vram"):
    raise SystemExit(f"{model}: a inferência respondeu, mas não foi detectado uso da GPU.")
print(f"{model}: inferência confirmada; {active['size_vram'] / 1024**3:.2f} GiB na GPU.")
PY
done
ollama ps
if (( pending )); then
  exit 2
fi
printf 'Open WebUI disponível em http://127.0.0.1:3000\n'
