#!/usr/bin/env bash
set -euo pipefail

# Отключаем MSYS-конвертацию путей в Git Bash / MSYS2,
# иначе -subj "/CN=.../O=..." превращается в C:/Program Files/Git/CN=...
if [[ "${OSTYPE:-}" == msys* || "${OSTYPE:-}" == cygwin* ]]; then
  export MSYS_NO_PATHCONV=1
  export MSYS2_ARG_CONV_EXCL='*'
fi

# Формат: "username:group"
USERS=(
  "owner-iliah:editors"
  "ops-engineer-ilia:editors"
  # "auditor-bob:security-auditors"   # раскомментируйте, если нужен третий пользователь
)

AUTH_DIR="./auth"
mkdir -p "$AUTH_DIR"

for entry in "${USERS[@]}"; do
  IFS=':' read -r USER GROUP <<< "$entry"
  echo ">>> Создаём пользователя $USER (группа: $GROUP)"

  # 1. Приватный ключ
  openssl genrsa -out "$AUTH_DIR/$USER.key" 2048

  # 2. CSR (CN = имя пользователя, O = группа)
  openssl req -new -key "$AUTH_DIR/$USER.key" \
    -out "$AUTH_DIR/$USER.csr" \
    -subj "/CN=$USER/O=$GROUP"

  # 3. CertificateSigningRequest в Kubernetes
  CSR_NAME="$USER-csr"
  cat <<EOF | kubectl apply -f -
apiVersion: certificates.k8s.io/v1
kind: CertificateSigningRequest
metadata:
  name: $CSR_NAME
spec:
  groups:
  - system:authenticated
  request: $(base64 -w0 < "$AUTH_DIR/$USER.csr")
  signerName: kubernetes.io/kube-apiserver-client
  usages:
  - digital signature
  - key encipherment
  - client auth
EOF

  # 4. Одобрение и получение подписанного сертификата
  kubectl certificate approve "$CSR_NAME"
  kubectl get csr "$CSR_NAME" -o jsonpath='{.status.certificate}' \
    | base64 -d > "$AUTH_DIR/$USER.crt"

  # 5. Добавление в kubeconfig (контекст)
  kubectl config set-credentials "$USER" \
    --client-certificate="$AUTH_DIR/$USER.crt" \
    --client-key="$AUTH_DIR/$USER.key" \
    --embed-certs=true

  kubectl config set-context "$USER-context" \
    --cluster=minikube \
    --user="$USER" \
    --namespace=default

  echo ">>> Пользователь $USER готов. Контекст: $USER-context"
done

echo "Все пользователи созданы. Сертификаты в $AUTH_DIR"